import 'dart:math' as math;

import 'server.dart';

const mib = 1024 * 1024;

String sizeText(int bytes) {
  for (final (scale, unit) in [(1024 * mib, 'ГБ'), (mib, 'МБ'), (1024, 'КБ')]) {
    if (bytes >= scale && bytes % scale == 0) return '${bytes ~/ scale} $unit';
  }
  return '$bytes Б';
}

enum Setting {
  shared(
    'shared_buffers',
    'Постоянный буфер страниц. За основу взята четверть ОЗУ.',
    memory: true,
    restart: true,
  ),
  cache(
    'effective_cache_size',
    'Оценка доступного кэша для планировщика. Память не резервируется.',
    memory: true,
  ),
  work(
    'work_mem',
    'Лимит на одну операцию сортировки. Запрос может использовать несколько таких буферов.',
    memory: true,
  ),
  maintenance(
    'maintenance_work_mem',
    'Память на операцию обслуживания или построение индекса.',
    memory: true,
  ),
  vacuum(
    'autovacuum_work_mem',
    'Лимит на один процесс автоочистки.',
    memory: true,
  ),
  connections(
    'max_connections',
    'Лимит клиентских соединений. Проверьте пики нагрузки и размер пула.',
  ),
  workers(
    'max_worker_processes',
    'Общий предел фоновых процессов, включая процессы расширений.',
    restart: true,
  ),
  parallel(
    'max_parallel_workers',
    'Общее число параллельных исполнителей. Не должно превышать max_worker_processes.',
  ),
  gather(
    'max_parallel_workers_per_gather',
    'Ограничение параллелизма одного узла Gather.',
  ),
  io(
    'effective_io_concurrency',
    'Глубина параллельного чтения с учётом типа диска.',
  ),
  wal(
    'max_wal_size',
    'Мягкий лимит WAL на диске между контрольными точками.',
    memory: true,
  ),
  statistics(
    'default_statistics_target',
    'Детализация статистики для планировщика. Рост повышает стоимость ANALYZE.',
  ),
  pool(
    'innodb_buffer_pool_size',
    'Кэш страниц InnoDB. Размер округляется вниз до шага пула сервера.',
    memory: true,
  ),
  redo(
    'innodb_redo_log_capacity',
    'Объём redo на диске. Ориентир для MySQL 8.4 — 512 МБ на логический процессор, до 16 ГБ.',
    memory: true,
  ),
  log(
    'innodb_log_buffer_size',
    'Оперативная память под буфер журнала InnoDB.',
    memory: true,
  ),
  tmp(
    'tmp_table_size',
    'Лимит отдельной внутренней временной таблицы. Общий объём также ограничивает TempTable.',
    memory: true,
  ),
  heap(
    'max_heap_table_size',
    'Ограничение размера таблицы MEMORY.',
    memory: true,
  ),
  threadCache(
    'thread_cache_size',
    'Сколько потоков сохранить для повторных подключений.',
  ),
  capacity(
    'innodb_io_capacity',
    'Ориентир фоновых операций ввода-вывода в секунду. Сверьте с IOPS диска.',
  ),
  maxCapacity(
    'innodb_io_capacity_max',
    'Верхняя граница фоновых операций при интенсивной записи.',
  );

  const Setting(
    this.key,
    this.help, {
    this.memory = false,
    this.restart = false,
  });
  final String key;
  final String help;
  final bool memory;
  final bool restart;
  bool needsRestart(Engine engine) =>
      restart || (this == connections && engine == Engine.postgres);
  String display(int raw) => memory ? sizeText(raw) : '$raw';
}

final class Recommendation {
  Recommendation(
    this.setting,
    this.suggested,
    this.max, {
    this.min = 1,
    this.step = 1,
    int? override,
    this.current,
    this.pending = false,
  }) : value = override ?? suggested {
    RangeError.checkValueInInterval(value, min, max);
    if (value % step != 0) throw ArgumentError('Некорректный шаг');
  }
  final Setting setting;
  final int suggested;
  final int value;
  final int min;
  final int max;
  final int step;
  final int? current;
  final bool pending;
  int get raw => setting.memory ? value * mib : value;
  bool get changed => raw != current;
  String get display => setting.display(raw);
  String get existing => current == null
      ? '—'
      : current == -1
      ? 'Авто'
      : setting.display(current!);
}

