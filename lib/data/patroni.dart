import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/database.dart';
import '../domain/restart.dart';
import '../domain/server.dart';
import '../domain/tuning.dart';

typedef _Json = Map<String, dynamic>;

final class _Starting implements Exception {
  const _Starting();
}

typedef _Member = ({
  Uri url,
  String name,
  String scope,
  String role,
  DateTime boot,
  _Json status,
});

// Each base URL must be entered by the operator. Never send API credentials
// to advertised peers or redirect locations returned by an untrusted server.
class Patroni {
  Patroni(this.options, {this.delay = Future<void>.delayed});
  final RestartOptions options;
  final Future<void> Function(Duration) delay;
  static const _mismatch = OperationError(
    'Patroni не подтвердил состав кластера, роль или время запуска. Укажите прямые адреса всех узлов.',
  );
  static const _shared = {
    'max_connections',
    'max_worker_processes',
    'max_locks_per_transaction',
    'max_prepared_transactions',
    'max_wal_senders',
  };

  static Uri endpoint(String value) {
    final url = Uri.tryParse(value);
    if (url == null ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        (url.path.isNotEmpty && url.path != '/') ||
        !(url.scheme == 'https' ||
            (url.scheme == 'http' &&
                (url.host == 'localhost' ||
                    (InternetAddress.tryParse(url.host)?.isLoopback ??
                        false))))) {
      throw const OperationError(
        'Для Patroni укажите HTTPS-адреса без путей и паролей. HTTP доступен только на localhost.',
      );
    }
    return url.replace(path: '/');
  }

