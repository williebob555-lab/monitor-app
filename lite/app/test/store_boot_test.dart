import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/room_page.dart';

import 'room_page_test.dart' show fixture;

// Run cold startup in its own isolate. The walkthrough preloads the
// catalog and cannot exercise a desktop-first launch with an empty cache.
void main() {
  testWidgets('first trip straight from the desktop stocks the saved store', (tester) async {
    final st = fixture(tester, android: true);
    // Decode the PNGs in real time. The page still has to load the catalog
    // from the bundle after the desktop has closed.
    await tester.runAsync(() async {
      await Textures.loadShapeFaces();
      await Textures.loadAll();
      await Textures.loadFor('planks-dark', 'paint-navy', 'paint-navy');
    });
    await tester.pumpWidget(MaterialApp(home: RoomPage(st, bootToDesk: true)));
    await tester.pumpAndSettle();
    tester.state<DeskState>(find.byType(RetroDesk)).open('place-$storeId');
    await tester.pump();
    final store = RoomStore(st.folder.root, st.host.id);
    for (var i = 0; i < 100 && store.get(storeId) == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(store.get(storeId)?.object('electric-3'), isNotNull);
  });
}
