import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';
import 'controls.dart';
import 'optimizer_cubit.dart';
import 'recommendations.dart';

class Configurator extends StatelessWidget {
  const Configurator(this.state, {super.key});
  final OptimizerState state;

  @override
  Widget build(BuildContext context) {
    final left = _Resources(state);
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Memory(state.plan),
        if (state.plan.warning case final warning?) ...[
          const SizedBox(height: 16),
          Notice(warning, warning: true),
        ],
        const SizedBox(height: 16),
        Recommendations(state),
      ],
    );
    return LayoutBuilder(
      builder: (context, size) => size.maxWidth >= 940
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: (size.maxWidth * .32).clamp(340, 400),
                  child: left,
                ),
                const SizedBox(width: 24),
                Expanded(child: right),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [left, const SizedBox(height: 16), right],
            ),
    );
  }
}

class _Resources extends StatelessWidget {
  const _Resources(this.state);
  final OptimizerState state;

  @override
  Widget build(BuildContext context) {
    final p = state.profile;
    final cubit = context.cubit;
    final ram = p.memoryMiB / 1024;
    return Panel(
      inset: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Ресурсы сервера', style: context.heading)),
              Tooltip(
                message: 'Определить ОЗУ и CPU этого компьютера',
                child: TextButton.icon(
                  onPressed: state.snapshot == null
                      ? cubit.detect
                      : () => cubit.section(Section.automatic),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: const Text('Авто'),
                ),
              ),
            ],
          ),
          Text(switch (state.source) {
            Source.example => 'Пример профиля • задайте свои значения',
            Source.manual => 'Задано вручную',
            Source.local => 'Ресурсы этого компьютера',
            Source.imported => 'Ресурсы из отчёта сервера',
          }, style: context.small),
          const SizedBox(height: 16),
          _Resource(
            name: 'Оперативная память',
            icon: Icons.memory_rounded,
            units: 'ГБ',
            value: ram.ceil(),
            display: ram.toStringAsFixed(ram % 1 == 0 ? 0 : 2),
            max: 4096,
            stops: const [
              1,
              2,
              4,
              8,
              16,
              32,
              64,
              128,
              256,
              512,
              1024,
              2048,
              4096,
            ],
            change: (n) => cubit.profile(p.copyWith(memoryMiB: n * 1024)),
          ),
          _Resource(
            name: 'Процессоры',
            icon: Icons.developer_board_outlined,
            units: 'vCPU',
            value: p.cpu,
            max: 1024,
            stops: const [
              1,
              2,
              4,
              8,
              12,
              16,
              24,
              32,
              48,
              64,
              128,
              256,
              512,
              1024,
            ],
            change: (n) => cubit.profile(p.copyWith(cpu: n)),
          ),
          _Resource(
            name: 'Соединения',
            icon: Icons.hub_outlined,
            units: '',
            value: p.connections,
            min: 10,
            max: 10000,
            stops: const [
              10,
              25,
              50,
              75,
              100,
              150,
              200,
              300,
              500,
              1000,
              2000,
              5000,
              10000,
            ],
            change: (n) => cubit.profile(p.copyWith(connections: n)),
          ),
          const Divider(height: 24),
          const SizedBox(height: 8),
          const Text(
            'Профиль нагрузки',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<Workload>(
            key: ValueKey(p.workload),
            initialValue: p.workload,
            isExpanded: true,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.stacked_line_chart_rounded),
            ),
            items: const [
              DropdownMenuItem(value: Workload.mixed, child: Text('Смешанная')),
              DropdownMenuItem(
                value: Workload.transactions,
                child: Text('Транзакции (OLTP)'),
              ),
              DropdownMenuItem(
                value: Workload.analytics,
                child: Text('Аналитика (OLAP)'),
              ),
            ],
            onChanged: (v) => cubit.profile(p.copyWith(workload: v)),
          ),
          const SizedBox(height: 24),
          const Text(
            'Тип накопителя',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Choices<Disk>(
            values: const {
              Disk.hdd: Text('HDD'),
              Disk.ssd: Text('SSD'),
              Disk.nvme: Text('NVMe'),
            },
            value: p.disk,
            onSelect: (v) => cubit.profile(p.copyWith(disk: v)),
          ),
          if (state.overrides.isNotEmpty || state.excluded.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'При изменении профиля ручные значения будут пересчитаны.',
              style: context.small,
            ),
            TextButton(
              onPressed: cubit.resetEdits,
              child: const Text('Сбросить правки и исключения'),
            ),
          ],
        ],
      ),
    );
  }
}

