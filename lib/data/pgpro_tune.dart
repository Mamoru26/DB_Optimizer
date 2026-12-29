import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/server.dart';

class PgProTune implements NativeTuner {
  const PgProTune();

  @override
  Future<String> preview(
    String executable,
    Preset preset,
    Hardware? hardware,
  ) async {
    final binary = File(executable);
    final expected = Platform.isWindows ? 'pgpro_tune.exe' : 'pgpro_tune';
    if (!binary.isAbsolute ||
        binary.uri.pathSegments.last.toLowerCase() != expected ||
        !await binary.exists()) {
      throw OperationError(
        'Выберите установленный файл $expected из каталога Postgres Pro.',
      );
    }
    final dir = await Directory.systemTemp.createTemp('db_optimizer_');
    try {
      // Never pass PGDATA or the actual server file to the utility.
      final file = await File('${dir.path}/postgresql.conf').create();
      final process = await Process.start(
        binary.path,
        tuneArguments(file.path, preset, hardware),
        workingDirectory: dir.path,
        environment: {'PGDATA': dir.path},
      );
      final streams = Future.wait([
        process.stdout.drain<void>(),
        process.stderr.drain<void>(),
      ]);
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          process.kill(
            Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
          );
          throw const OperationError('Превышено время ожидания pgpro_tune.');
        },
      );
      await streams.timeout(const Duration(seconds: 3));
      if (exitCode != 0) {
        throw OperationError(
          'pgpro_tune завершился с кодом $exitCode. Проверьте пресет и установку Postgres Pro.',
        );
      }
      final output = await file.readAsString(encoding: utf8);
      if (output.trim().isEmpty) {
        throw const OperationError('Утилита не записала настройки.');
      }
      return output;
    } on ProcessException {
      throw const OperationError(
        'Система не разрешила запуск pgpro_tune. Используйте команду на сервере.',
      );
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
