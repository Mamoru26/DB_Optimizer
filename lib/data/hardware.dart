import 'dart:io';

import '../domain/hardware.dart';
import '../domain/server.dart';

class SystemProbe implements HardwareProbe {
  const SystemProbe();

  @override
  Future<Hardware> local() async {
    try {
      final result =
          await (Platform.isWindows
                  ? Process.run('powershell.exe', [
                      '-NoProfile',
                      '-NonInteractive',
                      '-Command',
                      windowsProbe,
                    ])
                  : Process.run('/bin/sh', [
                      '-c',
                      Platform.isMacOS ? macProbe : linuxProbe,
                    ]))
              .timeout(const Duration(seconds: 10));
      if (result.exitCode == 0) return parseHardware(result.stdout as String);
    } on OperationError {
      rethrow;
    } catch (_) {
      // Manual input is always available, including on sandboxed hosts.
    }
    throw const OperationError(
      'Не удалось определить ресурсы. Укажите память и процессоры вручную.',
    );
  }
}
