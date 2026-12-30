import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../domain/restart.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';
import 'controls.dart';

Future<void> restartDialog(
  BuildContext context,
  Snapshot db, {
  TunePlan? plan,
}) async {
  final cubit = context.cubit;
  final host = cubit.connectedHost;
  if (host == null) return;
  final options = await showDialog<RestartOptions>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _RestartDialog(db, host, plan),
  );
  if (options != null && context.mounted) {
    await cubit.restart(options, db, plan: plan);
  }
}

class _RestartDialog extends StatefulWidget {
  const _RestartDialog(this.db, this.host, this.plan);
  final Snapshot db;
  final String host;
  final TunePlan? plan;

  @override
  State<_RestartDialog> createState() => _RestartDialogState();
}

class _RestartDialogState extends State<_RestartDialog> {
  final _form = GlobalKey<FormState>();
  final _service = TextEditingController();
  final _user = TextEditingController();
  final _port = TextEditingController(text: '22');
  final _container = TextEditingController();
  final _contextName = TextEditingController();
  final _api = TextEditingController();
  final _apiUser = TextEditingController();
  final _apiPassword = TextEditingController();
  bool sudo = false;
  bool reviewed = false;
  bool confirm = false;
  String binary = '';
  String directory = '';
  late final bool local =
      widget.host.toLowerCase() == 'localhost' ||
      (InternetAddress.tryParse(widget.host)?.isLoopback ?? false);
  late final List<RestartMode> modes = widget.db.engine == Engine.mysql
      ? [RestartMode.mysql]
      : [
          if (local && Platform.isLinux) RestartMode.systemd,
          if (Platform.isWindows) RestartMode.windows,
          if (local) RestartMode.pgCtl,
          RestartMode.ssh,
          RestartMode.docker,
          RestartMode.patroni,
        ];
  late RestartMode mode = modes.first;

