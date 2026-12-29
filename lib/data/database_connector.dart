import 'dart:async';
import 'dart:io';

import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';
import 'package:postgres/postgres.dart';

import '../domain/database.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';

const _timeout = Duration(seconds: 12);

Future<T> _guard<T>(Future<T> Function() task) async {
  try {
    return await task();
  } on TimeoutException {
    throw const OperationError(
      'Время ожидания истекло. Проверьте адрес и доступность сервера.',
    );
  } on HandshakeException {
    throw const OperationError(
      'Не удалось проверить TLS. Проверьте имя узла и сертификат.',
    );
  } on SocketException {
    throw const OperationError(
      'Сервер недоступен. Проверьте адрес, порт и сеть.',
    );
  } on ServerException catch (e) {
    throw OperationError(switch (e.code) {
      '28P01' ||
      '28000' => 'Проверьте пользователя, пароль и правила доступа PostgreSQL.',
      '42501' => 'Недостаточно прав PostgreSQL для этой операции.',
      '3D000' => 'База данных не найдена.',
      _ => 'PostgreSQL отклонил запрос (код ${e.code ?? 'неизвестен'}).',
    });
  } on MySQLServerException catch (e) {
    throw OperationError(switch (e.errorCode) {
      1045 => 'Проверьте имя пользователя, пароль и доступ с этого адреса.',
      1049 => 'База данных не найдена.',
      1227 => 'Недостаточно прав MySQL для изменения настроек.',
      _ => 'MySQL отклонил запрос (код ${e.errorCode}).',
    });
  } on OperationError {
    rethrow;
  } catch (_) {
    // Driver exceptions can carry host, SQL, and credentials.
    throw const OperationError(
      'Проверьте версию СУБД, параметры TLS, доступ и соединение.',
    );
  }
}

class SqlConnector implements DatabaseConnector {
  const SqlConnector();

  @override
  Future<DatabaseSession> open(Credentials c) => _guard(() async {
    if (c.engine == Engine.postgres) {
      final conn = await Connection.open(
        Endpoint(
          host: c.host,
          port: c.port,
          username: c.user,
          password: c.password,
          database: c.database.isEmpty ? 'postgres' : c.database,
        ),
        settings: ConnectionSettings(
          sslMode: c.tls ? SslMode.verifyFull : SslMode.disable,
          applicationName: 'DB Optimizer',
          connectTimeout: _timeout,
          queryTimeout: _timeout,
        ),
      );
      return _PostgresSession(conn, c.address);
    }
    final opening = MySQLConnection.createConnection(
      host: c.host,
      port: c.port,
      userName: c.user,
      password: c.password,
      databaseName: c.database.isEmpty ? null : c.database,
      secure: c.tls,
      onBadCertificate: (_) => false,
    );
    final conn = await opening.timeout(
      _timeout,
      onTimeout: () {
        unawaited(opening.then((c) => c.abort(), onError: (Object _) {}));
        throw TimeoutException('MySQL');
      },
    );
    try {
      await conn.connect(timeoutMs: _timeout.inMilliseconds);
      return _MysqlSession(conn, c.address);
    } catch (_) {
      conn.abort();
      rethrow;
    }
  });
}

int postgresValue(String value, String? unit) {
  final n = int.parse(value);
  if (n < 0) return n;
  if (unit == null || unit.isEmpty) return n;
  final match = RegExp(r'^(\d*)(B|kB|MB|GB|TB)$').firstMatch(unit);
  if (match == null) throw FormatException('Unknown unit', unit);
  final factor = int.tryParse(match[1]!) ?? 1;
  return n *
      factor *
      (1 << (10 * ['B', 'kB', 'MB', 'GB', 'TB'].indexOf(match[2]!)));
}

final _names = Setting.values.map((s) => s.key).toSet();

class _PostgresSession implements DatabaseSession {
  _PostgresSession(this.conn, this.address);
  final Connection conn;
  final String address;

