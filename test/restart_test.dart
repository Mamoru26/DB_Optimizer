import 'package:db_optimize/data/cluster_manager.dart';
import 'package:db_optimize/domain/database.dart';
import 'package:db_optimize/domain/restart.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:db_optimize/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const ssh = RestartOptions(
  RestartMode.ssh,
  sshUser: 'dba',
  service: 'postgresql@16-main.service',
  sudo: true,
);

FakeSession restarted({String id = '1234', int work = 10}) => FakeSession()
  ..identity = Instance(
    id: id,
    started: DateTime.utc(2025, 1, 2),
    port: 5432,
    dataDirectory: '/pg',
    backendPid: 456,
  )
  ..data = example(work: work);

class _RecoveringConnector implements DatabaseConnector {
  int attempts = 0;
  @override
  Future<DatabaseSession> open(Credentials credentials) async {
    attempts++;
    if (attempts == 1) throw const OperationError('Starting', temporary: true);
    throw const OperationError('Authentication failed');
  }
}

class _MySqlSession extends FakeSession implements MysqlRestartSession {
  _MySqlSession(int step) {
    data = Snapshot(
      engine: Engine.mysql,
      address: 'test:3306',
      database: '',
      version: '8.4',
      clients: 1,
      databases: const [],
      poolStepMiB: step,
      values: {'innodb_buffer_pool_size': 256 * mib},
    );
    identity = Instance(
      id: 'mysql-uuid',
      started: DateTime.utc(2025, 1, step == 64 ? 1 : 2),
    );
  }
  @override
  Future<void> restartServer() async => restarts++;
}

