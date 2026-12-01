import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../report.dart';
import '../topology.dart';

/// Docker containers on this host, as attached things grouped by Compose
/// project: host -> project -> container.
///
/// Read-only. It talks to Docker through DOCKER_HOST=tcp://127.0.0.1:2375,
/// meant to be a socket proxy that allows only GET on /containers (see
/// packaging/docker/compose.yaml), or else /var/run/docker.sock if this
/// program was given it. It only lists, inspects nothing it can't read, and
/// asks each running container for one stats sample. The sample is
/// one-shot (no 1-2 s wait for Docker's second reading); CPU is the change
/// since this collector's previous sample of the same container.
class Containers {
  List<Report> _last = const [];

  /// Previous (container CPU, system CPU) totals, by container id.
  final _cpuPrev = <String, (num, num)>{};
  DateTime? _at;

  /// Web addresses containers served while running, by container id, so a
  /// stopped web service (which publishes no ports) still gets a warning.
  final _served = <String, String>{};
  final _pihole = PiHole();

  Future<List<Report>> collect(String hostId, String? machine, String? hostIp, DateTime now, int next) async {
    if (!Platform.isLinux) return const [];
    if (_at != null && now.difference(_at!) < const Duration(seconds: 55)) {
      return [for (final r in _last) _retime(r, now, next)];
    }
    _at = now;
    final list = await dockerGet('/containers/json?all=1');
    if (list is! List) return _last = const [];
    final byProject = <String, List<Report>>{};
    final ids = {for (final c in list.whereType<Map>()) '${c['Id']}'};
    _cpuPrev.removeWhere((k, _) => !ids.contains(k));
    await Future.wait(list.whereType<Map>().map((c) async {
      final labels = (c['Labels'] as Map?)?.cast<String, Object?>() ?? const {};
      final project = '${labels['com.docker.compose.project'] ?? 'standalone'}';
      final name = ((c['Names'] as List?)?.firstOrNull as String? ?? '?').replaceFirst('/', '');
      final state = '${c['State'] ?? ''}';
      final status = '${c['Status'] ?? ''}';
      final health = RegExp(r'\((healthy|unhealthy|health: starting)\)').firstMatch(status)?.group(1);
      final pid = _projectId(hostId, project);
      final id = 'ctr-${_slug(hostId)}-${_slug(name)}';
      Map? stats;
      if (state == 'running') stats = await dockerGet('/containers/${c['Id']}/stats?stream=false&one-shot=true') as Map?;
      final cid = '${c['Id']}';
      final prev = _cpuPrev[cid];
      final cpu = cpuPercent(stats, prev);
      final tot = cpuTotals(stats);
      if (tot != null) {
        _cpuPrev[cid] = tot;
      } else {
        _cpuPrev.remove(cid);
      }
      final url = await _url(labels, c['Ports'] as List?, hostIp);
      // Service health: one request to its page, timed. Any HTTP answer
      // below 500 (a login redirect is fine) counts as up.
      final check = state == 'running' && url != null ? await httpCheck(url.$4) : null;
      if (url != null) _served[id] = url.$1;
      final wasServing = state != 'running' ? _served[id] : null;
      final level = state == 'restarting'
          ? 'fault'
          : state == 'exited' && (!status.startsWith('Exited (0)') || wasServing != null)
              ? 'warn'
              : null;
      final pihole = state == 'running' && url != null && '${c['Image'] ?? ''}'.contains('pihole') ? await _pihole.collect(url.$4, now) : const <Reading>[];
      final r = Report(
        id: id,
        name: '${labels['com.docker.compose.service'] ?? name}',
        kind: 'thing',
        time: now,
        machine: machine,
        nextSeconds: next,
        connected: true,
        node: NodeDecl(id: id, type: 'container', parent: pid),
        readings: [
          Reading(key: 'ct.state', label: 'State', value: state, group: 'Container', src: 'measured', level: level,
              note: wasServing != null ? 'was serving $wasServing' : null),
          Reading(key: 'ct.status', label: 'Docker says', value: status, group: 'Container', src: 'measured'),
          if (health != null)
            Reading(key: 'ct.health', label: 'Health check', value: health, group: 'Container', src: 'measured', level: health == 'unhealthy' ? 'fault' : null),
          Reading(key: 'ct.cpu', label: 'CPU', value: cpu, unit: '%', group: 'Container', src: cpu == null ? 'unknown' : 'measured',
              note: cpu == null ? (state != 'running' ? 'not running' : tot != null && prev == null ? 'first sample; shown from the next scan' : 'Docker gave no sample') : null),
          Reading(key: 'ct.mem', label: 'Memory', value: _mem(stats), unit: 'MB', group: 'Container', src: _mem(stats) == null ? 'unknown' : 'measured',
              note: _mem(stats) == null ? (state == 'running' ? 'Docker gave no sample' : 'not running') : null),
          Reading(key: 'ct.image', label: 'Image', value: '${c['Image'] ?? '?'}', group: 'Container', src: 'declared'),
          Reading(key: 'ct.name', label: 'Container', value: name, group: 'Container', src: 'declared'),
          if (url != null) Reading(key: 'ct.url', label: 'Open', value: url.$1, group: 'Interface', src: url.$2, note: url.$3),
          if (check != null) ...[
            Reading(key: 'ct.http', label: 'Page answers', value: check.$1 ?? 'no answer', group: 'Interface', src: 'measured',
                level: check.$1 == null || check.$1! >= 500 ? 'warn' : null),
            if (check.$1 != null) Reading(key: 'ct.httpMs', label: 'Answer time', value: check.$2, unit: 'ms', group: 'Interface', src: 'measured'),
          ],
          ...pihole,
        ],
      );
      (byProject[project] ??= []).add(r);
    }));
    final out = <Report>[];
    for (final e in byProject.entries) {
      final cs = e.value..sort((a, b) => a.name.compareTo(b.name));
      final running = cs.where((c) => c.readings.first.value == 'running').length;
      final bad = [
        for (final c in cs)
          for (final x in c.readings)
            if (x.level != null) '${c.name}: ${x.value}',
      ];
      final pid = _projectId(hostId, e.key);
      out.add(Report(
        id: pid,
        name: e.key,
        kind: 'thing',
        time: now,
        machine: machine,
        nextSeconds: next,
        connected: true,
        node: NodeDecl(id: pid, type: 'compose-project', parent: hostId, children: [for (final c in cs) c.id], links: [
          NodeLink(to: hostId, via: 'docker', dir: 'both', detail: 'Docker on this host'),
        ]),
        readings: [
          if (bad.isNotEmpty) Reading(key: 'cp.problems', label: 'Needs a look', value: bad.join(', '), group: 'Project', src: 'measured', level: 'fault'),
          Reading(key: 'cp.running', label: 'Running', value: '$running of ${cs.length}', group: 'Project', src: 'measured',
              level: running < cs.length ? 'warn' : null),
        ],
      ));
      out.addAll(cs);
    }
    return _last = out;
  }

