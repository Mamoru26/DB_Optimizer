import 'package:flutter_bloc/flutter_bloc.dart';

import '../domain/database.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';

enum Section { configurator, automatic, diagnostics }

enum Preview { parameters, file, sql }

enum Source { example, local, imported, manual }

final class OptimizerState {
  OptimizerState({
    this.engine = Engine.postgres,
    this.profile = const ServerProfile(),
    this.snapshot,
    this.section = Section.configurator,
    this.preview = Preview.parameters,
    this.source = Source.example,
    this.overrides = const {},
    this.excluded = const {},
    this.busy = false,
    this.notice,
    this.failed = false,
    this.dark = false,
  }) : plan = const TuneServer()(
         engine,
         profile,
         snapshot: snapshot,
         overrides: overrides,
         excluded: excluded,
       );

  final Engine engine;
  final ServerProfile profile;
  final Snapshot? snapshot;
  final TunePlan plan;
  final Section section;
  final Preview preview;
  final Source source;
  final Map<Setting, int> overrides;
  final Set<Setting> excluded;
  final bool busy;
  final String? notice;
  final bool failed;
  final bool dark;

  OptimizerState copy({
    Engine? engine,
    ServerProfile? profile,
    Snapshot? snapshot,
    bool disconnect = false,
    Section? section,
    Preview? preview,
    Source? source,
    Map<Setting, int>? overrides,
    Set<Setting>? excluded,
    bool? busy,
    String? notice,
    bool failed = false,
    bool? dark,
  }) {
    return OptimizerState(
      engine: engine ?? this.engine,
      profile: profile ?? this.profile,
      snapshot: disconnect ? null : snapshot ?? this.snapshot,
      section: section ?? this.section,
      preview: preview ?? this.preview,
      source: source ?? this.source,
      overrides: overrides ?? this.overrides,
      excluded: excluded ?? this.excluded,
      busy: busy ?? this.busy,
      notice: notice,
      failed: failed,
      dark: dark ?? this.dark,
    );
  }
}

class OptimizerCubit extends Cubit<OptimizerState> {
  OptimizerCubit(this._connector, this._probe, this._tuner)
    : super(OptimizerState());
  final DatabaseConnector _connector;
  final HardwareProbe _probe;
  final NativeTuner _tuner;
  DatabaseSession? _session;

  void section(Section v) => emit(state.copy(section: v));
  void preview(Preview v) => emit(state.copy(preview: v));
  void toggleTheme() => emit(state.copy(dark: !state.dark));

  void engine(Engine engine) {
    if (state.busy || engine == state.engine || _session != null) return;
    emit(
      state.copy(
        engine: engine,
        overrides: const {},
        excluded: const {},
        preview: Preview.parameters,
      ),
    );
  }

  void profile(ServerProfile profile, {Source? source}) {
    if (state.busy) return;
    final resized =
        profile.memoryMiB != state.profile.memoryMiB ||
        profile.cpu != state.profile.cpu;
    emit(
      state.copy(
        profile: profile,
        source: source ?? (resized ? Source.manual : state.source),
        overrides: const {},
      ),
    );
  }

  void resetEdits() =>
      emit(state.copy(overrides: const {}, excluded: const {}));

  void edit(Setting key, int? value) {
    if (state.busy) return;
    if (key == Setting.connections) {
      if (value != null) profile(state.profile.copyWith(connections: value));
      return;
    }
    final values = Map.of(state.overrides);
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
    emit(state.copy(overrides: Map.unmodifiable(values)));
  }

  void include(Setting key, bool include) {
    if (state.busy) return;
    final hidden = Set.of(state.excluded);
    include ? hidden.remove(key) : hidden.add(key);
    emit(state.copy(excluded: Set.unmodifiable(hidden)));
  }

  void useHardware(Hardware hardware, Source source) {
    profile(
      state.profile.copyWith(cpu: hardware.cpu, memoryMiB: hardware.memoryMiB),
      source: source,
    );
    section(Section.configurator);
  }

