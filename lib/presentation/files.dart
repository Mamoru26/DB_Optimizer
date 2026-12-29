import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';

Future<void> saveText(BuildContext context, String name, String content) async {
  try {
    final location = await getSaveLocation(
      suggestedName: name,
      confirmButtonText: 'Сохранить',
    );
    if (location == null) return;
    await XFile.fromData(
      utf8.encode(content),
      mimeType: 'text/plain',
    ).saveTo(location.path);
    if (context.mounted) context.notify('Файл сохранён');
  } catch (_) {
    if (context.mounted) {
      context.notify(
        'Не удалось сохранить файл. Проверьте права на запись.',
        error: true,
      );
    }
  }
}
