import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';

/// What you have already seen to, per device (Wilson 2026-12-07: "any
/// kinds of statuses like that should go away when I address them").
/// A plain "Got it" up close puts a device's alert notes and its "!" away
/// until something new fires or it gets worse; a problem that clears goes
/// by itself.
///
/// Files, like everything else: `acks/<this device>.json` in the Monitor
/// folder, `{device id: {"t": seconds, "level": "fault"|"warn"}}`, one per
/// device so two never write the same file; read together, the newest
/// wins.
class Acks {
  Acks._();

  static String dir(String root) => '$root/acks';

  static (DateTime, String?, Map<String, (double, Level?)>)? _cache;

  /// Every device's newest "Got it": when, and the level it was at.
  static Map<String, (double, Level?)> all(String? root, {DateTime? now}) {
    if (root == null) return const {};
    final t = now ?? DateTime.now();
    final hit = _cache;
    if (hit != null && hit.$2 == root && t.difference(hit.$1) < const Duration(seconds: 10)) return hit.$3;
    final out = <String, (double, Level?)>{};
    try {
      final d = Directory(dir(root));
      for (final f in d.existsSync() ? d.listSync().whereType<File>() : const <File>[]) {
        if (!f.path.endsWith('.json')) continue;
        try {
          final j = jsonDecode(f.readAsStringSync());
          if (j is! Map) continue;
          for (final MapEntry(:key, :value) in j.entries) {
            if (key is! String || value is! Map || value['t'] is! num) continue;
            final at = (value['t'] as num).toDouble();
            if ((out[key]?.$1 ?? -1) >= at) continue;
            out[key] = (at, Level.values.where((l) => l.name == value['level']).firstOrNull);
          }
        } catch (_) {
          // A half-synced file: skip it this time.
        }
      }
    } catch (_) {}
    _cache = (t, root, out);
    return out;
  }

  /// Notes for [device] fired at [firedAt] (seconds) are put away.
  static bool noteSeen(String? root, String device, num firedAt) => (all(root)[device]?.$1 ?? -1) >= firedAt;

  /// [device]'s "!" at [level] is put away: seen at this level or worse.
  static bool levelSeen(String? root, String device, Level level) {
    final a = all(root)[device];
    if (a == null) return false;
    final seen = a.$2;
    return seen == level || (seen == Level.fault && level == Level.warn);
  }

  /// "Got it" for [devices] at their [levels], written as [host].
  static void add(String root, String host, Map<String, Level?> levels, {DateTime? now}) {
    final f = File('${dir(root)}/$host.json');
    Map<String, Object?> j = {};
    try {
      if (f.existsSync()) j = Map<String, Object?>.from(jsonDecode(f.readAsStringSync()) as Map);
    } catch (_) {}
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch / 1000;
    for (final MapEntry(:key, :value) in levels.entries) {
      j[key] = {'t': t, 'level': ?value?.name};
    }
    f.parent.createSync(recursive: true);
    // Whole or not at all: write beside it, then swap.
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(j));
    tmp.renameSync(f.path);
    _cache = null;
  }
}
