import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';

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
/// is slow (a desk radio, kind `radio`, plays it on a real dial and bars);
/// `wilt`, leaves dropping off a plant while something in the
/// room is in fault.
///
/// Status objects (Wilson 2026-12-06, "status ones are good"), things you
/// hang or stand in the room that read the whole room rather than one
/// device: `thermo`, a wall thermometer whose red column stands at the
/// hottest device's temperature (its scale turns red from 80 °C, and the
/// bulb glows from 70 °C and pulses from 85 °C); `calendar`, a wall
/// calendar of this month whose days stand out as red squares where
/// something was down (power off the mains, a device no one heard from, a
/// container stopped), today raised in blue, or blinking red while
/// something is down now; `dock`, a desk charging dock with a slot for
/// each phone or tablet: a gauge in front of the slot as full as its
/// battery (green, amber under 50 %, red under 20 %), and while it charges
/// the device stands in its slot with its screen lit and a light beside
/// the gauge; `net`, a light on the router for each network check the
/// devices make (router, DNS, internet, Pi-hole): green when every device
/// that checks gets an answer, amber when some don't, red when none do;
/// `drive`, a drive-bay light on a computer for each drive it reports
/// health for (SMART): green when it passes, amber when hot (60 °C or
/// more) or worn (90 % or more), red and blinking when failing, dark when
/// asleep or not known.
enum SignKind { ups, jar, zzz, smoke, note, fan, heat, packets, capsule, battery, radio, wilt, thermo, calendar, dock, net, drive }

/// A drive's health as a light: 0 passes, 1 hot or worn, 2 failing, null
/// asleep or not known.
int? driveState(RoomLive live, String disk) {
  final h = live.value(disk, 'disk.health');
  if (h is! String || h == 'asleep') return null;
  if (h.toUpperCase() != 'PASSED') return 2;
  final temp = _num(live.value(disk, 'disk.temp')), wear = _num(live.value(disk, 'disk.wear'));
  return (temp != null && temp >= 60) || (wear != null && wear >= 90) ? 1 : 0;
}

/// The router's lights, left to right, and the reading each one shows.
const netChecks = [('ROUTER', 'net.gateway'), ('DNS', 'net.dns'), ('INTERNET', 'net.internet'), ('PI-HOLE', 'net.pihole')];

/// How the devices in [ids] that make network check [key] get on: how
/// many asked and how many got no answer; null when none asks. A router
/// that ignores the check counts only where the internet failed too (some
/// routers answer nothing on purpose); Pi-hole is fine when it answers
/// anywhere (it serves from one server at a time).
({int asked, int failed})? netCheck(Iterable<String> ids, RoomLive live, String key) {
  var asked = 0, failed = 0;
  for (final id in ids) {
    final v = live.value(id, key);
    if (v is! String) continue;
    asked++;
    final bad = v == 'no answer' || v == 'no' || v == 'stopped';
    if (bad && (key != 'net.gateway' || live.value(id, 'net.internet') == 'no')) failed++;
  }
  if (asked == 0) return null;
  if (key == 'net.pihole') return (asked: asked, failed: failed < asked ? 0 : failed);
  return (asked: asked, failed: failed);
}

/// The charging dock's slots: how many, and where each one's middle is
/// across (mm from the dock's middle, as you face it).
const dockSlots = [-62.0, 62.0];

/// A calendar page: the weekday of the 1st (0 Sunday), today (1-based, 0
/// when the page is not this month), and each day's state: 0 nothing, 1
/// something was down, 2 something is down now.
typedef MonthPage = ({int first, int today, List<int> days});

/// This month's page from [outages], as of [now] (local).
MonthPage monthPage(List<Outage> outages, DateTime now) {
  final local = now.toLocal();
  final by = outagesByDay(outages, now: local);
  final count = DateTime(local.year, local.month + 1, 0).day;
  return (
    first: DateTime(local.year, local.month, 1).weekday % 7,
    today: local.day,
    days: [
      for (var d = 1; d <= count; d++)
        switch (by[(local.year, local.month, d)]) {
          null => 0,
          final list => d == local.day && list.any((o) => o.end == null) ? 2 : 1,
        },
    ],
  );
}