  static String _slug(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
  static String _projectId(String host, String project) => 'compose-${_slug(host)}-${_slug(project)}';

  static Report _retime(Report r, DateTime now, int next) => Report.tryParse({...r.toJson(), 't': now.millisecondsSinceEpoch ~/ 1000, 'next': next}) ?? r;

  /// (container CPU, system CPU) totals from one stats sample.
  static (num, num)? cpuTotals(Map? s) {
    try {
      final cpu = s!['cpu_stats'] as Map;
      final t = cpu['cpu_usage']['total_usage'] as num, sys = cpu['system_cpu_usage'] as num;
      return sys > 0 ? (t, sys) : null;
    } catch (_) {
      return null;
    }
  }

  /// CPU % from a sample: against Docker's own previous reading when it
  /// gave one (older daemons ignore one-shot), else against [prev].
  static double? cpuPercent(Map? s, (num, num)? prev) {
    try {
      final now = cpuTotals(s);
      if (now == null) return null;
      final before = cpuTotals({'cpu_stats': s!['precpu_stats']}) ?? prev;
      if (before == null) return null;
      final d = now.$1 - before.$1, sys = now.$2 - before.$2;
      final n = ((s['cpu_stats'] as Map)['online_cpus'] as num?) ?? 1;
      if (sys <= 0 || d < 0) return null;
      return double.parse((d / sys * n * 100).toStringAsFixed(1));
    } catch (_) {
      return null;
    }
  }

  static double? _mem(Map? s) {
    try {
      final m = s!['memory_stats'] as Map;
      final cache = ((m['stats'] as Map?)?['inactive_file'] as num?) ?? 0;
      return double.parse((((m['usage'] as num) - cache) / (1024 * 1024)).toStringAsFixed(1));
    } catch (_) {
      return null;
    }
  }

  /// The container's web interface: a monitor.url label wins; otherwise its
  /// first published TCP port, but only if something answers on it here.
  /// Returns (url, src, note, url to check from this host).
  static Future<(String, String, String?, String)?> _url(Map<String, Object?> labels, List? ports, String? hostIp) async {
    final own = labels['monitor.url'];
    if (own is String && own.startsWith(RegExp('https?://'))) return (own, 'declared', 'from its monitor.url label', own);
    final candidates = [
      for (final p in ports ?? const [])
        if (p is Map && p['Type'] == 'tcp' && p['PublicPort'] is int && !_notWeb.contains(p['PrivatePort']) && !('${p['IP'] ?? ''}'.contains(':') && p['IP'] != '::')) p,
    ]..sort((a, b) => _webRank(a['PrivatePort']).compareTo(_webRank(b['PrivatePort'])));
    final tried = <int>{};
    for (final p in candidates) {
      final ip = '${p['IP'] ?? ''}';
      final port = p['PublicPort'] as int;
      if (!tried.add(port)) continue;
      final local = ip == '0.0.0.0' || ip == '::' || ip.isEmpty ? '127.0.0.1' : ip;
      final tls = const {443, 8443, 9443}.contains(p['PrivatePort']);
      // Only a port that answers HTTP is a page to open (Pi-hole also
      // publishes DNS on 53, which answers TCP but is no web page).
      if (!await speaksHttp(local, port, tls: tls)) continue;
      final where = ip == '0.0.0.0' || ip == '::' || ip.isEmpty ? (hostIp ?? local) : ip;
      final scheme = tls ? 'https' : 'http';
      return ('$scheme://$where:$port', 'measured', 'port $port answers HTTP on this host', '$scheme://$local:$port');
    }
    return null;
  }

  /// Ports that are never a web page.
  static const _notWeb = {22, 25, 53, 110, 143, 993, 995, 1883, 2375, 3306, 5432, 6379, 22000, 21027, 27017};

  static int _webRank(Object? port) => switch (port) { 80 || 443 => 0, 8080 || 8443 || 3000 || 8000 || 8384 || 9443 => 1, _ => 2 };

  /// True when [host]:[port] answers an HTTP request with an HTTP response.
  static Future<bool> speaksHttp(String host, int port, {bool tls = false, Duration timeout = const Duration(milliseconds: 800)}) async {
    Socket? s;
    try {
      s = tls
          ? await SecureSocket.connect(host, port, timeout: timeout, onBadCertificate: (_) => true)
          : await Socket.connect(host, port, timeout: timeout);
      s.write('HEAD / HTTP/1.0\r\nHost: $host\r\n\r\n');
      final first = await s.first.timeout(timeout);
      return ascii.decode(first.take(5).toList(), allowInvalid: true) == 'HTTP/';
    } catch (_) {
      return false;
    } finally {
      s?.destroy();
    }
  }

  /// HEAD [url] once: (HTTP status or null when nothing answered, ms).
  static Future<(int?, int)> httpCheck(String url, {Duration timeout = const Duration(seconds: 3)}) async {
    final sw = Stopwatch()..start();
    final res = await httpRequest(url, method: 'HEAD', timeout: timeout);
    return (res?.$1, sw.elapsedMilliseconds);
  }

  /// One small HTTP/1.0 request (self-signed certificates allowed: these are
  /// this host's own services). Returns (status, body) or null.
  static Future<(int, String)?> httpRequest(String url,
      {String method = 'GET', Map<String, String> headers = const {}, String? body, Duration timeout = const Duration(seconds: 3)}) async {
    Socket? s;
    try {
      final u = Uri.parse(url);
      final tls = u.scheme == 'https';
      final port = u.hasPort ? u.port : (tls ? 443 : 80);
      s = tls
          ? await SecureSocket.connect(u.host, port, timeout: timeout, onBadCertificate: (_) => true)
          : await Socket.connect(u.host, port, timeout: timeout);
      final b = body == null ? null : utf8.encode(body);
      final req = StringBuffer('$method ${u.path.isEmpty ? '/' : u.path}${u.hasQuery ? '?${u.query}' : ''} HTTP/1.0\r\nHost: ${u.host}\r\n');
      headers.forEach((k, v) => req.write('$k: $v\r\n'));
      if (b != null) req.write('Content-Type: application/json\r\nContent-Length: ${b.length}\r\n');
      req.write('\r\n');
      s.write(req);
      if (b != null) s.add(b);
      await s.flush();
      final raw = <int>[];
      await for (final chunk in s.timeout(timeout)) {
        raw.addAll(chunk);
        if (raw.length > 256 * 1024) break;
        if (method == 'HEAD' && ascii.decode(raw, allowInvalid: true).contains('\r\n\r\n')) break;
      }
      final text = utf8.decode(raw, allowMalformed: true);
      final m = RegExp(r'^HTTP/\d(?:\.\d)? (\d{3})').firstMatch(text);
      if (m == null) return null;
      final cut = text.indexOf('\r\n\r\n');
      return (int.parse(m.group(1)!), cut < 0 ? '' : text.substring(cut + 4));
    } catch (_) {
      return null;
    } finally {
      s?.destroy();
    }
  }

  /// One GET against the Docker API: proxy over TCP, or the socket.
  static Future<Object?> dockerGet(String path) async {
    Socket? sock;
    try {
      final env = Platform.environment['DOCKER_HOST'] ?? '';
      if (env.startsWith('tcp://')) {
        final u = Uri.parse(env.replaceFirst('tcp://', 'http://'));
        sock = await Socket.connect(u.host, u.port, timeout: const Duration(seconds: 2));
      } else {
        const p = '/var/run/docker.sock';
        if (FileSystemEntity.typeSync(p) == FileSystemEntityType.notFound) return null;
        sock = await Socket.connect(InternetAddress(p, type: InternetAddressType.unix), 0).timeout(const Duration(seconds: 2));
      }
      sock.write('GET $path HTTP/1.0\r\nHost: docker\r\n\r\n');
      await sock.flush();
      final raw = await sock.cast<List<int>>().transform(utf8.decoder).join().timeout(const Duration(seconds: 5));
      final cut = raw.indexOf('\r\n\r\n');
      if (cut < 0 || !raw.substring(0, raw.indexOf('\r\n')).contains(' 200')) return null;
      return jsonDecode(raw.substring(cut + 4));
    } catch (_) {
      return null;
    } finally {
      sock?.destroy();
    }
  }
}

/// Pi-hole's own numbers through its local API (v6: /api/stats/summary).
///
/// v6 asks for a password unless none is set. The collector reads it from
/// MONITOR_PIHOLE_PASSWORD (or the file named by MONITOR_PIHOLE_PASSWORD_FILE),
/// never from the shared folder. One session is kept and reused; numbers are
/// fetched at most every 5 minutes.
class PiHole {
  String? _sid;
  DateTime? _at;
  List<Reading> _last = const [];

