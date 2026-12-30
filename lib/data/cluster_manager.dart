import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/database.dart';
import '../domain/restart.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';
import 'patroni.dart';

typedef RunCommand = Future<String> Function(String program, List<String> args);

Future<String> runCommand(String program, List<String> args) async {
  try {
    final process = await Process.start(program, args, runInShell: false);
    await process.stdin.close();
    final output = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final errors = process.stderr.drain<void>();
    final code = await process.exitCode.timeout(
      const Duration(seconds: 135),
      onTimeout: () {
        process.kill();
        throw const OperationError(
          'Истекло время ожидания команды. Проверьте состояние службы.',
        );
      },
    );
    await errors.timeout(const Duration(seconds: 3));
    final result = await output.timeout(const Duration(seconds: 3));
    if (code != 0) {
      // Do not surface command output. It can contain server options or credentials.
      if ((program == 'ssh' || program.endsWith('/ssh')) && code == 255) {
        throw const OperationError(
          'SSH недоступен. Проверьте адрес, ключ, агент и known_hosts.',
        );
      }
      throw OperationError(
        'Команда завершилась с кодом $code. Проверьте службу, права и журнал.',
      );
    }
    return result.trim();
  } on ProcessException {
    throw const OperationError(
      'Не удалось запустить программу. Проверьте установку и права доступа.',
    );
  } on TimeoutException {
    throw const OperationError(
      'Команда не завершилась вовремя. Проверьте службу.',
    );
  }
}

class DesktopClusterManager implements ClusterManager {
  const DesktopClusterManager({this.run = runCommand, this._operatingSystem});
  final RunCommand run;
  final String? _operatingSystem;
  String get _os => _operatingSystem ?? Platform.operatingSystem;

  @override
  Future<PreparedRestart> prepare(
    RestartOptions options,
    String host,
    Instance instance,
    TunePlan? plan,
    Progress progress,
  ) async {
    if (instance.backendPid == null ||
        instance.port == null ||
        instance.dataDirectory == null) {
      throw const OperationError(
        'Не удалось установить параметры процесса PostgreSQL.',
      );
    }
    switch (options.mode) {
      case RestartMode.pgCtl:
        return _pgCtl(options, host, instance);
      case RestartMode.systemd:
      case RestartMode.ssh:
        return _systemd(options, host, instance);
      case RestartMode.windows:
        return _windows(options, host, instance);
      case RestartMode.docker:
        return _docker(options, instance);
      case RestartMode.patroni:
        return Patroni(options).prepare(instance, plan, progress);
      case RestartMode.mysql:
        throw const OperationError(
          'Для PostgreSQL выберите способ управления кластером.',
        );
    }
  }

  static bool local(String host) =>
      host.toLowerCase() == 'localhost' ||
      (InternetAddress.tryParse(host)?.isLoopback ?? false);

