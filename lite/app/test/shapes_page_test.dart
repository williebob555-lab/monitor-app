import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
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
