import 'package:db_optimize/domain/database.dart';
import 'package:db_optimize/domain/restart.dart';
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
    implements
        DatabaseSession,
        DatabaseConnector,
        HardwareProbe,
        NativeTuner,
        ClusterManager {
  bool closed = false;
  bool failRead = false;
  int? failAfter;
  int reads = 0;
  bool reloaded = false;
  final written = <Setting>[];
  Snapshot data = example();
  Instance identity = Instance(
    id: '1234',
    started: DateTime.utc(2025),
    port: 5432,
    dataDirectory: '/pg',
    backendPid: 123,
  );
  int restarts = 0;
  bool failRestart = false;
  bool failCheck = false;
  FakeSession? next;
  OptimizerCubit cubit() => OptimizerCubit(this, this, this, this);
  @override
  Future<Instance> instance() async => identity;
  @override
  Future<PreparedRestart> prepare(
    RestartOptions options,
    String host,
    Instance instance,
    TunePlan? plan,
    Progress progress,
  ) async {
    if (failCheck) throw const OperationError('Target mismatch');
    return PreparedRestart(() async {
      restarts++;
      if (failRestart) throw const OperationError('Restart failed');
    });
  }

  @override
  Future<DatabaseSession> open(Credentials credentials) async =>
      restarts == 0 ? this : next ?? this;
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