final class TunePlan {
  TunePlan(this.engine, this.profile, this.items, this.excluded, this.snapshot);
  final Engine engine;
  final ServerProfile profile;
  final List<Recommendation> items;
  final Set<Setting> excluded;
  final Snapshot? snapshot;

  Iterable<Recommendation> get selected => items.where(
    (r) =>
        !excluded.contains(r.setting) &&
        (snapshot == null || r.current != null),
  );
  List<Recommendation> get changes {
    final changes = selected.where((r) => r.changed).toList();
    // MySQL validates each I/O limit against the other at runtime.
    if (changes.any(
      (r) =>
          r.setting == Setting.capacity &&
          r.value > (snapshot?.values[Setting.maxCapacity.key] ?? 2000),
    )) {
      final upper = changes.indexWhere((r) => r.setting == Setting.maxCapacity);
      if (upper >= 0) changes.insert(0, changes.removeAt(upper));
    }
    return changes;
  }

  bool get restart => changes.any((r) => r.setting.needsRestart(engine));
  int _value(Setting key) {
    final r = items.singleWhere((r) => r.setting == key);
    if (excluded.contains(key) && r.current != null) {
      if (key == Setting.vacuum && r.current == -1) {
        return _value(Setting.maintenance);
      }
      return key.memory ? (r.current! / mib).ceil() : r.current!;
    }
    return r.value;
  }

  int get bufferMiB =>
      _value(engine == Engine.postgres ? Setting.shared : Setting.pool);
  int get serviceMiB => engine == Engine.postgres
      ? _value(Setting.maintenance) + 3 * _value(Setting.vacuum)
      : _value(Setting.log);
  int get sessionsMiB =>
      _value(Setting.connections) *
      (engine == Engine.postgres ? 3 * _value(Setting.work) + 2 : 3);
  int get remainingMiB =>
      profile.memoryMiB - bufferMiB - serviceMiB - sessionsMiB;

  String? get warning {
    if (changes.any((r) => r.pending)) {
      return 'Некоторые параметры уже ожидают перезапуска. Исключите их из плана или обновите данные после перезапуска.';
    }
    if (remainingMiB < profile.memoryMiB * 0.1) {
      return 'Малый запас ОЗУ. Сократите число подключений или размеры буферов.';
    }
    if (engine == Engine.postgres &&
        (_value(Setting.workers) < _value(Setting.parallel) ||
            _value(Setting.parallel) < _value(Setting.gather))) {
      return 'Проверьте лимиты параллелизма. Gather ≤ parallel workers ≤ worker processes.';
    }
    if (engine == Engine.mysql &&
        _value(Setting.capacity) > _value(Setting.maxCapacity)) {
      return 'innodb_io_capacity превышает innodb_io_capacity_max.';
    }
    if (snapshot != null && snapshot!.clients >= _value(Setting.connections)) {
      return 'Лимит соединений не оставляет места для новых клиентов.';
    }
    return null;
  }

  String get fileName =>
      engine == Engine.postgres ? 'optimizer.conf' : 'optimizer.cnf';
  String get config {
    final lines = [
      '# DB Optimizer · ${engine.label} · ${profile.memoryMiB} MiB · ${profile.cpu} CPU',
    ];
    if (engine == Engine.mysql) lines.add('[mysqld]');
    for (final r in selected) {
      final unit = !r.setting.memory
          ? ''
          : engine == Engine.postgres
          ? 'MB'
          : 'M';
      lines.add('${r.setting.key} = ${r.value}$unit');
    }
    return '${lines.join('\n')}\n';
  }

  String get sql {
    final lines = changes.map((r) => statement(engine, r)).toList();
    if (lines.isEmpty) return '';
    if (engine == Engine.postgres) {
      lines.add('SELECT pg_catalog.pg_reload_conf();');
    }
    return '${lines.join('\n')}\n';
  }
}

