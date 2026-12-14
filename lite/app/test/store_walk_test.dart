// Walking around the music store in first person, through the real room
// page: walk up to a guitar, step back, look around, walk across the floor
// and stop at the glass case instead of passing through it.
//
// STORE_SHOTS=<folder> also saves what each step looked like.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/room_page.dart';
import 'package:monitor_lite/src/room/shapes.dart';
import 'package:monitor_lite/src/state.dart';
import 'package:monitor_lite/src/theme.dart';

class _Host extends Fake implements LocalHost {
  _Host(this.folder);
  @override
  final String folder;
  @override
  String get id => 'laptop';
  @override
  String get name => 'Laptop';
  @override
  bool get isAndroid => false;
  @override
  String get kind => 'windows';
  @override
  String get stateDir => '$folder/test-host';
  @override
  String get version => '2.8.1';
  @override
  Future<Map<String, Object?>> androidPermissions() async => const {};
}

void main() {
  final out = Platform.environment['STORE_SHOTS'];

  testWidgets('first trip straight from the desktop stocks the saved store', (tester) async {
    final root = Directory.systemTemp.createTempSync('store-boot');
    addTearDown(() => root.deleteSync(recursive: true));
    final st = AppState(_Host(root.path));
    addTearDown(st.dispose);
    // Decode the PNGs in real time. The page still has to load the catalog
    // from the bundle after the desktop has closed.
    await tester.runAsync(Textures.loadShapeFaces);
    await tester.pumpWidget(MaterialApp(home: RoomPage(st, bootToDesk: true)));
    await tester.pumpAndSettle();
    tester.state<DeskState>(find.byType(RetroDesk)).open('place-$storeId');
    await tester.pump();
    final store = RoomStore(root.path, 'laptop');
    for (var i = 0; i < 100 && store.get(storeId) == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(store.get(storeId)?.object('electric-3'), isNotNull);
  });

  testWidgets('walking around the music store', (tester) async {
    final root = Directory.systemTemp.createTempSync('store-walk');
    addTearDown(() => root.deleteSync(recursive: true));
    // A price for the red electric, from an approved shop, three days
    // old; a cheaper one from a shop that isn't approved is ignored.
    final seen = DateTime.now().toUtc().subtract(const Duration(days: 3, hours: 1));
    ProductStore(root.path, 'laptop').put(Product(id: 'store-electric-red', name: 'Electric guitar · red', offers: [
      Offer(seller: 'Amazon', price: 499, currency: 'USD', seen: seen, source: 'fetched'),
      Offer(seller: 'Sweetwater', price: 450, currency: 'USD', seen: seen),
    ]));
    final st = AppState(_Host(root.path));
    addTearDown(st.dispose);
    await tester.runAsync(() async {
      await Textures.loadAll();
      await loadShapes(root.path, 'laptop');
    });
    await tester.binding.setSurfaceSize(const Size(1200, 750));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final shot = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: shot, child: MaterialApp(theme: buildTheme(), home: RoomPage(st))));
    await tester.pump();
    RoomPageState page() => tester.state<RoomPageState>(find.byType(RoomPage));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    var n = 0;
    Future<void> save(String name) async {
      if (out == null) return;
      await tester.runAsync(() async {
        final b = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        Directory(out).createSync(recursive: true);
        File('$out/${(++n).toString().padLeft(2, '0')}-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    Offset screenOf(P3 p) {
      final (x, y, _) = page().cam!.project(p);
      final box = tester.getTopLeft(find.byKey(RoomPage.sceneKey));
      final size = tester.getSize(find.byKey(RoomPage.sceneKey));
      return box + Offset(size.width / 2 + x, size.height / 2 + y);
    }

    page().openStore();
    await tester.pumpAndSettle();
    expect(page().room.id, storeId);
    expect(page().room.closed, isTrue);
    expect(page().cam!.perspective, isTrue);
    await save('walk-in');

    // Tap a guitar on the wall: walk up to it and face it.
    final g = page().room.object('electric-3')!;
    final base = page().room.baseOf(g);
    await tester.tapAt(screenOf((g.a, g.b + 20, base + g.h * .3)));
    await tester.pumpAndSettle();
    expect(page().focus.object, 'electric-3');
    final c = page().cam!;
    expect(c.eye.$2, greaterThan(g.b + 400), reason: 'stands in front of the wall, not in it');
    expect((c.yaw - 270).abs(), lessThan(1), reason: 'faces the wall');
    await save('walked-up-to-a-guitar');

    // Back steps away again.
    page().back();
    await tester.pumpAndSettle();
    expect(page().focus.object, isNull);
    await save('stepped-back');

    // Drag to look around.
    final yaw = page().cam!.yaw;
    await tester.drag(find.byKey(RoomPage.sceneKey), const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect((page().cam!.yaw - yaw).abs(), greaterThan(20));
    await save('looked-around');

    // Walk toward the glass case and beyond it: the walk stops in front of
    // the case. Face the case first.
    final glass = page().room.object('glass-case')!;
    page().setStandingForTest(a: glass.a, b: glass.b + 2200, yaw: 270, pitch: 8);
    await tester.pumpAndSettle();
    await save('facing-the-case');
    final behind = screenOf((glass.a, glass.b + glass.d / 2 + 150, 0));
    await tester.tapAt(behind);
    await tester.pumpAndSettle();
    final stop = page().cam!.eye;
    expect(stop.$2, greaterThan(glass.b + glass.d / 2 + standClearance - 1), reason: 'stopped at the case');
    expect(standable(page().room, stop.$1, stop.$2), isTrue);
    await save('stopped-at-the-case');

    // A spot on the floor past the end of the case: the walk goes round
    // the case and gets there, never through it.
    page().setStandingForTest(a: glass.a + glass.w / 2 + 700, b: glass.b + glass.d / 2 + 700, yaw: 245, pitch: 25);
    await tester.pumpAndSettle();
    final round = (glass.a + glass.w / 2 - 700, glass.b - glass.d / 2 - 1300);
    final start = page().cam!.eye;
    expect(walkTarget(page().room, (start.$1, start.$2), round), isNot(round), reason: 'straight there runs into the case');
    await tester.tapAt(screenOf((round.$1, round.$2, 0)));
    await tester.pumpAndSettle();
    final there = page().cam!.eye;
    expect((there.$1 - round.$1).abs() + (there.$2 - round.$2).abs(), lessThan(5), reason: 'walked round to the spot');
    await save('walked-round-the-case');

    // Could-buy things wear tags: the red electric has its Amazon price,
    // the rest say they have none yet.
    expect(page().priceTags['electric-3'], (r'$499', 'AMAZON 3D'));
    expect(page().priceTags['electric-1'], ('?', 'NO PRICE YET'));
    expect(page().priceTags.containsKey('glass-case'), isFalse, reason: 'store furniture is virtual: no tag');
    expect(page().priceLine(page().room.object('electric-3')!), contains('at Amazon'));

    // Walk up to it: its card offers Take home and I own this.
    page().setStandingForTest(a: 1500, b: 2600, yaw: 270, pitch: 6);
    await tester.pumpAndSettle();
    final red = page().room.object('electric-3')!;
    await tester.tapAt(screenOf((red.a, red.b + 20, page().room.baseOf(red) + red.h * .3)));
    await tester.pumpAndSettle();
    expect(page().focus.object, 'electric-3');
    await save('red-guitar-and-its-tag');
    // Price: look it up at a shop, type what it costs there; the tag
    // (on every red electric, one product) shows it with the shop and day.
    await tester.tap(find.byKey(const ValueKey('price')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shop-walmart')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('price-amount')), r'$455');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('price-save')));
    await tester.pumpAndSettle();
    expect(page().priceTags['electric-3'], (r'$455', 'WALMART TODAY'), reason: 'cheaper than the Amazon offer');
    expect(page().priceTags['electric-7'], (r'$455', 'WALMART TODAY'), reason: 'same guitar, same product');
    expect(page().priceLine(red), contains('entered by hand'));
    final file = ProductStore(root.path, 'laptop').get('store-electric-red')!;
    expect(file.offers.where((o) => o.seller == 'Walmart' && o.price == 455), hasLength(1));
    await save('priced-by-hand');
    final shopProblems = page().room.check();
    expect(shopProblems, isEmpty, reason: shopProblems.join('\n'));
    await tester.tap(find.text('Take home'));
    await tester.pumpAndSettle();
    final rooms = RoomStore(root.path, 'laptop');
    final home = rooms.list().firstWhere((r) => r.id != storeId);
    final carried = home.objects.where((o) => o.shape == 'store-electric-red').single;
    expect(carried.ownership, 'buy', reason: 'still tagged at home, to try it out');
    expect(collisions(home, carried), isEmpty);
    // It left the store, and the view went home and up to it.
    expect(rooms.get(storeId)!.object('electric-3'), isNull, reason: 'off the store wall');
    expect(page().room.id, home.id);
    expect(page().focus.object, carried.id);
    expect(find.textContaining('is home now'), findsOneWidget);
    await save('carried-home');
    // Undo puts it back on the store wall and takes it out of the room.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(rooms.get(storeId)!.object('electric-3'), isNotNull);
    expect(rooms.get(home.id)!.objects.where((o) => o.shape == 'store-electric-red'), isEmpty);
  });
}
