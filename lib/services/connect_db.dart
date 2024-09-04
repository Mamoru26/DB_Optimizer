import 'package:postgres/postgres.dart';

import '../common/constant.dart';

class Coonect_db {
  static String name = username;
  static String pass = password;
  static String db = database;
  static String local = host;
  static int p = port;

  Future<Connection> connection() async {
    final conn = await Connection.open(
        Endpoint(
            host: local, port: p, username: name, password: pass, database: db),
        settings: const ConnectionSettings(sslMode: SslMode.disable));
    return conn;
  }

  Future<void> closeConnection(Connection conn) async {
    await conn.close();
  }
}
