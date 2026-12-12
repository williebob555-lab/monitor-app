import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/cable_preview.dart';
import 'package:monitor_lite/src/desk/desk.dart';
import 'package:monitor_lite/src/desk/inventory_window.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/inventory_catalog.dart';
import 'package:monitor_lite/src/inventory_page.dart';
import 'package:monitor_lite/src/inventory_photos.dart';
import 'package:monitor_lite/src/state.dart';

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
  description: 'field labeled $label',
);

Map<String, Object?> port(
  String id,
  String kind,
  String direction,
  String gender, {
  String? end,
  List<String>? signals,
}) => {
  'id': id,
  'label': id,
  'kind': kind,
  'dir': direction,
  'gender': gender,
  'end': ?end,
  'signals': ?signals,
};

void main() {
  late Directory root;
  late ModelStore store;
  setUp(() {
    root = Directory.systemTemp.createTempSync('monitor-store-inventory-');
    store = ModelStore(root.path, 'desktop');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('connector requirements combine and repeated requirements count distinct sockets', () {
    final breakout = store.put(
      Item(
        id: 'splitter',
        type: 'cable',
        name: 'Stereo breakout',
        ports: [
          port('left', 'rca', 'both', 'plug', end: 'a'),
          port('right', 'rca', 'both', 'plug', end: 'a'),
          port('send', 'custom-locking', 'both', 'receptacle', end: 'a'),
          port('input', 'trs-635', 'both', 'plug', end: 'b'),
        ],
      ),
    );
    final saved = store.get(breakout.id)!;
    expect(
      hasInventoryPorts(saved, const [
        PortNeed('rca', end: 'A'),
        PortNeed('rca', end: 'A'),
        PortNeed('custom-locking', end: 'A'),
        PortNeed('trs-635', end: 'B'),
      ]),
      isTrue,
    );
    expect(
      hasInventoryPorts(saved, const [
        PortNeed('rca'),
        PortNeed('rca', end: 'A'),
        PortNeed('rca'),
      ]),
      isFalse,
    );
    expect(
      hasInventoryPorts(saved, const [PortNeed('rca', end: 'B')]),
      isFalse,
    );
    expect(
      inventoryCableLinks([saved..state = 'owned'], Library.builtIn),
      isEmpty,
    );
  });

  test('compatibility distinguishes a real declared connection, a cable route, and missing signal evidence', () {
    final library = Library.builtIn;
    final host = store.put(
      Item(
        id: 'host',
        type: 'device',
        name: 'Host',
        ports: [
          port('Host USB', 'usb-a', 'out', 'receptacle', signals: ['usb-2']),
        ],
      ),
    );
    final plug = store.put(
      Item(
        id: 'plug',
        type: 'device',
        name: 'USB adapter',
        ports: [
          port('Adapter USB', 'usb-a', 'in', 'plug', signals: ['usb-2']),
        ],
      ),
    );
    final unknown = store.put(
      Item(
        id: 'unknown',
        type: 'device',
        name: 'Unknown adapter',
        ports: [port('Unknown USB', 'usb-a', 'in', 'plug')],
      ),
    );
    final device = store.put(
      Item(
        id: 'device',
        type: 'device',
        name: 'USB interface',
        ports: [
          port(
            'Interface USB',
            'usb-b',
            'in',
            'receptacle',
            signals: ['usb-2'],
          ),
        ],
      ),
    );
    final cable = store.put(
      Item(
        id: 'usb-cable',
        type: 'cable',
        name: 'USB A to B',
        state: 'owned',
        ports: [
          port('End A', 'usb-a', 'both', 'plug', end: 'a', signals: ['usb-2']),
          port('End B', 'usb-b', 'both', 'plug', end: 'b', signals: ['usb-2']),
        ],
      ),
    );
    final links = inventoryCableLinks(store.list(), library).toList();
    expect(inventoryFit(plug, host, library, links)?.label, 'Direct match');
    expect(inventoryFit(unknown, host, library, links)?.verified, false);
    expect(inventoryFit(device, host, library, [])?.verified, isNot(true));
    expect(
      inventoryFit(device, host, library, links)?.detail,
      contains('via USB A to B'),
    );
    expect(
      inventoryFit(cable, host, library, links)?.label,
      'Connector matches',
    );
    expect(inventoryFit(host, host, library, links), isNull);
  });

  testWidgets('cable artwork edits its body and creates mixed connector ends', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final capture = GlobalKey();
    final screenshot = Platform.environment['CABLE_BUILDER_SHOT'];
    if (screenshot != null) {
      await tester.runAsync(() async {
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: screenshot == null ? null : ThemeData(fontFamily: 'Inter'),
        builder: screenshot == null
            ? null
            : (context, child) => RepaintBoundary(key: capture, child: child),
        home: InventoryPage(store),
      ),
    );
    await tester.tap(find.text('Cables'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a cable'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Name'), 'Mixed breakout');
    await tester.enterText(field('Length'), '6.5');
    await tester.enterText(field('Color'), '#226cb0');
    await tester.enterText(field('Modifiers'), 'Right-angle A pair');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final preview = find.byType(CablePreview);
    expect(
      tester.widget<CablePreview>(preview).jacket,
      const Color(0xff226cb0),
    );
    expect(tester.widget<CablePreview>(preview).body, contains('6.5 ft'));

    Future<void> selectEnd(String end) async {
      final button = find.byKey(ValueKey('preview-$end'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    Future<void> addConnector(String end, String type, String label) async {
      final button = find.text('Add to End $end');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.enterText(field('Connector type'), type);
      await tester.enterText(field('Port label'), label);
      await tester.tap(find.text('Keep connector'));
      await tester.pumpAndSettle();
    }

    await selectEnd('a');
    await addConnector('A', 'rca', 'Left');
    await addConnector('A', 'rca', 'Right');
    await addConnector('A', 'Custom keyed sync', 'Control');
    await selectEnd('b');
    await addConnector('B', 'trs-635', 'Stereo');
    expect(tester.widget<CablePreview>(preview).a, hasLength(3));
    expect(tester.widget<CablePreview>(preview).b, hasLength(1));
    if (screenshot != null) {
      await selectEnd('a');
      await tester.runAsync(() async {
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File(screenshot).writeAsBytesSync(png.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = store.list().single;
    expect(saved.type, 'cable');
    expect(saved.name, 'Mixed breakout');
    expect(saved.props['length']?.value, 6.5);
    expect(saved.props['length']?.unit, 'ft');
    expect(saved.props['color']?.value, '#226cb0');
    expect(saved.props['modifiers']?.value, 'Right-angle A pair');
    expect(saved.ports.where((p) => p['end'] == 'a').map((p) => p['kind']), [
      'rca',
      'rca',
      'Custom keyed sync',
    ]);
    expect(saved.ports.singleWhere((p) => p['end'] == 'b')['kind'], 'trs-635');
  });

  testWidgets(
    'gallery searches function and displays the original photo in a larger viewer',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(820, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final photos = InventoryPhotos(root.path);
      store.put(
        Item(
          id: 'amp',
          type: 'device',
          name: 'Studio amp',
          state: 'owned',
          props: {'function': Prop('Headphone monitoring', src: 'declared')},
        ),
      );
      store.put(
        Item(
          id: 'speaker',
          type: 'device',
          name: 'Room speakers',
          state: 'owned',
        ),
      );
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 700, 320),
          Paint()..color = const Color(0xff375f84),
        );
        canvas.drawRect(
          const Rect.fromLTWH(45, 27, 570, 260),
          Paint()..color = const Color(0xffdad7cf),
        );
        final image = await recorder.endRecording().toImage(700, 320);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!
            .buffer
            .asUint8List();
        await photos.save('amp', png);
        expect(await photos.file('amp').readAsBytes(), png);
        image.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(home: InventoryPage(store, photos: photos)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Studio amp'), findsOneWidget);
      expect(find.text('Room speakers'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('inventory-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name Z–A').last);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('inventory-item-amp'))).dx,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('inventory-item-speaker')))
              .dx,
        ),
      );

      await tester.enterText(
        find.byKey(const ValueKey('inventory-search')),
        'headphone monitoring',
      );
      await tester.pumpAndSettle();
      expect(find.text('Room speakers'), findsNothing);
      final tile = find.byKey(const ValueKey('inventory-item-amp'));
      final thumbnail = find.descendant(of: tile, matching: find.byType(Image));
      expect(tester.widget<Image>(thumbnail).fit, BoxFit.contain);
      await tester.tap(
        find
            .ancestor(of: thumbnail, matching: find.byType(GestureDetector))
            .first,
      );
      await tester.pumpAndSettle();
      final full = find.descendant(
        of: find.byType(InteractiveViewer),
        matching: find.byType(Image),
      );
      expect(tester.widget<Image>(full).image, isA<FileImage>());
      expect(tester.widget<Image>(full).fit, BoxFit.contain);
    },
  );

  testWidgets('the desktop opens the same synced inventory in its own window', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final host = await tester.runAsync(LocalHost.load);
    host!.folder = root.path;
    final state = AppState(host);
    addTearDown(state.dispose);
    store.put(
      Item(id: 'bass', type: 'thing', name: 'Studio bass', state: 'owned'),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            InventoryScope(state: state, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openDesk(
                context,
                DeskHost(computer: 'Desk'),
                startOpen: const ['inventory'],
              ),
              child: const Text('Open desktop'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open desktop'));
    await tester.pumpAndSettle();
    expect(find.byType(InventoryPage), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Studio bass'),
      110,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('inventory-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Studio bass'), findsOneWidget);
  });
}