  Future<_Json> _request(
    Uri url,
    String path, {
    String method = 'GET',
    _Json? body,
    bool polling = false,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    Future<_Json> exchange() async {
      final request = await client.openUrl(method, url.resolve(path));
      request.followRedirects = false;
      if (options.apiUser.isNotEmpty) {
        final auth = base64Encode(
          utf8.encode('${options.apiUser}:${options.apiPassword}'),
        );
        request.headers.set(HttpHeaders.authorizationHeader, 'Basic $auth');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close();
      if (polling && method == 'GET' && response.statusCode == 503) {
        throw const _Starting();
      }
      if (response.statusCode != 200) {
        throw OperationError(
          'Patroni ${url.authority} $path вернул HTTP ${response.statusCode}.',
        );
      }
      if (method == 'POST') {
        await response.drain<void>();
        return {};
      }
      final data = jsonDecode(await response.transform(utf8.decoder).join());
      if (data is! _Json) throw _mismatch;
      return data;
    }

    try {
      return await exchange().timeout(
        Duration(seconds: method == 'POST' ? 120 : 15),
      );
    } on _Starting {
      rethrow;
    } on OperationError {
      rethrow;
    } catch (e) {
      if (polling &&
          method == 'GET' &&
          (e is SocketException || e is TimeoutException)) {
        throw const _Starting();
      }
      throw OperationError(
        'Не удалось подтвердить ответ Patroni ${url.authority} на $method $path. Проверьте TLS и доступ.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<_Member> _member(
    Uri url,
    String systemId, {
    bool polling = false,
  }) async {
    final data = await _request(url, '/patroni', polling: polling);
    final meta = data['patroni'];
    final boot = DateTime.tryParse('${data['postmaster_start_time']}')?.toUtc();
    final role = data['role'];
    if (meta is! _Json ||
        meta['scope'] is! String ||
        meta['name'] is! String ||
        data['database_system_identifier'].toString() != systemId ||
        data['pause'] == true ||
        data['cluster_unlocked'] == true ||
        (role != 'primary' && role != 'replica')) {
      throw _mismatch;
    }
    if (polling && const {'starting', 'restarting'}.contains(data['state'])) {
      throw const _Starting();
    }
    if (boot == null || data['state'] != 'running') throw _mismatch;
    return (
      url: url,
      name: meta['name'] as String,
      scope: meta['scope'] as String,
      role: role as String,
      boot: boot,
      status: data,
    );
  }

  Future<void> _health(_Member node, {bool polling = false}) async {
    await _request(
      node.url,
      node.role == 'primary'
          ? '/primary'
          : '/replica?replication_state=streaming',
      polling: polling,
    );
  }

  Future<void> _membership(_Member primary, List<_Member> members) async {
    final topology = await _request(primary.url, '/cluster');
    final nodes = topology['members'];
    if (nodes is! List ||
        nodes.length != members.length ||
        topology['pause'] == true) {
      throw _mismatch;
    }
    final remaining = members.map((m) => m.name).toSet();
    for (final node in nodes) {
      if (node is! _Json ||
          !remaining.remove(node['name']) ||
          (node['role'] == 'leader') != (node['name'] == primary.name)) {
        throw _mismatch;
      }
    }
  }

  bool _primaryFirst(List<_Member> nodes, TunePlan? plan) {
    final changes = <int>{};
    for (final change in plan?.changes ?? const <Recommendation>[]) {
      if (_shared.contains(change.setting.key)) {
        changes.add(change.raw.compareTo(change.current!));
      }
    }
    for (final node in nodes) {
      if (node.status['pending_restart'] != true) continue;
      final reasons = node.status['pending_restart_reason'];
      if (reasons is! _Json || reasons.isEmpty) throw _mismatch;
      for (final key in reasons.keys.where(_shared.contains)) {
        final entry = reasons[key];
        if (entry is! _Json) throw _mismatch;
        final old = int.tryParse('${entry['old_value']}');
        final value = int.tryParse('${entry['new_value']}');
        if (old == null || value == null) throw _mismatch;
        changes.add(value.compareTo(old));
      }
    }
    if (changes.contains(-1) && changes.contains(1)) {
      throw const OperationError(
        'Для Patroni разделите увеличение и уменьшение лимитов общей памяти на два плана.',
      );
    }
    return changes.contains(-1);
  }

  Future<PreparedRestart> prepare(
    Instance instance,
    TunePlan? plan,
    Progress progress,
  ) async {
    final urls = options.endpoints.map(endpoint).toSet();
    if (urls.isEmpty || urls.length != options.endpoints.length) {
      throw _mismatch;
    }
    final nodes = [for (final url in urls) await _member(url, instance.id)];
    final leaders = nodes.where((node) => node.role == 'primary');
    if (leaders.length != 1) throw _mismatch;
    final primary = leaders.single;
    if (primary.boot != instance.started ||
        nodes.any((n) => n.scope != primary.scope)) {
      throw _mismatch;
    }
    await _membership(primary, nodes);
    for (final node in nodes) {
      await _health(node);
    }
    final primaryFirst = _primaryFirst(nodes, plan);
    final order = [
      if (primaryFirst) primary,
      ...nodes.where((n) => n.role == 'replica'),
      if (!primaryFirst) primary,
    ];
    final parameters = <String, Object>{
      for (final item in plan?.changes ?? const <Recommendation>[])
        item.setting.key: item.setting.memory ? '${item.value}MB' : item.value,
    };

    Future<void> configure() async {
      final config = await _request(primary.url, '/config');
      final loop = int.tryParse('${config['loop_wait']}') ?? 10;
      if (loop < 1 || loop > 300) throw _mismatch;
      await _request(
        primary.url,
        '/config',
        method: 'PATCH',
        body: {
          'postgresql': {'parameters': parameters},
        },
      );
      progress('Patroni распространяет настройки на ${nodes.length} узл.');
      await delay(Duration(seconds: loop + 1));
      final updated = await _request(primary.url, '/config');
      final pg = updated['postgresql'];
      final values = pg is _Json ? pg['parameters'] : null;
      if (values is! _Json ||
          parameters.entries.any(
            (e) => values[e.key].toString() != e.value.toString(),
          )) {
        throw const OperationError(
          'Patroni не подтвердил изменения /config. Проверьте DCS.',
        );
      }
    }

    Future<void> restart() async {
      for (final node in order) {
        progress('Patroni · ${node.name} · ${node.role}');
        await _membership(primary, nodes);
        final current = await _member(node.url, instance.id);
        if (current.name != node.name ||
            current.role != node.role ||
            current.scope != node.scope ||
            current.boot != node.boot) {
          throw _mismatch;
        }
        await _request(
          node.url,
          '/restart',
          method: 'POST',
          body: {'role': node.role, 'timeout': 90},
        );
        // No subsequent node is touched until this one has returned in its original role.
        for (var attempt = 0; ; attempt++) {
          if (attempt == 30) {
            throw OperationError('Patroni не подтвердил запуск ${node.name}.');
          }
          await delay(const Duration(seconds: 2));
          try {
            final live = await _member(node.url, instance.id, polling: true);
            if (live.name != node.name ||
                live.role != node.role ||
                live.scope != node.scope) {
              throw _mismatch;
            }
            if (live.boot.isAfter(node.boot) &&
                live.status['pending_restart'] != true) {
              await _health(node, polling: true);
              if (node.role == 'primary') {
                for (final replica in nodes.where((n) => n.role == 'replica')) {
                  await _health(replica, polling: true);
                }
              }
              break;
            }
          } on _Starting {
            // Retry only health reads. Never repeat PATCH or POST.
            continue;
          }
        }
      }
      await _membership(primary, nodes);
    }

    return PreparedRestart(restart, configure: plan == null ? null : configure);
  }
}
