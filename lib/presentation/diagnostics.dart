import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../domain/server.dart';
import 'controls.dart';
import 'files.dart';
import 'optimizer_cubit.dart';
import 'restart_dialog.dart';

Future<void> connectDialog(BuildContext context, Engine engine) async {
  final form = GlobalKey<FormState>();
  final pg = engine == Engine.postgres;
  var host = '127.0.0.1';
  var port = engine.port;
  var user = pg ? 'postgres' : '';
  var db = pg ? 'postgres' : '';
  var password = '';
  var tls = true;
  var hidePassword = true;
  final result = await showDialog<Credentials>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        void submit() {
          if (!form.currentState!.validate()) return;
          Navigator.pop(
            ctx,
            Credentials(
              engine: engine,
              host: host,
              port: port,
              database: db,
              user: user,
              password: password,
              tls: tls,
            ),
          );
        }

        String? requiredValue(String? v) =>
            v == null || v.trim().isEmpty ? 'Заполните поле' : null;
        return AlertDialog(
          scrollable: true,
          title: Text('Подключение к ${engine.label}', style: ctx.heading),
          content: SizedBox(
            width: 420,
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'При подключении приложение читает параметры сервера. Пароль не сохраняется на диске.',
                    style: ctx.small,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: host,
                          decoration: const InputDecoration(
                            labelText: 'Сервер',
                          ),
                          validator: requiredValue,
                          onChanged: (v) => host = v.trim(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 104,
                        child: TextFormField(
                          initialValue: '$port',
                          decoration: const InputDecoration(labelText: 'Порт'),
                          validator: (_) =>
                              port < 1 || port > 65535 ? '1–65535' : null,
                          onChanged: (v) => port = int.tryParse(v) ?? 0,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    initialValue: db,
                    decoration: InputDecoration(
                      labelText: pg
                          ? 'База данных'
                          : 'База данных (необязательно)',
                    ),
                    onChanged: (v) => db = v.trim(),
                    validator: pg ? requiredValue : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    initialValue: user,
                    decoration: const InputDecoration(
                      labelText: 'Пользователь',
                    ),
                    validator: requiredValue,
                    onChanged: (v) => user = v.trim(),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    obscureText: hidePassword,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Пароль',
                      suffixIcon: IconButton(
                        tooltip: hidePassword
                            ? 'Показать пароль'
                            : 'Скрыть пароль',
                        icon: Icon(
                          hidePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            update(() => hidePassword = !hidePassword),
                      ),
                    ),
                    onChanged: (v) => password = v,
                    onFieldSubmitted: (_) => submit(),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('TLS с проверкой сертификата'),
                    value: tls,
                    onChanged: (v) => update(() => tls = v),
                  ),
                  if (!tls)
                    const Notice(
                      'Соединение без шифрования. Используйте только в доверенной локальной среде.',
                      warning: true,
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(onPressed: submit, child: const Text('Подключиться')),
          ],
        );
      },
    ),
  );
  if (result != null && context.mounted) await context.cubit.connect(result);
}

class Diagnostics extends StatefulWidget {
  const Diagnostics(this.state, {super.key});
  final OptimizerState state;
  @override
  State<Diagnostics> createState() => _DiagnosticsState();
}

