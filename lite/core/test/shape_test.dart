import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

Map<String, Object?> _nas() => {
      'id': 'test-nas',
      'name': 'Test NAS',
      'kind': 'nas',
      'size': [166, 223, 199],
      'basis': 'spec',
      'sources': [
        {'url': 'https://example.com/spec.pdf', 'what': 'dimensions', 'seen': '2026-12-01'}
      ],
      'maker': 'Example',
      'palette': {'body': 'grey.1'},
      'parts': [
        {'id': 'body', 'shape': 'rbox', 'at': [0, 0, 0], 'size': [166, 223, 199], 'r': 8, 'color': 'body', 'faces': {'front': 'bays'}}
      ],
      'snaps': [
        {'id': 'top', 'kind': 'surface', 'at': [0, 0, 199], 'size': [166, 223]}
      ],
    };

void main() {
  test('built-in shapes are valid and match lite/shapes/builtin.json', () {
    for (final j in builtinShapeJson) {
      expect(validateShape(j), isEmpty, reason: '${j['id']}');
    }
    final file = File('../shapes/builtin.json');
    final want = '${prettyShapeJson({'set': 'builtin', 'name': 'Built-in shapes', 'shapes': builtinShapeJson})}\n';
    if (Platform.environment['UPDATE_SHAPES'] != null) file.writeAsStringSync(want);
    expect(file.readAsStringSync(), want, reason: 'run with UPDATE_SHAPES=1 to refresh lite/shapes/builtin.json');
  });

  test('the bundled equipment set is made from lite/shapes/sets/equipment.csv, every line citing its page', () {
    final (good, bad) = shapesFromSpecs(File('../shapes/sets/equipment.csv').readAsStringSync());
    expect(bad, isEmpty);
    expect(good.length, greaterThanOrEqualTo(10));
    for (final s in good) {
      expect(s.basis, 'spec', reason: s.id);
      expect(s.sources.single.url, startsWith('https://'), reason: s.id);
    }
    final file = File('../app/assets/shapes/equipment.json');
    final want = '${prettyShapeJson({'set': 'equipment', 'name': 'Equipment (from spec sheets)', 'shapes': [for (final s in good) s.toJson()]})}\n';
    if (Platform.environment['UPDATE_SHAPES'] != null) file.writeAsStringSync(want);
    expect(file.readAsStringSync(), want, reason: 'run with UPDATE_SHAPES=1 to refresh the bundled set');
  });

  test('hand-modelled shapes (lite/shapes/library/<id>.json) are all valid and bundled', () {
    final files = Directory('../shapes/library').listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final good = <ShapeDef>[];
    for (final f in files) {
      final (shapes, bad) = parseShapeSet(jsonDecode(f.readAsStringSync()));
      expect(bad, isEmpty, reason: f.path);
      for (final s in shapes) {
        expect(f.uri.pathSegments.last, '${s.id}.json', reason: 'one shape per file, named by its id');
        expect(builtinShapes.containsKey(s.id), isFalse, reason: '${s.id} is a built-in id');
      }
      good.addAll(shapes);
    }
    final file = File('../app/assets/shapes/library.json');
    final want = '${prettyShapeJson({'set': 'library', 'name': 'Modelled', 'shapes': [for (final s in good) s.toJson()]})}\n';
    if (Platform.environment['UPDATE_SHAPES'] != null) file.writeAsStringSync(want);
    expect(file.existsSync() ? file.readAsStringSync() : '', want, reason: 'run with UPDATE_SHAPES=1 to refresh lite/app/assets/shapes/library.json');
  });

  test('a shape reads back the same after writing', () {
    final s = ShapeDef.parse(_nas())!;
    expect(s.toJson()..remove('v'), {..._nas()});
    expect(s.inkOf(s.parts.first), ('grey', 1));
    expect(s.surfaces, [199]);
  });

  test('the validator refuses mistakes with a sentence naming the field', () {
    String why(void Function(Map<String, Object?> j) change) {
      final j = _nas();
      change(j);
      final p = validateShape(j);
      expect(p, isNotEmpty);
      return p.join(' ');
    }

    expect(why((j) => j['colour'] = 'red'), contains('unknown field "colour"'));
    expect(why((j) => j['id'] = 'Bad Id'), contains('id must be'));
    expect(why((j) => (j['parts'] as List).first['color'] = 'purple.9'), contains('color "purple.9"'));
    expect(why((j) => (j['parts'] as List).first['faces'] = {'front': 'sparkles'}), contains('decoration "sparkles"'));
    expect(why((j) => (j['parts'] as List).first['at'] = [50, 0, 0]), contains('reaches outside'));
    expect(why((j) => (j['parts'] as List).first['shape'] = 'sphere'), contains('shape must be one of'));
    expect(why((j) => j['sources'] = []), contains('basis "spec" needs'));
    expect(why((j) => j['size'] = [0, 1, 1]), contains('size must be'));
    expect(why((j) => (j['parts'] as List).first['r'] = 100), contains('at most half'));
    expect(why((j) => j['basis'] = 'vibes'), contains('basis must be'));
    // x- fields are free for tools.
    expect(validateShape({..._nas(), 'x-photo': 'front.jpg'}), isEmpty);
  });

  test('every face of every primitive points out of it, at any turn', () {
    for (final prim in shapePrims) {
      for (final rot in [0.0, 30.0, 90.0, 225.0]) {
        final o = RoomObject(id: 'o', kind: 'box', name: 'o', a: 1000, b: 1000, w: 300, d: 200, h: 100, rot: rot);
        final b = SceneBox(object: o, part: 'p', a: 1000, b: 1000, z: 0, w: 300, d: 200, h: 100, rot: rot, prim: prim, r: 30, low: 0.4, sides: 10);
        final faces = b.faces();
        expect(faces.length, greaterThanOrEqualTo(prim == 'wedge' ? 6 : 6), reason: prim);
        for (final f in faces) {
          final cs = f.corners;
          final c = cs.fold<P3>((0, 0, 0), (s, p) => (s.$1 + p.$1 / cs.length, s.$2 + p.$2 / cs.length, s.$3 + p.$3 / cs.length));
          final out = (c.$1 - 1000, c.$2 - 1000, c.$3 - 50);
          final n = f.normal;
          expect(n.$1 * out.$1 + n.$2 * out.$2 + n.$3 * out.$3, greaterThan(0), reason: '$prim rot $rot ${f.side}');
        }
      }
    }
  });

  test('a cylinder and a rounded box keep a named front for decorations', () {
    final o = RoomObject(id: 'o', kind: 'box', name: 'o', a: 0, b: 0, w: 100, d: 100, h: 100);
    final r = SceneBox(object: o, part: 'p', a: 0, b: 0, z: 0, w: 100, d: 100, h: 100, rot: 0, prim: 'rbox', r: 10).faces();
    expect(r.map((f) => f.side).toSet(), containsAll(['front', 'back', 'left', 'right', 'top', 'bottom', 'edge']));
    final cyl = SceneBox(object: o, part: 'p', a: 0, b: 0, z: 0, w: 100, d: 100, h: 100, rot: 0, prim: 'cylinder', sides: 8).faces();
    expect(cyl.where((f) => f.side == 'side'), hasLength(8));
    expect(cyl.firstWhere((f) => f.side == 'top').corners, hasLength(8));
  });

  test('objects are drawn from their shape, stretched to their size', () {
    final room = Room(id: 'r', name: 'R');
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: 1000, b: 400, w: 2800, d: 700, h: 740);
    room.objects.add(desk);
    final parts = boxesOf(room, desk);
    expect(parts.map((p) => p.part), containsAllInOrder(['leg-lb', 'leg-rb', 'leg-lf', 'leg-rf', 'top']));
    expect(parts.last.w, 2800);
    expect(parts.first.w, closeTo(100, 0.01)); // legs widen with the desk
    expect(parts.last.decorOn('top'), 'wood');
    expect(parts.last.ink, ('warm', 3));

    // A shape from the shared folder, picked by the object's `shape`.
    room.shapes = ShapeLibrary({'test-nas': ShapeDef.parse(_nas())!});
    final nas = RoomObject(id: 'nas', kind: 'nas', name: 'NAS', a: 500, b: 500, w: 166, d: 223, h: 199, shape: 'test-nas', on: 'desk');
    room.objects.add(nas);
    expect(boxesOf(room, nas).single.prim, 'rbox');
    expect(room.baseOf(nas), 740);
    // Unknown shape and kind: a plain box.
    final odd = RoomObject(id: 'odd', kind: 'thing', name: 'Odd', a: 2000, b: 2000, w: 100, d: 100, h: 100, shape: 'missing');
    expect(boxesOf(room, odd).single.part, 'body');
    expect(RoomObject.fromJson(nas.toJson())!.shape, 'test-nas');
  });

  test('a shelf is stood on at its top surface; a corner desk at 740', () {
    final room = Room(id: 'r', name: 'R');
    final cd = RoomObject(id: 'cd', kind: 'corner-desk', name: 'D', a: 800, b: 800, w: 1600, d: 1600, h: 740);
    final shelf = RoomObject(id: 'sh', kind: 'shelf', name: 'S', a: 2500, b: 200, w: 800, d: 300, h: 900);
    room.objects.addAll([cd, shelf]);
    expect(room.topOf(cd), 740);
    expect(room.topOf(shelf), closeTo(900, 0.01));
  });

  test('shapes are versioned in the shared folder', () {
    final root = Directory.systemTemp.createTempSync('shapes');
    addTearDown(() => root.deleteSync(recursive: true));
    final store = ShapeStore(root.path, 'dev1');
    store.put(ShapeDef.parse(_nas())!);
    expect(File('${root.path}/model/shapes/test-nas/shape.json').existsSync(), isTrue);
    expect(ShapeStore(root.path, 'dev2').get('test-nas')!.maker, 'Example');
  });

  test('a spec list makes a set of shapes from templates, each citing its sheet', () {
    const csv = '''id,name,template,w,d,h,maker,model,kind,color,url,seen,basis,note
# comment lines are skipped
ex-ds224,"Example DS224+, 2-bay",nas,108,232,166,Example,DS224+,,grey.1,https://example.com/ds224,2026-12-01,,
ex-hs5,Example HS5,studio-monitor,170,222,285,Example,HS5,speaker,grey.11,https://example.com/hs5,2026-12-01,,
ex-bad,Bad,teapot,1,1,1,,,,,,,,
ex-guess,Guessed box,mini-pc,100,100,40,,,,,,,,"measured with a ruler, roughly"
''';
    final (good, bad) = shapesFromSpecs(csv);
    expect(good.map((s) => s.id), ['ex-ds224', 'ex-hs5', 'ex-guess']);
    final ds = good.first;
    expect(ds.name, 'Example DS224+, 2-bay');
    expect(ds.size, (108.0, 232.0, 166.0));
    expect(ds.basis, 'spec');
    expect(ds.sources.single.url, 'https://example.com/ds224');
    expect(ds.palette['body'], 'grey.1');
    expect(ds.tags, contains('example'));
    expect(ds.tags, isNot(contains('template')));
    expect(good[1].kind, 'speaker');
    expect(good[2].basis, 'estimated');
    expect(good[2].sources.single.note, contains('ruler'));
    expect(bad.single, contains('template "teapot"'));
    // Every part still fits inside the new size.
    for (final s in good) {
      expect(validateShape(s.toJson()), isEmpty);
    }
  });

  test('the inbox takes in good files and sets bad ones aside with reasons', () {
    final root = Directory.systemTemp.createTempSync('inbox');
    addTearDown(() => root.deleteSync(recursive: true));
    final inbox = Directory('${root.path}/shapes/inbox')..createSync(recursive: true);
    File('${inbox.path}/one.json').writeAsStringSync(jsonEncode(_nas()));
    final bad = {..._nas(), 'id': 'bad-one', 'palette': {'body': 'teal.2'}};
    File('${inbox.path}/set.json').writeAsStringSync(jsonEncode({'set': 'mixed', 'shapes': [{..._nas(), 'id': 'good-two'}, bad]}));
    File('${inbox.path}/specs.csv').writeAsStringSync('id,name,template,w,d,h\nsw-8,Switch 8,switch,158,101,26\n');
    final log = takeInShapes(root.path, 'dev1', now: DateTime.utc(2026, 12, 1));
    expect(log, hasLength(3));
    final store = ShapeStore(root.path, 'dev1');
    expect(store.ids()..sort(), ['good-two', 'sw-8', 'test-nas']);
    expect(File('${inbox.path}/one.json').existsSync(), isFalse);
    final why = File('${inbox.path}/rejected/set.json.problems.txt').readAsStringSync();
    expect(why, contains('Took in 1: good-two.'));
    expect(why, contains('"bad-one": palette "body"'));
  });

  test('a model is asked with the schema, and its JSON found in the answer', () {
    final p = shapePrompt('Yamaha HS5: 170 x 222 x 285 mm, black', problems: ['part "body": reaches outside']);
    expect(p, contains('Decorations: rack'));
    expect(p, contains('Yamaha HS5'));
    expect(p, contains('reaches outside'));
    expect(jsonInAnswer('Sure! ```json\n{"id": "x"}\n``` hope that helps'), {'id': 'x'});
    expect(jsonInAnswer('no json here'), isNull);
  });

  test('a turned part scales along its own axes', () {
    final p = ShapePart(id: 'p', shape: 'box', at: (10, 20, 0), size: (100, 50, 10), rot: 90);
    final s = p.scaled((2, 3, 1));
    // Turned a quarter, its width runs along the shape's depth.
    expect(s.size, (300.0, 100.0, 10.0));
    expect(s.at, (20.0, 60.0, 0.0));
  });

  test('an open space (a project area) has a floor and no walls', () {
    final area = Room(id: 'bench', name: 'Workbench', layout: 'open', left: 2000, right: 1200);
    final back = Room.fromJson(jsonDecode(jsonEncode(area.toJson())))!;
    expect(back.layout, 'open');
    expect(back.walled, isFalse);
    expect(Room.fromJson({'id': 'x', 'name': 'X'})!.layout, 'corner');
    expect(Room.fromJson({'id': 'x', 'name': 'X', 'layout': 'spiral'})!.layout, 'corner');
    // Dropped near the edge, nothing backs onto a wall that isn't there.
    final o = RoomObject(id: 'o', kind: 'box', name: 'O', a: 600, b: 100, w: 200, d: 200, h: 200, rot: 30);
    area.objects.add(o);
    settle(area, o);
    expect(o.rot, 30);
    expect(o.b, greaterThanOrEqualTo(100));
    final cam = roomViewpoint(area, 400, 800);
    final (x, y, _) = cam.project((1000, 600, 0));
    expect(pickSurface(area, cam, x, y), 'floor');
    final (wx, wy, _) = cam.project((1000, 0, 1500));
    expect(pickSurface(area, cam, wx, wy), isNot('left-wall'));
  });

  test('solid geometry is checked with the shape: a bad outline or an open mesh refuses the file', () {
    Map<String, Object?> base(Map<String, Object?> solid) => {
          'id': 'blob',
          'name': 'Blob',
          'kind': 'box',
          'size': [100, 100, 100],
          'palette': {'body': 'grey.5'},
          'parts': [
            {'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [100, 100, 100]},
          ],
          ...solid,
        };
    final good = base({
      'x-pixel-profiles': [
        {'part': 'body', 'outline': [[0, 0], [1, 0], [0.5, 1]], 'bevel': 0.1},
      ],
    });
    expect(validateShape(good), isEmpty);
    final shape = ShapeDef.parse(good)!;
    expect(ShapeSolids.of(shape).parts, {'body'});

    // A crossing outline and a mesh with a hole are refused before the room
    // ever sees them.
    expect(validateShape(base({
      'x-pixel-profiles': [
        {'part': 'body', 'outline': [[0, 0], [1, 1], [1, 0], [0, 1]]},
      ],
    })), isNotEmpty);
    expect(validateShape(base({
      'x-pixel-meshes': [
        {'part': 'body', 'vertices': [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]], 'triangles': [[0, 2, 1], [0, 1, 3], [0, 3, 2]]},
      ],
    })).join(), contains('closed'));
    expect(validateShape(base({
      'x-pixel-rods': [
        {'part': 'nope', 'diameter': 0.1, 'path': [[0, 0, 0], [1, 1, 1]]},
      ],
    })), isNotEmpty);
  });
}
