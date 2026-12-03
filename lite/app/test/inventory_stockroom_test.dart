import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/inventory_cable_hook.dart';
import 'package:monitor_lite/src/inventory_page.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/shapes.dart';
import 'package:monitor_lite/src/theme.dart';

void main() {
  testWidgets(
    'the 3D stockroom opens a cable fixture, filters actual stock, and opens a rack unit',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('inventory-stockroom-');
      addTearDown(() => root.deleteSync(recursive: true));
      final screenshots = Platform.environment['STOCKROOM_SHOTS_DIR'];
      await tester.binding.setSurfaceSize(
        screenshots == null ? const Size(390, 850) : const Size(720, 900),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      if (screenshots != null) {
        await tester.runAsync(() async {
          await Textures.loadAll();
          await loadShapes(root.path, 'laptop');
          final inter = FontLoader('Inter');
          for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
            inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
          }
          await inter.load();
          for (final family in ['MonitorPixel3x5', 'MonitorPixel5x7']) {
            await (FontLoader(
              family,
            )..addFont(rootBundle.load('assets/fonts/$family.ttf'))).load();
          }
        });
      }
      final store = ModelStore(root.path, 'laptop');
      void cable(
        String id,
        String name,
        String connector,
        String color,
        double length, {
        String state = 'owned',
      }) {
        store.put(
          Item(
            id: id,
            type: 'cable',
            name: name,
            state: state,
            props: {
              'length': Prop(length, unit: 'm', src: 'measured'),
              'jacket.color': Prop(color),
            },
            ports: [
              {'id': 'a', 'kind': connector, 'gender': 'plug'},
              {
                'id': 'b',
                'kind': connector,
                'gender': connector == 'xlr3' ? 'receptacle' : 'plug',
              },
            ],
          ),
        );
      }

      cable('one', 'Bass lead', 'ts-635', 'red', 3);
      cable('two', 'Mic lead', 'xlr3', 'black', 5, state: 'installed');
      cable('three', 'Vocal spare', 'xlr3', 'blue', 7);
      store.put(
        Item(
          id: 'motu',
          type: 'device',
          name: 'MOTU 828',
          state: 'installed',
          props: {'rackUnits': Prop(1)},
          extra: {'product': 'motu-828-2024'},
        ),
      );
      store.put(
        Item(
          id: 'patch',
          type: 'device',
          name: 'Patchbay',
          state: 'owned',
          props: {'rackUnits': Prop(1)},
        ),
      );
      store.put(
        Item(
          id: 'supply',
          type: 'device',
          name: 'Power conditioner',
          state: 'owned',
          props: {'rackUnits': Prop(2)},
        ),
      );
      store.put(
        Item(id: 'amp', type: 'device', name: 'Bass combo', state: 'owned'),
      );
      RoomStore(root.path, 'laptop').put(
        Room(id: 'sample-studio', name: 'Studio')
          ..objects.add(
            RoomObject(
              id: 'amp',
              kind: 'amplifier',
              name: 'Bass combo',
              item: 'amp',
              shape: 'fender-rumble-40-v3',
              a: 500,
              b: 500,
              w: 425,
              d: 305,
              h: 420,
            ),
          ),
      );
      const imageKey = ValueKey('stockroom-capture');
      await tester.pumpWidget(
        RepaintBoundary(
          key: imageKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(),
            home: InventoryPage(store),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> capture(String name) async {
        if (screenshots == null) return;
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(imageKey),
        );
        await tester.runAsync(() async {
          final picture = await render.toImage(pixelRatio: 1.5);
          final png = await picture.toByteData(format: ui.ImageByteFormat.png);
          File('$screenshots/$name.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
          picture.dispose();
        });
      }

      const fixtureKey = ValueKey('inventory-stockroom');
      final stage = find.byKey(fixtureKey);
      RoomPainter painter() => tester
          .widgetList<CustomPaint>(
            find.descendant(of: stage, matching: find.byType(CustomPaint)),
          )
          .map((w) => w.painter)
          .whereType<RoomPainter>()
          .single;
      Future<void> tapPoint(P3 point) async {
        final (x, y, _) = painter().cam.project(point);
        await tester.tapAt(tester.getCenter(stage) + Offset(x, y));
        await tester.pumpAndSettle();
      }

      await capture('01-stockroom');
      await tapPoint((1260, 390, 850));
      expect(
        painter().room.objects.where((o) => o.kind == 'cable'),
        hasLength(3),
      );
      await capture('02-cable-wall');
      await tester.tap(find.text('Filter by connector'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Find a connector'),
        'xlr 3-pin',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('XLR 3-pin'));
      await tester.pumpAndSettle();
      expect(find.byType(CableHookPreview), findsNWidgets(2));
      expect(find.text('Bass lead'), findsNothing);
      expect(find.text('5.0 m · measured'), findsOneWidget);
      expect(find.text('Vocal spare'), findsOneWidget);
      await capture('03-filtered-cables');

      await tester.tap(find.text('Rack display'));
      await tester.pumpAndSettle();
      final room = painter().room, rack = room.object('rack')!;
      expect(rack.slots.map((s) => s.name), [
        'MOTU 828',
        'Patchbay',
        'Power conditioner',
      ]);
      expect(find.text('Bass combo'), findsNothing);
      await capture('04-rack-display');
      final face = slotQuad(room, rack, rack.slots.first)!;
      await tapPoint((
        (face[0].$1 + face[2].$1) / 2,
        (face[0].$2 + face[2].$2) / 2,
        (face[0].$3 + face[2].$3) / 2,
      ));
      expect(find.text('Edit thing'), findsOneWidget);
    },
  );

  testWidgets(
    'a long wall pans through every bay with only nearby bays painted',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('inventory-many-bays-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = ModelStore(root.path, 'laptop');
      for (var i = 1; i <= 72; i++) {
        store.put(
          Item(
            id: 'lead-$i',
            type: 'cable',
            state: 'owned',
            name: 'Lead ${i.toString().padLeft(2, '0')}',
            ports: [
              {'id': 'a', 'kind': 'ts-635'},
              {'id': 'b', 'kind': 'ts-635'},
            ],
          ),
        );
      }
      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: InventoryPage(store)),
      );
      await tester.tap(find.text('Cable wall'));
      await tester.pumpAndSettle();
      expect(find.text('Bay 1 of 12'), findsOneWidget);
      await tester.tap(find.byTooltip('Move right'));
      await tester.pumpAndSettle();
      expect(find.text('Bay 2 of 12'), findsOneWidget);
      final stage = find.byKey(const ValueKey('inventory-stockroom'));
      RoomPainter painter() => tester
          .widgetList<CustomPaint>(
            find.descendant(of: stage, matching: find.byType(CustomPaint)),
          )
          .map((w) => w.painter)
          .whereType<RoomPainter>()
          .single;
      final before = painter().cam;
      expect((before.yaw, before.pitch), (270, 0));
      expect(
        painter().room.objects.where((o) => o.kind == 'cable').length,
        lessThan(72),
      );
      await tester.drag(stage, const Offset(0, 70));
      await tester.pumpAndSettle();
      expect(painter().cam.target.$3, greaterThan(before.target.$3));
      for (var i = 2; i < 12; i++) {
        await tester.tap(find.byTooltip('Move right'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Bay 12 of 12'), findsOneWidget);
      expect(painter().room.objects.any((o) => o.name == 'Lead 72'), isTrue);
    },
  );

  testWidgets(
    'add cable captures both connector ends, jacket color, and length evidence',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('inventory-capture-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = ModelStore(root.path, 'laptop');
      await tester.binding.setSurfaceSize(const Size(390, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: InventoryPage(store)),
      );
      await tester.tap(find.text('Cable wall'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a cable'));
      await tester.pumpAndSettle();
      for (final end in ['A', 'B']) {
        await tester.tap(find.text('Choose End $end'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Find a connector'),
          'ts-635',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('1/4" TS (6.35 mm mono)').first);
        await tester.pumpAndSettle();
      }
      await tester.enterText(
        find.widgetWithText(TextField, 'Cable name (optional)'),
        'Red guitar lead',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Length'), '3.5');
      await tester.tap(find.text('Nominal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Measured').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unknown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Red').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final cable = ModelStore(root.path, 'tablet').list().single;
      expect(
        (cable.name, cable.type, cable.state),
        ('Red guitar lead', 'cable', 'owned'),
      );
      expect(cable.ports.map((p) => p['kind']), ['ts-635', 'ts-635']);
      expect(cable.props['length']!.toJson(), {
        'value': 3.5,
        'unit': 'm',
        'src': 'measured',
      });
      expect(cable.props['jacket.color']!.value, 'red');
    },
  );
}
