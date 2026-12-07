import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'pixels.dart';
import 'scene.dart';

/// The living status signs on things in the room (Wilson 2026-12-01 and
/// 2026-12-06: "status ones are good"), each worked out from real
/// readings and still when there is nothing to say:
///
/// * `ups`: a battery gauge over a UPS, its charge in five cells; a bolt
///   while on mains, the top cell blinking amber while on battery.
/// * `jar`: a glass jar on a computer, filled as far as its disk is.
/// * `zzz`: Z's drifting up from a device that is asleep, away, or has
///   gone quiet (stale is not down: it is not smoke).
/// * `smoke`: puffs from a device in fault.
/// * `note`: a yellow sticky note for each alert that fired about it in
///   the last few hours (its words are on the readout up close).
///
/// Signs never act: tapping one is tapping the thing.
enum SignKind { ups, jar, zzz, smoke, note }

class Sign {
  const Sign(this.object, this.device, this.kind, {this.value, this.on = false, this.text, this.slot = 0});
  final RoomObject object;
  final String device;
  final SignKind kind;

  /// The UPS's charge or the disk's fullness, 0 to 100.
  final double? value;

  /// The UPS is on battery.
  final bool on;
  final String? text;

  /// Which unit of a rack it is about (0 for a lone thing), to spread a
  /// rack's signs out.
  final int slot;

  bool get moves => kind == SignKind.zzz || kind == SignKind.smoke || (kind == SignKind.ups && on);
}

double? _num(Object? v) => v is num ? v.toDouble() : null;

/// The signs [room] shows now. Posters speak for their containers
/// themselves, so they carry none.
List<Sign> signsIn(Room room, RoomLive live) {
  final out = <Sign>[];
  // One of each sign per device, on the thing that is the device (a
  // computer's tower, not the monitor and keyboard that show it).
  final seen = <String>{};
  for (final o in room.objects) {
    if (const {'poster', 'monitor', 'keyboard', 'mouse'}.contains(o.kind)) continue;
    final ids = o.kind == 'rack'
        ? [for (final s in o.slots) ?s.observes]
        : [?live.running(o.ids)];
    for (final (i, id) in ids.indexed) {
      final level = live.level(id);
      if (level == null || !seen.add(id)) continue;
      if (level == Level.inactive || live.staleFor(id) != null) {
        out.add(Sign(o, id, SignKind.zzz, slot: i));
        continue;
      }
      if (level == Level.fault) out.add(Sign(o, id, SignKind.smoke, slot: i));
      if (_num(live.value(id, 'ups.charge')) case final charge?) {
        out.add(Sign(o, id, SignKind.ups, value: charge.clamp(0, 100), on: live.value(id, 'ups.onBattery') == true, slot: i));
      }
      if (_num(live.value(id, 'disk.pct')) case final disk? when !const {'phone', 'tablet'}.contains(o.kind)) {
        out.add(Sign(o, id, SignKind.jar, value: disk.clamp(0, 100), slot: i));
      }
      for (final n in live.notes(id).take(2)) {
        out.add(Sign(o, id, SignKind.note, text: n, slot: i));
      }
    }
  }
  return out;
}

/// Paints [signs] on the art grid (one unit = [u] art px), [t] the
/// animation turn from 0 to 1. Called after the scene, centred canvas.
void paintSigns(Canvas c, Room room, RoomCamera cam, List<Sign> signs, double t, {double u = 2}) {
  // Per object, signs side by side over its top, a rack's per unit.
  final perObject = <RoomObject, int>{};
  for (final s in signs) {
    final n = perObject[s.object] = (perObject[s.object] ?? 0) + 1;
    final top = room.baseOf(s.object) + s.object.h;
    final (x, y, _) = cam.project((s.object.a, s.object.b, top));
    // Spread: +1, -1, +2, -2 ... steps of 16 units from the centre,
    // which stays clear for the floating "!".
    final k = n;
    final dx = (k.isOdd ? (k + 1) ~/ 2 : -(k ~/ 2)) * 16 * u;
    final ox = (x + dx + (s.slot * 3 * u)).roundToDouble(), oy = y.roundToDouble();
    switch (s.kind) {
      case SignKind.ups:
        _ups(c, ox, oy - 10 * u, u, s.value!, s.on, t);
      case SignKind.jar:
        _jar(c, ox, oy, u, s.value!);
      case SignKind.zzz:
        _zzz(c, ox, oy, u, t);
      case SignKind.smoke:
        _smoke(c, ox, oy, u, t);
      case SignKind.note:
        _note(c, ox, oy - 4 * u, u, s.text!.hashCode);
    }
  }
}

void _rect(Canvas c, double x, double y, double w, double h, Color colour) => c.drawRect(Rect.fromLTWH(x, y, w, h), fill(colour));

