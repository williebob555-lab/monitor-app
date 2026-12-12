import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../state.dart';
import '../theme.dart';
import 'pixels.dart';
import 'scene.dart';
import 'up_close.dart';

/// The VCR replay of the room (Wilson 2026-12-06: "full-screen TV-replay
/// effect, objects tappable for data at that time, timeline scrub animates
/// the effect"): the room as every device's history says it was at one
/// past moment, behind scanlines, with a tape counter and a timeline.

/// The room at [t]: each device's and thing's history line nearest it
/// ([linesAt]), and the alerts that had fired about each in the 6 hours
/// before.
class ReplayFrame {
  ReplayFrame(this.t, this.lines, this.notes);
  final DateTime t;
  final Map<String, Map<String, Object?>> lines;
  final Map<String, List<String>> notes;

  static ReplayFrame load(String root, DateTime t, {DateTime? now}) {
    final lines = linesAt(root, t, now: now);
    final notes = <String, List<(num, String)>>{};
    final from = t.subtract(const Duration(hours: 6)).millisecondsSinceEpoch / 1000;
    final to = t.millisecondsSinceEpoch / 1000;
    try {
      final dir = Directory(RuleSet.dir(root));
      for (final d in dir.existsSync() ? dir.listSync().whereType<Directory>() : const <Directory>[]) {
        final rule = d.uri.pathSegments.where((x) => x.isNotEmpty).last;
        for (final line in firedLines(root, rule)) {
          final at = line['t'], subject = line['subject'];
          if (at is! num || subject is! String || at < from || at > to) continue;
          final words = line['notify'] ?? line['why'] ?? line['name'];
          if (words is String) (notes[subject] ??= []).add((at, words));
        }
      }
    } catch (_) {
      // A half-synced alert log: no notes in this frame.
    }
    return ReplayFrame(t, lines, {
      for (final MapEntry(:key, :value) in notes.entries) key: [for (final (_, w) in value..sort((a, b) => b.$1.compareTo(a.$1))) w],
    });
  }

  /// Whether [id] wrote history then (a device up, a container running).
  bool up(String id) => lines.containsKey(id);

  /// Reading [key] of [id] then, by the room's keys ("cpu.pct",
  /// "ups.charge"); null when it wasn't written.
  Object? value(String id, String key) {
    final l = lines[id];
    if (l == null) return null;
    return switch (key) {
      'cpu.pct' => l['cpu'],
      'mem.pct' => l['mem'],
      'disk.pct' => l['disk'],
      'net.rxBps' => l['rx'],
      'net.txBps' => l['tx'],
      'battery.pct' => l['b'],
      'battery.charging' => switch (l['c']) { 1 => true, 0 => false, _ => null },
      'ups.onBattery' => switch (l['ups.onBattery']) { 1 => true, 0 => false, _ => null },
      'ups.status' => switch (l['ups.onBattery']) { 1 => 'battery', 0 => 'mains', _ => null },
      'ct.state' => 'running',
      _ => l[key],
    };
  }

  /// How it was then: up and fine, on battery (warn), or not writing.
  Level? level(String id, {required bool known}) {
    if (!up(id)) return known ? Level.inactive : null;
    if (value(id, 'ups.onBattery') == true) return Level.warn;
    if (notes[id]?.isNotEmpty == true) return Level.warn;
    return Level.ok;
  }

  /// The readout up close at that moment.
  List<Readout> readouts(String id) {
    final l = lines[id];
    if (l == null) return const [Readout('THEN', 'NOT WRITING', level: Level.inactive)];
    String n(Object? v, {int digits = 0}) => v is num ? v.toStringAsFixed(digits) : '$v';
    String rate(Object? v) {
      if (v is! num) return '$v';
      if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(1)} MB/S';
      if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(0)} KB/S';
      return '${v.round()} B/S';
    }

    return [
      if (l['ups.onBattery'] case final b?) Readout('POWER', b == 1 ? 'BATTERY' : 'MAINS', level: b == 1 ? Level.warn : Level.ok),
      if (l['ups.charge'] case final c?) Readout('CHARGE', '${n(c)}%', level: c is num && c < 35 ? Level.warn : Level.ok),
      if (l['ups.load'] case final c?) Readout('LOAD', '${n(c)}%'),
      if (l['cpu'] case final c?) Readout('CPU', '${n(c)}%', level: c is num && c >= 85 ? Level.warn : Level.ok),
      if (l['mem'] case final c?) Readout('MEMORY', '${n(c)}%', level: c is num && c >= 90 ? Level.warn : Level.ok),
      if (l['disk'] case final c?) Readout('DISK', '${n(c)}%', level: c is num && c >= 90 ? Level.warn : Level.ok),
      if (l['temp.cpu'] case final c?) Readout('CPU TEMP', '${n(c)} °C', level: c is num && c >= 85 ? Level.warn : Level.ok),
      if (l['rx'] case final c?) Readout('IN', rate(c)),
      if (l['tx'] case final c?) Readout('OUT', rate(c)),
      if (l['b'] case final c?) Readout('BATTERY', '${n(c)}%${l['c'] == 1 ? ' CHARGING' : ''}', level: c is num && c < 15 ? Level.warn : Level.ok),
      if (l['ct.cpu'] case final c?) Readout('CPU', '${n(c, digits: 1)}%'),
      if (l['ct.mem'] case final c?) Readout('MEMORY', '${n(c)} MB'),
    ].take(6).toList();
  }

  /// The room's live view, as it was: what the scene draws with.
  RoomLive live(AppState st, List<String> Function(String id) services) => RoomLive(
        root: st.folder.exists ? st.folder.root : null,
        level: (id) => level(id, known: st.statusOf(id) != null),
        name: (id) => st.names[id]?.replaceFirst(RegExp(r'^wc-'), ''),
        value: value,
        services: (id) => [for (final s in services(id)) if (up(s)) s],
        notes: (id) => notes[id] ?? const [],
      );
}

