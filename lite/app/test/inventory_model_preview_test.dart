import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/desk/desk.dart';
import 'package:monitor_lite/src/desk/inventory_window.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/inventory_models.dart';
import 'package:monitor_lite/src/inventory_page.dart';
import 'package:monitor_lite/src/room/palette.dart';
import 'package:monitor_lite/src/state.dart';

void main() {
  testWidgets('the desktop opens the same synced inventory in its own window', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync(
      'monitor-inventory-models-',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    final store = ModelStore(root.path, 'desktop');
    final screenshot = Platform.environment['INVENTORY_WINDOW_SHOT'];
    final capture = GlobalKey();
    await tester.binding.setSurfaceSize(
      screenshot == null ? const Size(900, 760) : const Size(1280, 800),
    );
    if (screenshot != null) {
      await tester.runAsync(() async {
        for (final (font, path) in [
          ('MonitorTerminal', 'assets/fonts/MonitorTerminal.ttf'),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(font)..addFont(rootBundle.load(path))).load();
        }
      });
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final host = await tester.runAsync(LocalHost.load);
    host!.folder = root.path;
    final state = AppState(host);
    addTearDown(state.dispose);
    store.put(
      Item(id: 'bass', type: 'thing', name: 'Studio bass', state: 'owned'),
    );
    RoomStore(root.path, 'desktop').put(
      Room(
        id: 'studio',
        name: 'Studio',
        objects: [
          RoomObject(
            id: 'bass-on-stand',
            item: 'bass',
            shape: 'schecter-stiletto-studio-5',
            kind: 'bass',
            name: 'Studio bass',
            a: 230,
            b: 240,
            w: 320,
            d: 52,
            h: 1140,
          ),
        ],
      ),
    );
    store.put(
      Item(id: 'nas', type: 'device', name: 'Synology DS224+', state: 'owned'),
    );
    store.put(
      Item(
        id: 'interface',
        type: 'device',
        name: 'MOTU 828 (2024)',
        state: 'installed',
      ),
    );

    final models = (await tester.runAsync(() => InventoryModels.load(store)))!;
    expect(
      models.of(store.get('bass')!, null)?.id,
      'schecter-stiletto-studio-5',
    );
    expect(models.of(store.get('nas')!, null)?.id, 'synology-ds224plus');
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => InventoryScope(
          state: state,
          child: RepaintBoundary(key: capture, child: child!),
        ),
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
    await tester.runAsync(() async {
      await tester.tap(find.text('Open desktop'));
      await tester.pumpAndSettle();
    });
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
    final bass = find.byKey(const ValueKey('inventory-item-bass'));
    final preview = find.descendant(
      of: bass,
      matching: find.byType(ShapeThumb),
    );
    for (var i = 0; i < 100 && preview.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
    expect(preview, findsOneWidget);
    expect(
      tester.widget<ShapeThumb>(preview).shape.id,
      'schecter-stiletto-studio-5',
    );
    expect(tester.widget<ShapeThumb>(preview).fullResolution, isTrue);
    final nas = find.byKey(const ValueKey('inventory-item-nas'));
    expect(
      find.descendant(of: nas, matching: find.byType(ShapeThumb)),
      findsOneWidget,
    );

    if (screenshot != null) {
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

    await tester.tap(
      find.ancestor(of: preview, matching: find.byType(GestureDetector)).first,
    );
    await tester.pumpAndSettle();
    final large = find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byType(ShapeThumb),
    );
    expect(
      tester.widget<ShapeThumb>(large).shape.id,
      'schecter-stiletto-studio-5',
    );
  });
}
