import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../domain/hardware.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';
import 'controls.dart';
import 'files.dart';
import 'optimizer_cubit.dart';

class Automatic extends StatelessWidget {
  const Automatic(this.state, {super.key});
  final OptimizerState state;

  @override
  Widget build(BuildContext context) {
    final native = state.engine == Engine.postgres
        ? _PostgresPro(state.profile)
        : _Dedicated(state.profile);
    const hardware = _Hardware();
    return LayoutBuilder(
      builder: (context, size) => size.maxWidth >= 940
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(child: hardware),
                const SizedBox(width: 24),
                Expanded(child: native),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [hardware, const SizedBox(height: 16), native],
            ),
    );
  }
}

class _Hardware extends StatefulWidget {
  const _Hardware();
  @override
  State<_Hardware> createState() => _HardwareState();
}

class _HardwareState extends State<_Hardware> {
  String os = 'Linux';
  String report = '';
  String? error;

  @override
  Widget build(BuildContext context) {
    final command = switch (os) {
      'Linux' => linuxProbe,
      'Windows' => windowsProbe,
      _ => macProbe,
    };
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Определить ресурсы', style: context.heading),
          const SizedBox(height: 12),
          Text(
            'Если СУБД работает на этом компьютере, прочитайте объём ОЗУ и число логических процессоров. Проверьте долю ресурсов, доступных базе.',
            style: context.small,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: context.cubit.detect,
            icon: const Icon(Icons.memory_rounded),
            label: const Text('Определить на этом ПК'),
          ),
          const Divider(height: 40),
          Text('Удалённый сервер', style: context.heading),
          const SizedBox(height: 12),
          Text(
            'Выполните команду на узле СУБД и вставьте строку результата. Для Windows используйте PowerShell.',
            style: context.small,
          ),
          const SizedBox(height: 16),
          Choices<String>(
            values: const {
              'Linux': Text('Linux'),
              'Windows': Text('Windows'),
              'macOS': Text('macOS'),
            },
            value: os,
            onSelect: (v) => setState(() {
              os = v;
              report = '';
              error = null;
            }),
          ),
          const SizedBox(height: 12),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Показать команду'),
            children: [CodeBox(command)],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Скопировать команду'),
              onPressed: () => copyText(context, command),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey(os),
            decoration: InputDecoration(
              labelText: 'Результат',
              hintText: 'MEMMB=16384 NCPU=8',
              errorText: error,
              errorMaxLines: 3,
            ),
            onChanged: (v) => report = v,
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () {
              try {
                context.cubit.useHardware(
                  parseHardware(report),
                  Source.imported,
                );
              } on OperationError catch (e) {
                setState(() => error = e.message);
              }
            },
            child: const Text('Рассчитать по отчёту'),
          ),
        ],
      ),
    );
  }
}

class _PostgresPro extends StatefulWidget {
  const _PostgresPro(this.profile);
  final ServerProfile profile;
  @override
  State<_PostgresPro> createState() => _PostgresProState();
}

class _PostgresProState extends State<_PostgresPro> {
  Preset preset = Preset.standard;
  bool useProfile = false;
  String? path;
  String? output;
  bool running = false;

