import 'package:db_optimize/domain/database.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:db_optimize/domain/tuning.dart';
import 'package:db_optimize/presentation/optimizer_cubit.dart';

Snapshot example({
  int clients = 1,
  int work = 4,
  Set<String> pending = const {},
}) => Snapshot(
  engine: Engine.postgres,
  address: 'test:5432',
  version: '18',
  database: 'postgres',
  clients: clients,
  databases: ['postgres'],
  pending: pending,
  variables: [
    ServerVariable('max_connections', '100', source: 'default'),
    ServerVariable(
      'shared_buffers',
      '16384',
      unit: '8kB',
      source: 'configuration file',
    ),
    ServerVariable('work_mem', '${work * 1024}', unit: 'kB', source: 'default'),
    ServerVariable('primary_conninfo', 'sensitive'),
  ],
  values: {
    'max_connections': 100,
    'shared_buffers': 128 * mib,
    'work_mem': work * mib,
  },
);

class FakeSession
    implements DatabaseSession, DatabaseConnector, HardwareProbe, NativeTuner {
  bool closed = false;
  bool failRead = false;
  int? failAfter;
  int reads = 0;
  bool reloaded = false;
  final written = <Setting>[];
  Snapshot data = example();
  OptimizerCubit cubit() => OptimizerCubit(this, this, this);
  @override
  Future<DatabaseSession> open(Credentials credentials) async => this;
  @override
  Future<Hardware> local() async => (memoryMiB: 32768, cpu: 12);
  @override
  Future<String> preview(
    String executable,
    Preset preset,
    Hardware? hardware,
  ) async => 'test';
  @override
  Future<Snapshot> inspect() async {
    reads++;
    if (failRead) throw StateError('sensitive');
    return data;
  }

  @override
  Future<void> persist(Recommendation item) async {
    if (written.length == failAfter) throw StateError('sensitive');
    written.add(item.setting);
  }

  @override
  Future<void> reload() async {
    reloaded = true;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

const credentials = Credentials(
  engine: Engine.postgres,
  host: 'test',
  port: 5432,
  database: 'postgres',
  user: 'user',
  password: 'sensitive',
);