/// A battery on its side, 14 x 7 units, centred on ([x], [y]).
void _ups(Canvas c, double x, double y, double u, double charge, bool onBattery, double t) {
  final l = x - 7 * u, top = y - 3.5 * u;
  _rect(c, l - u, top - u, 16 * u, 9 * u, px('grey', 0)); // ink outline
  _rect(c, l, top, 14 * u, 7 * u, px('grey', 9));
  _rect(c, l + 14 * u, top + 2 * u, 1.5 * u, 3 * u, px('grey', 9)); // the nub
  _rect(c, l + u, top + u, 12 * u, 5 * u, px('grey', 1));
  final cells = (charge / 20).ceil().clamp(0, 5);
  final low = charge < 35;
  for (var i = 0; i < cells; i++) {
    final last = i == cells - 1;
    // On battery the last cell blinks: it is draining.
    if (onBattery && last && t < 0.5) continue;
    final colour = low ? px('red', 3) : onBattery ? px('amber', 3) : px('green', 3);
    _rect(c, l + u + i * 2.4 * u + 0.2 * u, top + u, 2 * u, 5 * u, colour);
  }
  if (!onBattery) {
    // A bolt over it: mains power.
    final bx = x - u, by = top - 6 * u;
    final bolt = px('amber', 4);
    _rect(c, bx + u, by, u, u, bolt);
    _rect(c, bx, by + u, 2 * u, u, bolt);
    _rect(c, bx - u, by + 2 * u, 3 * u, u, bolt);
    _rect(c, bx, by + 3 * u, u, u, bolt);
    _rect(c, bx - u, by + 4 * u, u, u, bolt);
  }
}

/// A glass jar standing at ([x], [y]), 9 x 12 units, filled to [pct].
void _jar(Canvas c, double x, double y, double u, double pct) {
  final l = x - 4.5 * u, top = y - 12 * u;
  _rect(c, l - u, top + u, 11 * u, 12 * u, px('grey', 0));
  _rect(c, l + u, top - u, 7 * u, 3 * u, px('grey', 0));
  _rect(c, l + 1.5 * u, top - 0.0, 6 * u, 2 * u, px('amber', 2)); // a screw lid
  _rect(c, l + 1.5 * u, top + 0.5 * u, 6 * u, 0.5 * u, px('amber', 3));
  _rect(c, l, top + 2 * u, 9 * u, 10 * u, px('grey', 8)); // glass
  _rect(c, l + u, top + 3 * u, 7 * u, 8 * u, px('grey', 2));
  final h = (8 * u * pct / 100).roundToDouble();
  final colour = pct >= 95 ? px('red', 3) : pct >= 85 ? px('amber', 3) : px('blue', 4);
  _rect(c, l + u, top + 11 * u - h, 7 * u, h, colour);
  // A glint down the glass.
  _rect(c, l + 1.5 * u, top + 3.5 * u, u, 5 * u, px('grey', 11).withValues(alpha: 0.7));
}

/// Three Z's drifting up and fading, one after another.
void _zzz(Canvas c, double x, double y, double u, double t) {
  for (var i = 0; i < 3; i++) {
    final p = (t + i / 3) % 1;
    final dot = (u * (0.8 + p * 0.9)).roundToDouble().clamp(1.0, 4 * u);
    final colour = Color.lerp(px('blue', 5), px('grey', 3), p)!;
    final zx = x + (p * 10 * u) + 2 * u, zy = y - 6 * u - p * 22 * u;
    pixelText(c, 'Z', zx.roundToDouble(), zy.roundToDouble(), dot, colour, font: font3x5);
  }
}

/// Puffs of smoke rising and spreading.
void _smoke(Canvas c, double x, double y, double u, double t) {
  for (var i = 0; i < 4; i++) {
    final p = (t + i / 4) % 1;
    final r = (2 + p * 4) * u;
    final px0 = x + math.sin((p + i) * math.pi) * 4 * u, py0 = y - 4 * u - p * 26 * u;
    final colour = Color.lerp(px('grey', 6), px('grey', 3), p)!.withValues(alpha: 1 - p * 0.6);
    // A chunky round puff: a plus of squares.
    _rect(c, (px0 - r).roundToDouble(), (py0 - r / 2).roundToDouble(), (2 * r).roundToDouble(), r.roundToDouble(), colour);
    _rect(c, (px0 - r / 2).roundToDouble(), (py0 - r).roundToDouble(), r.roundToDouble(), (2 * r).roundToDouble(), colour);
  }
}

/// A sticky note, 10 x 10 units, tilted a little by its words' hash.
void _note(Canvas c, double x, double y, double u, int seed) {
  final l = x - 5 * u, top = y - 10 * u;
  _rect(c, l - u, top - u, 12 * u, 12 * u, px('grey', 0));
  _rect(c, l, top, 10 * u, 10 * u, px('amber', 4));
  _rect(c, l, top, 10 * u, 2 * u, px('amber', 3)); // the sticky strip
  // Scribbled lines.
  for (var i = 0; i < 3; i++) {
    final w = (5 + (seed >> (i * 3)) % 3) * u;
    _rect(c, l + 1.5 * u, top + (3.5 + i * 2) * u, w, u, px('grey', 3));
  }
  // The folded corner.
  _rect(c, l + 8 * u, top + 8 * u, 2 * u, 2 * u, px('amber', 2));
}