  Future<void> run() async {
    setState(() {
      running = true;
      output = null;
    });
    try {
      final result = await context.cubit.nativePreview(
        path!,
        preset,
        useProfile,
      );
      if (mounted) setState(() => output = result);
    } catch (e) {
      if (mounted) {
        context.notify(
          e is OperationError
              ? e.message
              : 'Не удалось подготовить файл. Проверьте права доступа.',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final args = tuneArguments(
      'optimizer-preview.conf',
      preset,
      useProfile ? (cpu: p.cpu, memoryMiB: p.memoryMiB) : null,
    );
    final command = 'pgpro_tune ${args.join(" ")}';
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Postgres Pro  ·  pgpro_tune', style: context.heading),
          const SizedBox(height: 12),
          Text(
            'Штатная утилита Postgres Pro создаст фрагмент на основе пустого временного файла. Для обычного PostgreSQL используйте «Настройку».',
            style: context.small,
          ),
          const SizedBox(height: 24),
          DropdownButtonFormField<Preset>(
            initialValue: preset,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Пресет'),
            items: const [
              DropdownMenuItem(value: Preset.standard, child: Text('default')),
              DropdownMenuItem(
                value: Preset.enterprise,
                child: Text('default + 1c'),
              ),
              DropdownMenuItem(
                value: Preset.extensions,
                child: Text('default + extensions'),
              ),
            ],
            onChanged: running
                ? null
                : (v) => setState(() {
                    preset = v!;
                    output = null;
                  }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Передать ресурсы профиля'),
            subtitle: Text(
              useProfile
                  ? '${p.memoryMiB} МБ · ${p.cpu} CPU'
                  : 'Определит pgpro_tune на узле запуска',
            ),
            value: useProfile,
            onChanged: running
                ? null
                : (v) => setState(() {
                    useProfile = v;
                    output = null;
                  }),
          ),
          const SizedBox(height: 12),
          const Notice(
            'Используйте доверенную установку Postgres Pro. Пресеты выполняются как программы. Для 1С и extensions могут понадобиться дополнительные модули.',
            warning: true,
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Выбрать pgpro_tune'),
            onPressed: running
                ? null
                : () async {
                    final file = await openFile(confirmButtonText: 'Выбрать');
                    if (file != null && mounted) {
                      setState(() {
                        path = file.path;
                        output = null;
                      });
                    }
                  },
          ),
          if (path != null) ...[
            const SizedBox(height: 12),
            Text(path!, style: context.small),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: running ? null : run,
              child: Text(
                running ? 'Выполняется…' : 'Запустить на временном файле',
              ),
            ),
          ],
          if (output case final text?) ...[
            const SizedBox(height: 12),
            CodeBox(text),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => saveText(context, 'pgpro-preview.conf', text),
              child: const Text('Сохранить результат'),
            ),
          ],
          const Divider(height: 40),
          Row(
            children: [
              Expanded(
                child: Text('Команда для сервера', style: context.heading),
              ),
              CopyButton(command),
            ],
          ),
          const SizedBox(height: 8),
          CodeBox(command),
          const SizedBox(height: 12),
          Text(
            'Запустите в каталоге с пустым файлом optimizer-preview.conf. Проверьте результат перед переносом в postgresql.conf.',
            style: context.small,
          ),
        ],
      ),
    );
  }
}

class _Dedicated extends StatelessWidget {
  const _Dedicated(this.p);
  final ServerProfile p;
  @override
  Widget build(BuildContext context) {
    final pool = p.memoryMiB * (p.memoryMiB > 4096 ? 3 : 2) ~/ 4;
    final redo = (p.cpu * 512).clamp(512, 16384);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('MySQL 8.4  ·  InnoDB', style: context.heading),
          const SizedBox(height: 12),
          Text(
            'При старте MySQL сам подберёт размер буферного пула и объём журнала redo по памяти и логическим процессорам хоста.',
            style: context.small,
          ),
          const SizedBox(height: 16),
          const Notice(
            'Только для выделенного сервера. Если на узле есть другие приложения, используйте обычный расчёт с доступным бюджетом памяти.',
            warning: true,
          ),
          const SizedBox(height: 16),
          Text('Оценка по профилю', style: context.heading),
          const SizedBox(height: 12),
          Text(
            'ОЗУ   ${sizeText(p.memoryMiB * mib)}     ·     ${p.cpu} CPU\nБуфер InnoDB   ≈ ${sizeText(pool * mib)}\nRedo на диске   ≈ ${sizeText(redo * mib)}',
            style: context.small.copyWith(height: 2),
          ),
          const Divider(height: 40),
          const CodeBox(dedicatedConfig),
          const SizedBox(height: 12),
          Text(
            'Удалите явные значения innodb_buffer_pool_size и innodb_redo_log_capacity из настроек, включая сохранённые через SET PERSIST. Подключите фрагмент my.cnf и перезапустите сервер. Проверьте итог в диагностике.',
            style: context.small,
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () =>
                saveText(context, 'innodb-auto.cnf', dedicatedConfig),
            icon: const Icon(Icons.download),
            label: const Text('Сохранить фрагмент'),
          ),
        ],
      ),
    );
  }
}
