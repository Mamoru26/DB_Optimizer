import 'dart:async';

import 'database.dart';
import 'server.dart';
import 'tuning.dart';

enum RestartMode {
  systemd('systemd на этом компьютере'),
  ssh('systemd через SSH'),
  windows('Служба Windows'),
  pgCtl('Локальный pg_ctl'),
  docker('Docker'),
  patroni('Patroni REST API'),
  mysql('MySQL RESTART');

  const RestartMode(this.label);
  final String label;
}

final class RestartOptions {
  const RestartOptions(
    this.mode, {
    this.service = '',
    this.sshUser = '',
    this.sshPort = 22,
    this.sudo = false,
    this.binary = '',
    this.directory = '',
    this.container = '',
    this.dockerContext = '',
    this.endpoints = const [],
    this.apiUser = '',
    this.apiPassword = '',
  });

  final RestartMode mode;
  final String service;
  final String sshUser;
  final int sshPort;
  final bool sudo;
  final String binary;
  final String directory;
  final String container;
  final String dockerContext;
  final List<String> endpoints;
  final String apiUser;
  final String apiPassword;
}

typedef Progress = void Function(String message);

// An action is prepared against the live process before the first write.
// Patroni owns its configuration in the DCS and uses PATCH instead of SQL.
final class PreparedRestart {
  const PreparedRestart(this.restart, {this.configure});
  final Future<void> Function() restart;
  final Future<void> Function()? configure;
}

abstract interface class ClusterManager {
  Future<PreparedRestart> prepare(
    RestartOptions options,
    String host,
    Instance instance,
    TunePlan? plan,
    Progress progress,
  );
}

final class RestartResult {
  const RestartResult(this.session, this.snapshot, this.differences);
  final DatabaseSession session;
  final Snapshot snapshot;
  final List<String> differences;
}

class RestartCluster {
  const RestartCluster(
    this.manager,
    this.connector, {
    this.wait = const Duration(seconds: 90),
    this.interval = const Duration(seconds: 2),
  });

  final ClusterManager manager;
  final DatabaseConnector connector;
  final Duration wait;
  final Duration interval;

  Future<RestartResult> call({
    required DatabaseSession session,
    required Credentials credentials,
    required Snapshot confirmed,
    required RestartOptions options,
    required Progress progress,
    required bool Function() cancelled,
    void Function()? onMutation,
    TunePlan? plan,
  }) async {
    final mysql = confirmed.engine == Engine.mysql;
    if (credentials.engine != confirmed.engine ||
        credentials.address != confirmed.address ||
        mysql != (options.mode == RestartMode.mysql) ||
        (plan != null && !identical(plan.snapshot, confirmed))) {
      throw const OperationError('Подключение изменилось. Повторите проверку.');
    }
    void checkActive() {
      if (cancelled()) throw const OperationError('Сеанс завершён.');
    }

    progress('Проверка экземпляра и способа перезапуска');
    final before = await session.instance();
    if (before.restartBlocker case final reason?) {
      throw OperationError(reason);
    }
    if (before.id.isEmpty || before.replica) {
      throw const OperationError(
        'Выберите прямое подключение к основному узлу.',
      );
    }
    final PreparedRestart action;
    if (mysql) {
      if (session is! MysqlRestartSession) {
        throw const OperationError('Этот драйвер не поддерживает RESTART.');
      }
      action = PreparedRestart(session.restartServer);
    } else {
      action = await manager.prepare(
        options,
        credentials.host,
        before,
        plan,
        progress,
      );
    }
    checkActive();
    if (plan != null) {
      progress('Сохранение параметров');
      if (action.configure case final configure?) {
        await const ApplyPlan().validate(session, plan);
        checkActive();
        onMutation?.call();
        await configure();
      } else {
        await const ApplyPlan()(
          session,
          plan,
          beforeWrite: () {
            checkActive();
            onMutation?.call();
          },
        );
      }
    } else {
      final current = await session.inspect();
      if (current.pending.length != confirmed.pending.length ||
          !current.pending.containsAll(confirmed.pending) ||
          current.address != confirmed.address ||
          current.engine != confirmed.engine ||
          current.database != confirmed.database ||
          current.version != confirmed.version) {
        throw const OperationError(
          'Список ожидающих настроек изменился. Обновите снимок.',
        );
      }
    }
    checkActive();
    final saved = plan == null ? '' : 'Запись выполнена. ';
    try {
      progress('Перезапуск · ${options.mode.label}');
      onMutation?.call();
      await action.restart();
    } catch (e) {
      final reason = e is OperationError
          ? e.message
          : 'Проверьте журнал службы.';
      throw OperationError('$savedПерезапуск не подтверждён. $reason');
    }
    await closeQuietly(session);
    progress('Ожидание запуска и проверка настроек');
    final elapsed = Stopwatch()..start();
    // Only the connection and read-only checks are retried.
    do {
      checkActive();
      DatabaseSession? candidate;
      try {
        candidate = await connector.open(credentials);
        final now = await candidate.instance();
        if (now.id != before.id ||
            now.replica ||
            now.dataDirectory != before.dataDirectory ||
            now.port != before.port) {
          throw const _WrongServer();
        }
        // MySQL exposes uptime in whole seconds. A one-second difference
        // alone can be caused by sampling the clock between two statements.
        if (now.started.difference(before.started) >
            (mysql ? const Duration(seconds: 1) : Duration.zero)) {
          if (now.restartBlocker case final reason?) {
            throw OperationError('Сервер запущен. $reason');
          }
          final snapshot = await candidate.inspect();
          if (snapshot.engine != confirmed.engine ||
              snapshot.address != confirmed.address ||
              snapshot.database != confirmed.database) {
            throw const _WrongServer();
          }
          final differences = <String>{
            ...snapshot.pending,
            for (final item in plan?.changes ?? const <Recommendation>[])
              if (snapshot.values[item.setting.key] != item.raw)
                item.setting.key,
          };
          final result = RestartResult(
            candidate,
            snapshot,
            differences.toList(),
          );
          candidate = null;
          return result;
        }
      } on _WrongServer {
        throw OperationError(
          '$savedПосле перезапуска обнаружен другой экземпляр или реплика. Проверьте адрес.',
        );
      } on OperationError catch (error) {
        // Do not repeatedly submit rejected credentials or retry a TLS failure.
        if (!error.temporary) {
          throw OperationError(
            '$savedПроверка после запуска прервана. ${error.message}',
          );
        }
      } finally {
        if (candidate != null) await closeQuietly(candidate);
      }
      if (elapsed.elapsed >= wait) break;
      await Future<void>.delayed(interval);
    } while (elapsed.elapsed < wait);
    throw OperationError(
      '$savedЗа ${wait.inSeconds} с не удалось подтвердить новый запуск. '
      'Проверьте состояние службы и подключитесь заново. Повторной записи не было.',
    );
  }
}

class _WrongServer implements Exception {
  const _WrongServer();
}

Future<void> closeQuietly(DatabaseSession session) async {
  try {
    await session.close();
  } catch (_) {
    // The restart can close the socket before the driver does.
  }
}
