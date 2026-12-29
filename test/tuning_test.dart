import 'package:db_optimize/data/database_connector.dart';
import 'package:db_optimize/domain/hardware.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:db_optimize/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const tune = TuneServer();
  const profile = ServerProfile();
  test('PostgreSQL normalizes pages, KiB and inherited maintenance memory', () {
    expect(postgresValue('16384', '8kB'), 128 * mib);
    expect(postgresValue('4096', 'kB'), 4 * mib);
    expect(postgresValue('-1', 'kB'), -1);
    expect(postgresValue('8', null), 8);
    expect(() => postgresValue('12', 's'), throwsFormatException);
  });

  test('PostgreSQL recommendations change with hardware and workload', () {
    final plan = tune(Engine.postgres, profile);
    expect(plan.config, contains('shared_buffers = 4096MB'));
    expect(plan.config, contains('work_mem = 10MB'));
    expect(plan.config, contains('max_parallel_workers_per_gather = 4'));
    expect(plan.sql, contains("ALTER SYSTEM SET shared_buffers = '4096MB';"));
    expect(plan.sql, endsWith('SELECT pg_catalog.pg_reload_conf();\n'));
    expect(plan.warning, isNull);
    final small = tune(
      Engine.postgres,
      profile.copyWith(cpu: 1, disk: Disk.hdd, workload: Workload.transactions),
    );
    expect(small.config, contains('effective_io_concurrency = 2'));
    expect(small.config, contains('max_parallel_workers_per_gather = 0'));
    expect(small.config, contains('work_mem = 6MB'));
  });

  test('MySQL uses bytes in persistent SQL and M suffix in cnf', () {
    final plan = tune(Engine.mysql, profile.copyWith(disk: Disk.nvme));
    expect(plan.config, contains('[mysqld]\ninnodb_buffer_pool_size = 8192M'));
    expect(
      plan.sql,
      contains('SET PERSIST innodb_buffer_pool_size = 8589934592;'),
    );
    expect(
      plan.sql.indexOf('capacity_max'),
      lessThan(plan.sql.indexOf('capacity =')),
    );
    expect(plan.sql, isNot(contains('ALTER SYSTEM')));
    expect(dedicatedConfig, contains('innodb_dedicated_server = ON'));
    expect(dedicatedConfig, isNot(contains('innodb_buffer_pool_size')));
  });

  test('explicit overrides and excessive allocations are validated', () {
    expect(
      () => tune(Engine.mysql, profile, overrides: {Setting.pool: 129}),
      throwsArgumentError,
    );
    expect(
      () => tune(Engine.postgres, profile.copyWith(cpu: 0)),
      throwsRangeError,
    );
    expect(
      () => tune(Engine.postgres, profile, overrides: {Setting.work: -2}),
      throwsRangeError,
    );
    expect(
      tune(
        Engine.postgres,
        profile.copyWith(memoryMiB: 1024, connections: 10000),
      ).warning,
      isNotNull,
    );
    final plan = tune(
      Engine.postgres,
      profile,
      overrides: {Setting.work: 8},
      excluded: {Setting.shared},
    );
    expect(plan.sql, isNot(contains('shared_buffers')));
    expect(plan.config, contains('work_mem = 8MB'));
  });

  test('profile boundaries generate valid numbers', () {
    for (final engine in Engine.values) {
      for (final p in [
        const ServerProfile(memoryMiB: 1024, connections: 10, cpu: 1),
        const ServerProfile(memoryMiB: 4194304, connections: 10000, cpu: 1024),
      ]) {
        final plan = tune(engine, p);
        expect(plan.changes.length, engine == Engine.postgres ? 12 : 9);
        expect(
          plan.items.every((r) => r.value >= r.min && r.value <= r.max),
          isTrue,
        );
      }
    }
  });

  test('remote reports accept a bounded pair of numbers only', () {
    expect(parseHardware('MEMMB=8192 NCPU=4\n'), (memoryMiB: 8192, cpu: 4));
    for (final input in [
      'MEMMB=0 NCPU=2',
      'MEMMB=10000 NCPU=0',
      'MEMMB=8192 NCPU=2; foo',
    ]) {
      expect(() => parseHardware(input), throwsA(isA<OperationError>()));
    }
  });

  test('pgpro_tune uses the default once and appends the chosen preset', () {
    expect(tuneArguments('test.conf', Preset.standard, null), [
      '--config-file=test.conf',
    ]);
    expect(
      tuneArguments('test.conf', Preset.enterprise, (memoryMiB: 8192, cpu: 4)),
      [
        '--config-file=test.conf',
        '--set',
        'MEMMB=8192',
        '--set',
        'NCPU=4',
        '-P',
        '1c',
      ],
    );
  });

  test('sensitive parameters are redacted before reaching widgets', () {
    for (final name in [
      'primary_conninfo',
      'archive_command',
      'secret',
      'my_password',
    ]) {
      expect(
        ServerVariable(name, 'sensitive').value,
        isNot(contains('sensitive')),
      );
    }
    expect(ServerVariable('max_connections', '123').value, '123');
  });
}