void main() {
  test(
    'MySQL uses RESTART and refreshes changed buffer pool granularity',
    () async {
      final session = _MySqlSession(64)
        ..failCheck = true
        ..next = _MySqlSession(128);
      final cubit = session.cubit()..engine(Engine.mysql);
      await cubit.connect(
        const Credentials(
          engine: Engine.mysql,
          host: 'test',
          port: 3306,
          database: '',
          user: 'user',
          password: 'sensitive',
        ),
      );
      cubit.edit(Setting.pool, 192);
      await cubit.restart(
        const RestartOptions(RestartMode.mysql),
        cubit.state.snapshot!,
        plan: cubit.state.plan,
      );
      expect(session.written, [Setting.pool]);
      expect(session.reloaded, isFalse);
      expect(session.restarts, 1);
      expect(cubit.state.snapshot?.poolStepMiB, 128);
      expect(cubit.state.overrides, isEmpty);
      expect(
        cubit.state.restartReport?.message,
        contains('innodb_buffer_pool_size'),
      );
      await cubit.close();
    },
  );

  test(
    'local systemd validates the backend and only targets a local service',
    () async {
      final calls = <String>[];
      final manager = DesktopClusterManager(
        operatingSystem: 'linux',
        run: (program, args) async {
          calls.add([program, ...args].join(' '));
          if (args.contains('comm=')) return 'postgres';
          return '234';
        },
      );
      const options = RestartOptions(
        RestartMode.systemd,
        service: 'postgresql@16-main.service',
      );
      final id = FakeSession().identity;
      await expectLater(
        manager.prepare(options, 'db.internal', id, null, (_) {}),
        throwsA(isA<OperationError>()),
      );
      expect(calls, isEmpty);
      final action = await manager.prepare(
        options,
        '127.0.0.1',
        id,
        null,
        (_) {},
      );
      expect(calls.length, 3);
      await action.restart();
      expect(
        calls.last,
        '/usr/bin/systemctl restart postgresql@16-main.service',
      );
      expect(calls.length, 7);
    },
  );

  for (final host in ['localhost', 'postgres.example.org']) {
    test(
      'Windows service checks process ownership before restart on $host',
      () async {
        final scripts = <String>[];
        final manager = DesktopClusterManager(
          operatingSystem: 'windows',
          run: (program, args) async {
            expect(program, 'powershell.exe');
            scripts.add(args.last);
            return '';
          },
        );
        final id = FakeSession().identity;
        final action = await manager.prepare(
          const RestartOptions(
            RestartMode.windows,
            service: 'postgresql-x64-18',
          ),
          host,
          id,
          null,
          (_) {},
        );
        expect(scripts.single, isNot(contains('Restart-Service')));
        await action.restart();
        expect(scripts, hasLength(2));
        for (final script in scripts) {
          expect(script.contains('Invoke-Command'), host != 'localhost');
          expect(script, contains('ProcessId=123'));
          expect(script, contains('ParentProcessId'));
          expect(script, contains('pg_ctl.exe'));
        }
        expect(
          scripts.last,
          contains("Restart-Service -Name 'postgresql-x64-18'"),
        );
      },
    );
  }

  test(
    'retries temporary connection failures and stops on rejected credentials',
    () async {
      final session = FakeSession();
      final connector = _RecoveringConnector();
      await expectLater(
        RestartCluster(
          session,
          connector,
          interval: Duration.zero,
          wait: const Duration(seconds: 1),
        )(
          session: session,
          credentials: credentials,
          confirmed: session.data,
          options: ssh,
          cancelled: () => false,
          progress: (_) {},
        ),
        throwsA(
          isA<OperationError>().having(
            (e) => e.message,
            'message',
            contains('Authentication failed'),
          ),
        ),
      );
      expect(connector.attempts, 2);
      expect(session.restarts, 1);
    },
  );

  test(
    'write + restart reconnects once and verifies only the selected changes',
    () async {
      final session = FakeSession()..next = restarted();
      final cubit = session.cubit();
      await cubit.connect(credentials);
      cubit.include(Setting.shared, false);
      await cubit.restart(ssh, cubit.state.snapshot!, plan: cubit.state.plan);
      expect(session.written, [Setting.work]);
      expect(session.reloaded, isTrue);
      expect(session.restarts, 1);
      expect(session.closed, isTrue);
      expect(cubit.state.restartReport?.error, isFalse);
      expect(cubit.state.snapshot!.values['work_mem'], 10 * mib);
      expect(cubit.state.busy, isFalse);
      await cubit.close();
      expect(session.next!.closed, isTrue);
    },
  );

  test('pending changes can be restarted with no new SQL writes', () async {
    final session = FakeSession()
      ..next = restarted()
      ..data = example(pending: {'shared_buffers'});
    final cubit = session.cubit();
    await cubit.connect(credentials);
    await cubit.restart(ssh, cubit.state.snapshot!);
    expect(session.written, isEmpty);
    expect(session.reloaded, isFalse);
    expect(session.restarts, 1);
    expect(cubit.state.restartReport?.error, isFalse);
    await cubit.close();
  });

  test(
    'refuses stale pending changes and invalid service before mutation',
    () async {
      final session = FakeSession();
      final cubit = session.cubit();
      await cubit.connect(credentials);
      final snapshot = cubit.state.snapshot!;
      session.failCheck = true;
      await cubit.restart(ssh, snapshot, plan: cubit.state.plan);
      expect(cubit.state.snapshot, same(snapshot));
      expect(cubit.state.failed, isTrue);
      session.failCheck = false;
      session.data = example(pending: {'unrelated'});
      await cubit.restart(ssh, snapshot);
      expect(cubit.state.failed, isTrue);
      expect(session.written, isEmpty);
      expect(session.restarts, 0);
      await cubit.close();
    },
  );

  test('unhealthy server is rejected before any changes', () async {
    final session = FakeSession()
      ..identity = Instance(
        id: '1234',
        started: DateTime.utc(2025),
        restartBlocker: 'Invalid config',
      );
    final cubit = session.cubit();
    await cubit.connect(credentials);
    await cubit.restart(ssh, cubit.state.snapshot!, plan: cubit.state.plan);
    expect(cubit.state.notice, 'Invalid config');
    expect(session.restarts, 0);
    expect(session.written, isEmpty);
    expect(session.closed, isFalse);
    await cubit.close();
  });

  test('a partial write can never trigger a restart', () async {
    final session = FakeSession()..failAfter = 1;
    final cubit = session.cubit();
    await cubit.connect(credentials);
    await cubit.restart(ssh, cubit.state.snapshot!, plan: cubit.state.plan);
    expect(session.restarts, 0);
    expect(session.written, [Setting.shared]);
    expect(
      cubit.state.restartReport?.message,
      contains('Подтверждено записей: 1'),
    );
    expect(cubit.state.restartReport?.message, isNot(contains('sensitive')));
    await cubit.close();
  });

  test(
    'restart failure reports already saved parameters without retry',
    () async {
      final session = FakeSession()..failRestart = true;
      final cubit = session.cubit();
      await cubit.connect(credentials);
      await cubit.restart(ssh, cubit.state.snapshot!, plan: cubit.state.plan);
      expect(session.restarts, 1);
      expect(session.written.length, 2);
      expect(cubit.state.restartReport?.message, contains('Запись выполнена'));
      expect(cubit.state.snapshot, isNull);
      await cubit.close();
    },
  );

  test('an unchanged boot time is not a successful restart', () async {
    final session = FakeSession()..next = FakeSession();
    await expectLater(
      RestartCluster(session, session, wait: Duration.zero)(
        session: session,
        credentials: credentials,
        confirmed: session.data,
        options: ssh,
        cancelled: () => false,
        progress: (_) {},
      ),
      throwsA(isA<OperationError>()),
    );
    expect(session.restarts, 1);
    expect(session.next!.closed, isTrue);
  });

  test(
    'a different server at the same endpoint is rejected and closed',
    () async {
      final session = FakeSession()..next = restarted(id: 'other');
      final cubit = session.cubit();
      await cubit.connect(credentials);
      await cubit.restart(ssh, cubit.state.snapshot!);
      expect(cubit.state.snapshot, isNull);
      expect(session.next!.closed, isTrue);
      expect(cubit.state.restartReport?.message, contains('другой экземпляр'));
      await cubit.close();
    },
  );

  test('settings still mismatching after restart are listed', () async {
    final session = FakeSession()..next = restarted(work: 7);
    final cubit = session.cubit();
    await cubit.connect(credentials);
    await cubit.restart(ssh, cubit.state.snapshot!, plan: cubit.state.plan);
    expect(cubit.state.snapshot, isNotNull);
    expect(cubit.state.restartReport?.error, isTrue);
    expect(cubit.state.restartReport?.message, contains('work_mem'));
    await cubit.close();
  });

  test(
    'SSH checks MainPID twice and uses a fixed command with no password',
    () async {
      final commands = <List<String>>[];
      final manager = DesktopClusterManager(
        run: (program, args) async {
          commands.add(args);
          if (args.contains('show')) return '391';
          if (args.contains('ppid=')) return '391';
          if (args.contains('comm=')) return 'postgres';
          return '';
        },
      );
      final action = await manager.prepare(
        ssh,
        'db.internal',
        FakeSession().identity,
        null,
        (_) {},
      );
      expect(commands.where((c) => c.contains('restart')), isEmpty);
      await action.restart();
      expect(commands.where((c) => c.contains('show')).length, 2);
      expect(
        commands.last,
        containsAllInOrder([
          'BatchMode=yes',
          'StrictHostKeyChecking=yes',
          '--',
          'db.internal',
          '/usr/bin/sudo',
          '-n',
          '/usr/bin/systemctl',
          'restart',
          ssh.service,
        ]),
      );
      expect(commands.toString(), isNot(contains('sensitive')));
    },
  );

  test(
    'SSH rejects invalid unit and refuses a different process manager',
    () async {
      var count = 0;
      final manager = DesktopClusterManager(
        run: (program, args) async {
          count++;
          return args.contains('show') ? '391' : '41';
        },
      );
      final id = FakeSession().identity;
      await expectLater(
        manager.prepare(
          const RestartOptions(
            RestartMode.ssh,
            sshUser: 'dba',
            service: 'invalid unit.service',
          ),
          'db.internal',
          id,
          null,
          (_) {},
        ),
        throwsA(isA<OperationError>()),
      );
      expect(count, 0);
      await expectLater(
        manager.prepare(ssh, 'db.internal', id, null, (_) {}),
        throwsA(isA<OperationError>()),
      );
      expect(count, 2);
    },
  );

  test('Docker checks the pid file + backend and targets the immutable container ID', () async {
    final id = 'd' * 64;
    final commands = <List<String>>[];
    final manager = DesktopClusterManager(
      run: (program, args) async {
        commands.add(args);
        if (args.contains('inspect')) return id;
        if (args.contains('head')) return '1\n/pg\n1735689599\n5432';
        if (args.contains('cat')) return 'Name: postgres\nPPid:\t1\n';
        return '';
      },
    );
    final action = await manager.prepare(
      const RestartOptions(
        RestartMode.docker,
        dockerContext: 'dev',
        container: 'pg-test',
      ),
      'test',
      FakeSession().identity,
      null,
      (_) {},
    );
    await action.restart();
    expect(commands.last, [
      '--context',
      'dev',
      'container',
      'restart',
      '--timeout',
      '-1',
      id,
    ]);
  });
}
