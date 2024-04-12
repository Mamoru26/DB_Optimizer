// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:postgres/postgres.dart';

class Work_db {
  Connection conn;
  Work_db(
    this.conn,
  );

  Future<String> vacuum_analyze() async {
    try {
      await conn.execute('VACUUM (VERBOSE, FULL, ANALYZE);');
      return 'Vacuum analyze - завершен успешно';
    } catch (e) {
      print(e.toString());
      return e.toString();
    }
  }

  Future<String> reindexdb() async {
    try {
      await conn.execute('REINDEX DATABASE ipm_system_repo;');
      return 'Reindex - завершен успешно';
    } catch (e) {
      print(e.toString());
      return e.toString();
    }
  }
}
