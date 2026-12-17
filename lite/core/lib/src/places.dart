// Places (Wilson's step 7): home now, the dorm later. A place is just the
// `place` of its rooms; a device belongs to the place whose room has it,
// and moves by being put in another place's room.
import 'dart:math' as math;

import 'room.dart';

/// The places among [rooms], home first, then by name.
List<String> placesOf(Iterable<Room> rooms) {
  final out = {for (final r in rooms) r.place}.toList()..sort((a, b) => a == 'home' ? -1 : (b == 'home' ? 1 : a.compareTo(b)));
  return out.isEmpty ? ['home'] : out;
}

/// The place id for a name typed by a person ("My dorm" -> "my-dorm").
String placeId(String name) {
  final s = name.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  return s.isEmpty ? 'place' : (s.length > 40 ? s.substring(0, 40) : s);
}

/// How [place] reads: "Home", "Dorm", "My dorm".
String placeName(String place) {
  final s = place.replaceAll('-', ' ');
  return s.isEmpty ? 'Home' : s[0].toUpperCase() + s.substring(1);
}

/// The place whose room has the device [id] (by what its things observe),
/// or null when no room has it.
String? placeOfDevice(Iterable<Room> rooms, String id) {
  for (final r in rooms) {
    if (r.closed) continue;
    for (final o in r.objects) {
      if (o.ids.contains(id) || o.slots.any((s) => s.observes == id)) return r.place;
    }
  }
  return null;
}

/// The room a thing moved to [place] goes in: its first walled room that
/// isn't a store, else its first room.
Room? mainRoomOf(Iterable<Room> rooms, String place) {
  final here = [for (final r in rooms) if (r.place == place && !r.closed) r];
  return here.where((r) => r.walled).firstOrNull ?? here.firstOrNull;
}

/// Takes [o] and everything standing on it out of [from] and puts them in
/// [to], [o] on the floor at the free spot nearest the middle, the rest
/// on it as they stood. Ids are kept unless [to] already uses one. Gives
/// what moved, [o] first.
List<RoomObject> moveToRoom(Room from, RoomObject thing, Room to) {
  var o = thing;
  final was = [thing, ...riders(from, thing)];
  from.objects.removeWhere((x) => was.any((g) => identical(g, x)));
  // Fresh ids where [to] has them already; what stands on a renamed thing
  // follows the new name.
  final renamed = <String, String>{};
  final taken = Room(id: 'ids', name: '')..objects.addAll(to.objects);
  final group = <RoomObject>[];
  for (final x in was) {
    if (taken.object(x.id) == null) {
      group.add(x);
    } else {
      final j = x.toJson()..['id'] = roomObjectId(taken, x.id);
      final y = RoomObject.fromJson(j)!;
      renamed[x.id] = y.id;
      group.add(y);
    }
    taken.objects.add(group.last);
  }
  for (final x in group) {
    if (x.on != null && renamed.containsKey(x.on)) x.on = renamed[x.on];
  }
  o = group.first;
  o
    ..on = null
    ..z = 0
    ..extra.remove('placed')
    ..extra.remove('level')
    ..extra.remove('attach');
  to.objects.addAll(group);
  void shift(double a, double b) {
    final (da, db) = (a - o.a, b - o.b);
    for (final x in group) {
      x
        ..a = x.a + da
        ..b = x.b + db;
    }
  }

  // The free spot nearest the middle, in rings of 100 mm.
  final (ma, mb) = (to.left / 2, to.right / 2);
  shift(ma, mb);
  search:
  for (var r = 0.0; r < math.max(to.left, to.right); r += 100) {
    for (var k = 0; k < (r == 0 ? 1 : 16); k++) {
      final t = k * math.pi / 8;
      final a = (ma + r * math.cos(t)).clamp(o.w / 2, math.max(o.w / 2, to.left - o.w / 2)).toDouble();
      final b = (mb + r * math.sin(t)).clamp(o.d / 2, math.max(o.d / 2, to.right - o.d / 2)).toDouble();
      shift(a, b);
      if (collisions(to, o).isEmpty) break search;
    }
  }
  if (collisions(to, o).isNotEmpty) shift(ma, mb);
  return group;
}