class _DiagnosticsState extends State<Diagnostics> {
  String search = '';
  bool differences = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final snapshot = state.snapshot;
    if (snapshot == null) {
      return Panel(
        child: Column(
          children: [
            const SizedBox(height: 32),
            Icon(Icons.dns_outlined, size: 56, color: context.accent),
            const SizedBox(height: 16),
            Text('Подключите ${state.engine.label}', style: context.heading),
            const SizedBox(height: 8),
            Text(
              'Приложение прочитает текущие настройки и сравнит их с профилем сервера.',
              style: context.small,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => connectDialog(context, state.engine),
              icon: const Icon(Icons.add_link),
              label: const Text('Подключиться'),
            ),
            const SizedBox(height: 32),
          ],
        ),
      );
    }
    final pg = snapshot.engine == Engine.postgres;
    final changes = {
      for (final r in state.plan.items)
        if (r.changed && r.current != null) r.setting.key: r,
    };
    final rows = snapshot.variables
        .where(
          (r) =>
              (!differences || changes.containsKey(r.name)) &&
              (r.name.toLowerCase().contains(search) ||
                  r.source.toLowerCase().contains(search)),
        )
        .toList();
    final time = TimeOfDay.fromDateTime(snapshot.captured).format(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 12,
                children: [
                  for (final (label, value) in [
                    ('Доступно параметров', '${snapshot.variables.length}'),
                    (
                      'Открыто соединений',
                      '${snapshot.clients} / ${snapshot.values["max_connections"] ?? "—"}',
                    ),
                    ('Отличий от расчёта', '${changes.length}'),
                    ('Данные на', time),
                  ])
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: context.small),
                        Text(value, style: context.heading),
                      ],
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Снимок JSON'),
                    onPressed: () => saveText(
                      context,
                      '${snapshot.engine.id}-settings.json',
                      snapshot.settingsReport,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => restartDialog(context, snapshot),
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Перезапустить'),
                  ),
                  OutlinedButton.icon(
                    onPressed: context.cubit.refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Обновить'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Доступные базы (${snapshot.databases.length})   ·   ${snapshot.databases.join(", ")}',
                style: context.small,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              if (snapshot.pending.isNotEmpty) ...[
                const SizedBox(height: 12),
                Notice(
                  'Ожидают перезапуска: ${snapshot.pending.join(", ")}',
                  warning: true,
                ),
              ],
              if (snapshot.dedicated) ...[
                const SizedBox(height: 12),
                const Notice(
                  'Включён innodb_dedicated_server. По умолчанию пул и redo исключены из плана. Если выбрать их вручную, явные значения получат приоритет.',
                  warning: true,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          inset: 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 12,
                children: [
                  Text(
                    pg ? 'pg_settings' : 'Глобальные переменные',
                    style: context.heading,
                  ),
                  FilterChip(
                    label: const Text('Отличия от расчёта'),
                    selected: differences,
                    onSelected: (v) => setState(() => differences = v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                decoration: InputDecoration(
                  hintText: pg
                      ? 'Поиск по названию или источнику'
                      : 'Поиск по названию',
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (v) =>
                    setState(() => search = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 12),
              Text(
                'Найдено: ${rows.length}. ${pg ? "Значения текущего сеанса и единицы pg_settings." : "Значения SHOW GLOBAL VARIABLES."} Известные секреты скрыты по имени поля.',
                style: context.small,
              ),
              const SizedBox(height: 8),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('Параметры не найдены')),
                )
              else
                SizedBox(
                  height: 424,
                  child: ListView.separated(
                    key: ValueKey((search, differences, time)),
                    primary: false,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final row = rows[index];
                      final recommendation = changes[row.name];
                      final unit = row.unit.isEmpty
                          ? ''
                          : RegExp(r'^\d').hasMatch(row.unit)
                          ? ' × ${row.unit}'
                          : ' ${row.unit}';
                      final display =
                          row.name == 'autovacuum_work_mem' && row.value == '-1'
                          ? 'Авто (–1)'
                          : '${row.value}$unit';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: LayoutBuilder(
                          builder: (context, size) {
                            final name = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  row.name,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                if (pg)
                                  Text(
                                    '${row.source} · ${row.context}${snapshot.pending.contains(row.name) ? " · перезапуск" : ""}',
                                    style: context.small,
                                  ),
                              ],
                            );
                            final value = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  display,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (recommendation != null)
                                  Text(
                                    'Расчёт  →  ${recommendation.display}',
                                    style: context.small.copyWith(
                                      color: context.accent,
                                    ),
                                  ),
                              ],
                            );
                            return size.maxWidth < 660
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [name, value],
                                  )
                                : Row(
                                    children: [
                                      Expanded(child: name),
                                      Expanded(child: value),
                                    ],
                                  );
                          },
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
