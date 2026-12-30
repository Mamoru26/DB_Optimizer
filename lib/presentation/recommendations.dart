import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';
import 'controls.dart';
import 'files.dart';
import 'optimizer_cubit.dart';
import 'restart_dialog.dart';

class Recommendations extends StatelessWidget {
  const Recommendations(this.state, {super.key});
  final OptimizerState state;

  @override
  Widget build(BuildContext context) {
    final plan = state.plan;
    final sql = state.preview == Preview.sql;
    final output = sql ? plan.sql : plan.config;
    final enabled = sql ? output.isNotEmpty : plan.selected.isNotEmpty;
    final name = sql ? '${state.engine.id}-optimizer.sql' : plan.fileName;
    final tabs = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (tab, text) in [
          (Preview.parameters, 'Параметры'),
          (Preview.file, 'Конфиг'),
          (Preview.sql, 'SQL'),
        ])
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: state.preview == tab
                  ? context.accent
                  : context.muted,
              backgroundColor: state.preview == tab ? context.tint : null,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: () => context.cubit.preview(tab),
            child: Text(text),
          ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CopyButton(enabled ? output : ''),
        const SizedBox(width: 4),
        if (sql && state.snapshot != null)
          OutlinedButton(
            onPressed: enabled ? () => saveText(context, name, output) : null,
            child: const Text('Сохранить'),
          )
        else
          FilledButton.icon(
            icon: const Icon(Icons.download_rounded, size: 20),
            label: const Text('Сохранить'),
            onPressed: enabled ? () => saveText(context, name, output) : null,
          ),
      ],
    );
    return Panel(
      inset: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 8,
              children: [tabs, actions],
            ),
          ),
          if (state.preview == Preview.parameters)
            _Parameters(plan)
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (enabled) ...[
                    CodeBox(output),
                    const SizedBox(height: 16),
                    if (sql) ...[
                      Notice(
                        state.engine == Engine.postgres
                            ? 'ALTER SYSTEM изменяет весь кластер. ${plan.restart ? "Часть настроек потребует перезапуска." : "Конфигурация будет перечитана."}'
                            : 'SET PERSIST изменяет глобальные настройки и сохраняет их в mysqld-auto.cnf.',
                        warning: true,
                      ),
                      const SizedBox(height: 16),
                      if (state.snapshot case final db?)
                        Wrap(
                          alignment: WrapAlignment.end,
                          runSpacing: 8,
                          spacing: 12,
                          children: [
                            OutlinedButton(
                              onPressed: plan.warning == null
                                  ? () => _confirm(context, plan)
                                  : null,
                              child: const Text('Применить на сервере'),
                            ),
                            FilledButton.icon(
                              icon: const Icon(Icons.restart_alt),
                              onPressed: plan.warning == null
                                  ? () => restartDialog(context, db, plan: plan)
                                  : null,
                              label: const Text('Применить и перезапустить'),
                            ),
                          ],
                        )
                      else
                        Text(
                          'Для применения подключите сервер и проверьте его параметры.',
                          style: context.small,
                        ),
                    ] else
                      Text(
                        'Фрагмент для ${state.engine == Engine.postgres ? "postgresql.conf" : "my.cnf"}. Сохраните отдельно и проверьте перед включением в основной файл.',
                        style: context.small,
                      ),
                  ] else
                    Notice(
                      sql
                          ? 'Нет выбранных изменений.'
                          : 'Выберите параметры для экспорта.',
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirm(BuildContext context, TunePlan plan) async {
    final db = plan.snapshot!;
    var reviewed = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: const Text('Изменить настройки сервера?'),
          content: SizedBox(
            width: 500,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${db.engine.label} · ${db.address}\n${plan.profile.cpu} CPU · ${plan.profile.memoryMiB} МБ · ${plan.profile.connections} соединений',
                ),
                const SizedBox(height: 16),
                Notice(
                  'Убедитесь, что ресурсы соответствуют серверу и есть резервная копия конфигурации. Изменения затронут все базы. При ошибке возможна частичная запись без отката.${plan.restart ? " Перезапуск выполните отдельно." : ""}',
                  warning: true,
                ),
                const SizedBox(height: 16),
                CodeBox(plan.sql),
                CheckboxListTile(
                  value: reviewed,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => update(() => reviewed = v!),
                  title: Text(
                    state.source == Source.example
                        ? 'Я проверил, что пример профиля соответствует этому серверу'
                        : 'Ресурсы и параметры сервера проверены',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: reviewed ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Подтвердить запись'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && context.mounted) await context.cubit.apply(plan);
  }
}

class _Parameters extends StatelessWidget {
  const _Parameters(this.plan);
  final TunePlan plan;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final narrow = size.maxWidth < 590;
      final connected = plan.snapshot != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: context.tint,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Параметр · ${plan.selected.length}/${plan.items.length}',
                      style: context.small,
                    ),
                  ),
                  if (connected && !narrow)
                    SizedBox(
                      width: 100,
                      child: Text('Сейчас', style: context.small),
                    ),
                  if (!narrow)
                    SizedBox(
                      width: 140,
                      child: Text('Расчёт', style: context.small),
                    ),
                ],
              ),
            ),
          ),
          for (final r in plan.items) _row(context, r, narrow, connected),
        ],
      );
    },
  );

  Widget _row(
    BuildContext context,
    Recommendation r,
    bool narrow,
    bool connected,
  ) {
    final key = r.setting;
    final available = !connected || r.current != null;
    final checked = available && !plan.excluded.contains(key);
    final restart = key.needsRestart(plan.engine);
    final hint =
        '${key.help}${restart ? " Требуется перезапуск." : ""}${r.pending ? " Ожидается перезапуск." : ""}';
    Future<void> edit() async {
      final n = await editNumber(
        context,
        title: '${key.key}${key.memory ? " (МБ)" : ""}',
        value: r.value,
        min: r.min,
        max: r.max,
        step: r.step,
        hint: hint,
        suggested: r.suggested,
      );
      if (context.mounted && n != null) {
        context.cubit.edit(key, n == r.suggested ? null : n);
      }
    }

    final value = Text(
      !available ? 'Недоступно' : r.display,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 14,
        color: !checked
            ? context.muted
            : connected && !r.changed
            ? context.dark
                  ? mint
                  : const Color(0xff2e7d32)
            : context.accent,
      ),
    );
    final current = Text(
      '${r.existing}${r.pending ? " *" : ""}',
      style: context.small,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.line)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
        child: Row(
          children: [
            Checkbox(
              value: checked,
              onChanged: available
                  ? (v) => context.cubit.include(key, v!)
                  : null,
              semanticLabel: 'Включить ${key.key}',
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: hint,
                    child: Text(
                      key.key,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13.5,
                        color: checked ? context.foreground : context.muted,
                      ),
                    ),
                  ),
                  if (narrow)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        if (connected) ...[
                          current,
                          const Icon(Icons.arrow_forward, size: 14),
                        ],
                        value,
                      ],
                    ),
                ],
              ),
            ),
            if (restart || r.pending)
              Tooltip(
                message: r.pending
                    ? 'Ожидается перезапуск'
                    : 'Потребуется перезапуск',
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(
                    Icons.restart_alt,
                    size: 18,
                    color: r.pending ? context.colors.error : context.muted,
                  ),
                ),
              ),
            if (connected && !narrow) SizedBox(width: 100, child: current),
            if (!narrow) SizedBox(width: 104, child: value),
            IconButton(
              onPressed: checked ? edit : null,
              tooltip: 'Изменить ${key.key}',
              icon: Icon(
                r.value == r.suggested ? Icons.edit_outlined : Icons.edit,
                size: 18,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
