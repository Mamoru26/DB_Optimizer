import 'dart:io';

import 'package:db_optimize/common/constant.dart';

class Write {
  Future<String> write({required String content}) async {
    String path = filepath;
    try {
      final file = File(path);
      await file.writeAsString('${DateTime.now()}\n $content');
      return 'Запись прошла успешно';
    } catch (e) {
      return 'Файл не был найден';
    }
  }

  Future<String> createandwrite() async {
    String path = './ipm_system.txt';
    final file = File(path);
    await file.create();
    return file.path;
  }
}
