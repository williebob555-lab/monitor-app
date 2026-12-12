// Devices that report but stand in no room: the room is the main
// interface, so a device that isn't in it has nowhere to show its status.
// Lists them, and puts one in the room where it belongs (a phone on the
// desk, a tower under it, a UPS or server in a rack's free units).
import 'dart:math' as math;

import 'object_rules.dart' show checkRoomReality;

import 'report.dart';
import 'room.dart';
import 'topology.dart';

/// A device to put in the room: its telemetry [id] (and the other
/// systems of the same machine, [also]), a [name], what it should stand as
/// ([kind]: tower, laptop, phone, tablet, or `rack` for gear that mounts
/// in [units] rack units).
class DeviceToPlace {
  DeviceToPlace(this.id, this.name, this.kind, {this.also = const [], this.units = 0, String? alone}) : alone = alone ?? kind;
  final String id, name, kind;

  /// What it stands as when no rack has room for it (a server as a tower,
  /// a UPS on the floor, an audio interface on the desk).
  final String alone;
  final List<String> also;
  final int units;

  @override
  String toString() => '$name ($kind)';
}

/// Every telemetry id any open room's things or rack units observe.
Set<String> observedIn(Iterable<Room> rooms) => {
      for (final r in rooms)
        if (!r.closed)
          for (final o in r.objects) ...[...o.ids, if (o.shows != null) o.shows!, for (final s in o.slots) if (s.observes != null) s.observes!],
    };

/// The devices in [reports] and [things] that no room in [rooms] has,
/// sorted by name. Machines with two systems (dual boot) count once;
/// containers and things other than UPSes and audio interfaces are left
/// out (they show on their host's poster or panel).
List<DeviceToPlace> devicesToPlace(Iterable<Room> rooms, Map<String, Report> reports, Map<String, Thing> things) {
  final seen = observedIn(rooms);
  final machines = <String, List<Report>>{};
  for (final r in reports.values) {
    if (r.kind == 'thing') continue;
    machines.putIfAbsent(r.machine ?? r.id, () => []).add(r);
  }
  final upsHosts = {
    for (final t in things.values)
      if (t.report.node?.type == 'ups') reports[t.report.node?.parent ?? t.host]?.machine ?? t.host,
  };
  final out = <DeviceToPlace>[];
  final kindOf = <String, String>{};
  machines.forEach((key, reps) {
    reps.sort((x, y) => y.time.compareTo(x.time));
    final r = reps.first;
    final name = r.name.replaceFirst(RegExp(r'^wc-'), '');
    final also = [for (final x in reps.skip(1)) x.id];
    final docker = (r.os ?? '').contains('in Docker');
    final String kind;
    var units = 0;
    if (upsHosts.contains(key)) {
      kind = 'tower';
    } else if (r.kind == 'android') {
      kind = RegExp(r'tab|SM-X|SM-T|tablet', caseSensitive: false).hasMatch('${r.name} ${r.os}') ? 'tablet' : 'phone';
    } else if (docker || (r.kind == 'linux' && r.battery == null && reps.every((x) => x.kind != 'windows'))) {
      kind = 'rack';
      units = 2;
    } else {
      kind = 'laptop';
    }
    for (final x in reps) {
      kindOf[x.id] = kind;
    }
    if (reps.any((r) => seen.contains(r.id))) return;
    out.add(DeviceToPlace(r.id, name, kind, also: also, units: units, alone: kind == 'rack' ? 'tower' : kind));
  });
  final things1 = <String, Thing>{};
  for (final t in things.values) {
    final type = t.report.node?.type;
    if (type != 'ups' && type != 'audio-interface') continue;
    if (seen.contains(t.id)) continue;
    if (!things1.containsKey(t.id) || t.report.time.isAfter(things1[t.id]!.report.time)) things1[t.id] = t;
  }
  for (final t in things1.values) {
    final type = t.report.node!.type;
    // An audio interface on a laptop or phone sits on the desk beside it
    // (a USB dongle or a desk mixer); on a desktop or server it goes in the
    // rack.
    final host = kindOf[t.report.node?.parent ?? t.host] ?? kindOf[t.host];
    if (type == 'audio-interface' && host != null && host != 'tower' && host != 'rack') {
      out.add(DeviceToPlace(t.id, t.report.name, type));
    } else {
      out.add(DeviceToPlace(t.id, t.report.name, 'rack', units: 1, alone: type));
    }
  }
  out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
}

/// Sizes (w, d, h mm) for what stands alone that the room has none for.
const _aloneSizes = {'ups': (440.0, 230.0, 90.0), 'audio-interface': (220.0, 200.0, 45.0)};

