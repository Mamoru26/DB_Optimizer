import 'package:db_optimize/domain/database.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:db_optimize/domain/tuning.dart';
import 'package:db_optimize/presentation/optimizer_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late FakeSession session;
  late OptimizerCubit cubit;

  test('JSON snapshot includes units and restart state without connection credentials', () {
    final report = example(pending: {'shared_buffers'}).settingsReport;
    expect(report, contains('"unit": "8kB"'));
    expect(report, contains('"pending_restart": true'));
    expect(report, isNot(contains('sensitive')));
    expect(report, isNot(contains('test:5432')));
  });

  setUp(() {
    session = FakeSession();
    cubit = session.cubit();
  });
  tearDown(() => cubit.close());

  test(
    'connect and refresh are read-only and disconnect releases the session',
    () async {
      await cubit.connect(credentials);
      expect(cubit.state.section, Section.diagnostics);
      expect(cubit.state.plan.changes.map((r) => r.setting), [
        Setting.shared,
        Setting.work,
      ]);
      expect(cubit.state.plan.sql, isNot(contains('max_connections')));
      expect(cubit.state.snapshot!.variables.length, 4);
      session.data = example(work: 10);
      await cubit.refresh();
      expect(cubit.state.plan.changes.length, 1);
      expect(session.written, isEmpty);
      await cubit.disconnect();
      expect(session.closed, isTrue);
      expect(cubit.state.snapshot, isNull);
    },
  );

  test(
    'failed inspection closes temporary session and redacts driver errors',
    () async {
      session.failRead = true;
      await cubit.connect(credentials);
      expect(session.closed, isTrue);
      expect(cubit.state.failed, isTrue);
      expect(cubit.state.notice, isNot(contains(credentials.password)));
      expect(cubit.state.snapshot, isNull);
    },
  );

  test(
    'apply rechecks and only writes selected supported differences',
    () async {
      await cubit.connect(credentials);
      cubit.include(Setting.shared, false);
      await cubit.apply(cubit.state.plan);
      expect(session.written, [Setting.work]);
      expect(session.reads, 3);
      expect(session.reloaded, isTrue);
    },
  );

  test(
    'changed server, pending restart and offline plans cannot write',
    () async {
      final plan = cubit.state.plan;
      await expectLater(
        const ApplyPlan()(session, plan),
        throwsA(isA<OperationError>()),
      );
      await cubit.connect(credentials);
      session.data = example(work: 9);
      await cubit.apply(cubit.state.plan);
      expect(session.written, isEmpty);
      expect(cubit.state.failed, isTrue);
      session.data = example(pending: {'shared_buffers'});
      final pending = const TuneServer()(
        Engine.postgres,
        const ServerProfile(),
        snapshot: session.data,
      );
      await expectLater(
        const ApplyPlan()(session, pending),
        throwsA(isA<OperationError>()),
      );
      expect(session.written, isEmpty);
    },
  );

  test('stale confirmation is rejected', () async {
    await cubit.connect(credentials);
    final previous = cubit.state.plan;
    cubit.edit(Setting.work, 12);
    await cubit.apply(previous);
    expect(session.written, isEmpty);
    expect(cubit.state.failed, isTrue);
  });

  test('partial failure is counted and never retried', () async {
    await cubit.connect(credentials);
    session.failAfter = 1;
    await cubit.apply(cubit.state.plan);
    expect(session.written, [Setting.shared]);
    expect(session.reloaded, isFalse);
    expect(cubit.state.notice, contains('Подтверждено записей: 1'));
    expect(cubit.state.notice, isNot(contains(credentials.password)));
  });

  test('hardware report recalculates the plan and clears overrides', () async {
    cubit.edit(Setting.work, 8);
    await cubit.detect();
    expect(cubit.state.source, Source.local);
    expect(cubit.state.profile.cpu, 12);
    expect(cubit.state.plan.bufferMiB, 8192);
    expect(cubit.state.overrides, isEmpty);
    cubit.engine(Engine.mysql);
    expect(cubit.state.plan.bufferMiB, 16384);
  });
}