/// Where day [day] (1-based) sits on a calendar page whose 1st is on
/// weekday [first]: mm across from the middle and mm up from the bottom to
/// the middle of its square.
(double, double) calendarCell(int first, int day) {
  final i = first + day - 1;
  return ((i % 7 - 3) * calendarPitch.$1, 270 - (i ~/ 7) * calendarPitch.$2);
}

/// Day squares: their spacing and size (mm), and how far the page's face
/// is in front of the middle.
const calendarPitch = (52.0, 46.0), calendarSquare = (46.0, 38.0), calendarFace = -3.0;

class Sign {
  const Sign(this.object, this.device, this.kind, {this.value, this.on = false, this.text, this.slot = 0, this.month});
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

  /// The calendar's page.
  final MonthPage? month;

  bool get moves => switch (kind) {
        SignKind.jar || SignKind.note => false,
        SignKind.net || SignKind.drive => value == 2,
        SignKind.calendar => month!.days.contains(2),
        SignKind.ups || SignKind.battery || SignKind.thermo || SignKind.dock => on,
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
      for (final d in live.disks(id)) {
        out.add(Sign(o, id, SignKind.drive, value: driveState(live, d)?.toDouble(), text: d, slot: i));
      }
      for (final n in live.notes(id).take(2)) {
        out.add(Sign(o, id, SignKind.note, text: n, slot: i));
      }
    }
  }
  // The room's own signs, about everything rather than one device.
  final faults = seen.where((id) => live.level(id) == Level.fault).length;
  final link = live.latency();
  // The desk radio speaks for the links; a speaker does when there is none.
  var radio = false;
  final radios = [...room.objects.where((o) => o.kind == 'radio'), ...room.objects.where((o) => o.kind != 'radio')];
  final hottest = temperatures(seen, live).firstOrNull;
  for (final o in radios) {
    final what = '${o.kind} ${o.shape ?? ''}';
    if (o.kind == 'calendar') out.add(Sign(o, '', SignKind.calendar, month: monthPage(live.outages(), DateTime.now())));
    if (o.kind == 'charging-dock') {
      for (final (i, id) in live.mobiles().take(dockSlots.length).indexed) {
        final pct = _num(live.value(id, 'battery.pct'));
        if (pct == null) continue;
        out.add(Sign(o, id, SignKind.dock, value: pct.clamp(0, 100), on: live.value(id, 'battery.charging') == true, slot: i));
      }
    }
    if (o.kind == 'router') {
      for (final (i, (_, key)) in netChecks.indexed) {
        if (netCheck({...seen, ...live.mobiles()}, live, key) case final c?) {
          out.add(Sign(o, '', SignKind.net, value: c.failed == 0 ? 0 : c.failed < c.asked ? 1 : 2, slot: i));
        }
      }
    }
    if (o.kind == 'thermometer' && hottest != null) {
      out.add(Sign(o, hottest.id, SignKind.thermo, value: hottest.c, on: hottest.c >= hotPulse, text: '${hottest.c.round()} °C'));
    }
    if (faults > 0 && what.contains('plant')) out.add(Sign(o, '', SignKind.wilt, value: faults.toDouble()));
    if (!radio && link != null && (what.contains('radio') || o.kind == 'speaker' || o.kind == 'studio-monitor')) {
      radio = true;
      out.add(Sign(o, '', SignKind.radio, value: link.ms, on: link.lost > 0 || (link.ms ?? 0) > slowLink, text: link.ms == null ? null : '${link.ms!.round()} ms'));
    }
  }
  return out;
}

/// Each device's temperature in [ids] that says one, hottest first.
List<({String id, double c})> temperatures(Iterable<String> ids, RoomLive live) => [
      for (final id in ids)
        if (_num(live.value(id, 'temp.cpu')) case final c?) (id: id, c: c),
    ]..sort((a, b) => b.c.compareTo(a.c));

