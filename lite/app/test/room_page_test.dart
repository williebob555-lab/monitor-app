import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/main.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/desk/retro.dart' show Lcd, W;
import 'package:monitor_lite/src/device_page.dart';
import 'package:monitor_lite/src/home.dart';
import 'package:monitor_lite/src/hardware_panel.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/map_view.dart' show NetworkMap;
import 'package:monitor_lite/src/room/panel_art.dart';
import 'package:monitor_lite/src/room/palette.dart';
import 'package:monitor_lite/src/room/room_page.dart';
import 'package:monitor_lite/src/room/up_close.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/shapes.dart';
import 'package:monitor_lite/src/setup_page.dart';
import 'package:monitor_lite/src/state.dart';
import 'package:monitor_lite/src/theme.dart';

class _Host extends Fake implements LocalHost {
  _Host(this.folder, {this.isAndroid = false});
  @override
  final String folder;
  @override
  String get id => 'laptop';
  @override
  String get name => 'Laptop';
  @override
  final bool isAndroid;
  @override
  String get kind => isAndroid ? 'android' : 'windows';
  @override
  String get stateDir => '$folder/test-host';
  @override
  String get version => '2.8.1';
  @override
  void log(String line) {}
  @override
  Future<Map<String, Object?>> androidPermissions() async => const {};
}

/// A desktop with a UPS, a server and a phone, written as real device files
/// in a temporary Monitor folder and read back the way the app reads them.
AppState fixture(WidgetTester tester, {String upsStatus = 'mains', bool android = false, bool withCables = false}) {
  final root = Directory.systemTemp.createTempSync('room-page');
  addTearDown(() => root.deleteSync(recursive: true));
  final now = DateTime.now().toUtc();
  final f = SyncFolder(root.path);
  void dev(String id, String name, String kind, String os, {Map<String, Object?> extra = const {}}) {
    Directory(f.deviceDir(id)).createSync(recursive: true);
    File('${f.deviceDir(id)}/now.json').writeAsStringSync(jsonEncode({
      'v': 1, 'id': id, 'name': name, 'kind': kind, 'os': os, 'machine': 'm-$id', 't': now.millisecondsSinceEpoch / 1000, 'next': 60,
      'cpu': {'pct': 23.0}, 'mem': {'used': 4e9, 'total': 8e9},
      'node': {'id': id, 'type': 'device', 'parent': null, 'children': [], 'links': []},
      ...extra,
    }));
  }

  dev('alpha', 'wc-alpha', 'linux', 'Ubuntu 26.10 (in Docker)');
  dev('beta', 'wc-beta', 'linux', 'Ubuntu 26.04 (in Docker)');
  dev('laptop', 'Laptop', 'windows', 'Windows 11', extra: {'battery': {'pct': 80, 'plugged': true}});
  dev('pixel', 'wc-pixel', 'android', 'Android 17 (Pixel)');
  final ups = '${f.deviceDir('alpha')}/things/usb-0764-0601-port15';
  Directory(ups).createSync(recursive: true);
  File('$ups/now.json').writeAsStringSync(jsonEncode({
    'v': 1, 'id': 'usb-0764-0601-port15', 'name': 'CPS UPS OR500', 'kind': 'thing', 't': now.millisecondsSinceEpoch / 1000, 'connected': !withCables,
    'node': {
      'id': 'usb-0764-0601-port15', 'type': 'ups', 'parent': 'alpha', 'children': [],
      'links': [
        if (withCables) ...[
          {'to': 'alpha', 'via': 'usb', 'dir': 'both', 'detail': 'UPS data lead'},
          {'to': 'alpha', 'via': 'power', 'dir': 'out'},
          {'to': 'beta', 'via': 'bluetooth', 'dir': 'both'},
        ],
      ],
    },
    'readings': [
      {'key': 'ups.status', 'value': upsStatus, 'src': 'measured'},
      {'key': 'ups.charge', 'value': 100, 'unit': '%', 'src': 'measured'},
    ],
  }));
  final st = AppState(_Host(root.path, isAndroid: android));
  addTearDown(st.dispose);
  st.reports = f.readReports();
  st.things = f.readThings();
  st.assessment = assess(st.reports, myId: 'laptop', now: now);
  return st;
}

Future<void> open(WidgetTester tester, AppState st) async {
  await tester.binding.setSurfaceSize(const Size(400, 820));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: RoomPage(st)));
  await tester.pump();
}

RoomPageState page(WidgetTester tester) => tester.state<RoomPageState>(find.byType(RoomPage, skipOffstage: false));