/// "TUE 14:32" for a replay moment, in local time.
String tapeTime(DateTime t) {
  final l = t.toLocal();
  const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  String two(int v) => v.toString().padLeft(2, '0');
  return '${days[l.weekday - 1]} ${l.day} ${two(l.hour)}:${two(l.minute)}';
}

/// The TV in front of the room while replaying: scanlines over
/// everything, a slow roll, and while the tape is wound (the timeline
/// dragged) tracking bands that tear rows sideways, harder the faster it
/// winds. [wind] is how fast, -1 (rewinding hard) to 1; [phase] runs on.
class ReplayScreen extends CustomPainter {
  ReplayScreen(this.tape, {required this.dpr}) : super(repaint: tape);
  final ValueListenable<(double, double)> tape;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final (wind, phase) = tape.value;
    // Scanlines: every third screen row darkened, one row thick.
    final row = 3.0 / dpr * 2;
    final dark = Paint()..color = const Color(0x38000000);
    for (var y = 0.0; y < size.height; y += row) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, row / 3), dark);
    }
    // A faint brighter band rolling down, as on a real set.
    final roll = (phase * 0.08 % 1) * (size.height + 120) - 60;
    canvas.drawRect(Rect.fromLTWH(0, roll, size.width, 60), Paint()..color = const Color(0x0cffffff));
    // Tracking: bands of noise and torn rows while the tape winds.
    final w = wind.abs().clamp(0.0, 1.0);
    if (w > 0.02) {
      final r = math.Random((phase * 30).floor());
      final bands = 2 + (w * 6).round();
      for (var i = 0; i < bands; i++) {
        final y = (r.nextDouble() * size.height + phase * 400 * wind.sign) % size.height;
        final h = 6 + r.nextDouble() * 34 * w;
        for (var x = 0.0; x < size.width; x += 4) {
          if (r.nextDouble() < 0.7) {
            final g = (150 + r.nextInt(100));
            canvas.drawRect(Rect.fromLTWH(x + r.nextDouble() * 3, y + r.nextDouble() * h, 3, 2), Paint()..color = Color.fromARGB((90 * w + 40).round(), g, g, g));
          }
        }
        canvas.drawRect(Rect.fromLTWH(0, y, size.width, h), Paint()..color = Color.fromARGB((60 * w).round(), 255, 255, 255));
      }
      // The head-switching noise along the bottom of the picture.
      final foot = size.height * 0.92;
      for (var x = 0.0; x < size.width; x += 3) {
        final g = 120 + r.nextInt(130);
        canvas.drawRect(Rect.fromLTWH(x, foot + r.nextDouble() * size.height * 0.06, 3, 2), Paint()..color = Color.fromARGB((160 * w).round(), g, g, g));
      }
    }
    // The edges of the tube, darker.
    const fade = 70.0;
    const shade = [Color(0x55000000), Color(0x00000000)];
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, fade), Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: shade).createShader(Rect.fromLTWH(0, 0, size.width, fade)));
    canvas.drawRect(Rect.fromLTWH(0, size.height - fade, size.width, fade), Paint()..shader = const LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: shade).createShader(Rect.fromLTWH(0, size.height - fade, size.width, fade)));
    canvas.drawRect(Rect.fromLTWH(0, 0, fade, size.height), Paint()..shader = const LinearGradient(colors: shade).createShader(Rect.fromLTWH(0, 0, fade, size.height)));
    canvas.drawRect(Rect.fromLTWH(size.width - fade, 0, fade, size.height), Paint()..shader = const LinearGradient(begin: Alignment.centerRight, end: Alignment.centerLeft, colors: shade).createShader(Rect.fromLTWH(size.width - fade, 0, fade, size.height)));
  }

  @override
  bool shouldRepaint(ReplayScreen old) => old.tape != tape || old.dpr != dpr;
}