/// The devices [room] shows (things standing for a device, and each unit
/// in a rack), for the status objects that read the whole room.
List<String> devicesIn(Room room, RoomLive live) => {
      for (final o in room.objects)
        if (!const {'poster', 'monitor', 'keyboard', 'mouse'}.contains(o.kind))
          ...(o.kind == 'rack' ? [for (final s in o.slots) ?s.observes] : [?live.running(o.ids)]),
    }.toList();

/// The wall thermometer's scale: the column's foot (mm up the thing) is
/// [thermoLow] °C and every degree is [thermoMmPerC] mm, up to [thermoHigh].
const thermoLow = 20.0, thermoHigh = 100.0, thermoFoot = 130.0, thermoMmPerC = 560 / 80;

/// The bulb glows from [hotGlow] °C and pulses from [hotPulse] °C.
const hotGlow = 70.0, hotPulse = 85.0;

/// How many of the desk radio's five bars play for a round trip of [ms]:
/// all five to 20 ms, one fewer at each step to 300 ms; none when it
/// doesn't know; at most two while it hisses ([lost]).
int radioBars(double? ms, {bool lost = false}) {
  if (ms == null) return 0;
  final n = ms <= 20 ? 5 : ms <= 50 ? 4 : ms <= 100 ? 3 : ms <= 300 ? 2 : 1;
  return lost ? math.min(n, 2) : n;
}

/// A round trip (ms) past which the radio hisses.
const slowLink = 150.0;

/// How long a capsule takes to shoot up after new readings arrive.
const capsuleFor = Duration(milliseconds: 2400);

/// A piece of a sign as a solid in the scene: real size, hidden behind
/// what stands in front of it, outlined like everything else (Wilson
/// 2026-12-07: "If there are any temporary status indicators they should
/// essentially be physical objects with size and width", and no floating
/// icons).
typedef SignSolid = ({SceneBox box, String ramp, int step, bool glow});