// Only closed-set identifiers and validated integers reach administrative SQL.
String statement(Engine engine, Recommendation r) => engine == Engine.mysql
    ? 'SET PERSIST ${r.setting.key} = ${r.raw};'
    : "ALTER SYSTEM SET ${r.setting.key} = '${r.value}${r.setting.memory ? 'MB' : ''}';";

class TuneServer {
  const TuneServer();

  TunePlan call(
    Engine engine,
    ServerProfile p, {
    Snapshot? snapshot,
    Map<Setting, int> overrides = const {},
    Set<Setting> excluded = const {},
  }) {
    p.validate();
    if (snapshot != null && snapshot.engine != engine) {
      throw ArgumentError('СУБД');
    }
    final ram = p.memoryMiB;
    final analytics = p.workload == Workload.analytics;
    final transactions = p.workload == Workload.transactions;
    Recommendation rec(
      Setting key,
      int value,
      int max, {
      int min = 1,
      int step = 1,
    }) => Recommendation(
      key,
      value,
      max,
      min: min,
      step: step,
      override: overrides[key],
      current: snapshot?.values[key.key],
      pending: snapshot?.pending.contains(key.key) ?? false,
    );
    final connections = rec(Setting.connections, p.connections, 10000, min: 10);
    final List<Recommendation> items;
    if (engine == Engine.postgres) {
      final parallel = p.cpu.clamp(1, 64);
      final work =
          (ram ~/
                  (p.connections *
                      (analytics
                          ? 12
                          : transactions
                          ? 24
                          : 16)))
              .clamp(1, 256);
      items = [
        rec(Setting.shared, ram ~/ 4, ram),
        rec(Setting.cache, ram * 3 ~/ 4, ram),
        rec(Setting.work, work, ram ~/ 4),
        rec(Setting.maintenance, math.min(2048, ram ~/ 16), ram ~/ 2),
        rec(Setting.vacuum, math.min(512, ram ~/ 64), ram ~/ 4),
        connections,
        rec(Setting.workers, math.max(8, parallel + 4), 1024),
        rec(Setting.parallel, parallel, 1024),
        rec(
          Setting.gather,
          (p.cpu ~/ 2).clamp(
            0,
            analytics
                ? 8
                : transactions
                ? 1
                : 4,
          ),
          1024,
          min: 0,
        ),
        rec(Setting.io, [2, 128, 256][p.disk.index], 1000, min: 0),
        rec(
          Setting.wal,
          (ram ~/ (transactions ? 2 : 4)).clamp(1024, 16384),
          65536,
          min: 1024,
        ),
        rec(Setting.statistics, analytics ? 500 : 100, 10000),
      ];
    } else {
      final step = snapshot?.poolStepMiB ?? 128;
      final target = ram ~/ 2;
      final pool = math.max(step, target ~/ step * step);
      final capacity = [100, 1000, 4000][p.disk.index];
      final tmp = (ram ~/ (p.connections * 4)).clamp(4, analytics ? 128 : 32);
      items = [
        rec(Setting.pool, pool, math.max(step, ram), min: step, step: step),
        rec(Setting.redo, math.min(16384, p.cpu * 512), 131072, min: 8),
        rec(Setting.log, transactions ? 64 : 16, math.min(ram ~/ 4, 4095)),
        connections,
        rec(Setting.tmp, tmp, ram ~/ 4),
        rec(Setting.heap, tmp, ram ~/ 4),
        rec(
          Setting.threadCache,
          (8 + p.connections ~/ 100).clamp(8, 100),
          16384,
          min: 0,
        ),
        rec(Setting.capacity, capacity, 1000000, min: 100),
        rec(Setting.maxCapacity, capacity * 2, 1000000, min: 100),
      ];
    }
    return TunePlan(
      engine,
      p,
      List.unmodifiable(items),
      Set.unmodifiable(excluded),
      snapshot,
    );
  }
}

// Let MySQL recalculate these at each startup, without explicit overrides.
const dedicatedConfig = '[mysqld]\ninnodb_dedicated_server = ON\n';
