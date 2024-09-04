import 'dart:io';

class COPYtoPath {
  void copyDirectory(Directory destDir) {
    final sourceDir = Directory('./assets/ipm_system');
    if (!destDir.existsSync()) {
      destDir.createSync(recursive: true);
    }
    sourceDir.listSync().forEach((entity) {
      if (entity is File) {
        final file = entity;
        final destFile = File('${destDir.path}/${file.path.split('/').last}');
        file.copySync(destFile.path);

        print('Файл ${file.path} скопирован в ${destDir.path}');
      } else if (entity is Directory) {}
    });
  }
}
