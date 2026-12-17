import 'package:monitor_core/monitor_core.dart';

import 'indicators.dart';
import 'scene.dart';
import 'up_close.dart';

/// What a status object reads up close (Wilson 2026-12-06: the wall
/// thermometer, outage calendar, desk radio and charging dock). These
/// things stand for no one device: they read the whole room, so their
/// readout lists each device. Empty for anything else.
List<Readout> statusReadouts(Room room, RoomLive live, RoomObject o) {
  String name(String id) => (live.name(id) ?? id).toUpperCase();
  switch (o.kind) {
    case 'thermometer':
      return [
        for (final (:id, :c) in temperatures(devicesIn(room, live), live))
          Readout(name(id), '${c.round()} °C', level: c >= hotPulse ? Level.fault : c >= hotGlow ? Level.warn : Level.ok),
      ];
    case 'calendar':
      final now = DateTime.now();
      final month = [for (final o in live.outages()) if (o.start.toLocal().month == now.month || (o.end ?? now).toLocal().month == now.month) o];
      final days = monthPage(month, now).days.where((d) => d > 0).length;
      final down = [for (final o in month) if (o.end == null) o];
      final longest = month.isEmpty ? null : month.map((o) => o.length(now.toUtc())).reduce((a, b) => a > b ? a : b);
      return [
        Readout('NOW', down.isEmpty ? 'ALL UP' : '${down.length} DOWN', level: down.isEmpty ? Level.ok : Level.fault),
        Readout('DAYS WITH OUTAGES', '$days', level: days == 0 ? Level.ok : Level.warn),
        if (longest != null) Readout('LONGEST', _length(longest)),
      ];
    case 'radio':
      final link = live.latency();
      if (link == null) return const [];
      final slow = (link.ms ?? 0) > slowLink;
      return [
        if (link.ms case final ms?) Readout('ROUND TRIP', '${ms.round()} MS', level: slow ? Level.warn : Level.ok),
        Readout('CAN\'T REACH', '${link.lost}', level: link.lost > 0 ? Level.fault : Level.ok),
        Readout('VOLUME', '${radioBars(link.ms, lost: link.lost > 0)} OF 5'),
      ];
    case 'router':
      final ids = {...devicesIn(room, live), ...live.mobiles()};
      return [
        for (final (label, key) in netChecks)
          if (netCheck(ids, live, key) case final c?)
            Readout(label, c.failed == 0 ? 'OK' : '${c.failed} OF ${c.asked} FAIL',
                level: c.failed == 0 ? Level.ok : c.failed < c.asked ? Level.warn : Level.fault),
      ];
    case 'charging-dock':
      return [
        for (final id in live.mobiles())
          if (live.value(id, 'battery.pct') case final num pct)
            Readout(name(id), '${pct.round()}%${live.value(id, 'battery.charging') == true ? ' CHARGING' : ''}',
                level: pct < 20 ? Level.fault : pct < 50 ? Level.warn : Level.ok),
      ];
  }
  return const [];
}

/// "2 h 5 min", "14 min".
String _length(Duration d) => d.inHours > 0 ? '${d.inHours} h ${d.inMinutes % 60} min' : '${d.inMinutes} min';

String _clock(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$h:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// What was down on [day] of this month, one line each.
List<String> outageLines(RoomLive live, int day) {
  final now = DateTime.now();
  final on = outagesByDay(live.outages(), now: now)[(now.year, now.month, day)] ?? const [];
  return [
    '${_months[now.month - 1]} $day: ${on.isEmpty ? 'nothing was down.' : '${on.length} outage${on.length == 1 ? '' : 's'}.'}',
    for (final o in on)
      '${o.what}, ${_clock(o.start)} to ${o.end == null ? 'now' : _clock(o.end!)} (${_length(o.length(now.toUtc()))}).',
  ];
}

/// The day square of [calendar] under screen point ([x], [y]), seen
/// through [cam]; null when the tap is not on a day.
int? calendarDayAt(Room room, RoomObject calendar, RoomCamera cam, double x, double y) {
  final now = DateTime.now();
  final first = DateTime(now.year, now.month, 1).weekday % 7;
  final count = DateTime(now.year, now.month + 1, 0).day;
  final page = Sign(calendar, '', SignKind.calendar, month: (first: first, today: 0, days: List.filled(count, 0)));
  final solids = signSolids(room, [page], 0);
  for (final (i, (_, s)) in solids.indexed) {
    for (final f in s.box.faces()) {
      if (f.side != 'front' || !f.visibleFor(cam)) continue;
      final (ox, oy, _) = cam.project(f.origin);
      final (rx, ry, _) = cam.project((f.origin.$1 + f.right.$1, f.origin.$2 + f.right.$2, f.origin.$3 + f.right.$3));
      final (dx, dy, _) = cam.project((f.origin.$1 + f.down.$1, f.origin.$2 + f.down.$2, f.origin.$3 + f.down.$3));
      final ax = rx - ox, ay = ry - oy, bx = dx - ox, by = dy - oy;
      final det = ax * by - ay * bx;
      if (det.abs() < 1e-6) continue;
      final u = ((x - ox) * by - (y - oy) * bx) / det, v = (ax * (y - oy) - ay * (x - ox)) / det;
      if (u >= 0 && u <= 1 && v >= 0 && v <= 1) return i + 1;
    }
  }
  return null;
}

/// The words under a status object's readout when it has nothing to show.
String? statusNote(Room room, RoomLive live, RoomObject o) => switch (o.kind) {
      'radio' when live.latency() == null => 'No other device is up to measure the links to.',
      'radio' => 'The needle is the middle round trip from this device to the others that are up. It hisses when one of them can\'t be reached or it gets slow.',
      'charging-dock' when live.mobiles().isEmpty => 'No phone or tablet writes to the shared folder yet.',
      'charging-dock' => 'A slot for each phone or tablet: its gauge is its battery. While one charges it stands in its slot.',
      'router' => 'A light for each check your devices make: green when they all get an answer, amber when some don\'t, red when none do.',
      'calendar' => 'Red days had an outage. Tap a day to see what went down.',
      'thermometer' when temperatures(devicesIn(room, live), live).isEmpty => 'No device in the room reports a temperature right now.',
      'thermometer' => 'The column stands at the hottest one. The scale is red from 80 °C.',
      _ => null,
    };
