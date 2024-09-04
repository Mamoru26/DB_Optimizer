import 'dart:io';

import 'package:db_optimize/services/connect_db.dart';
import 'package:db_optimize/services/copy_to_path.dart';
import 'package:db_optimize/services/work_db.dart';
import 'package:db_optimize/services/write_to_file.dart';
import 'package:postgres/postgres.dart';

import 'common/constant.dart';

Future<void> main() async {
  print('Запуск программы');

  print('Введите место для распаковки программы');
  filepath = stdin.readLineSync()!;
  COPYtoPath().copyDirectory(Directory(filepath));
  // List listofdb = [];
  // var conn;
  // try {
  //   final connection = await Coonect_db().connection();
  //   print('Подключение к БД успешно');
  //   conn = connection;
  // } catch (e) {
  //   print(e.toString());
  // }
  // if (conn != null) {
  //   String trying;
  //   try {
  //     final listdb = await Work_db(conn).databaselist();
  //     for (ResultRow row in listdb) {
  //       print(row.last);
  //       listofdb.add(row.last);
  //     }
  //     final result =
  //         await Work_db(conn).vacuum_analyze().timeout(Duration(hours: 4));
  //     print(result);
  //     final result2 = await Work_db(conn).reindexdb();
  //     print(result2);
  //     trying = await Write().write(content: '$result\n$result2');
  //     print(trying);
  //     if (trying == 'Файл не был найден') {
  //       print('Создание файла в директории запуска');
  //       try {
  //         final directorycreate = await Write().createandwrite();
  //         print('Файл создан успешно: $directorycreate');
  //       } catch (e) {
  //         print(e.toString());
  //       }
  //       trying = await Write().write(content: '$result\n$result2');
  //       print(trying);
  //     }
  //     conn.close();
  //   } catch (e) {
  //     print(e.toString());
  //     await Write().write(content: e.toString());
  //     conn.close();
  //   }
  // } else {
  //   print('not connected');
  // }
  // Future.delayed(Duration(seconds: 10));
}