/// Puts [d] in [room] where it belongs and says where, in words: rack
/// gear in the lowest free units of a rack (standing alone as
/// [DeviceToPlace.alone] when no rack has room),
/// a phone, tablet or laptop on a desk's free top, a tower under a desk,
/// else on the free floor nearest the middle. Gives (what it went in or on,
/// the new object or the rack).
(String, RoomObject) placeDevice(Room room, DeviceToPlace d) {
  if (d.kind == 'rack') {
    for (final rack in room.objects.where((o) => o.kind == 'rack' && o.units != null)) {
      for (var lo = 1; lo + d.units - 1 <= rack.units!; lo++) {
        final hi = lo + d.units - 1;
        if (rack.slots.any((s) => s.face == 'front' && s.u.$1 <= hi && lo <= s.u.$2)) continue;
        rack.slots.add(RackSlot(u: (lo, hi), name: d.name, observes: d.id));
        return ('in ${rack.name}, U$lo${hi > lo ? '-$hi' : ''}', rack);
      }
    }
  }
  final kind = d.kind == 'rack' ? d.alone : d.kind;
  final (w, dd, h) = defaultSizes[kind] ?? _aloneSizes[kind] ?? defaultSizes['box']!;
  final o = RoomObject(id: roomObjectId(room, d.name), kind: kind, name: d.name, a: room.left / 2, b: room.right / 2, w: w, d: dd, h: h, observes: d.id, alsoObserves: d.also);
  room.objects.add(o);
  final desks = [for (final x in room.objects) if (x.on == null && (x.kind.contains('desk') || x.kind == 'table') && !identical(x, o)) x];
  bool tryAt(double a, double b, {String? on}) {
    o
      ..a = a
      ..b = b
      ..on = on
      ..z = 0;
    if (collisions(room, o).isNotEmpty) return false;
    if (on == null) return true;
    // On a desk: well inside its top, and held up there (an L-shaped
    // desk's bounding box has a corner with no top).
    return _inside(room.object(on)!.footprint(), a, b, margin: math.max(w, dd) / 2) && !checkRoomReality(room).any((p) => p.subject == o.id);
  }

  Iterable<(double, double)> grid(RoomObject x) sync* {
    final f = x.footprint();
    final (a0, a1) = (f.map((p) => p.$1).reduce(math.min), f.map((p) => p.$1).reduce(math.max));
    final (b0, b1) = (f.map((p) => p.$2).reduce(math.min), f.map((p) => p.$2).reduce(math.max));
    for (var b = b0 + 100; b < b1; b += 100) {
      for (var a = a0 + 100; a < a1; a += 100) {
        if (_inside(f, a, b)) yield (a, b);
      }
    }
  }

  if (kind == 'tower' || kind == 'ups') {
    // Under a desk: on the floor inside its footprint, clear of its legs.
    for (final desk in desks) {
      for (final (a, b) in grid(desk)) {
        if (tryAt(a, b)) return ('under ${desk.name}', o);
      }
    }
  } else {
    // On top: the front of the desk first (towards the camera's corner
    // view and the chair), where a flat phone or tablet can be seen,
    // not behind the screens.
    for (final desk in desks) {
      for (final (a, b) in grid(desk).toList()..sort((p, q) => (q.$1 + q.$2).compareTo(p.$1 + p.$2))) {
        if (tryAt(a, b, on: desk.id)) return ('on ${desk.name}', o);
      }
    }
  }
  final (ma, mb) = (room.left / 2, room.right / 2);
  for (var r = 0.0; r < math.max(room.left, room.right); r += 100) {
    for (var k = 0; k < (r == 0 ? 1 : 16); k++) {
      final t = k * math.pi / 8;
      final a = (ma + r * math.cos(t)).clamp(w / 2, math.max(w / 2, room.left - w / 2)).toDouble();
      final b = (mb + r * math.sin(t)).clamp(dd / 2, math.max(dd / 2, room.right - dd / 2)).toDouble();
      if (tryAt(a, b)) return ('on the floor', o);
    }
  }
  tryAt(ma, mb);
  return ('on the floor', o);
}

/// Whether ([a], [b]) is inside polygon [f], at least [margin] mm from its
/// bounding box's edges.
bool _inside(List<(double, double)> f, double a, double b, {double margin = 0}) {
  if (margin > 0) {
    final (a0, a1) = (f.map((p) => p.$1).reduce(math.min), f.map((p) => p.$1).reduce(math.max));
    final (b0, b1) = (f.map((p) => p.$2).reduce(math.min), f.map((p) => p.$2).reduce(math.max));
    if (a < a0 + margin || a > a1 - margin || b < b0 + margin || b > b1 - margin) return false;
  }
  var inside = false;
  for (var i = 0, j = f.length - 1; i < f.length; j = i++) {
    final (ai, bi) = f[i];
    final (aj, bj) = f[j];
    if ((bi > b) != (bj > b) && a < (aj - ai) * (b - bi) / (bj - bi) + ai) inside = !inside;
  }
  return inside;
}