  @override
  Future<Snapshot> inspect() => _guard(() async {
    final info = (await conn.execute('''
      SELECT pg_catalog.current_setting('server_version'), pg_catalog.current_database(),
             (SELECT count(*) FROM pg_catalog.pg_stat_activity WHERE backend_type = 'client backend')
    ''')).single;
    final dbs = await conn.execute('''
      SELECT datname FROM pg_catalog.pg_database WHERE NOT datistemplate AND datallowconn
      ORDER BY datname
    ''');
    final rows = await conn.execute('''
      SELECT name, setting, unit, pending_restart, source, context FROM pg_catalog.pg_settings
      ORDER BY name
    ''');
    return Snapshot(
      engine: Engine.postgres,
      address: address,
      version: info[0] as String,
      database: info[1] as String,
      clients: info[2] as int,
      databases: [for (final row in dbs) row.first as String],
      variables: [
        for (final row in rows)
          ServerVariable(
            row[0] as String,
            row[1] as String?,
            unit: row[2] as String? ?? '',
            source: row[4] as String,
            context: row[5] as String,
          ),
      ],
      values: {
        for (final row in rows)
          if (_names.contains(row[0]) && row[1] != null)
            row[0] as String: postgresValue(
              row[1] as String,
              row[2] as String?,
            ),
      },
      pending: {
        for (final row in rows)
          if (row[3] == true) row.first as String,
      },
    );
  });

  @override
  Future<void> persist(Recommendation item) => _guard(() async {
    await conn.execute(statement(Engine.postgres, item));
  });

  @override
  Future<void> reload() => _guard(() async {
    final result = await conn.execute('SELECT pg_catalog.pg_reload_conf()');
    if (result.single.first != true) {
      throw const OperationError('Сервер не перечитал конфигурацию.');
    }
  });

  @override
  Future<void> close() => conn.close(force: true);
}

class _MysqlSession implements DatabaseSession {
  _MysqlSession(this.conn, this.address);
  final MySQLConnection conn;
  final String address;

  @override
  Future<Snapshot> inspect() => _guard(() async {
    final info = (await conn.execute('SELECT VERSION(), DATABASE()'))
        .rows
        .single;
    final version = info.colAt(0)!;
    if (version.toLowerCase().contains('mariadb') ||
        !RegExp(r'^(8|9|[1-9]\d+)\.').hasMatch(version)) {
      throw const OperationError(
        'Для этого профиля нужен MySQL 8.0 или новее.',
      );
    }
    final rows = await conn.execute('SHOW GLOBAL VARIABLES');
    final variables = {
      for (final r in rows.rows) r.colAt(0)!: r.colAt(1) ?? '',
    };
    final step =
        (int.tryParse(variables['innodb_buffer_pool_chunk_size'] ?? '') ??
            128 * mib) *
        (int.tryParse(variables['innodb_buffer_pool_instances'] ?? '') ?? 1);
    final dbs = await conn.execute('SHOW DATABASES');
    final clients = await conn.execute(
      "SHOW GLOBAL STATUS LIKE 'Threads_connected'",
    );
    return Snapshot(
      engine: Engine.mysql,
      address: address,
      version: version,
      database: info.colAt(1) ?? '',
      clients: int.parse(clients.rows.single.colAt(1)!),
      databases: [for (final row in dbs.rows) row.colAt(0)!],
      dedicated: variables['innodb_dedicated_server'] == 'ON',
      poolStepMiB: step > 0 ? (step / mib).ceil() : 1,
      variables: [
        for (final e in variables.entries)
          ServerVariable(e.key, e.value, source: 'GLOBAL'),
      ],
      values: {
        for (final e in variables.entries)
          if (_names.contains(e.key))
            if (int.tryParse(e.value) case final int value) e.key: value,
      },
    );
  });

  @override
  Future<void> persist(Recommendation item) => _guard(() async {
    await conn.execute(statement(Engine.mysql, item));
  });

  @override
  Future<void> reload() async {}
  @override
  Future<void> close() async => conn.abort();
}