  @override
  void dispose() {
    for (final controller in [
      _service,
      _user,
      _port,
      _container,
      _contextName,
      _api,
      _apiUser,
      _apiPassword,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  RestartOptions get options => RestartOptions(
    mode,
    service: _service.text.trim(),
    sshUser: _user.text.trim(),
    sshPort: int.tryParse(_port.text.trim()) ?? 0,
    sudo: sudo,
    binary: binary,
    directory: directory,
    container: _container.text.trim(),
    dockerContext: _contextName.text.trim(),
    endpoints: _api.text
        .split('\n')
        .map((url) => url.trim())
        .where((v) => v.isNotEmpty)
        .toList(),
    apiUser: _apiUser.text.trim(),
    apiPassword: _apiPassword.text,
  );

  Widget field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool optional = false,
    int lines = 1,
    bool password = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: TextFormField(
        controller: controller,
        maxLines: lines,
        obscureText: password,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(labelText: label, hintText: hint),
        validator: (v) {
          if (!optional && (v == null || v.trim().isEmpty)) {
            return 'Заполните поле';
          }
          if (controller == _port &&
              (options.sshPort < 1 || options.sshPort > 65535)) {
            return 'Порт 1–65535';
          }
          if (controller == _apiUser && v!.contains(':')) {
            return 'Проверьте имя пользователя';
          }
          if (controller == _apiPassword &&
              v!.isNotEmpty &&
              _apiUser.text.trim().isEmpty) {
            return 'Укажите пользователя API';
          }
          return null;
        },
      ),
    );
  }

  List<Widget> get controls {
    switch (mode) {
      case RestartMode.ssh:
      case RestartMode.systemd:
        return [
          if (mode == RestartMode.ssh) ...[
            Text(
              'Подключение к ${widget.host} через OpenSSH. Нужны ключ или агент и проверенный узел в known_hosts.',
              style: context.small,
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field(_user, 'Пользователь SSH')),
                const SizedBox(width: 12),
                SizedBox(width: 112, child: field(_port, 'Порт SSH')),
              ],
            ),
          ],
          field(_service, 'Служба systemd', hint: 'postgresql@16-main.service'),
          CheckboxListTile(
            value: sudo,
            onChanged: (v) => setState(() => sudo = v!),
            contentPadding: EdgeInsets.zero,
            title: const Text('Использовать sudo без запроса пароля'),
          ),
          Text(
            'Укажите службу конкретного экземпляра с собственным MainPID. Для кластера Patroni выберите REST API.',
            style: context.small,
          ),
        ];
      case RestartMode.windows:
        return [
          Text(
            local
                ? 'Потребуется право управления локальной службой PostgreSQL.'
                : 'Используется PowerShell Remoting на ${widget.host} с текущей учётной записью Windows.',
            style: context.small,
          ),
          field(_service, 'Системное имя службы', hint: 'postgresql-x64-16'),
        ];
      case RestartMode.pgCtl:
        return [
          Text(
            'Для отдельного экземпляра, запущенного владельцем данных через pg_ctl. Выберите доверенную утилиту той же версии и рабочий каталог данных.',
            style: context.small,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              final file = await openFile(confirmButtonText: 'Выбрать');
              if (file != null && mounted) setState(() => binary = file.path);
            },
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('Выбрать pg_ctl'),
          ),
          if (binary.isNotEmpty) Text(binary, style: context.small),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              final path = await getDirectoryPath(confirmButtonText: 'Выбрать');
              if (path != null && mounted) setState(() => directory = path);
            },
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Выбрать PGDATA'),
          ),
          if (directory.isNotEmpty) Text(directory, style: context.small),
        ];
      case RestartMode.docker:
        return [
          Text(
            'Перезапустится весь контейнер PostgreSQL. Убедитесь, что данные находятся на постоянном томе. Для удалённого Docker укажите настроенный контекст.',
            style: context.small,
          ),
          field(_container, 'Имя или ID контейнера'),
          field(
            _contextName,
            'Контекст Docker (необязательно)',
            optional: true,
          ),
        ];
      case RestartMode.patroni:
        return [
          Text(
            'Укажите прямые адреса REST API всех узлов, по одному в строке. Нужен HTTPS или локальный HTTP-туннель. Подключение SQL должно вести к основному узлу.',
            style: context.small,
          ),
          field(
            _api,
            'Адреса Patroni',
            hint: 'https://db1.example.org:8008\nhttps://db2.example.org:8008',
            lines: 3,
          ),
          field(_apiUser, 'Пользователь API (необязательно)', optional: true),
          field(_apiPassword, 'Пароль API', password: true, optional: true),
        ];
      case RestartMode.mysql:
        return [
          const Notice(
            'Для RESTART нужны привилегия SHUTDOWN и управляющий процесс, например systemd или служба Windows. Проверьте, что процесс автоматически поднимет MySQL.',
          ),
        ];
    }
  }

  String get target => switch (mode) {
    RestartMode.ssh =>
      '${options.sshUser}@${widget.host}:${options.sshPort} · ${options.service}${sudo ? " · sudo" : ""}',
    RestartMode.systemd => '${options.service}${sudo ? " · sudo" : ""}',
    RestartMode.windows => '${widget.host} · ${options.service}',
    RestartMode.docker =>
      '${options.container} · ${options.dockerContext.isEmpty ? "текущий контекст" : options.dockerContext}',
    RestartMode.pgCtl => '$binary\n$directory',
    RestartMode.patroni => options.endpoints.join('\n'),
    RestartMode.mysql => widget.db.address,
  };

  List<Widget> get review {
    final plan = widget.plan;
    final db = widget.db;
    return [
      Text(mode.label, style: context.heading),
      const SizedBox(height: 4),
      Text(target, style: context.small),
      const SizedBox(height: 16),
      Notice(
        'Соединения клиентов будут прерваны. Изменения затронут все базы. Проверьте окно обслуживания и резервную копию. При сбое автоматического отката нет.'
        '${mode == RestartMode.patroni ? " Узлы перезапускаются по очереди. Возможна смена лидера." : ""}',
        warning: true,
      ),
      if (db.pending.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(
          'Уже ожидают запуска: ${db.pending.join(", ")}',
          style: context.small,
        ),
      ],
      const SizedBox(height: 16),
      if (plan != null) ...[
        Text(
          '${plan.profile.cpu} CPU · ${plan.profile.memoryMiB} МБ · ${plan.profile.connections} соединений',
          style: context.small,
        ),
        const SizedBox(height: 8),
        if (mode == RestartMode.patroni) ...[
          const Text('Настройки всех узлов через PATCH /config'),
          const SizedBox(height: 8),
          CodeBox(
            plan.changes
                .map(
                  (r) =>
                      '${r.setting.key} = ${r.value}${r.setting.memory ? "MB" : ""}',
                )
                .join('\n'),
          ),
        ] else
          CodeBox(plan.sql),
      ] else
        const Text(
          'Будут использованы сохранённые настройки. Новые значения не записываются.',
        ),
      const SizedBox(height: 8),
      CheckboxListTile(
        value: reviewed,
        contentPadding: EdgeInsets.zero,
        onChanged: (v) => setState(() => reviewed = v!),
        title: const Text(
          'Я проверил цель и настройки. Можно прервать соединения.',
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    title: Text(
      widget.plan == null ? 'Перезапуск сервера' : 'Применить и перезапустить',
      style: context.heading,
    ),
    content: SizedBox(
      width: 510,
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.db.engine.label} · ${widget.db.address} · соединений: ${widget.db.clients}',
              style: context.small,
            ),
            const SizedBox(height: 16),
            if (confirm)
              ...review
            else ...[
              if (modes.length > 1) ...[
                DropdownButtonFormField<RestartMode>(
                  isExpanded: true,
                  initialValue: mode,
                  decoration: const InputDecoration(
                    labelText: 'Способ перезапуска',
                  ),
                  items: [
                    for (final item in modes)
                      DropdownMenuItem(value: item, child: Text(item.label)),
                  ],
                  onChanged: (v) => setState(() {
                    mode = v!;
                    sudo = false;
                    _service.clear();
                  }),
                ),
                const SizedBox(height: 16),
              ],
              ...controls,
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      if (confirm) ...[
        TextButton(
          onPressed: () => setState(() {
            confirm = false;
            reviewed = false;
          }),
          child: const Text('Назад'),
        ),
        FilledButton(
          onPressed: reviewed ? () => Navigator.pop(context, options) : null,
          child: const Text('Подтвердить перезапуск'),
        ),
      ] else
        FilledButton(
          onPressed:
              mode == RestartMode.pgCtl && (binary.isEmpty || directory.isEmpty)
              ? null
              : () {
                  if (_form.currentState!.validate()) {
                    setState(() => confirm = true);
                  }
                },
          child: const Text('Проверить план'),
        ),
    ],
  );
}
