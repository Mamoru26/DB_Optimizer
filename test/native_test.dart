import 'dart:io';

import 'package:db_optimize/data/pgpro_tune.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'pgpro_tune runs without shell on a disposable config and cleans up',
    () async {
      final dir = await Directory.systemTemp.createTemp('test tune ');
      try {
        final fake = File('${dir.path}/pgpro_tune');
        await fake.writeAsString(r'''#!/bin/sh
set -eu
file=$(echo "$1" | cut -d= -f2-)
[ "$file" = "$PGDATA/postgresql.conf" ]
[ -f "$file" ]
[ ! -s "$file" ]
[ "$2" = "--set" ]
[ "$3" = "MEMMB=8192" ]
[ "$4" = "--set" ]
[ "$5" = "NCPU=4" ]
[ "$6" = "-P" ]
[ "$7" = "1c" ]
echo "$file" > "$file"
echo "shared_buffers = 2048MB" >> "$file"
''');
        await Process.run('chmod', ['700', fake.path]);
        final result = await const PgProTune().preview(
          fake.path,
          Preset.enterprise,
          (memoryMiB: 8192, cpu: 4),
        );
        expect(result, contains('shared_buffers = 2048MB'));
        expect(await File(result.split('\n').first).parent.exists(), isFalse);
      } finally {
        await dir.delete(recursive: true);
      }
    },
    skip: Platform.isWindows,
  );

  test('rejects other executables', () async {
    await expectLater(
      const PgProTune().preview('/bin/echo', Preset.standard, null),
      throwsA(isA<OperationError>()),
    );
  });
}