/// The solids [signs] are made of now ([t] the animation turn, 0 to 1),
/// each on the thing it is about: [onto] gives the thing for a sign (a
/// rack's unit for a device in a rack).
List<(RoomObject, SignSolid)> signSolids(Room room, List<Sign> signs, double t, {RoomObject Function(Sign s)? onto}) {
  final out = <(RoomObject, SignSolid)>[];
  final leds = <RoomObject, int>{}, notes = <RoomObject, int>{};
  for (final s in signs) {
    final o = onto?.call(s) ?? s.object;
    final g = _Frame(room, o);
    void add(SceneBox b, String ramp, int step, {bool glow = false}) => out.add((o, (box: b, ramp: ramp, step: step, glow: glow)));
    // A status light on its face: a row of them from the right.
    void led(String ramp, int step, {bool on = true}) {
      final i = leds[o] = (leds[o] ?? 0) + 1;
      final b = g.led(i);
      if (b != null) add(b, on ? ramp : 'grey', on ? step : 1, glow: on);
    }

    switch (s.kind) {
      case SignKind.ups:
        // Five cells across its front, lit as far as its charge; on
        // battery the last one blinks.
        final cells = (s.value! / 20).ceil().clamp(0, 5);
        final colour = s.value! < 35 ? 'red' : s.on ? 'amber' : 'green';
        for (var i = 0; i < 5; i++) {
          final lit = i < cells && !(s.on && i == cells - 1 && t < 0.5);
          final b = g.front(-50 + i * 25.0, g.o.h / 2 - 6, 18, 12, depth: 3);
          add(b, lit ? colour : 'grey', lit ? 3 : 1, glow: lit);
        }
      case SignKind.jar:
        // A real glass jar standing at the back corner of its top, filled
        // as far as its disk is.
        if (g.o.w < 140 || g.o.d < 140 || const {'laptop', 'phone', 'tablet', 'unit'}.contains(g.o.kind)) {
          led(s.value! >= 95 ? 'red' : s.value! >= 85 ? 'amber' : 'blue', 4);
          break;
        }
        const d = 70.0, tall = 100.0;
        final fill = (tall * s.value! / 100).clamp(6.0, tall);
        final colour = s.value! >= 95 ? 'red' : s.value! >= 85 ? 'amber' : 'blue';
        final (x, y) = (-g.o.w / 2 + 55, -g.o.d / 2 + 55);
        add(g.top(x, y, d, d, fill, prim: 'cylinder'), colour, 3);
        if (fill < tall) add(g.top(x, y, d, d, tall - fill, up: fill, prim: 'cylinder'), 'grey', 9);
        add(g.top(x, y, d * 0.8, d * 0.8, 14, up: tall, prim: 'cylinder'), 'amber', 2); // the lid
      case SignKind.zzz:
        // Asleep: a light breathing slowly.
        led('blue', t < 0.5 ? 3 : 5);
      case SignKind.smoke:
        // Puffs of smoke out of its top, rising and growing.
        for (var i = 0; i < 3; i++) {
          final p = (t + i / 3) % 1;
          final size = 40 + p * 70;
          add(g.top(math.sin((p + i) * math.pi) * 40, 0, size, size, size, up: 20 + p * 420), 'grey', p < 0.5 ? 6 : 5);
        }
      case SignKind.note:
        // A sticky note stuck flat on its front, up near the top.
        final i = notes[o] = (notes[o] ?? 0) + 1;
        final size = math.min(90.0, math.min(g.o.w * 0.4, g.o.h * 0.6));
        if (size < 30 || g.o.h < 60) {
          add(g.top(-g.o.w / 4 + (i - 1) * 30, 0, math.min(70.0, g.o.w * 0.4), math.min(70.0, g.o.d * 0.5), 2), 'amber', 4);
        } else {
          add(g.front(-g.o.w / 2 + size / 2 + 15 + (i - 1) * (size * 0.35), g.o.h - size - 20 - (i - 1) * 12, size, size, depth: 2), 'amber', 4);
        }
      case SignKind.fan:
        // Busy: an activity light, blinking faster the busier it is.
        final rate = 2 + (s.value! / 100 * 6).round();
        led('green', 4, on: (t * rate).floor().isEven);
      case SignKind.heat:
        led('red', t < 0.5 ? 3 : 4);
      case SignKind.packets:
        // Traffic: a network light flickering.
        led('cyan', 4, on: (t * 12).floor() % 3 != 0);
      case SignKind.capsule:
        // New readings in: a capsule shooting up out of its top.
        add(g.top(0, 0, 40, 40, 80, up: s.value! * 520, prim: 'cylinder'), 'cyan', 4);
      case SignKind.battery:
        // Its own battery, as a bar on its screen (or front).
        final length = (g.o.w * 0.6 * s.value! / 100).clamp(12.0, g.o.w * 0.6);
        final colour = s.on ? 'green' : 'red';
        if (!(!s.on && t < 0.5)) add(g.top(-g.o.w * 0.3 + length / 2, 0, length, math.min(24.0, g.o.d * 0.3), 3), colour, 3, glow: true);
      case SignKind.radio when g.o.kind == 'radio':
        // A real desk radio: the needle on its dial sits at the round trip
        // (left quick, right slow), the bars under it are how loud it
        // plays (all five when the links are quick), and when a device
        // that is up can't be reached it hisses: the needle shakes, the
        // bars flicker and the antenna tip blinks red.
        final ms = s.value;
        final sx = g.o.w / 300, sz = g.o.h / 430, out = 62 * g.o.d / 140;
        double jitter(int k) => s.on ? math.sin(t * math.pi * 2 * (7 + k) + k) : 0;
        if (ms != null) {
          final frac = ((math.log(math.max(ms, 1)) / math.ln10 - 0.7) / 2).clamp(0.0, 1.0) + jitter(1) * 0.04;
          add(g.at((28 + frac * 104) * sx, out + 2, 5 * sx, 4, 44 * sz, z: 112 * sz), 'grey', 1);
        }
        final loud = radioBars(ms, lost: s.on);
        for (var i = 0; i < 5; i++) {
          final hiss = s.on && ((t * 9 + i * 0.37) * 3).floor().isOdd;
          final lit = hiss || i < loud;
          final colour = hiss ? 'grey' : i < 3 ? 'green' : i < 4 ? 'amber' : 'red';
          add(g.at((38 + i * 21) * sx, out + 2, 15 * sx, 4, (8 + i * 3.5) * sz, z: 68 * sz), lit ? colour : 'grey', lit ? (hiss ? 12 : 3) : 3, glow: lit && !hiss);
        }
        if (s.on && t < 0.5) add(g.at(125 * sx, -50 * g.o.d / 140, 14 * sx, 14, 12 * sz, z: 420 * sz, prim: 'cylinder'), 'red', 3, glow: true);
      case SignKind.radio:
        // The desk radio's light: green when the links are quick, amber
        // when slow, flickering red when one that is up can't be reached.
        final ms = s.value;
        if (s.on) {
          led('red', 3, on: (t * 14).floor() % 4 != 0);
        } else {
          led(ms != null && ms <= 80 ? 'green' : 'amber', 4);
        }
      case SignKind.thermo:
        // The red column up the scale, standing just proud of its groove,
        // and the bulb at its foot.
        final c = s.value!.clamp(thermoLow - 4, thermoHigh);
        final up = math.max(6.0, (c - thermoLow) * thermoMmPerC);
        add(g.at(0, 4.5, 12, 5, up, z: thermoFoot), 'red', 3);
        // The bulb, round as you face it: three rows, narrow-wide-narrow.
        // It glows when hot, and pulses when very hot.
        final glow = s.value! >= hotGlow;
        final step = s.on && t < 0.5 ? 5 : 3;
        for (final (w, h, z) in [(30.0, 10.0, -48.0), (46.0, 28.0, -38.0), (30.0, 10.0, -10.0)]) {
          add(g.at(0, 5, w, 14, h, z: thermoFoot + z), 'red', step, glow: glow);
        }
      case SignKind.calendar:
        // A square for each day, standing proud of the page: plain paper
        // for a quiet day, red for a day something was down, today raised
        // in blue (red and blinking while something is down now).
        final m = s.month!;
        for (var d = 1; d <= m.days.length; d++) {
          final (x, z) = calendarCell(m.first, d);
          final state = m.days[d - 1];
          final today = d == m.today;
          final (ramp, step, depth) = switch (state) {
            2 => ('red', t < 0.5 ? 2 : 3, 10.0),
            1 => ('red', 3, today ? 10.0 : 6.0),
            _ when today => ('blue', 4, 8.0),
            _ when d < m.today => ('grey', 9, 2.0),
            _ => ('grey', 13, 2.0),
          };
          add(g.at(x, calendarFace + depth / 2, calendarSquare.$1, depth, calendarSquare.$2, z: z - calendarSquare.$2 / 2), ramp, step);
        }
      case SignKind.dock:
        // The gauge in the window in front of the slot: as full as the
        // battery; while charging a sweep runs up it, the light by it is
        // on, and the device stands in its slot with its screen lit.
        final x = dockSlots[s.slot], pct = s.value!;
        final colour = pct < 20 ? 'red' : pct < 50 ? 'amber' : 'green';
        const window = 64.0;
        final fill = math.max(4.0, window * pct / 100);
        add(g.at(x - 8 - window / 2 + fill / 2, 53.5, fill, 3, 12, z: 12), colour, 3, glow: true);
        if (s.on) {
          final sweep = (t * fill).clamp(0.0, fill - 4);
          add(g.at(x - 8 - window / 2 + sweep + 2, 54.5, 4, 3, 12, z: 12), colour, 4, glow: true);
          add(g.at(x + 37, 50.5, 8, 3, 8, z: 14), 'green', 4, glow: true);
          // The phone or tablet itself, upright on the pad against the back.
          add(g.at(x, -28, 78, 9, 148, z: 39), 'grey', 1);
          add(g.at(x, -28 + 5, 70, 1, 134, z: 46), 'blue', 3, glow: true);
        }
      case SignKind.drive:
        // A drive-bay light among its status lights.
        switch (s.value) {
          case 0:
            led('green', 3);
          case 1:
            led('amber', 3);
          case 2:
            led('red', 3, on: t < 0.5);
          default:
            led('grey', 1, on: false);
        }
      case SignKind.net:
        // One light along the front edge of its top per check, left to
        // right in [netChecks] order; red ones blink.
        const size = 22.0;
        final across = -g.o.w / 2 + 30 + s.slot * 34.0;
        final (ramp, step) = switch (s.value) { 0 => ('green', 3), 1 => ('amber', 3), _ => ('red', t < 0.5 ? 3 : 1) };
        add(g.top(across, g.o.d / 2 - 20, size, size, 4), ramp, step, glow: true);
      case SignKind.wilt:
        // Brown leaves dropping off the plant to the floor.
        for (var i = 0; i < 3; i++) {
          final p = (t + i / 3) % 1;
          final down = room.baseOf(g.o) + g.o.h * (1 - p);
          add(g.at((i - 1) * g.o.w * 0.3 + math.sin(p * 9 + i) * 30, g.o.d * 0.3, 34, 34, 8, z: down - room.baseOf(g.o)), 'amber', p < 0.5 ? 2 : 1);
        }
    }
  }
  return out;
}

