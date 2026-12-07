import 'dart:math' as math;

import 'object_rules.dart' show RealityProblem;
import 'room.dart' show rackUnitMm;
import 'shape.dart';

/// EIA-310: rail holes 465.1 mm apart (centre to centre, across), and in
/// each unit at 6.35, 22.225 and 38.1 mm above its bottom.
const rackHoleSpan = 465.1;
const rackHolesInUnit = [6.35, 22.225, 38.1];

/// 19-inch gear across its ears.
const rackPanelWidth = 482.6;

/// 10-inch racks (EIA-310 half-width, as in the DeskPi RackMate): rail
/// holes 236.525 mm apart, gear up to 254 mm (10 in) across; makers cut
/// the plate a little narrower, as the GeeekPi monitor's 250 mm.
const rack10HoleSpan = 236.525;
const rack10PanelWidth = 254.0;

/// Whether the gear is for a 10-inch rack (tagged `10-inch rack`).
bool isTenInch(ShapeDef s) => s.tags.contains('10-inch rack');

/// Rack gear: something that mounts by its ears in a 19-inch rack (gear
/// and shelves, not the rack itself).
bool isRackGear(ShapeDef s) =>
    s.kind != 'rack' &&
    (s.snaps.any((x) => x.id == 'rack-ears') || s.tags.any((t) => t == '19-inch' || t == 'rack' || t == 'rack shelf' || RegExp(r'^\d+u$').hasMatch(t)));

/// Equipment: a made thing someone could buy, as opposed to furniture
/// basics and the room itself. It names its maker.
bool isEquipment(ShapeDef s) => s.maker != null || isRackGear(s);

/// The ear screws of rack gear, from `x-rack.screws`: (x across from the
/// centre, z up from the gear's bottom), in mm.
List<(double, double)> rackScrews(ShapeDef s) {
  final r = s.extra['x-rack'];
  if (r is! Map || r['screws'] is! List) return const [];
  return [
    for (final p in r['screws'] as List)
      if (p is List && p.length == 2 && p[0] is num && p[1] is num) ((p[0] as num).toDouble(), (p[1] as num).toDouble())
  ];
}

/// Where the ears' back faces are: the mounting plane, in the shape's own
/// frame (y toward its front, z up from its bottom).
V3? rackEars(ShapeDef s) {
  for (final x in s.snaps) {
    if (x.id == 'rack-ears') return x.at;
  }
  return null;
}

/// How far the shape reaches behind its mounting plane (its chassis
/// depth), from its parts.
double depthBehindEars(ShapeDef s) {
  final ears = rackEars(s);
  if (ears == null) return 0;
  var back = ears.$2;
  for (final p in s.parts) {
    back = math.min(back, p.at.$2 - p.size.$2 / 2);
  }
  return ears.$2 - back;
}

/// Wilson's modeling standard (docs/MODELING-STANDARD.md): the parts of it
/// a program can check. Empty when the shape passes.
List<RealityProblem> checkModelStandard(ShapeDef s) {
  final out = <RealityProblem>[];
  void fail(String rule, String text) => out.add(RealityProblem(rule, s.id, '${s.name}: $text'));
  if (!isEquipment(s)) return out;

  if (s.maker == null || s.model == null) fail('identity', 'names no ${s.maker == null ? 'maker' : 'model'}; a model is one specific make, model and revision.');
  if (!s.sources.any((x) => x.url != null)) fail('identity', 'cites no source with a link (maker page, manual or drawing).');
  final estimatedNotes = s.sources.any((x) => RegExp(r'\b(estimated|guess|simplified|not yet checked)\b', caseSensitive: false).hasMatch('${x.note ?? ''} ${x.what ?? ''}'));
  if (s.basis == 'measured' && estimatedNotes) fail('estimates', 'is marked measured, but its sources say parts are estimated.');

  if (!isRackGear(s)) return out;
  final ten = isTenInch(s);
  final span = ten ? rack10HoleSpan : rackHoleSpan;
  if (ten) {
    if (s.size.$1 > rack10PanelWidth + .5 || s.size.$1 < rack10PanelWidth - 6) {
      fail('rack-size', 'is ${s.size.$1} mm across; 10-inch gear is 248 to $rack10PanelWidth mm across.');
    }
  } else if ((s.size.$1 - rackPanelWidth).abs() > 1) {
    fail('rack-size', 'is ${s.size.$1} mm across; 19-inch gear is $rackPanelWidth mm across its ears.');
  }
  // Makers round a 1U height to 1.73 or 1.8 in, so allow 1.5 mm either way.
  final units = math.max(1, (s.size.$3 / rackUnitMm).round());
  if ((units * rackUnitMm - s.size.$3).abs() > 1.5) {
    fail('rack-size', 'is ${s.size.$3} mm tall, not a whole number of rack units ($units U is ${(units * rackUnitMm).toStringAsFixed(2)} mm).');
  }
  final ears = rackEars(s);
  if (ears == null) {
    fail('rack-ears', 'has no rack-ears snap, so nothing says where its mounting plane is.');
  } else {
    final screws = rackScrews(s);
    if (screws.isEmpty) fail('rack-holes', 'lists no ear screws (x-rack.screws).');
    for (final (x, z) in screws) {
      final across = (x.abs() - span / 2).abs();
      final inUnit = z - (z / rackUnitMm).floor() * rackUnitMm;
      final off = rackHolesInUnit.map((h) => (inUnit - h).abs()).reduce(math.min);
      if (across > .8 || off > .8) {
        fail('rack-holes', 'the ear screw at (${x.toStringAsFixed(1)}, ${z.toStringAsFixed(1)}) misses the rail holes by ${math.max(across, off).toStringAsFixed(1)} mm.');
      }
    }
    final depth = depthBehindEars(s);
    if (depth < s.size.$2 * .9) fail('rack-depth', 'reaches ${depth.round()} mm behind its ears, but it is ${s.size.$2.round()} mm deep: the chassis is missing.');
  }
  return out;
}