  static String? password() {
    final env = Platform.environment;
    final f = env['MONITOR_PIHOLE_PASSWORD_FILE'];
    if (f != null && f.isNotEmpty) {
      try {
        return File(f).readAsStringSync().trim();
      } catch (_) {}
    }
    final p = env['MONITOR_PIHOLE_PASSWORD'];
    return p == null || p.isEmpty ? null : p;
  }

  Future<List<Reading>> collect(String base, DateTime now) async {
    if (_at != null && now.difference(_at!) < const Duration(minutes: 5)) return _last;
    _at = now;
    final root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    Future<(int, String)?> summary() =>
        Containers.httpRequest('$root/api/stats/summary', headers: {if (_sid != null) 'X-FTL-SID': _sid!});
    var res = await summary();
    if (res != null && res.$1 == 401) {
      final pw = password();
      if (pw == null) {
        return _last = [
          Reading(key: 'ph.api', label: 'Pi-hole numbers', value: 'needs its password', group: 'Pi-hole', src: 'unknown',
              note: 'set MONITOR_PIHOLE_PASSWORD (an app password from Pi-hole settings) for the collector'),
        ];
      }
      final auth = await Containers.httpRequest('$root/api/auth', method: 'POST', body: jsonEncode({'password': pw}));
      try {
        _sid = ((jsonDecode(auth!.$2) as Map)['session'] as Map)['sid'] as String?;
      } catch (_) {
        _sid = null;
      }
      if (_sid == null) {
        return _last = [
          Reading(key: 'ph.api', label: 'Pi-hole numbers', value: 'password refused', group: 'Pi-hole', src: 'measured', level: 'warn'),
        ];
      }
      res = await summary();
    }
    return _last = parseSummary(res?.$1 == 200 ? res!.$2 : null, now);
  }

