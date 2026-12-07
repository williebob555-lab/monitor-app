import 'dart:math' as math;

import 'cables.dart';
import 'report.dart';
import 'room.dart';
import 'room_view.dart';
import 'shape.dart';

// Reality checks for the room and the catalog (docs/OBJECT-RULES.md). Most
// of what makes the room real comes from the model itself: solid parts,
// support, contact, cables that hang from typed sockets. These checks say
// in plain words where a file or a model still breaks that, so tests and
// the room validator fail on it instead of Wilson finding it.

/// One thing that couldn't happen in a real room.
class RealityProblem {
  const RealityProblem(this.rule, this.subject, this.text);

  /// Which rule ([realityRules]).
  final String rule;

  /// The object, cable or shape it is about.
  final String subject;
  final String text;

  @override
  String toString() => '[$rule] $text';
}

/// The rules, by id, in a sentence each (docs/OBJECT-RULES.md).
const realityRules = {
  'supported': 'Nothing floats or falls over: a thing stands on the floor, on a surface its centre is over, in what holds it (a mic in its stand), or hangs on a wall.',
  'solid': 'Nothing passes into anything else.',
  'inside': 'Everything is inside the room and under its ceiling.',
  'cable-ends': 'Every cable runs from a socket to a socket it fits, one plug per socket.',
  'cable-length': 'A cable reaches: it is not shorter than its route.',
  'parts-joined': 'A model is one solid: every part touches another part or the ground.',
  'ports': 'Sockets sit on a surface and plugs leave square to it.',
  'racks': 'Rack slots fit in their rack and don\'t share a unit.',
};

const _onWalls = {'door', 'window', 'poster', 'picture', 'clock', 'hanger'};

/// Kinds hung from the ceiling: held by whatever reaches their top.
const _fromCeiling = {'ceiling-light', 'truss', 'beam'};

/// Things that fall over unless something holds them: kind -> the kind that
/// holds it (a handheld mic stands on its plug end only in a stand's clip;
/// a trombone rests bell-down on its stand's cone, slide in the cup).
const _heldOnly = {'microphone': 'mic-stand', 'trombone': 'trombone-stand'};

/// What in [room] couldn't be so in a real room. [reports] are the device
/// files (their links are cables too).
List<RealityProblem> checkRoomReality(Room room, {Iterable<Report> reports = const []}) {
  final out = <RealityProblem>[];

  // The room's own check: overlaps (the editor's collisions()), outside the
  // room, taller than it, rack slots.
  for (final line in room.check()) {
    final rule = line.contains('overlap')
        ? 'solid'
        : line.contains(' U') || line.contains('top of')
            ? 'racks'
            : 'inside';
    out.add(RealityProblem(rule, '', line));
  }

  for (final o in room.objects) {
    if (o.kind == 'rack') {
      for (final line in checkRackAssembly(room, o)) {
        out.add(RealityProblem('racks', o.id, line));
      }
    }
    if (hangs(o)) {
      // Hung on a wall: its back against one.
      if (!room.walled) continue;
      final f = o.footprint();
      final toLeft = f.map((p) => p.$2).reduce(math.min), toRight = f.map((p) => p.$1).reduce(math.min);
      if (o.kind != 'door' && o.kind != 'window' && math.min(toLeft, toRight) > 30) {
        out.add(RealityProblem('supported', o.id, '${o.name} hangs in the air, ${math.min(toLeft, toRight).round()} mm from the nearest wall.'));
      }
      continue;
    }
    if (_heldOnly.containsKey(o.kind) && (o.on == null || room.object(o.on!)?.kind != _heldOnly[o.kind])) {
      out.add(RealityProblem('supported', o.id, '${o.name} can\'t stand on its own; it belongs in a ${_heldOnly[o.kind]}.'));
    }
    if (o.on == null) {
      if (o.z.abs() > 1) out.add(RealityProblem('supported', o.id, '${o.name} floats ${o.z.round()} mm above the floor.'));
      continue;
    }
    final under = room.object(o.on!);
    if (under == null) continue; // room.check says so
    if (o.z.abs() > 1) out.add(RealityProblem('supported', o.id, '${o.name} floats ${o.z.round()} mm above the top of ${under.name}.'));
    if (!_inside(under.footprint(), (o.a, o.b))) {
      out.add(RealityProblem('supported', o.id, '${o.name} stands on ${under.name}, but its centre is off its top: it would fall.'));
    }
  }

  // Cables.
  final problems = cableProblems(room);
  for (final c in roomCableDecls(room)) {
    if (problems[c.id] case final why?) out.add(RealityProblem('cable-ends', c.id, 'The ${c.id} cable can\'t be there: $why.'));
  }
  for (final c in roomCables(room, reports)) {
    final name = c.id ?? '${c.via} cable from ${c.from.name} to ${c.to.name}';
    if (c.route?.tooShort ?? false) {
      out.add(RealityProblem('cable-length', name, 'The $name is ${c.route!.shortBy.round()} mm too short for its route.'));
    }
    for (final (o, slot, port) in [(c.from, c.fromSlot, c.fromPort), (c.to, c.toSlot, c.toPort)]) {
      if (port != null || slot != null) continue;
      final ports = shapePorts(room.library.forObject(o.shape, o.kind));
      out.add(RealityProblem(
          'cable-ends',
          name,
          ports.isEmpty
              ? 'The $name ends on ${o.name}, whose model has no sockets yet.'
              : 'The $name ends on ${o.name} with no socket that takes a ${c.via} cable (it has ${ports.map((p) => p.label ?? p.id).join(', ')}).'));
    }
  }
  return out;
}

