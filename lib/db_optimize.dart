import 'dart:io';
import 'package:db_optimize/view_model/connect_db.dart';
import 'package:db_optimize/view_model/work_db.dart';
import 'package:db_optimize/view_model/write_to_file.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  
  var conn;
  try {
    final connection = await Coonect_db().connection();
    print('Подключение к БД успешно');
    conn = connection;
  } catch (e) {
    print(e.toString());
  }
  if (conn != null) {
    String trying;
    try {
      final result = await Work_db(conn).vacuum_analyze();
      print(result);
      final result2 = await Work_db(conn).reindexdb();
      print(result2);
      trying = await Write().write(content: '$result\n$result2');
      print(trying);
      if (trying == 'Файл не был найден') {
        print('Создание файла в директории запуска');
        try {
          final directorycreate = await Write().createandwrite();
          print('Файл создан успешно: $directorycreate');
        } catch (e) {
          print(e.toString());
        }
        trying = await Write().write(content: '$result\n$result2');
        print(trying);
      }
      conn.close();
    } catch (e) {
      print(e.toString());
      await Write().write(content: e.toString());
      conn.close();
    }
  } else {
    print('not connected');
  }
  Future.delayed(Duration(seconds: 10));
}
