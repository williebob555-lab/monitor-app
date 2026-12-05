import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

Map<String, dynamic> trial(String id) =>
    jsonDecode(File('../shapes/examples/$id.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  test('the ProDI compiles into one case with opposing live connectors', () {
    final problems = <String>[];
    final shape = readAuthoredShape(trial('radial-prodi'), problems);
    expect(problems, isEmpty);
    expect(shape, isNotNull);
    final ports = {for (final port in shapePorts(shape!)) port.id: port};
    expect(ports.keys, unorderedEquals(['input', 'thru', 'output']));
    expect(ports['input']!.dir, (0.0, 1.0, 0.0));
    expect(ports['output']!.dir, (0.0, -1.0, 0.0));
    expect(
        ShapeSolids.of(shape).parts, containsAll(['panel-input', 'rim-input']));
    final roundTrip =
        ShapeDef.parse(jsonDecode(jsonEncode(shape.toJson())), problems);
    expect(roundTrip, isNotNull);
    expect(
        checkEquipmentReference(roundTrip!, trial('radial-prodi')['reference']),
        isEmpty);
  });

  test('the SM57 has a tapered solid, head ribs and an open connector', () {
    final problems = <String>[];
    final shape = readAuthoredShape(trial('shure-sm57'), problems);
    expect(problems, isEmpty);
    expect(shape, isNotNull);
    expect(shapePorts(shape!).single.dir, (0.0, 0.0, -1.0));
    expect(
        shape.parts.singleWhere((p) => p.id == 'band-1').taper, greaterThan(1));
    expect(shape.parts.singleWhere((p) => p.id == 'rib-7').copies(),
        hasLength(16));
  });

  test('a plausible socket at the wrong position fails only the evidence gate',
      () {
    final record = trial('radial-prodi');
    final recipe = record['recipe'] as Map;
    (recipe['features'] as List).first['at'] = [-24, 15.5];
    final problems = <String>[];
    expect(readAuthoredShape(recipe, problems), isNotNull);
    expect(problems, isEmpty);
    expect(readAuthoredShape(record, problems), isNull);
    expect(problems.join(' '), contains('expected input-well'));
  });

  test('the product reference catches an incorrect button outline', () {
    final record = trial('radial-prodi');
    final recipe = record['recipe'] as Map;
    final pad = (recipe['features'] as List)[2] as Map;
    final problems = <String>[];
    pad['round'] = false;
    expect(readAuthoredShape(recipe, problems), isNotNull);
    expect(problems, isEmpty);
    expect(readAuthoredShape(record, problems), isNull);
    expect(problems.join(' '), contains('saw pad'));
    pad.remove('round');
    problems.clear();
    expect(readAuthoredShape(recipe, problems), isNull);
    expect(problems.single, contains('pad needs round:true'));
  });

  test('rejects overlapping hardware before making any model', () {
    final recipe = trial('radial-prodi')['recipe'] as Map;
    final features = recipe['features'] as List;
    features[2]['at'] = [-17, 15.5];
    final problems = <String>[];
    expect(readAuthoredShape(recipe, problems), isNull);
    expect(problems, ['pad overlaps input.']);
  });

  test('rejects an enclosure whose bore leaves no wall behind it', () {
    final recipe = trial('radial-prodi')['recipe'] as Map;
    (recipe['features'] as List).first['size'] = [6.35, 60];
    final problems = <String>[];
    expect(readAuthoredShape(recipe, problems), isNull);
    expect(problems, ['input extends beyond its enclosure.']);
  });

  test('opposing views alone cannot establish cross-section', () {
    final record = trial('radial-prodi');
    (record['reference']['probes'] as List)
        .removeWhere((p) => p['view'] != 'front' && p['view'] != 'rear');
    final problems = <String>[];
    expect(readAuthoredShape(record, problems), isNull);
    expect(problems, contains(contains('two perpendicular axes')));
  });
}