class _Resource extends StatelessWidget {
  const _Resource({
    required this.name,
    required this.value,
    required this.icon,
    required this.units,
    required this.max,
    required this.stops,
    required this.change,
    this.min = 1,
    this.display,
  });
  final String name;
  final IconData icon;
  final String units;
  final int value, min, max;
  final List<int> stops;
  final ValueChanged<int> change;
  final String? display;

  @override
  Widget build(BuildContext context) {
    final i = stops.indexWhere((n) => n >= value);
    final slider = i < 1
        ? 0.0
        : i - (stops[i] - value) / (stops[i] - stops[i - 1]);
    return Column(
      children: [
        Row(
          children: [
            Icon(icon, size: 21, color: context.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                name,
                style: const TextStyle(
                  fontWeight: FontWeight.w500,
                  fontSize: 14,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: context.tint,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: () async {
                final n = await editNumber(
                  context,
                  title: units.isEmpty ? name : '$name, $units',
                  value: value,
                  min: min,
                  max: max,
                );
                if (n != null && context.mounted) change(n);
              },
              child: Text('${display ?? value} $units'.trim()),
            ),
          ],
        ),
        Slider(
          value: slider,
          min: 0,
          max: stops.length - 1.0,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 18),
          semanticFormatterCallback: (v) => '${stops[v.round()]} $units',
          onChanged: (n) => change(stops[n.round()]),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

class _Memory extends StatelessWidget {
  const _Memory(this.plan);
  final TunePlan plan;

  String _format(int value) => value.abs() < 1024
      ? '$value МБ'
      : '${(value / 1024).toStringAsFixed(value % 1024 == 0 ? 0 : 1).replaceFirst(".", ",")} ГБ';

  @override
  Widget build(BuildContext context) {
    final data = [
      (
        plan.engine == Engine.postgres ? 'Общие буферы' : 'Буфер InnoDB',
        plan.bufferMiB,
        blue,
      ),
      ('Сеансы', plan.sessionsMiB, teal),
      (
        plan.engine == Engine.postgres ? 'Обслуживание' : 'Журнал',
        plan.serviceMiB,
        const Color(0xffe6b45e),
      ),
      (
        plan.remainingMiB < 0 ? 'Дефицит' : 'Запас',
        plan.remainingMiB,
        plan.remainingMiB < 0
            ? context.colors.error
            : context.dark
            ? const Color(0xff466889)
            : const Color(0xffcbddee),
      ),
    ];
    final ring = SizedBox.square(
      dimension: 144,
      child: CustomPaint(
        painter: _Ring([for (final (_, v, c) in data) (math.max(v, 0), c)]),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _format(plan.profile.memoryMiB),
                style: context.heading.copyWith(fontSize: 21),
              ),
              Text('всего ОЗУ', style: context.small),
            ],
          ),
        ),
      ),
    );
    final rows = Column(
      children: [
        for (final (label, amount, color) in data)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: corners(3),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: context.small.copyWith(fontSize: 14),
                  ),
                ),
                Text(
                  _format(amount),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    return Panel(
      inset: 20,
      child: LayoutBuilder(
        builder: (context, size) {
          final narrow = size.maxWidth < 470;
          final legend = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Оценка памяти', style: context.heading),
                  ),
                  Tooltip(
                    message: plan.engine == Engine.postgres
                        ? 'Модель: три операции work_mem и 2 МБ на сеанс, одна операция обслуживания и три процесса автоочистки. Не учитывает все возможные пики.'
                        : 'Модель: пул InnoDB, буфер журнала и 3 МБ на соединение. Временные таблицы и пиковые расходы могут потребовать больше.',
                    child: Icon(
                      Icons.info_outline,
                      color: context.muted,
                      size: 19,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              rows,
            ],
          );
          return narrow
              ? Column(children: [ring, const SizedBox(height: 16), legend])
              : Row(
                  children: [
                    const SizedBox(width: 12),
                    ring,
                    const SizedBox(width: 32),
                    Expanded(child: legend),
                  ],
                );
        },
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.arcs);
  final List<(int, Color)> arcs;
  @override
  void paint(Canvas canvas, Size size) {
    final total = arcs.fold(0, (v, arc) => v + arc.$1);
    var start = -math.pi / 2;
    final rect = (Offset.zero & size).deflate(9);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 17;
    for (final (value, color) in arcs) {
      final angle = value / total * math.pi * 2;
      if (angle > 0) {
        final gap = math.min(.045, angle * .25);
        canvas.drawArc(
          rect,
          start + gap / 2,
          angle - gap,
          false,
          paint..color = color,
        );
      }
      start += angle;
    }
  }

  @override
  bool shouldRepaint(_Ring oldDelegate) => true;
}