/// Out of the desktop the app opens on, back to the room.
Future<void> leaveDesk(WidgetTester tester) async {
  await tester.pump();
  await tester.pumpAndSettle();
  expect(find.byType(RetroDesk), findsOneWidget);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

/// Screen position (global) of a room point, as the page's camera sees it.
Offset at(WidgetTester tester, P3 p) {
  final s = page(tester);
  final (x, y, _) = s.cam!.project(p);
  final box = tester.getTopLeft(find.byKey(RoomPage.sceneKey));
  final size = tester.getSize(find.byKey(RoomPage.sceneKey));
  return box + Offset(size.width / 2 + x, size.height / 2 + y);
}

/// The palette's picture of [name], found with its search.
Finder tile(String name) => find.descendant(of: find.byType(RoomPalette), matching: find.byWidgetPredicate((w) => w is Draggable<ShapeDef> && w.data!.name == name));

Future<void> search(WidgetTester tester, String name) async {
  if (find.byTooltip('Close search').evaluate().isEmpty) {
    await tester.tap(find.byTooltip('Search things'));
    await tester.pump();
  }
  await tester.enterText(find.descendant(of: find.byType(RoomPalette), matching: find.byType(TextField)), name);
  await tester.pump();
}

/// The room keeps the object rules (docs/OBJECT-RULES.md) after a
/// gesture: nothing inside anything else, nothing floating, things on
/// walls on a wall, cables only between sockets they fit.
void keepsRules(WidgetTester tester) => expect(checkRoomReality(page(tester).room).map((p) => '$p'), isEmpty);

Future<void> tapTile(WidgetTester tester, String name) async {
  await search(tester, name);
  await tester.tap(tile(name).first);
  await tester.pump();
}

void main() {
  testWidgets('a linked front faceplate appears on the live map and in device details', (tester) async {
    final st = fixture(tester);
    final root = st.folder.root;
    final dir = [root, 'panels', 'laptop-fixture'].join(Platform.pathSeparator);
    Directory(dir).createSync(recursive: true);
    File('$dir/panel.json').writeAsStringSync(jsonEncode({
      'sizePx': [24, 12], 'sizeMm': [12, 6],
      'features': [
        {'id': 'power', 'kind': 'led', 'px': [2, 2, 3, 3], 'bind': 'cpu.pct', 'on': '#5fd67d', 'off': '#18652f'},
      ],
    }));
    final art = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFF262A30), BlendMode.src);
      final image = await recorder.endRecording().toImage(24, 12);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/panel.png').writeAsBytesSync(png!.buffer.asUint8List());
      image.dispose();
      return PanelArt.load(dir);
    });
    expect(art, isNotNull);
    await tester.runAsync(() async {
      Future<int> led(Level level, Object? value) async {
        final recorder = ui.PictureRecorder();
        art!.paint(Canvas(recorder), const Rect.fromLTWH(0, 0, 24, 12), level: level, read: (_) => value);
        final image = await recorder.endRecording().toImage(24, 12);
        final pixels = (await image.toByteData())!;
        image.dispose();
        return pixels.getUint32((3 * 24 + 3) * 4);
      }
      expect(await led(Level.ok, 40), 0x5fd67dff);
      expect(await led(Level.ok, null), 0x1c1f24ff);
      expect(await led(Level.inactive, 40), 0x18652fff);
    });
    final rack = RoomObject(id: 'rack', kind: 'rack', name: 'Rack', a: 500, b: 500, w: 480, d: 560, h: 400, units: 8, slots: [
      RackSlot(u: (1, 1), observes: 'laptop', panel: 'laptop-fixture'),
      RackSlot(u: (2, 2), observes: 'alpha', panel: 'laptop-fixture', face: 'rear'),
    ]);
    RoomStore(root, st.host.id).put(Room(id: 'room', name: 'My room', objects: [rack]));
    final projectRack = rack.copy();
    projectRack.slots
      ..clear()
      ..add(RackSlot(u: (1, 1), observes: 'alpha', panel: 'laptop-fixture'));
    RoomStore(root, st.host.id).put(Room(id: 'a-project', name: 'Workbench', layout: 'open', objects: [projectRack]));

    await tester.binding.setSurfaceSize(const Size(390, 790));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    st.showMap = true;
    await tester.pumpWidget(MonitorApp(st));
    await leaveDesk(tester);
    await tester.tap(find.byTooltip('Devices and network map'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(tester.widget<NetworkMap>(find.byType(NetworkMap)).panelDirs, {'laptop': dir});
    Future<void> finishLoadingPanel() async {
      expect(find.byType(HardwarePanel), findsOneWidget);
      final panel = tester.widget<FutureBuilder<PanelArt?>>(find.byType(FutureBuilder<PanelArt?>));
      await tester.runAsync(() async {
        expect(await panel.future!.timeout(const Duration(seconds: 5)), isNotNull);
      });
      await tester.pump();
    }
    await finishLoadingPanel();
    expect(find.byKey(const ValueKey('faceplate:laptop')), findsOneWidget);
    expect(find.byKey(const ValueKey('faceplate:alpha')), findsNothing);

    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: DevicePage(st, 'laptop')));
    await finishLoadingPanel();
    expect(find.byKey(const ValueKey('faceplate:laptop')), findsOneWidget);
    expect(find.text('Processor'), findsWidgets);
  });

  testWidgets('launch opens the room with UPS status and a way back from the device list', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // On mains the UPS says so on its own screen; no banner over the room.
    final calm = fixture(tester);
    await tester.pumpWidget(MonitorApp(calm));
    await tester.pump();
    // The app opens on the desktop (Wilson 2026-12-12); Esc zooms out.
    await leaveDesk(tester);
    expect(find.byKey(RoomPage.sceneKey), findsOneWidget);
    expect(find.text('On mains'), findsNothing);

    // On battery, no bar over the room either: the UPS gauge in the rack
    // says so (Wilson 2026-12-06: no giant bar for the UPS).
    final st = fixture(tester, upsStatus: 'battery');
    await tester.pumpWidget(MonitorApp(st));
    await tester.pump();
    await leaveDesk(tester);

    expect(find.byKey(RoomPage.sceneKey), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);
    expect(find.byTooltip('Setup and updates'), findsOneWidget);
    expect(find.text('On battery'), findsNothing);
    await tester.tap(find.byTooltip('Devices and network map'));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byTooltip('Show as a map'), findsOneWidget);
    expect(find.byTooltip('Projects'), findsOneWidget);
    expect(find.byTooltip('Inventory'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(RoomPage.sceneKey), findsOneWidget);

    await tester.tap(find.byTooltip('Setup and updates'));
    await tester.pumpAndSettle();
    expect(find.byType(SetupPage), findsOneWidget);
  });

  testWidgets('System follows new, stale and missing reports while the desktop stays open', (tester) async {
    final st = fixture(tester);
    await tester.pumpWidget(MaterialApp(home: RoomPage(st, initial: Room(id: 'empty', name: 'Local'), bootToDesk: true)));
    await tester.pumpAndSettle();
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    final system = desk.open('system')!;
    await tester.pump();
    String cpu() => tester.widget<Lcd>(find.byType(Lcd)).text.trim();
    Color? light() => (tester.widget<Container>(find.byKey(const ValueKey('desk-status'))).decoration as BoxDecoration).color;
    expect(cpu(), '23');
    final file = File('${st.folder.deviceDir(st.host.id)}/now.json');
    final data = jsonDecode(file.readAsStringSync()) as Map;
    data['cpu']['pct'] = 57.0;
    file.writeAsStringSync(jsonEncode(data));
    st.refresh(force: true);
    await tester.pump();
    expect(cpu(), '57');
    data['t'] = DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch / 1000;
    file.writeAsStringSync(jsonEncode(data));
    st.refresh(force: true);
    await tester.pump();
    expect(cpu(), '---');
    expect(find.text('STALE REPORT'), findsOneWidget);
    expect(find.text('Last reported values'), findsOneWidget);
    expect(light(), isNot(W.ok));
    file.deleteSync();
    st.refresh(force: true);
    await tester.pump();
    expect(find.text('No report file.'), findsOneWidget);
    expect(find.text('Last reported values'), findsNothing);
    expect(light(), W.shadow);
    expect(desk.active, same(system));
  });

  testWidgets('Back from the desktop opens a saved room without a monitor', (tester) async {
    final st = fixture(tester, android: true);
    final empty = Room(id: 'empty', name: 'Empty');
    await tester.pumpWidget(MaterialApp(home: RoomPage(st, initial: empty, bootToDesk: true)));
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsNothing);
    expect(tester.widget<CustomPaint>(find.byKey(RoomPage.sceneKey)).painter, isA<RoomPainter>());
    expect(page(tester).cam, isNotNull);
  });

  testWidgets('a missing Monitor folder leaves setup accessible', (tester) async {
    final root = Directory.systemTemp.createTempSync('missing-monitor-folder');
    addTearDown(() => root.deleteSync(recursive: true));
    final st = AppState(_Host('${root.path}/monitor'));
    addTearDown(st.dispose);
    await tester.pumpWidget(MonitorApp(st));
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(RoomPage), findsNothing);
    expect(find.byTooltip('Setup and updates'), findsOneWidget);
  });

  testWidgets('with no room saved, a starter room is made from the device files', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    final s = page(tester);
    expect(s.starter, isTrue);
    expect(s.room.object('rack-left')!.slots.single.observes, 'usb-0764-0601-port15');
    expect(s.room.object('rack-right')!.slots.single.observes, 'beta');
    expect(find.textContaining('A first guess at your room'), findsOneWidget);
    expect(File('${st.folder.root}/model/rooms/room/room.json').existsSync(), isFalse);

    await tester.tap(find.text('Keep this room'));
    await tester.pump();
    expect(File('${st.folder.root}/model/rooms/room/room.json').existsSync(), isTrue);
    expect(page(tester).starter, isFalse);
    expect(find.textContaining('A first guess at your room'), findsNothing);
  });

  testWidgets('tapping a rack glides to its front; a unit, then back out one level at a time', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    final s = page(tester);
    final rack = s.room.object('rack-left')!;
    final roomCam = s.cam!;
    await tester.tapAt(at(tester, (rack.a, rack.b + rack.d / 2, rack.h * 0.6)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Mid-glide: somewhere between the two views.
    expect(page(tester).cam!.pitch, inExclusiveRange(0, roomCam.pitch));
    await tester.pumpAndSettle();
    expect(page(tester).focus.object, 'rack-left');
    expect(page(tester).cam!.pitch, 0);
    expect(find.text('Left rack'), findsWidgets);
    expect(find.textContaining('Tap a unit'), findsOneWidget);

    // The UPS at U1.
    final q = slotQuad(s.room, rack, rack.slots.single)!;
    final mid = (q.map((p) => p.$1).reduce((a, b) => a + b) / 4, q.map((p) => p.$2).reduce((a, b) => a + b) / 4, q.map((p) => p.$3).reduce((a, b) => a + b) / 4);
    await tester.tapAt(at(tester, mid));
    await tester.pumpAndSettle();
    expect(page(tester).focus.slot?.observes, 'usb-0764-0601-port15');
    expect(find.text('CPS UPS OR500'), findsOneWidget);
    // Its readings are up close, on its readout, not on another page.
    expect(find.text('CHARGE'), findsOneWidget);
    expect(find.text('MAINS'), findsOneWidget);
    expect(find.text('Everything'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(page(tester).focus.object, 'rack-left');
    expect(page(tester).focus.slot, isNull);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(page(tester).focus.object, isNull);
    expect(page(tester).cam!.pitch, roomCam.pitch);
  });

  testWidgets('the app opens on the main monitor\'s desktop; Room zooms out to the room', (tester) async {
    final st = fixture(tester, android: true);
    await tester.binding.setSurfaceSize(const Size(400, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: RoomPage(st, bootToDesk: true)));
    expect(find.byKey(RoomPage.sceneKey, skipOffstage: false), findsNothing);
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsOneWidget);
    final s = page(tester);
    expect(find.byKey(RoomPage.sceneKey, skipOffstage: false), findsNothing);
    expect(s.focus.screen, isTrue);
    expect(s.focus.object, s.mainMonitor!.id);
    // The room's own icon on the desktop: back out to the whole room.
    final home = s.room;
    tester.state<DeskState>(find.byType(RetroDesk)).open('place-${home.id}');
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsNothing);
    expect(s.focus.object, isNull);
    expect(s.room.id, home.id);
    expect(find.byKey(RoomPage.sceneKey), findsOneWidget);
  });

  testWidgets('a monitor shows its computer, and tapping it again goes to the screen', (tester) async {
    final st = fixture(tester, android: true);
    await open(tester, st);
    final s = page(tester);
    final mon = s.room.objects.firstWhere((o) => o.kind == 'monitor');
    final screen = boxesOf(s.room, mon).firstWhere((b) => b.part == 'screen');
    await tester.tapAt(at(tester, screen.centre));
    await tester.pumpAndSettle();
    expect(page(tester).focus.object, mon.id);
    expect(find.text('Screen of wc-alpha'), findsOneWidget);
    await tester.tapAt(at(tester, screen.centre));
    await tester.pumpAndSettle();
    expect(page(tester).focus.screen, isTrue);
    // No tailnet address in its file: the reason shown, and the screen
    // still opens its computer's desktop.
    expect(find.textContaining('has not published a tailnet address'), findsOneWidget);
    expect(find.widgetWithText(PxButton, 'Computer'), findsOneWidget);
    final f = File('${st.folder.deviceDir('alpha')}/now.json');
    final j = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
    f.writeAsStringSync(jsonEncode({...j, 'ts': {'ip': '100.101.2.3'}}));
    st.reports = st.folder.readReports();
    st.notifyListeners(); // the app does this when files change
    await tester.pump();
    expect(page(tester).remoteFor(mon).$1!.ip, '100.101.2.3');

    // Tapping the glass boots the retro desktop full screen (Wilson
    // 2026-12-11), not a bare terminal; its Terminal asks to sign in.
    final sceneOrigin = tester.getTopLeft(find.byKey(RoomPage.sceneKey));
    await tester.tapAt(sceneOrigin + s.glassRect(mon)!.center);
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsOneWidget);
    expect(find.text('wc-alpha'), findsWidgets);
    tester.state<DeskState>(find.byType(RetroDesk)).open('terminal');
    await tester.pumpAndSettle();
    expect(find.text('Connect to wc-alpha'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(s.terminal, isNull);
    // Places on the desktop include the music store.
    tester.state<DeskState>(find.byType(RetroDesk)).open('places');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('place-$storeId')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsNothing);
    // Leaving the desktop zooms on out to the whole room (Wilson 2026-12-12).
    expect(s.focus.object, isNull);
    s.glideTo(RoomFocus.screen(mon.id));
    await tester.pumpAndSettle();

    // No Desktop for wc-alpha by default (only wc-desktop has one).
    expect(find.widgetWithText(PxButton, 'Desktop'), findsNothing);
    File('${st.folder.root}/model/remote.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"desktops": ["wc-alpha"]}');
    final b = File('${st.folder.deviceDir('beta')}/now.json');
    b.writeAsStringSync(jsonEncode({...jsonDecode(b.readAsStringSync()) as Map<String, Object?>, 'ts': {'ip': '100.101.2.9'}}));
    st.reports = st.folder.readReports();
    st.notifyListeners();
    await tester.pump();
    final probed = <Uri>[], launched = <Uri>[];
    var answers = false;
    page(tester).probeGuacamole = (u) async {
      probed.add(u);
      return answers;
    };
    page(tester).launch = (u) async {
      launched.add(u);
      return true;
    };
    // Guacamole not running yet: says so, opens nothing.
    await tester.tap(find.widgetWithText(PxButton, 'Desktop'));
    await tester.pump();
    expect(probed.single.toString(), 'http://100.101.2.9:8085/guacamole/');
    expect(find.textContaining('isn\'t set up yet'), findsOneWidget);
    expect(launched, isEmpty);
    // Running: asks first, then opens the browser at that computer's connection.
    answers = true;
    await tester.tap(find.widgetWithText(PxButton, 'Desktop'));
    await tester.pumpAndSettle();
    expect(find.text('Open wc-alpha\'s desktop?'), findsOneWidget);
    expect(find.text('100.101.2.9:8085', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(launched, isEmpty);
    await tester.tap(find.widgetWithText(PxButton, 'Desktop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in browser'));
    await tester.pumpAndSettle();
    expect(launched.single.toString(), startsWith('http://100.101.2.9:8085/guacamole/#/client/'));
    expect(find.text('Opened in the browser.'), findsOneWidget);
  });

  testWidgets('declared physical cables are provided to the room painter only while arranging', (tester) async {
    final st = fixture(tester, withCables: true);
    await open(tester, st);
    RoomPainter painter() => tester.widget<CustomPaint>(find.byKey(RoomPage.sceneKey)).painter! as RoomPainter;
    expect(painter().cables, isEmpty);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    expect(painter().cables.map((cable) => cable.via), unorderedEquals(['usb', 'power']));
    expect(painter().cables.every((cable) => !cable.live), isTrue);
  });

  testWidgets('editing: drag a thing on the floor plan and it is saved where it was dropped', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    expect(s.cam!.pitch, 40); // the corner view, from a little higher
    final rack = s.room.object('rack-right')!;
    // Along the wall away from the desk, where the filing cabinet was.
    s.room.objects.removeWhere((o) => o.id == 'file-cabinet');
    final b0 = rack.b;
    final from = at(tester, (rack.a, rack.b, rack.h));
    final to = at(tester, (rack.a, rack.b + 400, rack.h));
    final g = await tester.startGesture(from);
    await g.moveBy(const Offset(0, 1));
    await g.moveTo(to);
    await g.up();
    await tester.pump();
    final moved = page(tester).room.object('rack-right')!;
    expect(moved.b, closeTo(b0 + 400, 50));
    expect(moved.b % 10, 0);
    expect(moved.a, rack.d / 2); // still backed onto the right wall
    expect(moved.guess, isFalse);
    final saved = RoomStore(st.folder.root, 'x').get('room')!;
    expect(saved.object('rack-right')!.b, moved.b);
    expect(saved.object('rack-left')!.guess, isTrue); // untouched: still a guess
  });

  testWidgets('a saved room is used instead of the starter', (tester) async {
    final st = fixture(tester);
    RoomStore(st.folder.root, 'laptop').put(Room(id: 'studio', name: 'Studio', objects: [
      RoomObject(id: 'r', kind: 'rack', name: 'Main rack', a: 300, b: 300, w: 600, d: 600, h: rackHeightMm(8), units: 8),
    ]));
    await open(tester, st);
    expect(page(tester).starter, isFalse);
    expect(page(tester).room.name, 'Studio');
    expect(find.text('Studio'), findsOneWidget);
  });

  test('readValue works out percentages and the UPS power source', () {
    final r = Report(id: 'x', name: 'x', kind: 'linux', time: DateTime.now(), memUsed: 2, memTotal: 8, readings: [
      Reading(key: 'ups.status', value: 'battery, low'),
    ]);
    expect(readValue(r, 'mem.pct'), 25);
    expect(readValue(r, 'disk.pct'), isNull);
    expect(readValue(r, 'ups.onBattery'), isTrue);
    expect(readValue(r, 'ups.status'), 'battery, low');
    expect(readValue(null, 'cpu.pct'), isNull);
  });

  testWidgets('decorating: tap a wall to change its finish, add from the tray, drop near a wall', (tester) async {
    Finder previewOf(String finish) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == 'Finish preview: $finish',
    );
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    // Tap the middle of the left wall, high up where nothing stands.
    await tester.tapAt(at(tester, (s.room.left * 0.6, 0, s.room.height * 0.8)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Left wall'), findsOneWidget);
    await tester.tap(find.text('Brick'));
    await tester.pump();
    expect(previewOf('Brick'), findsOneWidget);
    expect(s.room.wallLeft, 'paint-grey');
    expect(RoomStore(st.folder.root, 'x').get('room'), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(s.room.wallLeft, 'paint-grey');

    await tester.tapAt(at(tester, (s.room.left * 0.6, 0, s.room.height * 0.8)));
    await tester.pumpAndSettle();
    expect(previewOf('Grey paint'), findsOneWidget);
    await tester.tap(find.text('Brick'));
    await tester.pump();
    await tester.tap(find.text('Apply finish'));
    await tester.pumpAndSettle();
    expect(page(tester).room.wallLeft, 'brick');
    expect(page(tester).room.wallRight, 'paint-grey');
    expect(RoomStore(st.folder.root, 'x').get('room')!.wallLeft, 'brick');

    // The floor, then both walls at once.
    // Clear of the desk, and above the palette.
    await tester.tapAt(at(tester, (s.room.left * 0.5, s.room.right * 0.5, 0)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grey tiles'));
    await tester.pump();
    await tester.tap(find.text('Apply finish'));
    await tester.pumpAndSettle();
    expect(page(tester).room.floor, 'tiles-grey');
    await tester.tapAt(at(tester, (0, s.room.right * 0.7, s.room.height * 0.8)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Both walls'));
    await tester.pump();
    await tester.tap(find.text('Acoustic foam'));
    await tester.pump();
    await tester.tap(find.text('Apply finish'));
    await tester.pumpAndSettle();
    expect([page(tester).room.wallLeft, page(tester).room.wallRight], ['acoustic-foam', 'acoustic-foam']);

    // A shelf from the tray lands in the middle, selected; dragged near the
    // right wall it backs onto it.
    final before = page(tester).room.objects.length;
    await tapTile(tester, 'Shelf');
    final shelf = page(tester).room.objects.last;
    expect(page(tester).room.objects.length, before + 1);
    expect(shelf.kind, 'shelf');
    expect(page(tester).selected, shelf.id);
    // Make room on the right wall first: the rack and the filing cabinet go.
    // ignore: invalid_use_of_protected_member
    page(tester).setState(() => page(tester).room.objects.removeWhere((o) => o.id == 'rack-right' || o.id == 'file-cabinet'));
    await tester.pump();
    final from = at(tester, (shelf.a, shelf.b, shelf.h));
    final to = at(tester, (250, 2100, shelf.h));
    final g = await tester.startGesture(from);
    await g.moveBy(const Offset(0, 1));
    await g.moveTo(to);
    await g.up();
    await tester.pump(const Duration(milliseconds: 500));
    final dropped = page(tester).room.object(shelf.id)!;
    expect(dropped.rot, 90);
    expect(dropped.a, shelf.d / 2);
    expect(RoomStore(st.folder.root, 'x').get('room')!.object(shelf.id)!.a, shelf.d / 2);
  });

  testWidgets('zoom with the buttons, the wheel or a pinch; zoomed in, a drag slides the view', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.pump(const Duration(seconds: 1));
    final s = page(tester);
    final z0 = s.cam!.zoom;
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(page(tester).cam!.zoom, closeTo(z0 * 1.4, 1e-6));
    // The mouse wheel.
    final centre = tester.getCenter(find.byKey(RoomPage.sceneKey));
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(centre));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
    await tester.pump();
    expect(page(tester).cam!.zoom, greaterThan(z0 * 1.4));
    // Two fingers.
    final before = page(tester).cam!.zoom;
    final f1 = await tester.startGesture(centre - const Offset(40, 0));
    final f2 = await tester.startGesture(centre + const Offset(40, 0));
    await f1.moveTo(centre - const Offset(80, 0));
    await f2.moveTo(centre + const Offset(80, 0));
    await f1.up();
    await f2.up();
    await tester.pump();
    expect(page(tester).cam!.zoom, greaterThan(before * 1.5));
    // A drag on empty floor slides the view instead of turning it.
    final t0 = page(tester).cam!.target;
    await tester.dragFrom(tester.getTopLeft(find.byKey(RoomPage.sceneKey)) + const Offset(30, 300), const Offset(60, 0));
    await tester.pump();
    expect(page(tester).cam!.target, isNot(t0));
    await tester.tap(find.byTooltip('Whole room'));
    await tester.pump();
    expect(page(tester).cam!.zoom, closeTo(z0, 1e-6));
    expect(find.byTooltip('Whole room'), findsNothing);

    // At the whole-room zoom too, one finger slides the view and never
    // turns it (Wilson 2026-12-06: "I need panning, not rotating").
    final yaw = page(tester).cam!.yaw, t1 = page(tester).cam!.target, pitch0 = page(tester).cam!.pitch;
    await tester.dragFrom(centre, const Offset(80, 30));
    await tester.pump();
    expect(page(tester).cam!.yaw, yaw);
    expect(page(tester).cam!.target, isNot(t1));
    // Two fingers twisting turn it.
    final g1 = await tester.startGesture(centre - const Offset(60, 0));
    final g2 = await tester.startGesture(centre + const Offset(60, 0));
    await g1.moveTo(centre - const Offset(52, 30));
    await g2.moveTo(centre + const Offset(52, 30));
    await g1.up();
    await g2.up();
    await tester.pump();
    expect(page(tester).cam!.yaw, isNot(yaw));
    // Two fingers dragged up together tilt it (Wilson 2026-12-07).
    final pitch = page(tester).cam!.pitch;
    final h1 = await tester.startGesture(centre - const Offset(60, 0));
    final h2 = await tester.startGesture(centre + const Offset(60, 0));
    for (var i = 1; i <= 4; i++) {
      await h1.moveTo(centre - Offset(60, 20.0 * i));
      await h2.moveTo(centre + Offset(60, -20.0 * i));
    }
    await h1.up();
    await h2.up();
    await tester.pump();
    expect(page(tester).cam!.pitch, isNot(closeTo(pitch, 1)));
    // Whole room puts it all back.
    await tester.tap(find.byTooltip('Whole room'));
    await tester.pump();
    expect((page(tester).cam!.yaw, page(tester).cam!.target, page(tester).cam!.pitch), (yaw, t1, pitch0));
  });

  testWidgets('editing: remove a thing with one tap, and undo it', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    final n = s.room.objects.length;
    final desk = s.room.object('desk')!;
    final riders = s.room.objects.where((o) => o.on == 'desk').length;
    expect(riders, greaterThan(0));
    // ignore: invalid_use_of_protected_member
    s.setState(() => s.selected = 'desk');
    await tester.pump();
    await tester.tap(find.byTooltip('Remove'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(page(tester).room.object('desk'), isNull);
    expect(page(tester).room.objects.length, n - 1 - riders);
    expect(RoomStore(st.folder.root, 'x').get('room')!.object('desk'), isNull);
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(page(tester).room.object('desk')!.a, desk.a);
    expect(page(tester).room.objects.length, n);
    // The note is at the top, out of the way of the controls, and goes at a
    // tap or by itself (Wilson 2026-12-06: it couldn't be closed).
    expect(find.textContaining('Removed'), findsNothing);
    page(tester).removeObject(page(tester).room.object('desk')!);
    await tester.pump();
    expect(find.textContaining('Removed'), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('room-note'))).top, lessThan(tester.getSize(find.byType(MaterialApp)).height / 3));
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(find.textContaining('Removed'), findsNothing);
    page(tester).removeObject(page(tester).room.object('rack-right')!);
    await tester.pump(const Duration(seconds: 7));
    expect(find.textContaining('Removed'), findsNothing);
  });

  testWidgets('editing: a thing dragged into another stops against it instead of passing into it', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    final rack = s.room.object('rack-right')!;
    final cab = s.room.object('file-cabinet')!;
    cab.b += 300;
    final b0 = rack.b;
    expect(collisions(s.room, rack), isEmpty);
    // Taps land on what is on screen, so show the rack where it now is.
    // ignore: invalid_use_of_protected_member
    s.setState(() {});
    await tester.pump();
    final from = at(tester, (rack.a, rack.b, rack.h));
    final to = at(tester, (rack.a, cab.b, rack.h));
    final g = await tester.startGesture(from);
    await g.moveBy(const Offset(0, 1));
    await g.moveTo(to);
    await g.up();
    await tester.pump();
    final moved = page(tester).room.object('rack-right')!;
    expect(moved.b, greaterThan(b0 + 100)); // it went as far as it could
    expect(collisions(page(tester).room, moved), isEmpty);
    keepsRules(tester);
  });

  testWidgets('palette: drag a picture into the room, and a thing back onto the palette to put it away', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final n = page(tester).room.objects.length;
    await search(tester, 'Shelf');
    // Up out of the palette and onto clear floor.
    final spot = at(tester, (2600, 1800, 0));
    final g = await tester.startGesture(tester.getCenter(tile('Shelf').first));
    await g.moveBy(const Offset(0, -30));
    await tester.pump();
    await g.moveTo(spot);
    await tester.pump();
    // It is in the room already while still under the finger.
    expect(page(tester).room.objects.length, n + 1);
    await g.up();
    await tester.pumpAndSettle();
    final s = page(tester);
    final shelf = s.room.objects.last;
    expect(s.room.objects.length, n + 1);
    expect(shelf.kind, 'shelf');
    expect(shelf.on, isNull);
    expect(collisions(s.room, shelf), isEmpty);
    keepsRules(tester);
    expect((shelf.a - 2600).abs() + (shelf.b - 1800).abs(), lessThan(400));
    expect(RoomStore(st.folder.root, 'x').get('room')!.object(shelf.id), isNotNull);

    // Back onto the palette: put away, with Undo.
    final h = await tester.startGesture(at(tester, (shelf.a, shelf.b, shelf.h / 2)));
    await h.moveBy(const Offset(0, 5));
    await tester.pump();
    await h.moveTo(tester.getCenter(find.byType(RoomPalette)));
    await tester.pump();
    expect(find.text('Let go to put it away'), findsOneWidget);
    await h.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(page(tester).room.object(shelf.id), isNull);
    keepsRules(tester);
    expect(page(tester).room.objects.length, n);
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(page(tester).room.object(shelf.id), isNotNull);
  });

  testWidgets('editing: a tap that misses only lets go of the selected thing', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    // ignore: invalid_use_of_protected_member
    s.setState(() => s.selected = 'desk');
    await tester.pumpAndSettle();
    await tester.tapAt(at(tester, (s.room.left * 0.6, 0, s.room.height * 0.8)));
    // Past the double-tap wait (a double tap opens the selected thing).
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(page(tester).selected, isNull);
    expect(find.text('Left wall'), findsNothing);
    // With nothing selected, the same tap opens the wall's finishes.
    await tester.tapAt(at(tester, (s.room.left * 0.6, 0, s.room.height * 0.8)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Left wall'), findsOneWidget);
  });

  testWidgets('editing: dragging the desk carries what is on it, and nothing ends up inside anything', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    keepsRules(tester);
    final desk = s.room.object('desk')!;
    final riders0 = {for (final o in s.room.objects.where((o) => o.on == 'desk')) o.id: (o.a, o.b)};
    expect(riders0, isNotEmpty);
    final (a0, b0) = (desk.a, desk.b);
    final g = await tester.startGesture(at(tester, (desk.a, desk.b, desk.h)));
    await g.moveBy(const Offset(0, 1));
    await g.moveTo(at(tester, (desk.a + 300, desk.b + 300, desk.h)));
    await g.up();
    await tester.pump();
    final d = page(tester).room.object('desk')!;
    final (da, db) = (d.a - a0, d.b - b0);
    expect(da.abs() + db.abs(), greaterThan(0));
    for (final MapEntry(key: id, value: (a, b)) in riders0.entries) {
      final o = page(tester).room.object(id)!;
      expect(o.on, 'desk');
      expect(o.a, closeTo(a + da, 1));
      expect(o.b, closeTo(b + db, 1));
    }
    keepsRules(tester);
  });

  testWidgets('editing: turning things keeps them out of each other and on what they stand on', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    for (final id in [for (final o in s.room.objects) if (o.kind != 'door' && o.kind != 'window') o.id]) {
      // ignore: invalid_use_of_protected_member
      s.setState(() => s.selected = id);
      await tester.pumpAndSettle();
      if (find.byKey(const ValueKey('turn-right')).evaluate().isEmpty) continue; // on a wall
      await tester.tap(find.byKey(const ValueKey('turn-right')));
      await tester.pump();
      keepsRules(tester);
    }
  });

  testWidgets('E opens the creative inventory: editing, with the full grid of things; E folds it, Escape leaves', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pumpAndSettle();
    expect(page(tester).editing, isTrue);
    expect(RoomPalette.full.value, isTrue);
    expect(find.byType(RoomPalette), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pumpAndSettle();
    expect(RoomPalette.full.value, isFalse);
    expect(page(tester).editing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(page(tester).editing, isFalse);
    // The button in the room does the same as E.
    await tester.tap(find.byKey(const ValueKey('open-inventory')));
    await tester.pumpAndSettle();
    expect(page(tester).editing, isTrue);
    expect(RoomPalette.full.value, isTrue);
    RoomPalette.full.value = false;
  });

  testWidgets('editing: a rack unit drags up the rails to free units, out onto the floor, and back in', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    Room room() => page(tester).room;
    final id = room().objects.firstWhere((o) => o.kind == 'rack' && o.slots.isNotEmpty).id;
    RoomObject rack() => room().object(id)!;
    final first = rack().slots.first;
    final (u0, name, observes, units) = (first.u, first.name, first.observes, first.units);
    RackSlot unit() => rack().slots.firstWhere((x) => x.observes == observes);
    P3 mid(List<P3> q) => ((q[0].$1 + q[2].$1) / 2, (q[0].$2 + q[2].$2) / 2, (q[0].$3 + q[2].$3) / 2);
    Future<void> drag(Offset from, Offset to) async {
      final g = await tester.startGesture(from);
      await g.moveBy(const Offset(0, 30));
      await g.moveTo(to);
      await g.up();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Up near the top of the rails, where the rack is free.
    final up = rackSpotNear(rack(), rack().units! - units, units, except: first)!;
    final to = at(tester, mid(slotQuad(room(), rack(), RackSlot(u: up))!));
    await drag(at(tester, mid(slotQuad(room(), rack(), first)!)), to);
    expect(unit().u, isNot(u0));
    expect(rackFree(rack(), unit().u.$1, unit().u.$2, except: unit()), isTrue);
    // Out to the middle of the floor, it stands there on its own.
    await drag(at(tester, mid(slotQuad(room(), rack(), unit())!)), at(tester, (room().left / 2, room().right / 2, 0)));
    expect(rack().slots.where((x) => x.observes == observes), isEmpty);
    final out = room().objects.firstWhere((o) => o.observes == observes);
    expect((out.name, mountsInRack(room(), out), rackUnitsOf(out), out.on), (name, true, units, null));
    keepsRules(tester);
    // And back onto the rack's front, it mounts again where it was let go.
    await drag(at(tester, (out.a, out.b, out.h / 2)), to);
    expect(room().object(out.id), isNull);
    expect((unit().name, unit().units), (name, units));
    expect((unit().u.$1 - up.$1).abs(), lessThanOrEqualTo(1));
  });

  testWidgets('editing: every change can be undone and redone, with the buttons or Ctrl+Z and Ctrl+Shift+Z', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    Room room() => page(tester).room;
    IconButton button(String k) => tester.widget<IconButton>(find.byKey(ValueKey(k)));
    expect(button('undo').onPressed, isNull);
    final rack = room().object('rack-right')!;
    final b0 = rack.b;
    final g = await tester.startGesture(at(tester, (rack.a, rack.b, rack.h)));
    await g.moveBy(const Offset(0, 30));
    await g.moveBy(const Offset(-60, -40));
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    final b1 = room().object('rack-right')!.b;
    expect(b1, isNot(closeTo(b0, 1)));
    // Turn it too: two changes to step back through.
    page(tester).turnObject(room().object('rack-right')!);
    await tester.pump();
    final rot1 = room().object('rack-right')!.rot;
    await tester.tap(find.byKey(const ValueKey('undo')));
    await tester.pump();
    expect(room().object('rack-right')!.rot, isNot(rot1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(room().object('rack-right')!.b, closeTo(b0, 1));
    expect(button('undo').onPressed, isNull);
    // Redo brings the move back.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(room().object('rack-right')!.b, closeTo(b1, 1));
    await tester.tap(find.byKey(const ValueKey('redo')));
    await tester.pump();
    expect(room().object('rack-right')!.rot, rot1);
    // And the undone room is the one saved.
    expect(RoomStore(st.folder.root, st.host.id).list().first.object('rack-right')!.rot, rot1);
  });

  testWidgets('editing: a window added goes into a wall, is picked there, and slides along it', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    Room room() => page(tester).room;
    page(tester).addObject('window');
    await tester.pump();
    final w = room().objects.lastWhere((o) => o.kind == 'window');
    expect((openingWall(w), w.z), ('right', 900.0));
    expect(page(tester).selected, w.id);
    // Tapped off it and back on, it is picked from the wall.
    // ignore: invalid_use_of_protected_member
    page(tester).setState(() => page(tester).selected = null);
    final mid = at(tester, (w.a, w.b, w.z + w.h / 2));
    await tester.tapAt(mid);
    await tester.pump(const Duration(milliseconds: 400));
    expect(page(tester).selected, w.id);
    // Dragged sideways it slides along the right wall, never off it.
    final b0 = w.b;
    final to = at(tester, (w.a, w.b - 600, w.z + w.h / 2));
    final g = await tester.startGesture(mid);
    await g.moveBy(const Offset(0, 30));
    await g.moveTo(to);
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    final moved = room().object(w.id)!;
    expect(openingWall(moved), 'right');
    expect(moved.b, lessThan(b0 - 300));
    expect(moved.z, closeTo(900, 60));
    // A door stands on the floor in the left wall.
    page(tester).addObject('door');
    await tester.pump();
    final d = room().objects.lastWhere((o) => o.kind == 'door');
    expect((openingWall(d), d.z), ('left', 0.0));
  });

  testWidgets('editing: turning to the degree with R, Alt+R, the slider, or two fingers on a thing held; Undo takes a turn back whole', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    final rack = s.room.object('rack-right')!;
    final r0 = rack.rot;
    // ignore: invalid_use_of_protected_member
    s.setState(() => s.selected = rack.id);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    double rot() => page(tester).room.object('rack-right')!.rot;
    expect(rot(), (r0 + 15) % 360);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    expect(rot(), (r0 + 16) % 360);
    expect(find.text('${((r0 + 16) % 360).round()}°'), findsOneWidget);
    // The slider, dragged, is one step in the history.
    final undoBefore = page(tester).canUndo;
    await tester.drag(find.byKey(const ValueKey('turn-slider')), const Offset(-60, 0));
    await tester.pump();
    final slid = rot();
    expect(slid, isNot((r0 + 16) % 360));
    expect(undoBefore, isTrue);
    page(tester).undo();
    await tester.pump();
    expect(rot(), (r0 + 16) % 360);
    keepsRules(tester);
    // Two fingers: the first holds the rack, the second twists it.
    final c = at(tester, (page(tester).room.object('rack-right')!.a, page(tester).room.object('rack-right')!.b, rack.h));
    final g1 = await tester.startGesture(c, pointer: 1);
    await g1.moveBy(const Offset(0, 25));
    await tester.pump();
    final g2 = await tester.startGesture(c + const Offset(80, 0), pointer: 2);
    await tester.pump();
    await g2.moveTo(c + const Offset(0, 80)); // a quarter turn around the first finger
    await tester.pump();
    await g2.up();
    await g1.up();
    await tester.pump(const Duration(milliseconds: 400));
    final twisted = rot();
    expect((twisted - (r0 + 16) % 360).abs(), greaterThan(20));
    expect(twisted % 5, 0);
    keepsRules(tester);
  });

  testWidgets('editing: Page Down and the arrows put a thing under the desk, and Page Up back on it', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    // Something on the desk with room under it (not over the computer).
    final laptop = s.room.objects.firstWhere((o) => o.on != null && spotsFor(s.room, o).length > 1);
    final desk = s.room.object(laptop.on!)!;
    // ignore: invalid_use_of_protected_member
    s.setState(() => s.selected = laptop.id);
    await tester.pump();
    expect(find.text('On ${desk.name}'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    RoomObject now() => page(tester).room.object(laptop.id)!;
    expect((now().on, page(tester).room.baseOf(now())), (null, 0.0));
    expect(find.text('Under ${desk.name}'), findsOneWidget);
    keepsRules(tester);
    await tester.tap(find.byKey(const ValueKey('step-up')));
    await tester.pump();
    expect(now().on, desk.id);
    page(tester).undo();
    await tester.pump();
    expect(now().on, isNull);
  });

  testWidgets('inventory: tabs by kind of thing, one tile per thing with its colours picked on it, and a hotbar with keys 1 to 9', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    RoomPalette.recent.value = const [];
    // The shape sets the app ships (assets don't load under test).
    final sets = [
      for (final f in ['assets/shapes/library.json', 'assets/shapes/equipment.json']) parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1,
    ];
    final lib = ShapeLibrary({for (final set in sets) for (final x in set) x.id: x});
    final was = ShapeLibrary.active;
    addTearDown(() => ShapeLibrary.active = was);
    ShapeLibrary.active = lib;
    // ignore: invalid_use_of_protected_member
    page(tester).setState(() => page(tester).catalog = ShapeCatalog(lib, [('Library', [for (final set in sets) ...set])]));
    await tester.pump();
    final palette = find.byType(RoomPalette);
    expect(find.descendant(of: palette, matching: find.text('All')), findsOneWidget);
    expect(find.descendant(of: palette, matching: find.text('Rack gear')), findsOneWidget);
    // The tabs scroll sideways; Instruments shows only instruments.
    final tabs = find.descendant(of: find.byKey(const ValueKey('inventory-tabs')), matching: find.byType(Scrollable));
    for (var i = 0; i < 8 && find.descendant(of: palette, matching: find.text('Instruments')).evaluate().isEmpty; i++) {
      await tester.drag(tabs, const Offset(-120, 0));
      await tester.pump();
    }
    await tester.ensureVisible(find.descendant(of: palette, matching: find.text('Instruments')));
    await tester.pump();
    await tester.tap(find.descendant(of: palette, matching: find.text('Instruments')));
    await tester.pump();
    final shown = tester.widgetList<Draggable<ShapeDef>>(find.descendant(of: palette, matching: find.byWidgetPredicate((w) => w is Draggable<ShapeDef>))).map((d) => d.data!.kind).toSet();
    expect(shown, isNotEmpty);
    expect(shown.every((k) => const {'guitar', 'bass', 'trombone', 'euphonium', 'bass-stand', 'trombone-stand'}.contains(k)), isTrue, reason: '$shown');
    await tester.drag(tabs, const Offset(2000, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: palette, matching: find.text('All')));
    await tester.pump();
    // Electric guitars in four colours are one tile.
    await search(tester, 'Electric guitar');
    final guitars = find.descendant(of: palette, matching: find.byWidgetPredicate((w) => w is Draggable<ShapeDef> && w.data!.kind == 'guitar' && w.data!.name.startsWith('Electric guitar')));
    expect(guitars, findsOneWidget);
    await tester.tap(guitars);
    await tester.pump();
    final s = page(tester);
    final g = s.room.object(s.selected!)!;
    // Its colours are on it: pick another.
    expect(find.byKey(const ValueKey('colours')), findsOneWidget);
    final red = s.coloursOf(g).firstWhere((v) => v.name.endsWith('red'));
    await tester.tap(find.byKey(ValueKey('colour-${red.id}')));
    await tester.pump();
    expect((page(tester).room.object(g.id)!.shape, page(tester).room.object(g.id)!.name), (red.id, red.name));
    // The hotbar has it, and 1 puts another in.
    expect(find.byKey(const ValueKey('hotbar-1')), findsOneWidget);
    final n = page(tester).room.objects.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pump();
    expect(page(tester).room.objects.length, n + 1);
    expect(page(tester).room.objects.last.kind, 'guitar');
    keepsRules(tester);
  });

  testWidgets('replay: the room as history says it was, a tape counter, a timeline to wind, readings then up close', (tester) async {
    final st = fixture(tester);
    // Two hours of alpha's history (one line a minute), the UPS on battery
    // and busy 90 minutes ago; the laptop wrote nothing then.
    final now = DateTime.now().toUtc();
    final f = SyncFolder(st.folder.root);
    final dir = Directory('${f.deviceDir('alpha')}/history/detail')..createSync(recursive: true);
    final ups = Directory('${f.thingDir('alpha', 'usb-0764-0601-port15')}/history/detail')..createSync(recursive: true);
    for (var m = 0; m <= 120; m++) {
      final t = now.subtract(Duration(minutes: 120 - m));
      final busy = m >= 25 && m <= 35;
      File('${dir.path}/${detailName(t)}').writeAsStringSync('${jsonEncode({'t': t.millisecondsSinceEpoch ~/ 1000, 'cpu': busy ? 91.0 : 5.0, 'mem': 40.0, 'disk': 55.0, 'p': {}})}\n', mode: FileMode.append);
      File('${ups.path}/${detailName(t)}').writeAsStringSync('${jsonEncode({'t': t.millisecondsSinceEpoch ~/ 1000, 'ups.charge': busy ? 80 : 100, 'ups.onBattery': busy ? 1 : 0})}\n', mode: FileMode.append);
    }
    await open(tester, st);
    final s = page(tester);
    expect(s.live.value('alpha', 'cpu.pct'), 23.0);
    await tester.tap(find.byKey(const ValueKey('replay')));
    await tester.pump();
    expect(s.replay, isNotNull);
    expect(find.byKey(const ValueKey('tape-time')), findsOneWidget);
    expect(find.byKey(const ValueKey('replay-timeline')), findsOneWidget);
    // An hour back: alpha idle, the laptop not writing.
    expect(s.live.value('alpha', 'cpu.pct'), 5.0);
    expect(s.live.level('laptop'), Level.inactive);
    // Wound to 90 minutes ago: busy, and the UPS on battery.
    final then = now.subtract(const Duration(minutes: 90));
    s.windTo(then, -0.8);
    await tester.pump(const Duration(milliseconds: 60));
    expect(s.wind, lessThan(0));
    expect(find.text('◀◀ REW'), findsOneWidget);
    expect(s.replay!.t, then);
    expect(s.live.value('alpha', 'cpu.pct'), 91.0);
    expect(s.live.value('usb-0764-0601-port15', 'ups.onBattery'), true);
    expect(s.live.level('usb-0764-0601-port15'), Level.warn);
    expect(s.replay!.readouts('alpha').map((r) => '${r.label} ${r.value}'), containsAll(['CPU 91%', 'MEMORY 40%']));
    // Let go: the tape settles to play.
    await tester.pump(const Duration(seconds: 1));
    expect(s.wind, 0);
    expect(find.text('▶ PLAY'), findsOneWidget);
    // Dragging the timeline winds it too.
    await tester.drag(find.byKey(const ValueKey('replay-timeline')), const Offset(200, 0));
    await tester.pump(const Duration(milliseconds: 60));
    expect(s.replay!.t.isAfter(then), isTrue);
    // Back to now.
    await tester.tap(find.byKey(const ValueKey('stop-replay')));
    await tester.pump();
    expect(s.replay, isNull);
    expect(s.live.value('alpha', 'cpu.pct'), 23.0);
  });
}
