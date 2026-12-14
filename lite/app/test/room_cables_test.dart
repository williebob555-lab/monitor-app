import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/room_page.dart';
import 'package:monitor_lite/src/theme.dart';

import 'room_page_test.dart' show fixture, page;

// Plugging an owned Inventory cable (desktop Inventory, ChatGPT's) between
// two sockets in the room: the Music setup's POD Go Amp Out to the Fender's
// input (docs/ARCHITECTURE.md "Room cable routing proposal").

ShapeDef _shape(String id) => ShapeDef.parse(jsonDecode(File('../shapes/library/$id.json').readAsStringSync()))!;

void main() {
  testWidgets('a Cables button plugs an Inventory cable from the POD Go to the amp, and unplugs it', (tester) async {
    final st = fixture(tester);
    // Two owned instrument cables and a wanted one in Inventory.
    final store = ModelStore(st.folder.root, st.host.id);
    Item cable(String id, String name, num ft, {String state = 'owned'}) => Item(id: id, type: 'cable', name: name, state: state, props: {
          'length': Prop(ft, unit: 'ft'),
        }, ports: [
          {'id': 'a1', 'kind': 'ts-635', 'end': 'a', 'gender': 'plug', 'dir': 'both'},
          {'id': 'b1', 'kind': 'ts-635', 'end': 'b', 'gender': 'plug', 'dir': 'both'},
        ]);
    store.put(cable('c-short', 'Short patch', 1));
    store.put(cable('c-long', 'Instrument 10 ft', 10));
    store.put(cable('c-wanted', 'Proposed 20 ft', 20, state: 'proposed'));

    await tester.binding.setSurfaceSize(const Size(400, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: RoomPage(st)));
    await tester.pump();
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    final pod = _shape('line-6-pod-go'), amp = _shape('fender-rumble-40-v3');
    // The shapes as the app publishes its loaded catalog to the room.
    final was = ShapeLibrary.active;
    ShapeLibrary.active = ShapeLibrary()..addAll([...was.shapes.values, pod, amp]);
    addTearDown(() => ShapeLibrary.active = was);
    // ignore: invalid_use_of_protected_member
    s.setState(() {
      s.room.objects.addAll([
        RoomObject(id: 'pod', kind: pod.kind, shape: pod.id, name: 'POD Go', a: 900, b: 1400, w: pod.size.$1, d: pod.size.$2, h: pod.size.$3),
        RoomObject(id: 'amp', kind: amp.kind, shape: amp.id, name: 'Rumble 40', a: 1500, b: 1400, w: amp.size.$1, d: amp.size.$2, h: amp.size.$3),
      ]);
      s.selected = 'pod';
    });
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('cables')));
    await tester.pumpAndSettle();
    expect(find.text('Cables on POD Go'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('socket-amp-out')));
    await tester.pumpAndSettle();
    // The amp's input is offered, with how many of your cables fit (the
    // wanted one isn't yours yet).
    expect(find.textContaining('2 of your cables fit'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('far-amp-input')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cable-c-wanted')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('cable-c-long')));
    await tester.pumpAndSettle();

    final decl = roomCableDecls(s.room).single;
    expect((decl.from.object, decl.from.port, decl.to.object, decl.to.port), ('pod', 'amp-out', 'amp', 'input'));
    expect(decl.item, 'c-long');
    expect(decl.length, closeTo(3048, 1e-6));
    expect(find.textContaining('Plugged in, 3.0 m'), findsOneWidget);
    // Saved with the room, and drawn as a hanging cable at its own length.
    expect(roomCableDecls(RoomStore(st.folder.root, 'x').get(s.room.id)!).single.item, 'c-long');
    expect(s.cables.where((c) => c.id == decl.id).single.route!.shortBy, 0);

    // The sheet now shows the socket in use, and unplugs it.
    await tester.tap(find.byKey(const ValueKey('cables')));
    await tester.pumpAndSettle();
    expect(find.textContaining('to Rumble 40 Input'), findsOneWidget);
    expect(find.textContaining('Instrument 10 ft'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('unplug-amp-out')));
    await tester.pumpAndSettle();
    expect(roomCableDecls(s.room), isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(roomCableDecls(page(tester).room).single.item, 'c-long');
  });
}
