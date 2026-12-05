import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/panel_art.dart';
import 'package:monitor_lite/src/room/pixel_profiles.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/shapes.dart';
import 'package:monitor_lite/src/theme.dart';

import 'room_page_test.dart' show at, fixture, open, page;

void main() {
  tearDown(() => ShapeLibrary.active = ShapeLibrary.builtin);

  testWidgets('the phone-width shape tray filters the catalog and returns the selected shape', (tester) async {
    final catalog = (await tester.runAsync(() => loadShapes(null, 'laptop')))!;
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ShapeDef? picked;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: Builder(builder: (context) => FilledButton(
        onPressed: () async => picked = await pickShape(context, catalog, me: 'laptop'),
        child: const Text('Open tray'),
      ))),
    ));
    await tester.tap(find.text('Open tray'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'no equipment matches');
    await tester.pump();
    expect(find.text('No shapes match this search.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'yamaha hs5');
    await tester.pump();
    await tester.tap(find.text(catalog.library['yamaha-hs5']!.name));
    await tester.pumpAndSettle();
    expect(picked?.id, 'yamaha-hs5');
  });

  testWidgets('the bundled equipment set loads, and a shape dropped in the inbox is taken in', (tester) async {
    final st = fixture(tester);
    final inbox = Directory('${st.folder.root}/shapes/inbox')..createSync(recursive: true);
    final mine = {...builtinShapeJson.firstWhere((j) => j['id'] == 'speaker'), 'id': 'my-speaker', 'name': 'My speaker'};
    File('${inbox.path}/mine.json').writeAsStringSync(jsonEncode(mine));
    // Older than the settle time, as a synced file would be.
    File('${inbox.path}/mine.json').setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 1)));
    final c = (await tester.runAsync(() => loadShapes(st.folder.root, st.host.id)))!;
    for (final s in c.library.shapes.values) {
      expect(PixelProfiles.of(s).problems, isEmpty, reason: '${s.name} artwork failed validation.');
    }
    expect(c.groups.map((g) => g.$1), ['Furniture and basics', 'Equipment (from spec sheets)', 'Modelled', 'Your shapes']);
    expect(c.library['yamaha-hs5']!.basis, 'spec');
    expect(c.library['my-speaker']!.name, 'My speaker');
    expect(ShapeLibrary.active['dell-u2723qe'], isNotNull);
    final pod = c.library['line-6-pod-go']!;
    expect(pod.parts.where((part) => part.id.startsWith('parameter-knob-')), hasLength(5));
    expect(pod.parts.where((part) => part.id.endsWith('-switch') && part.id != 'power-switch'), hasLength(8));
    final chassis = pod.parts.singleWhere((part) => part.id == 'chassis');
    final pivot = pod.parts.singleWhere((part) => part.id == 'treadle-pivot-carrier');
    final heel = pod.parts.singleWhere((part) => part.id == 'heel-treadle');
    final middle = pod.parts.singleWhere((part) => part.id == 'narrow-treadle');
    final toe = pod.parts.singleWhere((part) => part.id == 'wide-treadle');
    expect(chassis.at.$3, 0);
    final rearDeckHeight = chassis.at.$3 + chassis.size.$3;
    expect([toe.at.$3, middle.at.$3, heel.at.$3], everyElement(greaterThan(rearDeckHeight)));
    for (final (rear, front) in [(toe, middle), (middle, heel)]) {
      expect(rear.at.$2 + rear.size.$2 / 2, greaterThan(front.at.$2 - front.size.$2 / 2));
      final seamHeight = rear.at.$3 + rear.size.$3 * rear.low;
      expect(seamHeight, closeTo(front.at.$3 + front.size.$3, 1));
    }
    final deckAtPivot = rearDeckHeight - (1 - chassis.low) * chassis.size.$3 *
        (pivot.at.$2 + chassis.size.$2 / 2) / chassis.size.$2;
    expect(pivot.at.$3, lessThan(deckAtPivot));
    expect(pivot.at.$3 + pivot.size.$3, greaterThan(heel.at.$3));
    expect(pivot.size.$2, lessThan(heel.size.$2));
    expect(chassis.faces['back'], 'panel:line-6-pod-go-rear');
    for (final face in pod.parts.expand((part) => part.faces.values)) {
      expect(Textures.shapeFace(face.substring('panel:'.length)), isNotNull, reason: 'Missing bundled texture $face');
    }
    expect(File('${inbox.path}/mine.json').existsSync(), isFalse);
  });

  testWidgets('editing a catalog shape keeps its precise dimensions and checks changed sizes', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    final c = (await tester.runAsync(() => loadShapes(st.folder.root, st.host.id)))!;
    final s = page(tester);
    s.addShape(c.library['synology-ds224plus']!);
    await tester.pump();
    final o = s.room.objects.last;
    expect((o.shape, o.kind, o.w, o.d, o.h), ('synology-ds224plus', 'nas', 108, 232.2, 165));
    expect(boxesOf(s.room, o).map((b) => b.prim), ['rbox', 'panel']);
    // Saved, and the shape id is in the room file.
    expect(RoomStore(st.folder.root, 'laptop').list().single.objects.last.shape, 'synology-ds224plus');

    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    expect(find.textContaining('108 × 232.2 × 165 mm'), findsOneWidget);
    await tester.tap(find.byTooltip('Change'));
    await tester.pumpAndSettle();
    final depth = find.widgetWithText(TextField, 'Depth');
    final width = find.widgetWithText(TextField, 'Width');
    final save = find.widgetWithText(FilledButton, 'Save');
    expect(tester.widget<TextField>(depth).controller!.text, '232.2');
    await tester.enterText(width, '0');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(find.text('Enter a size above zero'), findsOneWidget);
    expect(RoomStore(st.folder.root, 'laptop').list().single.objects.last.w, 108);

    await tester.ensureVisible(width);
    await tester.enterText(width, '12.5 cm');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final saved = RoomStore(st.folder.root, 'laptop').list().single.objects.last;
    expect((saved.w, saved.d, saved.h), (125, 232.2, 165));
  });

  testWidgets('a project space is a separate open floor, and the switcher goes back to the room', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    final s = page(tester);
    final main = s.room.id;
    await s.newSpace(name: 'Workbench');
    await tester.pumpAndSettle();
    expect(s.room.name, 'Workbench');
    expect(s.room.walled, isFalse);
    final spaces = s.spaces();
    expect(spaces.map((r) => r.walled), [true, false]); // the room first
    await tester.tap(find.byKey(const ValueKey('space-switcher')));
    await tester.pumpAndSettle();
    expect(find.text('New project space'), findsOneWidget);
    await tester.tap(find.text(spaces.first.name));
    await tester.pumpAndSettle();
    expect(s.room.id, main);
  });

  testWidgets('music setup seats both instruments and saves the 828 in the rack', (tester) async {
    final capture = Platform.environment['MUSIC_SETUP_SHOT'];
    if (capture != null) await tester.runAsync(() => Textures.loadFor('carpet-blue', 'paint-grey', 'paint-grey'));
    final st = fixture(tester);
    await open(tester, st);
    final s = page(tester);
    final catalog = (await tester.runAsync(() => loadShapes(st.folder.root, st.host.id)))!;
    await tester.pump();
    final main = s.room.id;
    await tester.tap(find.byKey(const ValueKey('space-switcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New music setup'));
    await tester.pumpAndSettle();

    final rooms = RoomStore(st.folder.root, st.host.id);
    final saved = rooms.get(s.room.id)!..shapes = catalog.library;
    expect(saved.id, isNot(main));
    expect(rooms.get(main), isNotNull);
    expect(saved.check(), isEmpty);
    final bass = saved.object('bass')!;
    final mic = saved.object('mic')!;
    final stand = saved.object('bass-stand')!;
    final micStand = saved.object('mic-stand')!;
    expect((bass.on, bass.a, bass.b), (stand.id, stand.a, stand.b));
    expect((mic.on, mic.a, mic.b), (micStand.id, micStand.a, micStand.b));
    final bassFloor = boxesOf(saved, bass).singleWhere((b) => b.part == 'bottom-strap-button');
    final cradle = boxesOf(saved, stand).singleWhere((b) => b.part == 'cradle-crosspiece');
    expect(bassFloor.z, cradle.z + cradle.h);
    expect(saved.baseOf(mic), 1105);
    final bassShape = catalog.library.forObject(bass.shape, bass.kind);
    final bassParts = bassShape.parts;
    expect(bassParts.where((p) => RegExp(r'^tuner-[1-5]$').hasMatch(p.id)), hasLength(5));
    expect(bassShape.extra['x-pixel-rods'], hasLength(5));
    final strings = boxesOf(saved, bass).singleWhere((b) => b.part == 'five-strings');
    final solid = PixelProfiles.of(bassShape);
    expect(solid.problems, isEmpty);
    final stringFaces = solid.faces(strings, RoomCamera(target: strings.centre, yaw: 270, pitch: -10, zoom: 1));
    expect(stringFaces.any((f) => f.corners.any((corner) => corner.$3 > saved.baseOf(bass) + 1040)), isTrue);
    final jack = bassParts.singleWhere((part) => part.id == 'output-jack');
    expect(jack.faces['bottom'], 'panel:instrument-output-jack');
    expect(bassParts.where((part) => part.id.startsWith('bridge-saddle-')), hasLength(5));
    final bridge = bassParts.singleWhere((p) => p.id == 'bridge');
    final scale = bassParts.singleWhere((p) => p.id == 'nut').at.$3 + 1 - (bridge.at.$3 + 35);
    expect(scale, 889);
    for (final panel in bassParts.expand((p) => p.faces.values).toSet()) {
      expect(Textures.shapeFace(panel.substring(6)), isNotNull, reason: 'Missing face artwork $panel');
    }

    final rack = saved.object('audio-rack')!;
    final interface = rack.slots.single;
    expect((rack.shape, interface.u, interface.product), ('tecmojo-11120102-16u', (10, 10), 'motu-828-2024'));
    final panel = PanelArt.bundledFor(interface)!;
    expect(panel.info.parts, isEmpty);
    expect(PanelArt.bundledFor(RackSlot(u: (10, 10), product: 'motu-828-2024', face: 'rear')), isNull);

    if (capture != null) {
      await tester.runAsync(() async {
        const size = Size(848, 562);
        final live = RoomLive(level: (_) => null, value: (_, _) => null, name: (_) => null);
        final painter = RoomPainter(
          room: saved, cam: roomViewpoint(saved, size.width, size.height, yaw: 289, pitch: 25),
          live: live, panels: {RoomPainter.slotKey(rack, interface): panel}, tags: false, dpr: 1,
        );
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(size.width.toInt(), size.height.toInt());
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File(capture).writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
        picture.dispose();
      });
    }
  });

  testWidgets('a new concave solid can be traced, turned, and saved without entering JSON', (tester) async {
    final st = fixture(tester);
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: ShapePage(root: st.folder.root, me: 'laptop', edit: true)));
    await tester.ensureVisible(find.text('Start from an outline'));
    await tester.tap(find.text('Start from an outline'));
    await tester.pumpAndSettle();
    for (final (label, value) in [('Name', 'Curved shelf'), ('Width', '500'), ('Depth', '240'), ('Height', '360')]) {
      final input = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
      await tester.ensureVisible(input);
      await tester.enterText(input, value);
    }
    final grid = find.byKey(const ValueKey('shape-outline-grid'));
    await tester.ensureVisible(grid);
    final frame = tester.getRect(grid);
    for (final (x, y) in [(.1, .1), (.7, .1), (.45, .5), (.85, .85), (.1, .85)]) {
      await tester.tapAt(frame.topLeft + Offset(x * frame.width, y * frame.height));
    }
    await tester.pump();
    await tester.tap(find.text('Preview in 3D'));
    await tester.pumpAndSettle();
    final editor = tester.state<ShapePageState>(find.byType(ShapePage));
    expect(editor.problems, isEmpty);
    final shape = editor.shape!;
    expect((shape.name, shape.size), ('Curved shelf', (500.0, 240.0, 360.0)));
    final solid = PixelProfiles.of(shape);
    final room = Room(id: 'preview', name: 'Preview')..shapes = ShapeLibrary({shape.id: shape});
    final object = RoomObject(
      id: 'shelf', kind: 'box', name: shape.name, a: 400, b: 400,
      shape: shape.id, w: 500, d: 240, h: 360,
    );
    final part = boxesOf(room, object).single;
    final front = solid.faces(part, RoomCamera(target: part.centre, yaw: 270, pitch: 0, zoom: 1));
    final back = solid.faces(part, RoomCamera(target: part.centre, yaw: 90, pitch: 0, zoom: 1));
    expect(front.singleWhere((f) => f.side == 'front').corners, hasLength(5));
    expect(back.singleWhere((f) => f.side == 'back').corners, hasLength(5));
    await tester.drag(find.byType(ShapeView), const Offset(90, -160));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save to my shapes'));
    await tester.pump();
    expect(ShapeStore(st.folder.root, 'laptop').get(shape.id)!.extra, shape.extra);
  });

  testWidgets('measured equipment saves after the independent view checks pass', (tester) async {
    final st = fixture(tester);
    await tester.binding.setSurfaceSize(const Size(950, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(),
      home: ShapePage(root: st.folder.root, me: 'laptop', edit: true)));
    final editor = tester.state<ShapePageState>(find.byType(ShapePage));
    final source = File('../shapes/examples/radial-prodi.json').readAsStringSync();
    final wrong = jsonDecode(source) as Map;
    wrong['recipe']['features'][0]['at'] = [-24, 15.5];
    editor.text.text = jsonEncode(wrong);
    editor.check();
    await tester.pump();
    expect(editor.shape?.id, isNot('radial-prodi-study'));
    expect(editor.problems, contains(contains('expected input-well')));
    expect(tester.widget<IconButton>(find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Save to my shapes')).onPressed, isNull);

    editor.text.text = source;
    editor.check();
    await tester.pump();
    expect(editor.problems, isEmpty);
    expect(find.byType(ShapeView), findsOneWidget);
    await tester.tap(find.byTooltip('Save to my shapes'));
    await tester.pump();
    final saved = ShapeStore(st.folder.root, 'laptop').get('radial-prodi-study');
    expect(saved, isNotNull);
    expect(shapePorts(saved!).map((p) => p.id), unorderedEquals(['input', 'thru', 'output']));
  });

  testWidgets('a measured socket enclosure previews and saves without JSON editing', (tester) async {
    final st = fixture(tester);
    await tester.binding.setSurfaceSize(const Size(420, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: ShapePage(root: st.folder.root, me: 'laptop', edit: true),
    ));
    final start = find.text('Start with a recessed socket');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    Future<void> enter(String label, String value) async {
      final field = find.widgetWithText(TextField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    for (final (label, value) in [
      ('Name', 'Input enclosure'),
      ('Width', '90'),
      ('Depth', '55'),
      ('Height', '30'),
      ('From left edge', '61'),
      ('From bottom', '14'),
      ('Opening diameter', '6.35'),
      ('Recess depth', '70'),
    ]) {
      await enter(label, value);
    }
    final preview = find.widgetWithText(FilledButton, 'Preview in 3D');
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.textContaining('leave material behind'), findsOneWidget);
    await enter('Recess depth', '7.5');
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.byType(ShapeView), findsOneWidget);
    final editor = tester.state<ShapePageState>(find.byType(ShapePage));
    expect(editor.problems, isEmpty);
    final shape = editor.shape!;
    expect((shape.id, shape.size), ('input-enclosure', (90.0, 55.0, 30.0)));
    expect(ShapeSolids.of(shape).parts, {'enclosure', 'socket-liner'});
    await tester.drag(find.byType(ShapeView), const Offset(70, -25));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save to my shapes'));
    await tester.pump();
    final saved = ShapeStore(st.folder.root, 'laptop').get(shape.id)!;
    expect(saved.extra, shape.extra);
    expect(editor.note, 'Saved to your shapes.');
  });

  testWidgets('replacing a room rack with the Tecmojo frame keeps its placed equipment', (tester) async {
    final st = fixture(tester);
    final catalog = (await tester.runAsync(() => loadShapes(st.folder.root, st.host.id)))!;
    final frame = catalog.library['tecmojo-11120102-16u']!;
    final shelf = catalog.library['tecmojo-11120102-shelf']!;
    expect(frame.size, (519.9, 511.8, 712.0));
    expect(shelf.snaps.singleWhere((snap) => snap.kind == 'rack').id, 'rack-ears');
    expect(frame.parts.any((part) => part.id.contains('shelf')), isFalse);
    await open(tester, st);
    final rack = page(tester).room.object('rack-left')!;
    final savedSlot = rack.slots.single.toJson();
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    await tester.tapAt(at(tester, (rack.a, rack.b + rack.d / 2, rack.h * .6)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generic rack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(frame.name).last);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final saved = RoomStore(st.folder.root, st.host.id).get('room')!.object(rack.id)!;
    expect((saved.shape, saved.w, saved.d, saved.h, saved.units), (frame.id, 519.9, 511.8, 712.0, 16));
    expect((saved.a, saved.b, saved.rot), (rack.a, rack.b, rack.rot));
    expect(saved.slots.single.toJson(), savedSlot);
  });

  testWidgets('making a shape: checked as you type, previewed when valid, saved to the folder', (tester) async {
    final st = fixture(tester);
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: ShapePage(root: st.folder.root, me: 'laptop', edit: true)));
    await tester.pump();
    final p = tester.state<ShapePageState>(find.byType(ShapePage));
    expect(p.problems, isEmpty);
    p.text.text = '{"id": "lamp-2", "name": "Lamp", "kind": "lamp", "size": [100, 100, 100], "parts": []}';
    p.check();
    await tester.pump();
    expect(p.problems.join(' '), contains('parts must list'));
    expect(find.textContaining('parts must list'), findsOneWidget);
    final good = {...builtinShapeJson.firstWhere((j) => j['id'] == 'lamp'), 'id': 'desk-lamp', 'name': 'Desk lamp'};
    p.text.text = prettyShapeJson(good);
    p.check();
    await tester.pump();
    expect(p.problems, isEmpty);
    expect(p.shape!.id, 'desk-lamp');
    expect(find.byType(ShapeView), findsOneWidget);
    await tester.tap(find.byTooltip('Save to my shapes'));
    await tester.pump();
    expect(ShapeStore(st.folder.root, 'laptop').get('desk-lamp')!.parts, hasLength(3));
  });
}
