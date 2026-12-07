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
///
/// Second batch (Wilson 2026-12-06): `fan`, a fan turning over a busy
/// computer, faster the busier it is; `heat`, shimmer rising off a hot
/// one (CPU at 70 °C or more, or 85 % busy); `packets`, dots streaming
/// off a device moving real traffic (none under 16 KB/s, more the more
/// it moves); `capsule`, a pneumatic-post capsule shooting up from a
/// device for a moment when its new readings have just come in through
/// Syncthing.
///
/// Third batch: `battery`, a phone, tablet or laptop's own battery, shown
/// while it charges (a bolt) or runs low (an empty red cell); `radio`,
/// sound waves off a speaker for how quick the links between your devices
/// are (three clear waves when quick, fewer as it slows) with static
/// hissing when a device that is up can't be reached or the round trip
/// is slow; `wilt`, leaves dropping off a plant while something in the
/// room is in fault.
enum SignKind { ups, jar, zzz, smoke, note, fan, heat, packets, capsule, battery, radio, wilt }

class Sign {
  const Sign(this.object, this.device, this.kind, {this.value, this.on = false, this.text, this.slot = 0});
  final RoomObject object;
  final String device;
  final SignKind kind;

  /// The UPS's charge or the disk's fullness, 0 to 100.
  final double? value;

  /// The UPS is on battery; a battery is charging; the radio hisses.
  final bool on;
  final String? text;

  /// Which unit of a rack it is about (0 for a lone thing), to spread a
  /// rack's signs out.
  final int slot;

  bool get moves => switch (kind) {
        SignKind.jar || SignKind.note => false,
        SignKind.ups || SignKind.battery => on,
        _ => true,
      };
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
      final cpu = _num(live.value(id, 'cpu.pct')), temp = _num(live.value(id, 'temp.cpu'));
      if (cpu != null && cpu >= 25) out.add(Sign(o, id, SignKind.fan, value: cpu.clamp(0, 100), slot: i));
      if ((temp != null && temp >= 70) || (cpu != null && cpu >= 85)) out.add(Sign(o, id, SignKind.heat, value: temp, slot: i));
      final rx = _num(live.value(id, 'net.rxBps')) ?? 0, tx = _num(live.value(id, 'net.txBps')) ?? 0;
      if (rx + tx >= 16 * 1024) out.add(Sign(o, id, SignKind.packets, value: rx + tx, slot: i));
      if (live.arrived(id) case final ago? when ago < capsuleFor) out.add(Sign(o, id, SignKind.capsule, value: ago.inMilliseconds / capsuleFor.inMilliseconds, slot: i));
      if (const {'phone', 'tablet', 'laptop'}.contains(o.kind)) {
        final pct = _num(live.value(id, 'battery.pct'));
        final charging = live.value(id, 'battery.charging') == true;
        if (pct != null && (charging || pct < 20)) out.add(Sign(o, id, SignKind.battery, value: pct.clamp(0, 100), on: charging, slot: i));
      }
      for (final n in live.notes(id).take(2)) {
        out.add(Sign(o, id, SignKind.note, text: n, slot: i));
      }
    }
  }
  // The room's own signs, about everything rather than one device.
  final faults = seen.where((id) => live.level(id) == Level.fault).length;
  final link = live.latency();
  var radio = false;
  for (final o in room.objects) {
    final what = '${o.kind} ${o.shape ?? ''}';
    if (faults > 0 && what.contains('plant')) out.add(Sign(o, '', SignKind.wilt, value: faults.toDouble()));
    if (!radio && link != null && (what.contains('radio') || o.kind == 'speaker' || o.kind == 'studio-monitor')) {
      radio = true;
      out.add(Sign(o, '', SignKind.radio, value: link.ms, on: link.lost > 0 || (link.ms ?? 0) > slowLink, text: link.ms == null ? null : '${link.ms!.round()} ms'));
    }
  }
  return out;
}

/// A round trip (ms) past which the radio hisses.
const slowLink = 150.0;

