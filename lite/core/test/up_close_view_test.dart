import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  final lib = ShapeLibrary({
    for (final f in ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json'])
      for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
  });

  Room room() {
    final r = Room(id: 'r', name: 'R', left: 3600, right: 3600)..shapes = lib;
    final def = lib.shapes['tecmojo-11120102-16u']!;
    r.objects.add(RoomObject(
        id: 'rack', kind: 'rack', name: 'Rack', shape: def.id, a: 300, b: 1400, w: def.size.$1, d: def.size.$2, h: def.size.$3, rot: 90, units: 16,
        slots: [RackSlot(u: (1, 1), name: 'UPS'), RackSlot(u: (2, 3), name: 'Server')]));
    return r;
  }

  test("an open-frame rack's units span its rails, where the gear is drawn", () {
    final r = room();
    final rack = r.object('rack')!;
    for (final s in rack.slots) {
      final q = slotQuad(r, rack, s)!;
      final width = math.sqrt(math.pow(q[1].$1 - q[0].$1, 2) + math.pow(q[1].$2 - q[0].$2, 2));
      expect(width, closeTo(482.6, .5), reason: 'the full 19 in, not one upright');
      expect(q[0].$3 - q[3].$3, closeTo((s.u.$2 - s.u.$1 + 1) * rackUnitMm, .5));
      // The drawn gear's front sits on the same plane, inside the quad.
      final cam = objectViewpoint(r, rack, 1280, 800);
      final mid = cam.project(((q[0].$1 + q[2].$1) / 2, (q[0].$2 + q[2].$2) / 2, (q[0].$3 + q[2].$3) / 2));
      expect(pickSlot(r, rack, cam, mid.$1, mid.$2), same(s));
    }
  });

  test('up close, what stands in front of the thing is cut away, not what holds it or what is behind', () {
    final r = room();
    r.objects.addAll([
      RoomObject(id: 'chair', kind: 'chair', name: 'Chair', a: 800, b: 1400, w: 600, d: 600, h: 1100),
      RoomObject(id: 'cup', kind: 'box', name: 'Cup', a: 800, b: 1400, w: 80, d: 80, h: 100, on: 'chair'),
      RoomObject(id: 'aside', kind: 'chair', name: 'Aside', a: 800, b: 2600, w: 600, d: 600, h: 1100),
      RoomObject(id: 'rug', kind: 'rug', name: 'Rug', a: 1000, b: 1400, w: 1600, d: 1200, h: 10),
    ]);
    final rack = r.object('rack')!;
    expect(inFrontOf(r, rack), {'chair', 'cup'});
    final drawn = cutaway(r, inFrontOf(r, rack));
    expect(drawn.objects.map((o) => o.id), ['rack', 'aside', 'rug']);
    expect(identical(drawn.object('rack'), rack), isTrue, reason: 'a tap on what is drawn picks the real thing');
  });
}