  Future<void> detect() => _run(() async {
    final h = await _probe.local();
    if (isClosed) return;
    emit(
      state.copy(
        profile: state.profile.copyWith(cpu: h.cpu, memoryMiB: h.memoryMiB),
        source: Source.local,
        section: Section.configurator,
        overrides: const {},
      ),
    );
  });

  Future<String> nativePreview(String path, Preset preset, bool useProfile) =>
      _tuner.preview(
        path,
        preset,
        useProfile
            ? (cpu: state.profile.cpu, memoryMiB: state.profile.memoryMiB)
            : null,
      );

  Future<void> connect(Credentials c) => _run(() async {
    if (_session != null || state.engine != c.engine) return;
    final session = await _connector.open(c);
    try {
      final snapshot = await session.inspect();
      if (isClosed) return;
      final connections = snapshot.values['max_connections'];
      final next = state.copy(
        snapshot: snapshot,
        section: Section.diagnostics,
        profile: state.profile.copyWith(
          connections: connections?.clamp(10, 10000),
        ),
        overrides: const {},
        excluded: Set.unmodifiable({
          if (connections != null && (connections < 10 || connections > 10000))
            Setting.connections,
          if (snapshot.dedicated) ...[Setting.pool, Setting.redo],
        }),
        preview: Preview.parameters,
      );
      _session = session;
      emit(next);
    } finally {
      if (_session != session) await session.close();
    }
  });

  Future<void> refresh() => _run(() async {
    final snapshot = await _session!.inspect();
    if (!isClosed) {
      final stepChanged = state.snapshot?.poolStepMiB != snapshot.poolStepMiB;
      emit(
        state.copy(
          snapshot: snapshot,
          overrides: stepChanged
              ? Map.unmodifiable(Map.of(state.overrides)..remove(Setting.pool))
              : state.overrides,
        ),
      );
    }
  }, disconnectOnError: true);

  Future<void> disconnect() => _run(() async {
    await _drop();
    if (!isClosed) {
      emit(
        state.copy(disconnect: true, overrides: const {}, excluded: const {}),
      );
    }
  });

  Future<void> apply(TunePlan confirmed) => _run(() async {
    if (_session == null ||
        !identical(confirmed.snapshot, state.snapshot) ||
        confirmed.sql != state.plan.sql) {
      throw const OperationError(
        'План изменился. Проверьте конфигурацию повторно.',
      );
    }
    final n = await const ApplyPlan()(_session!, confirmed);
    if (isClosed) return;
    try {
      final snapshot = await _session!.inspect();
      if (!isClosed) {
        emit(
          state.copy(
            snapshot: snapshot,
            busy: false,
            section: Section.diagnostics,
            notice:
                'Сохранено параметров: $n. ${confirmed.restart ? "Нужен перезапуск сервера." : "Проверьте значения после обновления."}',
          ),
        );
      }
    } catch (_) {
      throw OperationError(
        'Сохранено параметров: $n. Не удалось повторно прочитать сервер.',
      );
    }
  }, disconnectOnError: true);

  Future<void> _run(
    Future<void> Function() task, {
    bool disconnectOnError = false,
  }) async {
    if (state.busy || isClosed) return;
    emit(state.copy(busy: true));
    try {
      await task();
      if (!isClosed && state.busy) emit(state.copy(busy: false));
    } catch (e) {
      if (disconnectOnError) await _drop();
      if (!isClosed) {
        emit(
          state.copy(
            busy: false,
            failed: true,
            disconnect: disconnectOnError,
            notice: e is OperationError
                ? e.message
                : 'Операция не выполнена. Проверьте доступ и параметры.',
          ),
        );
      }
    }
  }

  Future<void> _drop() async {
    final old = _session;
    _session = null;
    try {
      await old?.close();
    } catch (_) {
      // The peer can already be offline.
    }
  }

  @override
  Future<void> close() async {
    await super.close();
    await _drop();
  }
}
