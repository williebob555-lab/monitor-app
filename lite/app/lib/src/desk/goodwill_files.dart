import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Goodwill scrapes through the shared folder (lite/FORMAT.md, "Goodwill
/// scrapes"). The worker on the always-on server (tools/goodwill-scraper,
/// goodwill_worker.py) answers; no device needs SSH for this.
class GoodwillFiles {
  GoodwillFiles(String folder) : dir = '$folder/goodwill';
  final String dir;

  /// A status older than this means the worker is off or not syncing.
  static const stale = Duration(minutes: 5);

  /// Writes `requests/<id>.json` and returns the id.
  String request(String category, String pages, {required String from, DateTime? now}) {
    final r = Random.secure();
    final id = List.generate(12, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    _write(File('$dir/requests/$id.json'), {'id': id, 'category': category, 'pages': pages, 'from': from, 't': t});
    return id;
  }

  /// The worker's answer to [id], or null while there is none.
  Map<String, Object?>? answer(String id) => _read(File('$dir/answers/$id.json'));

  /// The worker's heartbeat and what it is doing (`status.json`).
  Map<String, Object?>? status() => _read(File('$dir/status.json'));

  /// How long ago the worker last wrote its status, or null if never.
  Duration? statusAge({DateTime? now}) {
    final t = status()?['t'];
    if (t is! num) return null;
    return (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(t.toInt() * 1000));
  }

  /// The newest result set: (file name, its JSON text), or null if none yet.
  /// Pass [name] to read one result set by its file name.
  (String, String)? latest({String? name}) {
    final d = Directory('$dir/results');
    if (!d.existsSync()) return null;
    File? f;
    if (name != null) {
      if (!RegExp(r'^[a-z0-9-]+-\d{8}-\d{6}\.json$').hasMatch(name)) return null;
      f = File('${d.path}/$name');
      if (!f.existsSync()) return null;
    } else {
      // Names end in -YYYYMMDD-HHMMSS: newest by that stamp, not by mtime
      // (Syncthing sets mtimes as it copies).
      String stamp(File x) => x.uri.pathSegments.last.replaceFirst(RegExp(r'^.*-(\d{8}-\d{6})\.json$'), r'$1');
      final all = d.listSync().whereType<File>().where((x) => RegExp(r'^[a-z0-9-]+-\d{8}-\d{6}\.json$').hasMatch(x.uri.pathSegments.last)).toList()
        ..sort((a, b) => stamp(b).compareTo(stamp(a)));
      if (all.isEmpty) return null;
      f = all.first;
    }
    return (f.uri.pathSegments.last, f.readAsStringSync());
  }

  static Map<String, Object?>? _read(File f) {
    try {
      if (!f.existsSync()) return null;
      final j = jsonDecode(f.readAsStringSync());
      return j is Map ? j.cast<String, Object?>() : null;
    } catch (_) {
      return null; // half-synced: try again next time
    }
  }

  static void _write(File f, Map<String, Object?> j) {
    f.parent.createSync(recursive: true);
    final tmp = File('${f.parent.path}/.${f.uri.pathSegments.last}.tmp');
    tmp.writeAsStringSync(jsonEncode(j));
    tmp.renameSync(f.path);
  }
}