/// The "!" for something in trouble, as a solid: a red (or amber) "!"
/// standing on its top, turning slowly, never hanging in the air.
List<SignSolid> alertSolids(Room room, RoomObject o, Level level, double t) {
  final g = _Frame(room, o);
  final turn = t * 360;
  final ramp = level == Level.fault ? 'red' : 'amber';
  SceneBox part(double up, double h, double w) => SceneBox(
      object: o, part: 'sign', a: o.a, b: o.b, z: g.base + o.h + up, w: w, d: 24, h: h, rot: (o.rot + turn) % 360);
  return [
    (box: part(0, 16, 70), ramp: 'grey', step: 2, glow: false), // its foot
    (box: part(16, 46, 46), ramp: ramp, step: 3, glow: true),
    (box: part(62, 22, 10), ramp: 'grey', step: 2, glow: false), // the pin the bar is on
    (box: part(84, 160, 46), ramp: ramp, step: 3, glow: true),
  ];
}

/// Places on a thing: its front face, its top, as solids in the room.
class _Frame {
  _Frame(Room room, this.o) : base = room.baseOf(o) {
    final r = o.rot * math.pi / 180;
    f = (math.sin(r), math.cos(r));
    x = (-f.$2, f.$1);
  }
  final RoomObject o;
  final double base;
  late final (double, double) f, x;