/// How long a capsule takes to shoot up after new readings arrive.
const capsuleFor = Duration(milliseconds: 2400);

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
      case SignKind.fan:
        _fan(c, ox, oy - 6 * u, u, t, s.value!);
      case SignKind.heat:
        _heat(c, (x).roundToDouble(), oy, u, t);
      case SignKind.packets:
        _packets(c, ox, oy, u, t, s.value!);
      case SignKind.capsule:
        _capsule(c, (x).roundToDouble(), oy, u, s.value!);
      case SignKind.battery:
        _battery(c, ox, oy - 6 * u, u, s.value!, s.on, t);
      case SignKind.radio:
        _radio(c, ox, oy - 8 * u, u, t, s.value, s.on);
      case SignKind.wilt:
        _wilt(c, (x).roundToDouble(), oy, u, t);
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

/// A fan in its square frame, the blades turning faster the busier.
void _fan(Canvas c, double x, double y, double u, double t, double busy) {
  _rect(c, x - 6 * u, y - 6 * u, 12 * u, 12 * u, px('grey', 0));
  _rect(c, x - 5 * u, y - 5 * u, 10 * u, 10 * u, px('grey', 5));
  _rect(c, x - 4 * u, y - 4 * u, 8 * u, 8 * u, px('grey', 1));
  // 2 to 6 turns per loop, as busy as it is: four blades as squares
  // stepped round the hub.
  final turns = (2 + busy / 25).floor();
  final a = t * turns * 2 * math.pi;
  for (var i = 0; i < 4; i++) {
    final b = a + i * math.pi / 2;
    for (var r = 1; r <= 3; r++) {
      _rect(c, (x + math.cos(b + r * 0.25) * r * u - u / 2).roundToDouble(), (y + math.sin(b + r * 0.25) * r * u - u / 2).roundToDouble(), u, u, px('grey', 9));
    }
  }
  _rect(c, x - u / 2, y - u / 2, u, u, px('grey', 11));
}

/// Heat shimmer: wavy, faint warm strokes rising off the top.
void _heat(Canvas c, double x, double y, double u, double t) {
  for (var i = 0; i < 3; i++) {
    final cx = x + (i - 1) * 5 * u;
    for (var k = 0; k < 6; k++) {
      final p = ((t * 2 + k / 6 + i / 3) % 1);
      final wx = cx + math.sin((p * 2 + i) * math.pi * 2) * 1.5 * u;
      final wy = y - 2 * u - p * 22 * u;
      _rect(c, wx.roundToDouble(), wy.roundToDouble(), 1.5 * u, 2 * u, px('amber', 3).withValues(alpha: 0.85 * (1 - p)));
    }
  }
}

/// Dots streaming up and out: one stream per order of magnitude of
/// traffic from 16 KB/s.
void _packets(Canvas c, double x, double y, double u, double t, double bps) {
  final streams = (math.log(bps / (16 * 1024)) / math.ln10 + 1).floor().clamp(1, 4);
  for (var sIdx = 0; sIdx < streams; sIdx++) {
    final dir = sIdx.isEven ? 1.0 : -1.0;
    for (var k = 0; k < 4; k++) {
      final p = (t * 2 + k / 4 + sIdx * 0.13) % 1;
      final dx = dir * (3 + sIdx * 2) * u * p * 4, dy = -p * 18 * u - sIdx * 2 * u;
      _rect(c, (x + dx).roundToDouble(), (y - 3 * u + dy).roundToDouble(), u, u, sIdx.isEven ? px('cyan', 4) : px('green', 4));
    }
  }
}

/// A capsule shooting up a short glass tube: readings just came in.
void _capsule(Canvas c, double x, double y, double u, double p) {
  final tubeTop = y - 30 * u;
  _rect(c, x - 3 * u, tubeTop, 6 * u, 26 * u, px('grey', 8).withValues(alpha: 0.35 * (1 - p)));
  final cy = y - 6 * u - p * 26 * u;
  _rect(c, x - 3 * u, cy - 5 * u, 6 * u, 7 * u, px('grey', 0));
  _rect(c, x - 2 * u, cy - 4 * u, 4 * u, 5 * u, px('green', 3));
  _rect(c, x - 2 * u, cy - 4 * u, 4 * u, u, px('grey', 10));
}

