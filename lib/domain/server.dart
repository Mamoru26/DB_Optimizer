import 'dart:convert';

enum Engine {
  postgres('PostgreSQL', 5432, 'postgresql'),
  mysql('MySQL', 3306, 'mysql');

  const Engine(this.label, this.port, this.id);
  final String label;
  final int port;
  final String id;
}

enum Workload { mixed, transactions, analytics }

enum Disk { hdd, ssd, nvme }

typedef Hardware = ({int memoryMiB, int cpu});

final class ServerProfile {
  final int memoryMiB;
  final int cpu;
  final int connections;
  final Workload workload;
  final Disk disk;

  const ServerProfile({
    this.memoryMiB = 16384,
    this.cpu = 8,
    this.connections = 100,
    this.workload = Workload.mixed,
    this.disk = Disk.ssd,
  });

  ServerProfile copyWith({
    int? memoryMiB,
    int? cpu,
    int? connections,
    Workload? workload,
    Disk? disk,
  }) => ServerProfile(
    memoryMiB: memoryMiB ?? this.memoryMiB,
    cpu: cpu ?? this.cpu,
    connections: connections ?? this.connections,
    workload: workload ?? this.workload,
    disk: disk ?? this.disk,
  );

  void validate() {
    RangeError.checkValueInInterval(memoryMiB, 1024, 4194304, 'memoryMiB');
    RangeError.checkValueInInterval(cpu, 1, 1024, 'cpu');
    RangeError.checkValueInInterval(connections, 10, 10000, 'connections');
  }
}

final class Credentials {
  final Engine engine;
  final String host;
  final int port;
  final String database;
  final String user;
  final String password;
  final bool tls;

  const Credentials({
    required this.engine,
    required this.host,
    required this.port,
    required this.database,
    required this.user,
    required this.password,
    this.tls = true,
  });

  String get address => '$host:$port';
}

final class ServerVariable {
  ServerVariable(
    this.name,
    String? raw, {
    this.source = '',
    this.unit = '',
    this.context = '',
  }) : value = _sensitive.hasMatch(name) ? '••••••' : raw ?? '—';

  static final _sensitive = RegExp(
    r'pass(word|wd|phrase|file)|secret|token|conninfo|command|credential|private_key|api_key|connection_string|proxy_protocol_networks|auth_string',
    caseSensitive: false,
  );
  final String name;
  final String value;
  final String unit;
  final String source;
  final String context;
}

final class Snapshot {
  Snapshot({
    required this.engine,
    required this.address,
    required this.version,
    required this.database,
    required this.clients,
    required this.databases,
    required this.values,
    this.pending = const {},
    this.poolStepMiB = 128,
    this.variables = const [],
    this.dedicated = false,
  }) : captured = DateTime.now();

  final Engine engine;
  final String address;
  final String version;
  final String database;
  final int clients;
  final List<String> databases;
  // Counts or bytes, independent of engine-specific display units.
  final Map<String, int> values;
  final List<ServerVariable> variables;
  final Set<String> pending;
  final int poolStepMiB;
  final bool dedicated;
  final DateTime captured;

  // Serialize only the displayed settings. Never include the connection object.
  String get settingsReport => const JsonEncoder.withIndent('  ').convert({
    'engine': engine.label,
    'version': version,
    'capturedAt': captured.toUtc().toIso8601String(),
    'settings': {
      for (final item in variables)
        item.name: {
          'value': item.value,
          if (item.unit.isNotEmpty) 'unit': item.unit,
          'source': item.source,
          if (item.context.isNotEmpty) 'context': item.context,
          if (engine == Engine.postgres)
            'pending_restart': pending.contains(item.name),
        },
    },
  });
}

final class OperationError implements Exception {
  const OperationError(this.message, {this.temporary = false});
  final String message;
  final bool temporary;
}

abstract interface class HardwareProbe {
  Future<Hardware> local();
}

enum Preset {
  standard('default'),
  enterprise('1c'),
  extensions('extensions');

  const Preset(this.name);
  final String name;
}

abstract interface class NativeTuner {
  Future<String> preview(String executable, Preset preset, Hardware? hardware);
}

List<String> tuneArguments(String path, Preset preset, Hardware? hardware) => [
  '--config-file=$path',
  if (hardware != null) ...[
    '--set',
    'MEMMB=${hardware.memoryMiB}',
    '--set',
    'NCPU=${hardware.cpu}',
  ],
  if (preset != Preset.standard) ...['-P', preset.name],
];