/// The tape counter: ▶ PLAY / ◀◀ / ▶▶ and the moment, VCR green on black.
class TapeCounter extends StatelessWidget {
  const TapeCounter({super.key, required this.t, required this.wind, this.coarse = false});
  final DateTime t;
  final double wind;
  final bool coarse;

  @override
  Widget build(BuildContext context) {
    final mode = wind < -0.02 ? '◀◀ REW' : wind > 0.02 ? '▶▶ FF' : '▶ PLAY';
    final style = pixelTitle.copyWith(color: px('lime', 4), fontSize: 18, shadows: const [Shadow(color: Color(0xff000000), offset: Offset(2, 2))]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(mode, key: const ValueKey('tape-mode'), style: style),
      Text(tapeTime(t), key: const ValueKey('tape-time'), style: style),
      if (coarse) Text('HOURLY', style: style.copyWith(fontSize: 12)),
    ]);
  }
}

/// The timeline under the replay: from [start] to now, a mark for each
/// hour (taller at midnight), and the moment shown as a playhead you drag.
/// [onWind] reports the moment and how fast it is being wound, -1 to 1.
class ReplayTimeline extends StatelessWidget {
  const ReplayTimeline({super.key, required this.start, required this.end, required this.t, required this.onWind, required this.onRest, this.outages = const []});
  final DateTime start, end, t;
  final void Function(DateTime t, double wind) onWind;
  final VoidCallback onRest;

  /// Times something went down or onto battery: red ticks on the tape.
  final List<DateTime> outages;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final span = end.difference(start).inSeconds.toDouble();
      double xOf(DateTime d) => span <= 0 ? 0 : (d.difference(start).inSeconds / span).clamp(0.0, 1.0) * box.maxWidth;
      DateTime atX(double x) => start.add(Duration(seconds: (span * (x / box.maxWidth).clamp(0.0, 1.0)).round()));
      var last = (0.0, DateTime.now());
      void move(double x) {
        final now = DateTime.now();
        final dt = now.difference(last.$2).inMilliseconds.clamp(8, 400);
        final speed = ((x - last.$1) / dt / 1.5).clamp(-1.0, 1.0);
        last = (x, now);
        onWind(atX(x), speed);
      }

      return GestureDetector(
        key: const ValueKey('replay-timeline'),
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) {
          last = (d.localPosition.dx, DateTime.now());
          onWind(atX(d.localPosition.dx), 0);
        },
        onHorizontalDragUpdate: (d) => move(d.localPosition.dx),
        onHorizontalDragEnd: (_) => onRest(),
        onTapUp: (d) {
          onWind(atX(d.localPosition.dx), 0);
          onRest();
        },
        child: CustomPaint(
          size: Size(box.maxWidth, 44),
          painter: _Tape(start: start, end: end, t: t, xOf: xOf, outages: outages),
        ),
      );
    });
  }
}

class _Tape extends CustomPainter {
  _Tape({required this.start, required this.end, required this.t, required this.xOf, required this.outages});
  final DateTime start, end, t;
  final double Function(DateTime) xOf;
  final List<DateTime> outages;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xdd0b0d12));
    canvas.drawRect(Rect.fromLTWH(0, size.height - 14, size.width, 2), Paint()..color = px('grey', 5));
    final tick = Paint()..color = px('grey', 7);
    final local = start.toLocal();
    var h = DateTime(local.year, local.month, local.day, local.hour + 1);
    final hours = end.difference(start).inHours;
    final every = hours > 72 ? 6 : (hours > 24 ? 3 : 1);
    while (h.isBefore(end.toLocal())) {
      final x = xOf(h.toUtc()).roundToDouble();
      final midnight = h.hour == 0;
      if (midnight || h.hour % every == 0) canvas.drawRect(Rect.fromLTWH(x, size.height - (midnight ? 26 : 19), 2, midnight ? 14 : 6), tick);
      h = h.add(const Duration(hours: 1));
    }
    final red = Paint()..color = px('red', 3);
    for (final o in outages) {
      canvas.drawRect(Rect.fromLTWH(xOf(o).roundToDouble(), size.height - 30, 2, 18), red);
    }
    final x = xOf(t).roundToDouble();
    final head = Paint()..color = px('lime', 4);
    canvas.drawRect(Rect.fromLTWH(x - 1, 4, 3, size.height - 8), head);
    canvas.drawPath(Path()..moveTo(x - 6, 4)..lineTo(x + 7, 4)..lineTo(x + 0.5, 11)..close(), head);
  }

  @override
  bool shouldRepaint(_Tape old) => old.t != t || old.start != start || old.end != end;
}
