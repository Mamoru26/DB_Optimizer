import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simple_icons/simple_icons.dart';

import '../core/theme.dart';
import '../domain/server.dart';
import 'automatic.dart';
import 'configurator.dart';
import 'controls.dart';
import 'diagnostics.dart';
import 'optimizer_cubit.dart';

class Workspace extends StatelessWidget {
  const Workspace({super.key});
  @override
  Widget build(
    BuildContext context,
  ) => BlocConsumer<OptimizerCubit, OptimizerState>(
    listener: (context, state) {
      if (state.notice case final message?) {
        context.notify(message, error: state.failed);
      }
    },
    builder: (context, state) => Scaffold(
      body: Environment(
        child: SafeArea(
          child: Stack(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact =
                      constraints.maxWidth < 1100 ||
                      MediaQuery.textScalerOf(context).scale(14) > 16;
                  final pad = constraints.maxWidth < 600 ? 12.0 : 24.0;
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1328),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
                        child: Column(
                          children: [
                            _TopBar(state, compact),
                            Expanded(
                              child: SingleChildScrollView(
                                key: ValueKey(state.section),
                                padding: EdgeInsets.symmetric(
                                  vertical: compact ? 16 : 24,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _Title(state),
                                    const SizedBox(height: 24),
                                    if (state.section == Section.diagnostics &&
                                        state.restartReport != null) ...[
                                      Notice(
                                        state.restartReport!.message,
                                        warning: state.restartReport!.error,
                                      ),
                                      const SizedBox(height: 16),
                                    ],
                                    switch (state.section) {
                                      Section.configurator => Configurator(
                                        state,
                                      ),
                                      Section.automatic => Automatic(state),
                                      Section.diagnostics => Diagnostics(state),
                                    },
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (state.busy) ...[
                const ModalBarrier(
                  dismissible: false,
                  color: Color(0x33041e42),
                ),
                Center(
                  child: Panel(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        if (state.activity case final text?) ...[
                          const SizedBox(height: 16),
                          Text(
                            text,
                            textAlign: TextAlign.center,
                            style: context.small,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar(this.state, this.compact);
  final OptimizerState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final connected = state.snapshot != null;
    final small = MediaQuery.sizeOf(context).width < 560;
    final nav = Row(
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (final (item, icon, name) in [
          (Section.configurator, Icons.tune_rounded, 'Настройка'),
          (Section.automatic, Icons.auto_awesome_outlined, 'Автонастройка'),
          (Section.diagnostics, Icons.monitor_heart_outlined, 'Диагностика'),
        ])
          if (compact)
            Expanded(child: _link(context, item, icon, name, small))
          else
            _link(context, item, icon, name, false),
      ],
    );
    return Glass(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 4),
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [blue, Color(0xff003a70)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: corners(13),
                  ),
                  child: const Icon(
                    Icons.storage_rounded,
                    size: 28,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: Text(
                    'DB Optimizer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.heading.copyWith(
                      fontSize: 20,
                      letterSpacing: -.8,
                    ),
                  ),
                ),
                if (!compact) ...[nav, const Spacer(flex: 3)],
                IconButton(
                  tooltip: state.dark ? 'Светлая тема' : 'Тёмная тема',
                  onPressed: context.cubit.toggleTheme,
                  icon: Icon(
                    state.dark
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                if (small)
                  IconButton(
                    tooltip: connected ? 'Отключиться' : 'Подключить БД',
                    onPressed: () => connected
                        ? context.cubit.disconnect()
                        : connectDialog(context, state.engine),
                    icon: Icon(
                      connected ? Icons.link_off : Icons.add_link,
                      color: connected ? teal : context.accent,
                    ),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: () => connected
                        ? context.cubit.disconnect()
                        : connectDialog(context, state.engine),
                    icon: Icon(
                      connected ? Icons.link_off : Icons.add_link_rounded,
                      size: 22,
                      color: connected ? teal : null,
                    ),
                    label: Text(connected ? 'Отключиться' : 'Подключить БД'),
                  ),
              ],
            ),
            if (compact) ...[const SizedBox(height: 8), nav],
          ],
        ),
      ),
    );
  }

  Widget _link(
    BuildContext context,
    Section page,
    IconData icon,
    String name,
    bool small,
  ) {
    final selected = state.section == page;
    return Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: selected ? context.tint : null,
          foregroundColor: selected
              ? context.dark
                    ? sky
                    : const Color(0xff003a70)
              : context.muted,
          padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 16),
        ),
        onPressed: () => context.cubit.section(page),
        child: small
            ? Tooltip(message: name, child: Icon(icon, size: 24))
            : LabelIcon(icon, name),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.state);
  final OptimizerState state;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle) = switch (state.section) {
      Section.configurator => (
        'Конфигуратор БД',
        'Расчёт параметров по ресурсам сервера и нагрузке',
      ),
      Section.automatic => (
        'Автонастройка',
        'Ресурсы оборудования и штатные средства СУБД',
      ),
      Section.diagnostics => (
        'Диагностика сервера',
        'Текущие параметры и сравнение с расчётом',
      ),
    };
    final snapshot = state.snapshot;
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: context.heading.copyWith(fontSize: 30, letterSpacing: -1),
        ),
        const SizedBox(height: 4),
        if (snapshot == null)
          Text(subtitle, style: context.small.copyWith(fontSize: 14))
        else
          Row(
            children: [
              const Icon(Icons.circle, size: 10, color: teal),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${snapshot.engine.label} ${snapshot.version}   ·   ${snapshot.address}',
                  overflow: TextOverflow.ellipsis,
                  style: context.small.copyWith(fontSize: 14),
                ),
              ),
            ],
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, size) {
        final wrap = size.maxWidth < 760;
        final toggle = Choices<Engine>(
          values: const {
            Engine.postgres: LabelIcon(SimpleIcons.postgresql, 'PostgreSQL'),
            Engine.mysql: LabelIcon(SimpleIcons.mysql, 'MySQL'),
          },
          value: state.engine,
          expand: wrap,
          onSelect: (engine) {
            if (engine == state.engine) return;
            if (snapshot != null) {
              context.notify('Отключитесь от сервера перед сменой СУБД.');
            } else {
              context.cubit.engine(engine);
            }
          },
        );
        return wrap
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [info, const SizedBox(height: 16), toggle],
              )
            : Row(
                children: [
                  Expanded(child: info),
                  toggle,
                ],
              );
      },
    );
  }
}