/// A small upright battery, 6 x 10 units: its charge, a bolt while
/// charging, a blinking red cell when low.
void _battery(Canvas c, double x, double y, double u, double pct, bool charging, double t) {
  final l = x - 3 * u, top = y - 5 * u;
  _rect(c, l - u, top - u, 8 * u, 12 * u, px('grey', 0));
  _rect(c, l + 1.5 * u, top - 2 * u, 3 * u, 1.5 * u, px('grey', 9)); // the nub
  _rect(c, l, top, 6 * u, 10 * u, px('grey', 9));
  _rect(c, l + u, top + u, 4 * u, 8 * u, px('grey', 1));
  final low = pct < 20 && !charging;
  if (!(low && t < 0.5)) {
    final h = math.max(2 * u, (8 * u * pct / 100).roundToDouble());
    _rect(c, l + u, top + 9 * u - h, 4 * u, h, low ? px('red', 3) : charging ? px('green', 3) : px('blue', 4));
  }
  if (charging) {
    // The bolt beside it climbs a little while it charges.
    final bx = x + 6 * u, by = top + 1 * u - (t * 2 * u).roundToDouble();
    final bolt = px('amber', 4);
    _rect(c, bx + u, by, u, u, bolt);
    _rect(c, bx, by + u, 2 * u, u, bolt);
    _rect(c, bx - u, by + 2 * u, 3 * u, u, bolt);
    _rect(c, bx, by + 3 * u, u, u, bolt);
    _rect(c, bx - u, by + 4 * u, u, u, bolt);
  }
}

/// Sound waves off a speaker: three steps of arc for a quick link, fewer
/// as it slows, pulsing outward; grey static hissing over them when a
/// device that is up can't be reached or the link is slow.
void _radio(Canvas c, double x, double y, double u, double t, double? ms, bool hiss) {
  final waves = ms == null ? 0 : ms <= 30 ? 3 : ms <= 80 ? 2 : 1;
  final wave = px('blue', 5);
  for (var i = 0; i < waves; i++) {
    // Each arc a chunky ")" of squares, the outer ones fainter, and the
    // pulse running outward.
    final r = (3 + i * 3) * u;
    final pulse = ((t * 3).floor() % 3) == i;
    final colour = (pulse ? px('blue', 6) : wave).withValues(alpha: 1 - i * 0.2);
    // Solid: one square per unit of height, so the arc has no gaps.
    for (var dy = -(r * 0.7 / u).floor() * u; dy <= r * 0.7; dy += u) {
      final dx = math.sqrt(math.max(0, r * r - dy * dy));
      _rect(c, (x + dx).roundToDouble(), (y + dy).roundToDouble(), u, u, colour);
    }
  }
  if (hiss) {
    // Static: a scatter of grey specks that changes every frame step.
    final rnd = math.Random((t * 12).floor());
    for (var i = 0; i < 10; i++) {
      final sx = x + (rnd.nextDouble() * 12 - 1) * u, sy = y + (rnd.nextDouble() * 10 - 5) * u;
      _rect(c, sx.roundToDouble(), sy.roundToDouble(), u, u, px('grey', rnd.nextBool() ? 8 : 5));
    }
  }
}

/// Brown leaves dropping off a plant, swaying as they fall.
void _wilt(Canvas c, double x, double y, double u, double t) {
  for (var i = 0; i < 3; i++) {
    final p = (t + i / 3) % 1;
    final lx = x + (i - 1) * 6 * u + math.sin(p * math.pi * 3 + i) * 3 * u, ly = y + 2 * u + p * 24 * u;
    final colour = Color.lerp(px('amber', 2), px('grey', 3), p)!;
    _rect(c, lx.roundToDouble(), ly.roundToDouble(), 2 * u, u, colour);
    _rect(c, (lx + u).roundToDouble(), (ly + u).roundToDouble(), u, u, colour);
  }
}
