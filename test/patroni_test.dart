import 'dart:convert';
import 'dart:io';

import 'package:db_optimize/data/patroni.dart';
import 'package:db_optimize/domain/restart.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:db_optimize/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  test('REST endpoints reject cleartext remote access, userinfo and arbitrary paths', () {
    for (final url in [
      'http://db.example.org:8008',
      'https://user@db.example.org',
      'https://db.example.org/other',
    ]) {
      expect(() => Patroni.endpoint(url), throwsA(isA<OperationError>()));
    }
    expect(
      Patroni.endpoint('https://db.example.org:8008').host,
      'db.example.org',
    );
  });

  for (final limit in [80, 140]) {
    test(
      'Patroni changes DCS once and rolls nodes in order for max_connections=$limit',
      () async {
        final requests = <String>[];
        final json = <String, dynamic>{'loop_wait': 1};
        final servers = <HttpServer>[];
        addTearDown(() async {
          for (final server in servers) {
            await server.close(force: true);
          }
        });
        for (final name in ['a', 'b']) {
          final role = name == 'a' ? 'primary' : 'replica';
          var boot = DateTime.utc(2025);
          var starting = false;
          var streaming = true;
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          servers.add(server);
          server.listen((request) async {
            final response = request.response;
            final path = request.uri.path;
            final method = request.method;
            requests.add('$name $method $path');
            final body = await utf8.decoder.bind(request).join();
            switch (path) {
              case '/patroni':
              case '/primary':
              case '/replica':
                if (path == '/replica') {
                  expect(
                    request.uri.queryParameters['replication_state'],
                    'streaming',
                  );
                  if (!streaming) {
                    response.statusCode = 503;
                    streaming = true;
                  }
                }
                response.write(
                  jsonEncode({
                    'database_system_identifier': '1234',
                    'role': role,
                    'postmaster_start_time': boot.toIso8601String(),
                    'state': starting ? 'starting' : 'running',
                    'patroni': {'scope': 'test', 'name': name},
                  }),
                );
                starting = false;
              case '/cluster':
                response.write(
                  jsonEncode({
                    'members': [
                      {'name': 'a', 'role': 'leader'},
                      {'name': 'b', 'role': 'replica'},
                    ],
                  }),
                );
              case '/config':
                if (method == 'PATCH') {
                  json.addAll(jsonDecode(body) as Map<String, dynamic>);
                }
                response.write(jsonEncode(json));
              case '/restart':
                if ((jsonDecode(body) as Map)['role'] != role) {
                  response.statusCode = 409;
                }
                boot = boot.add(const Duration(hours: 1));
                starting = true;
                streaming = false;
                response.write('restarted');
              default:
                response.statusCode = 404;
            }
            await response.close();
          });
        }
        final options = RestartOptions(
          RestartMode.patroni,
          endpoints: [
            for (final server in servers) 'http://127.0.0.1:${server.port}',
          ],
        );
        final client = Patroni(options, delay: (_) async {});
        final plan = const TuneServer()(
          Engine.postgres,
          ServerProfile(connections: limit),
          snapshot: example(),
          excluded: {Setting.work, Setting.shared},
        );
        final prepared = await client.prepare(
          FakeSession().identity,
          plan,
          (_) {},
        );
        expect(requests.any((s) => s.contains('POST')), isFalse);
        await prepared.configure!();
        await prepared.restart();
        expect(json['postgresql'], {
          'parameters': {'max_connections': limit},
        });
        expect(requests.where((s) => s.contains('PATCH')), ['a PATCH /config']);
        expect(
          requests.where((s) => s.contains('POST')),
          limit > 100
              ? ['b POST /restart', 'a POST /restart']
              : ['a POST /restart', 'b POST /restart'],
        );
        expect(requests.where((s) => s == 'b GET /replica'), hasLength(4));
      },
    );
  }
}
