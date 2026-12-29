import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'optimizer_cubit.dart';

extension OptimizerContext on BuildContext {
  OptimizerCubit get cubit => read<OptimizerCubit>();
  void notify(String message, {bool error = false}) {
    ScaffoldMessenger.of(this)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: TextStyle(color: error && dark ? ink : Colors.white),
          ),
          backgroundColor: error ? colors.error : ink,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

class Choices<T> extends StatelessWidget {
  const Choices({
    super.key,
    required this.values,
    required this.value,
    required this.onSelect,
    this.expand = true,
  });
  final Map<T, Widget> values;
  final T value;
  final ValueChanged<T> onSelect;
  final bool expand;
  @override
  Widget build(BuildContext context) {
    Widget button(T key, Widget label) {
      final selected = value == key;
      final color = selected ? Colors.white : context.muted;
      final item = Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? const Color(0xff003a70) : Colors.transparent,
          borderRadius: corners(10),
          child: InkWell(
            onTap: () => onSelect(key),
            borderRadius: corners(10),
            child: Container(
              alignment: Alignment.center,
              constraints: const BoxConstraints(minHeight: 44),
              padding: EdgeInsets.symmetric(horizontal: expand ? 4 : 16),
              child: DefaultTextStyle(
                style: TextStyle(
                  color: color,
                  fontSize: 14,
                  fontFamily: 'Inter',
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
                child: IconTheme(
                  data: IconThemeData(size: 21, color: color),
                  child: label,
                ),
              ),
            ),
          ),
        ),
      );
      return expand ? Expanded(child: item) : item;
    }

    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: corners(13), color: context.tint),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [for (final e in values.entries) button(e.key, e.value)],
        ),
      ),
    );
  }
}

class LabelIcon extends StatelessWidget {
  const LabelIcon(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon),
      const SizedBox(width: 8),
      Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
    ],
  );
}

class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.warning = false});
  final String text;
  final bool warning;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: warning
          ? context.dark
                ? const Color(0xff513b22)
                : const Color(0xfffff1d8)
          : context.tint,
      borderRadius: corners(12),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? Icons.warning_amber_rounded : Icons.info_outline,
            size: 20,
            color: warning
                ? context.dark
                      ? amber
                      : const Color(0xff805009)
                : context.accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, height: 1.5),
            ),
          ),
        ],
      ),
    ),
  );
}

class CodeBox extends StatelessWidget {
  const CodeBox(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.dark ? ink : const Color(0xfff5f8fb),
      borderRadius: corners(12),
      border: Border.all(color: context.line),
    ),
    child: SelectableText(
      text.trimRight(),
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 13.5,
        height: 1.7,
        color: context.foreground,
      ),
    ),
  );
}

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) context.notify('Скопировано в буфер обмена');
}

class CopyButton extends StatelessWidget {
  const CopyButton(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Скопировать',
    icon: const Icon(Icons.copy_rounded, size: 20),
    onPressed: text.isEmpty ? null : () => copyText(context, text),
  );
}

Future<int?> editNumber(
  BuildContext context, {
  required String title,
  required int value,
  required int min,
  required int max,
  int step = 1,
  String? hint,
  int? suggested,
}) async {
  final form = GlobalKey<FormState>();
  String input = '$value';
  return showDialog<int>(
    context: context,
    builder: (ctx) {
      void save() {
        if (form.currentState!.validate()) Navigator.pop(ctx, int.parse(input));
      }

      return AlertDialog(
        scrollable: true,
        title: Text(title, style: ctx.heading),
        content: SizedBox(
          width: 360,
          child: Form(
            key: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hint != null) ...[
                  Text(hint, style: ctx.small),
                  const SizedBox(height: 16),
                ],
                TextFormField(
                  autofocus: true,
                  initialValue: input,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '$min – $max${step == 1 ? "" : " • шаг $step"}',
                  ),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (v) => input = v,
                  onFieldSubmitted: (_) => save(),
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < min || n > max || n % step != 0
                        ? 'Проверьте диапазон и шаг'
                        : null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (suggested != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, suggested),
              child: const Text('Авто'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(onPressed: save, child: const Text('Готово')),
        ],
      );
    },
  );
}