/// What in model [shape] couldn't be a real object: parts that touch
/// nothing, sockets off any surface or leaving at an angle.
List<RealityProblem> checkShapeReality(ShapeDef shape) {
  final out = <RealityProblem>[];
  for (final line in checkPortSurfaces(shape)) {
    out.add(RealityProblem('ports', shape.id, '${shape.name}: $line'));
  }
  // Jointed parts swing clear of the rest at both ends of their range.
  for (final line in checkJoints(shape)) {
    out.add(RealityProblem('solid', shape.id, line));
  }
  // Parts as boxes (a turned part by the box around it), joined when they
  // touch within 1.5 mm. Whatever isn't joined to a part on the ground (or,
  // for a thing on a wall, to its back; hung from the ceiling, its top)
  // floats.
  // A radial part counts each copy; a leaning one spans from its foot to
  // its tipped top.
  final parts = [for (final p in shape.parts) ...p.copies()];
  final boxes = [
    for (final p in parts)
      () {
        final t = p.rot * math.pi / 180;
        final c = math.cos(t).abs(), s = math.sin(t).abs();
        final (w, d, h) = p.size;
        final hw = (w * c + d * s) / 2, hd = (w * s + d * c) / 2;
        final shift = h * math.tan(p.lean * math.pi / 180);
        final (tx, ty) = (-math.sin(t) * shift, math.cos(t) * shift);
        return (p.at.$1 - hw + math.min(0.0, tx), p.at.$1 + hw + math.max(0.0, tx), p.at.$2 - hd + math.min(0.0, ty), p.at.$2 + hd + math.max(0.0, ty), p.at.$3, p.at.$3 + h);
      }(),
  ];
  const slack = 1.5;
  bool touch(int i, int j) {
    final a = boxes[i], b = boxes[j];
    return a.$1 <= b.$2 + slack && b.$1 <= a.$2 + slack && a.$3 <= b.$4 + slack && b.$3 <= a.$4 + slack && a.$5 <= b.$6 + slack && b.$5 <= a.$6 + slack;
  }

  final wall = _onWalls.contains(shape.kind);
  final hung = _fromCeiling.contains(shape.kind);
  final held = <int>{
    for (var i = 0; i < boxes.length; i++)
      if (boxes[i].$5 <= slack || (wall && boxes[i].$3 <= -shape.size.$2 / 2 + slack) || (hung && boxes[i].$6 >= shape.size.$3 - slack)) i,
  };
  final todo = [...held];
  while (todo.isNotEmpty) {
    final i = todo.removeLast();
    for (var j = 0; j < boxes.length; j++) {
      if (!held.contains(j) && touch(i, j)) {
        held.add(j);
        todo.add(j);
      }
    }
  }
  final loose = {for (var i = 0; i < boxes.length; i++) if (!held.contains(i)) parts[i].id}.toList();
  if (loose.isNotEmpty) {
    out.add(RealityProblem('parts-joined', shape.id,
        '${shape.name}: ${loose.length == 1 ? 'part ${loose.single} touches' : '${loose.length} parts (${loose.take(6).join(', ')}${loose.length > 6 ? ' ...' : ''}) touch'} nothing that holds it up.'));
  }
  return out;
}

