import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/main.dart';
import 'package:monitor_lite/src/device_page.dart';
import 'package:monitor_lite/src/home.dart';
import 'package:monitor_lite/src/hardware_panel.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/map_view.dart' show NetworkMap;
import 'package:monitor_lite/src/room/panel_art.dart';
import 'package:monitor_lite/src/room/room_page.dart';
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
  Future<Map<String, Object?>> androidPermissions() async => const {};
}

/// A desktop with a UPS, a server and a phone, written as real device files
/// in a temporary Monitor folder and read back the way the app reads them.
AppState fixture(WidgetTester tester, {bool android = false, bool withCables = false}) {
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
      {'key': 'ups.status', 'value': 'mains', 'src': 'measured'},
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

RoomPageState page(WidgetTester tester) => tester.state<RoomPageState>(find.byType(RoomPage));

/// Screen position (global) of a room point, as the page's camera sees it.
Offset at(WidgetTester tester, P3 p) {
  final s = page(tester);
  final (x, y, _) = s.cam!.project(p);
  final box = tester.getTopLeft(find.byKey(RoomPage.sceneKey));
  final size = tester.getSize(find.byKey(RoomPage.sceneKey));
  return box + Offset(size.width / 2 + x, size.height / 2 + y);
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
    final st = fixture(tester);
    await tester.pumpWidget(MonitorApp(st));
    await tester.pump();

    expect(find.byKey(RoomPage.sceneKey), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);
    expect(find.byTooltip('Setup and updates'), findsOneWidget);
    expect(find.text('On mains'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.text('On mains'));
    await tester.pumpAndSettle();
    expect(tester.widget<DevicePage>(find.byType(DevicePage)).id, 'usb-0764-0601-port15');
    await tester.pageBack();
    await tester.pumpAndSettle();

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
    expect(find.text('Details'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(page(tester).focus.object, 'rack-left');
    expect(page(tester).focus.slot, isNull);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(page(tester).focus.object, isNull);
    expect(page(tester).cam!.pitch, roomCam.pitch);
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
    // No tailnet address in its file: no Terminal, and the reason shown.
    expect(find.textContaining('has not published a tailnet address'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Terminal'), findsNothing);
    // With one, the Terminal button is offered.
    final f = File('${st.folder.deviceDir('alpha')}/now.json');
    final j = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
    f.writeAsStringSync(jsonEncode({...j, 'ts': {'ip': '100.101.2.3'}}));
    st.reports = st.folder.readReports();
    st.notifyListeners(); // the app does this when files change
    await tester.pump();
    expect(find.widgetWithText(TextButton, 'Terminal'), findsOneWidget);
    expect(page(tester).remoteFor(mon).$1!.ip, '100.101.2.3');

    final sceneOrigin = tester.getTopLeft(find.byKey(RoomPage.sceneKey));
    await tester.tapAt(sceneOrigin + s.glassRect(mon)!.center);
    await tester.pumpAndSettle();
    expect(find.text('Open a terminal on wc-alpha?'), findsOneWidget);
    expect(s.terminal, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(s.focus.screen, isTrue);
    expect(s.terminal, isNull);

    // No Desktop for wc-alpha by default (only wc-desktop has one).
    expect(find.widgetWithText(TextButton, 'Desktop'), findsNothing);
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
    await tester.tap(find.widgetWithText(TextButton, 'Desktop'));
    await tester.pump();
    expect(probed.single.toString(), 'http://100.101.2.9:8085/guacamole/');
    expect(find.textContaining('isn\'t set up yet'), findsOneWidget);
    expect(launched, isEmpty);
    // Running: asks first, then opens the browser at that computer's connection.
    answers = true;
    await tester.tap(find.widgetWithText(TextButton, 'Desktop'));
    await tester.pumpAndSettle();
    expect(find.text('Open wc-alpha\'s desktop?'), findsOneWidget);
    expect(find.text('100.101.2.9:8085', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(launched, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Desktop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in browser'));
    await tester.pumpAndSettle();
    expect(launched.single.toString(), startsWith('http://100.101.2.9:8085/guacamole/#/client/'));
    expect(find.text('Opened in the browser.'), findsOneWidget);
  });

  testWidgets('physical cables can be inspected from a rack and its linked unit', (tester) async {
    final st = fixture(tester, withCables: true);
    await open(tester, st);
    final s = page(tester);
    final rack = s.room.object('rack-left')!;
    await tester.tapAt(at(tester, (rack.a, rack.b + rack.d / 2, rack.h * 0.6)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cables (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Cables · Left rack'), findsOneWidget);
    expect(find.text('USB'), findsOneWidget);
    expect(find.text('Power'), findsOneWidget);
    expect(find.text('UPS data lead'), findsOneWidget);
    expect(find.text('CPS UPS OR500 (Left rack, U1)'), findsNWidgets(2));
    expect(find.text('Reported unplugged'), findsNWidgets(2));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    final q = slotQuad(s.room, rack, rack.slots.single)!;
    final mid = (
      (q[0].$1 + q[2].$1) / 2,
      (q[0].$2 + q[2].$2) / 2,
      (q[0].$3 + q[2].$3) / 2,
    );
    await tester.tapAt(at(tester, mid));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cables (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Cables · CPS UPS OR500'), findsOneWidget);
  });

  testWidgets('editing: drag a thing on the floor plan and it is saved where it was dropped', (tester) async {
    final st = fixture(tester);
    await open(tester, st);
    await tester.tap(find.byTooltip('Edit the room'));
    await tester.pumpAndSettle();
    final s = page(tester);
    expect(s.cam!.pitch, 40); // the corner view, from a little higher
    final rack = s.room.object('rack-right')!;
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
    await tester.tapAt(at(tester, (s.room.left * 0.75, s.room.right * 0.75, 0)));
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
    await tester.ensureVisible(find.widgetWithText(ActionChip, 'Shelf'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Shelf'));
    await tester.pump();
    final shelf = page(tester).room.objects.last;
    expect(page(tester).room.objects.length, before + 1);
    expect(shelf.kind, 'shelf');
    expect(page(tester).selected, shelf.id);
    final from = at(tester, (shelf.a, shelf.b, shelf.h));
    final to = at(tester, (250, shelf.b, shelf.h));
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
}