  static final _name = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,126}$');
  static const _mismatch = OperationError(
    'Выбранный процесс не соответствует подключению PostgreSQL. Проверьте экземпляр и порт.',
  );

  static void _checkPidFile(String text, Instance instance) {
    final lines = const LineSplitter().convert(text);
    if (lines.length < 4 ||
        (int.tryParse(lines[0]) ?? 0) < 1 ||
        lines[1] != instance.dataDirectory ||
        ((int.tryParse(lines[2]) ?? 0) -
                    instance.started.millisecondsSinceEpoch ~/ 1000)
                .abs() >
            2 ||
        int.tryParse(lines[3]) != instance.port) {
      throw _mismatch;
    }
  }

  Future<PreparedRestart> _pgCtl(
    RestartOptions o,
    String host,
    Instance instance,
  ) async {
    final binary = File(o.binary);
    final dir = Directory(o.directory);
    final expected = _os == 'windows' ? 'pg_ctl.exe' : 'pg_ctl';
    if (!local(host) ||
        !binary.isAbsolute ||
        binary.uri.pathSegments.last.toLowerCase() != expected ||
        !dir.isAbsolute ||
        !await binary.exists()) {
      throw OperationError(
        'Выберите локальный $expected и каталог данных на этом компьютере.',
      );
    }
    Future<void> check() async {
      try {
        if (!await FileSystemEntity.identical(
          dir.path,
          instance.dataDirectory!,
        )) {
          throw _mismatch;
        }
        final status = await File('${dir.path}/postmaster.pid').readAsString();
        _checkPidFile(status, instance);
        final parent = _os == 'windows'
            ? await run('powershell.exe', [
                '-NoProfile',
                '-NonInteractive',
                '-Command',
                "(Get-CimInstance Win32_Process -Filter 'ProcessId=${instance.backendPid}').ParentProcessId",
              ])
            : await run('/bin/ps', [
                '-o',
                'ppid=',
                '-p',
                '${instance.backendPid}',
              ]);
        if (parent != const LineSplitter().convert(status).first) {
          throw _mismatch;
        }
        final version = await run(binary.path, ['--version']);
        final major = (await File(
          '${dir.path}/PG_VERSION',
        ).readAsString()).trim();
        if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(major) ||
            !RegExp(
              '(?:^| )${RegExp.escape(major)}'
              r'(?:[. ]|$)',
            ).hasMatch(version)) {
          throw const OperationError(
            'Версия pg_ctl отличается от версии каталога данных.',
          );
        }
        await run(binary.path, ['status', '-D', dir.path]);
      } on FileSystemException {
        throw const OperationError(
          'Нет доступа к PGDATA. Проверьте права на каталог и postmaster.pid.',
        );
      }
    }

    await check();
    return PreparedRestart(() async {
      await check();
      await run(binary.path, [
        'restart',
        '-D',
        dir.path,
        '-m',
        'fast',
        '-w',
        '-t',
        '60',
        '-l',
        '${dir.path}/db-optimizer-startup.log',
      ]);
    });
  }

  Future<PreparedRestart> _systemd(
    RestartOptions o,
    String host,
    Instance instance,
  ) async {
    final remote = o.mode == RestartMode.ssh;
    if (!remote && (_os != 'linux' || !local(host))) {
      throw const OperationError(
        'Для локального systemd подключитесь к localhost в Linux.',
      );
    }
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.@-]{0,126}\.service$')
        .hasMatch(o.service)) {
      throw const OperationError(
        'Укажите точное имя службы с окончанием .service.',
      );
    }
    if (remote &&
        ((!_name.hasMatch(host) && InternetAddress.tryParse(host) == null) ||
            !RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]{0,63}$').hasMatch(o.sshUser) ||
            o.sshPort < 1 ||
            o.sshPort > 65535)) {
      throw const OperationError('Проверьте узел, пользователя SSH и порт.');
    }

    // OpenSSH sends a single command to the remote shell. The only variable
    // arguments in that command are an allowlisted unit name and a numeric PID.
    Future<String> execute(List<String> cmd) => remote
        ? run(_os == 'windows' ? 'ssh' : '/usr/bin/ssh', [
            '-T',
            '-o',
            'BatchMode=yes',
            '-o',
            'StrictHostKeyChecking=yes',
            '-o',
            'ClearAllForwardings=yes',
            '-o',
            'ForwardAgent=no',
            '-o',
            'ConnectTimeout=10',
            '-p',
            '${o.sshPort}',
            '-l',
            o.sshUser,
            '--',
            host,
            ...cmd,
          ])
        : run(cmd.first, cmd.sublist(1));
    Future<void> check() async {
      final main = int.tryParse(
        await execute([
          '/usr/bin/systemctl',
          'show',
          '--property=MainPID',
          '--value',
          o.service,
        ]),
      );
      final parent = int.tryParse(
        await execute([
          '/usr/bin/ps',
          '-o',
          'ppid=',
          '-p',
          '${instance.backendPid}',
        ]),
      );
      if (main == null || main < 1 || main != parent) throw _mismatch;
      final command = await execute([
        '/usr/bin/ps',
        '-o',
        'comm=',
        '-p',
        '$main',
      ]);
      if (command != 'postgres' && command != 'postmaster') throw _mismatch;
    }

    await check();
    return PreparedRestart(() async {
      await check();
      await execute([
        if (o.sudo) ...['/usr/bin/sudo', '-n'],
        '/usr/bin/systemctl',
        'restart',
        o.service,
      ]);
    });
  }

  Future<PreparedRestart> _windows(
    RestartOptions o,
    String host,
    Instance instance,
  ) async {
    if (_os != 'windows' ||
        !_name.hasMatch(o.service) ||
        (!local(host) && !_name.hasMatch(host))) {
      throw const OperationError(
        'Используйте клиент Windows, имя службы и DNS-имя сервера.',
      );
    }
    // Registered PostgreSQL services normally wrap postgres.exe in pg_ctl.exe.
    // The checked service must own this SQL backend directly or via that wrapper.
    Future<void> execute(bool restart) async {
      final script =
          '''
        \$ErrorActionPreference = 'Stop'
        \$service = Get-CimInstance Win32_Service -Filter "Name='${o.service}'"
        \$backend = Get-CimInstance Win32_Process -Filter "ProcessId=${instance.backendPid}"
        \$parent = Get-CimInstance Win32_Process -Filter "ProcessId=\$(\$backend.ParentProcessId)"
        if (\$service.State -ne 'Running' -or \$backend.Name -ne 'postgres.exe' -or
            \$parent.Name -ne 'postgres.exe' -or
            (\$service.ProcessId -ne \$parent.ProcessId -and
             \$service.ProcessId -ne \$parent.ParentProcessId)) { throw 'Target mismatch' }
        if (\$service.ProcessId -eq \$parent.ParentProcessId) {
          \$owner = Get-CimInstance Win32_Process -Filter "ProcessId=\$(\$service.ProcessId)"
          if (\$owner.Name -ne 'pg_ctl.exe') { throw 'Unexpected supervisor' }
        }
        ${restart ? "Restart-Service -Name '${o.service}' -ErrorAction Stop" : ''}
      ''';
      await run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        local(host)
            ? script
            : "Invoke-Command -ComputerName '$host' -ErrorAction Stop -ScriptBlock { $script }",
      ]);
    }

    await execute(false);
    return PreparedRestart(() => execute(true));
  }

  Future<PreparedRestart> _docker(RestartOptions o, Instance instance) async {
    if (!_name.hasMatch(o.container) ||
        (o.dockerContext.isNotEmpty && !_name.hasMatch(o.dockerContext)) ||
        !instance.dataDirectory!.startsWith('/')) {
      throw const OperationError('Проверьте имя контейнера и контекст Docker.');
    }
    final program =
        _os == 'macos' && await File('/usr/local/bin/docker').exists()
        ? '/usr/local/bin/docker'
        : 'docker';
    Future<String> docker(List<String> command) => run(program, [
      if (o.dockerContext.isNotEmpty) ...['--context', o.dockerContext],
      ...command,
    ]);
    final id = await docker([
      'container',
      'inspect',
      '--format',
      '{{.Id}}',
      o.container,
    ]);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id)) throw _mismatch;
    Future<void> check() async {
      final status = await docker([
        'exec',
        id,
        'head',
        '-n',
        '4',
        '${instance.dataDirectory}/postmaster.pid',
      ]);
      _checkPidFile(status, instance);
      final parent = await docker([
        'exec',
        id,
        'cat',
        '/proc/${instance.backendPid}/status',
      ]);
      final pid = RegExp(
        r'^PPid:\s*(\d+)$',
        multiLine: true,
      ).firstMatch(parent)?[1];
      if (pid != status.split('\n').first) throw _mismatch;
    }

    await check();
    return PreparedRestart(() async {
      await check();
      await docker(['container', 'restart', '--timeout', '-1', id]);
    });
  }
}
