import 'server.dart';
import 'tuning.dart';

abstract interface class DatabaseConnector {
  Future<DatabaseSession> open(Credentials credentials);
}

// Obtained only when an operator requests a restart. Routine inspection
// should not require administrative privileges.
final class Instance {
  const Instance({
    required this.id,
    required this.started,
    this.backendPid,
    this.dataDirectory,
    this.port,
    this.replica = false,
    this.restartBlocker,
  });

  final String id;
  final DateTime started;
  final int? backendPid;
  final String? dataDirectory;
  final int? port;
  final bool replica;
  final String? restartBlocker;
}

abstract interface class DatabaseSession {
  Future<Instance> instance();
  Future<Snapshot> inspect();
  Future<void> persist(Recommendation item);
  Future<void> reload();
  Future<void> close();
}

abstract interface class MysqlRestartSession implements DatabaseSession {
  Future<void> restartServer();
}

// Changes are deliberately issued one at a time: ALTER SYSTEM cannot be
// rolled back. Never retry a partially executed plan automatically.
class ApplyPlan {
  const ApplyPlan();

  Future<void> validate(DatabaseSession session, TunePlan plan) async {
    final original = plan.snapshot;
    if (original == null || plan.changes.isEmpty || plan.warning != null) {
      throw const OperationError(
        'Проверьте параметры и обновите данные сервера.',
      );
    }
    final fresh = await session.inspect();
    if (original.engine != fresh.engine ||
        original.address != fresh.address ||
        original.database != fresh.database ||
        original.version != fresh.version ||
        original.poolStepMiB != fresh.poolStepMiB ||
        original.dedicated != fresh.dedicated ||
        original.pending.length != fresh.pending.length ||
        !original.pending.containsAll(fresh.pending) ||
        plan.items.any(
          (r) =>
              fresh.values[r.setting.key] != r.current ||
              fresh.pending.contains(r.setting.key) != r.pending,
        ) ||
        plan.changes.any((r) => r.pending)) {
      throw const OperationError(
        'Конфигурация изменилась или ожидается перезапуск. Обновите данные сервера.',
      );
    }
    if (plan.changes.any(
      (r) => r.setting == Setting.connections && r.value <= fresh.clients,
    )) {
      throw const OperationError(
        'На сервере слишком много открытых соединений для этого лимита.',
      );
    }
  }

  Future<int> call(
    DatabaseSession session,
    TunePlan plan, {
    void Function()? beforeWrite,
  }) async {
    await validate(session, plan);
    beforeWrite?.call();
    var count = 0;
    var action = '';
    try {
      for (final item in plan.changes) {
        action = item.setting.key;
        await session.persist(item);
        count++;
      }
      if (plan.engine == Engine.postgres) {
        action = 'pg_reload_conf';
        await session.reload();
      }
      return count;
    } catch (e) {
      final detail = e is OperationError
          ? e.message
          : 'Проверьте доступ и состояние сервера.';
      throw OperationError(
        'Сбой на шаге $action. Подтверждено записей: $count. '
        'Изменения не откатились автоматически. $detail',
      );
    }
  }
}
