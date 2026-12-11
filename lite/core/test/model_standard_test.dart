import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

/// Wilson's modeling standard (docs/MODELING-STANDARD.md), the checks a
/// program can make, run on every shape in the catalog.
void main() {
  final lib = <ShapeDef>[
    ...builtinShapes.values,
    for (final f in ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json']) ...parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1,
  ];

  /// Models still short of the standard, each with what it lacks. The list
  /// may only shrink: a model that starts passing must leave it.
  const knownGaps = {
    // The music store's generic stock: placeholders until each is a real
    // make and model.
    'store-eq-2u', 'store-mixer-1u', 'store-power-amp-2u', 'store-wireless-1u',
  };

  test('every model in the catalog meets the checkable parts of the standard', () {
    final failing = <String, List<String>>{};
    for (final s in lib) {
      final p = checkModelStandard(s);
      if (p.isNotEmpty) failing[s.id] = [for (final x in p) '${x.rule}: ${x.text}'];
    }
    final fresh = {for (final e in failing.entries) if (!knownGaps.contains(e.key)) e.key: e.value};
    expect(fresh, isEmpty);
    expect(knownGaps.difference(failing.keys.toSet()), isEmpty, reason: 'these now pass: take them off knownGaps');
  });

  test('the benchmark assembly is modelled from the maker: Tecmojo 16U, its shelf, the MOTU 828', () {
    final byId = {for (final s in lib) s.id: s};
    final rack = byId['tecmojo-11120102-16u']!, shelf = byId['tecmojo-11120102-shelf']!, motu = byId['motu-828-2024']!;
    expect(rack.maker, 'Tecmojo');
    expect(rack.tags, contains('open-frame'));
    for (final g in [shelf, motu]) {
      expect(checkModelStandard(g), isEmpty, reason: g.id);
      expect(rackScrews(g), isNotEmpty, reason: g.id);
    }
    // The 828's chassis is 12.25 in deep behind its faceplate (user guide p. 9).
    expect(depthBehindEars(motu), greaterThan(280));
  });

  test('the checks catch the mistakes they are for', () {
    ShapeDef gear(Map<String, Object?> extra) {
      final problems = <String>[];
      final d = ShapeDef.parse({
          'v': 1, 'id': 'test-gear', 'name': 'Test gear', 'kind': 'audio-interface', 'maker': 'Acme', 'model': 'X1',
          'size': [482.6, 200, 44], 'tags': ['19-inch'],
          'sources': [{'url': 'https://example.com/x1', 'what': 'drawing'}],
          'palette': {'case': 'grey.1'},
          'parts': [{'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [440, 200, 44], 'color': 'case'}],
          ...extra,
        }, problems);
      expect(problems, isEmpty);
      return d!;
    }

    expect(checkModelStandard(gear({})).map((p) => p.rule), contains('rack-ears'));
    final ok = gear({'snaps': [{'id': 'rack-ears', 'kind': 'rack', 'at': [0, 100, 0]}], 'x-rack': {'screws': [[-232.55, 6.35], [232.55, 38.1]]}});
    expect(checkModelStandard(ok), isEmpty);
    final off = gear({'snaps': [{'id': 'rack-ears', 'kind': 'rack', 'at': [0, 100, 0]}], 'x-rack': {'screws': [[-232.55, 22.0 + 4], [232.55, 38.1]]}});
    expect(checkModelStandard(off).map((p) => p.rule), contains('rack-holes'));

    // 10-inch gear (the GeeekPi monitor's rack): its own width and hole span.
    final ears = {'snaps': [{'id': 'rack-ears', 'kind': 'rack', 'at': [0, 100, 0]}], 'parts': [{'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [220, 200, 44], 'color': 'case'}]};
    final ten = gear({...ears, 'size': [250, 200, 44], 'tags': ['10-inch rack', '1u'], 'x-rack': {'screws': [[-118.26, 6.35], [118.26, 38.1]]}});
    expect(checkModelStandard(ten), isEmpty);
    final tenOn19 = gear({...ears, 'size': [250, 200, 44], 'tags': ['10-inch rack', '1u'], 'x-rack': {'screws': [[-232.55, 6.35], [232.55, 38.1]]}});
    expect(checkModelStandard(tenOn19).map((p) => p.rule), contains('rack-holes'));
    final tenTooWide = gear({...ears, 'tags': ['10-inch rack', '1u'], 'x-rack': {'screws': [[-118.26, 6.35], [118.26, 38.1]]}});
    expect(checkModelStandard(tenTooWide).map((p) => p.rule), contains('rack-size'));
  });

  test('in the Tecmojo, the 828 and the shelf hang on the rails by their ears, screws in the rail holes, clear of the rear', () {
    final shapes = ShapeLibrary({for (final s in lib) s.id: s});
    final frame = shapes.shapes['tecmojo-11120102-16u']!;
    final rack = RoomObject(id: 'rack', kind: 'rack', name: 'Rack', shape: frame.id, a: 1000, b: 800, w: frame.size.$1, d: frame.size.$2, h: frame.size.$3, units: 16, slots: [
      RackSlot(u: (5, 5), name: 'Shelf', product: 'tecmojo-11120102-shelf'),
      RackSlot(u: (10, 10), name: 'MOTU 828', product: 'motu-828-2024'),
    ]);
    final room = Room(id: 'r', name: 'R', left: 3000, right: 3000)
      ..shapes = shapes
      ..objects.add(rack);
    final gear = rackGear(room, rack);
    final motu = gear.firstWhere((g) => g.shape == 'motu-828-2024');
    final ears = rackEars(shapes.shapes['motu-828-2024']!)!;
    final rails = frame.snaps.firstWhere((x) => x.id == 'rails').at;
    // rot 0 faces +b: the 828's mounting plane is on the rack's.
    expect(motu.b + ears.$2, closeTo(rack.b + rails.$2, .01));
    expect(motu.z, closeTo(rails.$3 + 9 * rackUnitMm, .01));
    final screws = gear.where((g) => g.kind == 'screw').toList();
    expect(screws, hasLength(6));
    for (final s in screws) {
      // Every screw centre on a rail hole: 232.55 mm either side, at a hole height.
      expect(((s.a - rack.a).abs() - 232.55).abs(), lessThan(.01));
      final zc = s.z + s.h / 2 + .16 - rails.$3;
      final inUnit = zc - (zc / rackUnitMm).floor() * rackUnitMm;
      expect(rackHolesInUnit.any((h) => (h - inUnit).abs() < .01), isTrue, reason: '$zc');
    }
    expect(checkRackAssembly(room, rack), isEmpty);
    rack.slots.add(RackSlot(u: (10, 10), name: 'Second', product: 'motu-828-2024'));
    expect(checkRackAssembly(room, rack).single, contains('both in U10'));
  });
}