bool _inside(List<(double, double)> poly, (double, double) p) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final (xi, yi) = poly[i];
    final (xj, yj) = poly[j];
    if ((yi > p.$2) != (yj > p.$2) && p.$1 < (xj - xi) * (p.$2 - yi) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

/// Lets [room] come to rest the way a real one would, changing as little
/// as it can: a thing above the floor or its surface drops onto it, a
/// thing whose centre is off what it stands on lands on whatever is under
/// it, and things that pass into each other are moved apart, the later
/// one to the nearest free spot (in 50 mm rings, on the same surface).
/// Says what it moved, in plain words. Only things [only] accepts are
/// moved (the room page passes the ones the app placed by guess, so
/// Wilson's own placements are reported by the checks, never moved).
List<String> settleRoom(Room room, {bool Function(RoomObject o)? only}) {
  final said = <String>[];
  bool mine(RoomObject o) => only == null || only(o);
  for (final o in room.objects) {
    if (hangs(o) || !mine(o)) continue;
    if (o.z.abs() > 1) {
      said.add('${o.name} dropped ${o.z.round()} mm onto ${o.on == null ? 'the floor' : room.object(o.on!)?.name ?? 'its surface'}.');
      o.z = 0;
    }
    final under = o.on == null ? null : room.object(o.on!);
    if (under != null && !_inside(under.footprint(), (o.a, o.b))) {
      landOn(room, o);
      said.add('${o.name} was off the edge of ${under.name}; it is now on ${o.on == null ? 'the floor' : room.object(o.on!)!.name}.');
    }
  }
  for (final o in room.objects) {
    if (!mine(o)) continue;
    final hits = collisions(room, o);
    if (hits.isEmpty) continue;
    final (a0, b0) = (o.a, o.b);
    final support = o.on == null ? null : room.object(o.on!);
    var moved = false;
    for (var r = 50.0; r < 3000 && !moved; r += 50) {
      for (var k = 0; k < 16 && !moved; k++) {
        final t = k * math.pi / 8;
        o.a = a0 + r * math.cos(t);
        o.b = b0 + r * math.sin(t);
        final onIt = support == null ? o.footprint().every((p) => p.$1 >= -1 && p.$2 >= -1 && p.$1 <= room.left + 1 && p.$2 <= room.right + 1) : _inside(support.footprint(), (o.a, o.b));
        moved = onIt && collisions(room, o).isEmpty;
      }
    }
    if (moved) {
      // What stands on it comes along.
      final (da, db) = (o.a - a0, o.b - b0);
      carryRiders(room, o, da, db);
      said.add('${o.name} was inside ${hits.first.name}; moved ${math.sqrt(da * da + db * db).round()} mm to clear it.');
    } else {
      o.a = a0;
      o.b = b0;
      said.add('${o.name} is inside ${hits.first.name} and there is no free spot near it.');
    }
  }
  return said;
}