  /// Readings from a /api/stats/summary body.
  static List<Reading> parseSummary(String? body, DateTime now) {
    Map? j;
    try {
      j = body == null ? null : jsonDecode(body) as Map?;
    } catch (_) {}
    final q = j?['queries'] as Map?;
    if (q == null) {
      return [Reading(key: 'ph.api', label: 'Pi-hole numbers', value: 'no answer', group: 'Pi-hole', src: 'measured', level: 'warn')];
    }
    final g = j!['gravity'] as Map?;
    final last = g?['last_update'] as num?;
    final ageDays = last == null || last <= 0 ? null : now.difference(DateTime.fromMillisecondsSinceEpoch(last.toInt() * 1000)).inHours / 24;
    final pct = q['percent_blocked'] as num?;
    return [
      Reading(key: 'ph.queries', label: 'Queries today', value: q['total'] ?? 0, group: 'Pi-hole', src: 'measured'),
      Reading(key: 'ph.blocked', label: 'Blocked today', value: q['blocked'] ?? 0, group: 'Pi-hole', src: 'measured'),
      if (pct != null) Reading(key: 'ph.blockedPct', label: 'Blocked', value: double.parse(pct.toStringAsFixed(1)), unit: '%', group: 'Pi-hole', src: 'measured'),
      if (g?['domains_being_blocked'] != null)
        Reading(key: 'ph.domains', label: 'Domains on blocklists', value: g!['domains_being_blocked'], group: 'Pi-hole', src: 'measured'),
      if (ageDays != null)
        Reading(key: 'ph.gravityAge', label: 'Blocklists updated', value: double.parse(ageDays.toStringAsFixed(1)), unit: 'days ago',
            group: 'Pi-hole', src: 'measured', level: ageDays > 14 ? 'warn' : null),
    ];
  }
}