  /// A box [w] x [d] x [h] with its bottom centre [across] mm to the right
  /// of the middle, [forward] mm toward its front, [z] mm up from its
  /// bottom.
  SceneBox at(double across, double forward, double w, double d, double h, {double z = 0, String prim = 'box'}) => SceneBox(
      object: o,
      part: 'sign',
      a: o.a + x.$1 * across + f.$1 * forward,
      b: o.b + x.$2 * across + f.$2 * forward,
      z: base + z,
      w: w,
      d: d,
      h: h,
      rot: o.rot,
      prim: prim,
      sides: 10);

  /// On its front face, standing out [depth] mm, its bottom [up] mm up.
  SceneBox front(double across, double up, double w, double h, {double depth = 2}) => at(across, o.d / 2 + depth / 2, w, depth, h, z: up);

  /// Standing on its top.
  SceneBox top(double across, double forward, double w, double d, double h, {double up = 0, String prim = 'box'}) =>
      at(across, forward, w, d, h, z: o.h + up, prim: prim);

  /// The [i]th status light (from 1), right to left near the top of its
  /// front; on the top near the front edge for flat things.
  SceneBox? led(int i) {
    const size = 18.0;
    if (o.h < 60) {
      if (o.w < size * (i + 1)) return null;
      return top(o.w / 2 - 20 - (i - 1) * 26, o.d / 2 - 16, size, size, 3);
    }
    final across = o.w / 2 - 25 - (i - 1) * 26;
    if (across < -o.w / 2 + size) return null;
    return front(across, math.max(10, o.h - 45), size, size, depth: 4);
  }
}
