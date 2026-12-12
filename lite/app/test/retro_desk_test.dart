import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_lite/src/desk/apps.dart';
import 'package:monitor_lite/src/desk/browser.dart';
import 'package:monitor_lite/src/desk/desk.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/desk/goodwill_files.dart';
import 'package:monitor_lite/src/desk/retro.dart';
import 'package:monitor_lite/src/room/up_close.dart';
import 'package:monitor_core/monitor_core.dart';

/// The retro desktop (Wilson 2026-12-11): boots full screen, opens its
/// programs, travels to places, and shuts down back to where it came from.
/// Set `DESK_SHOTS=<dir>` to also write screenshots at laptop and phone sizes.
void main() {
  final shots = Platform.environment['DESK_SHOTS'];

  Future<void> fonts(WidgetTester tester) => tester.runAsync(() async {
        for (final f in ['MonitorPixel5x7', 'MonitorTerminal']) {
          await (FontLoader(f)..addFont(rootBundle.load('assets/fonts/$f.ttf'))).load();
        }
      });

  DeskHost host({void Function(DeskPlace)? goTo, String? folder}) => DeskHost(
        folder: folder,
        device: 'Pixel',
        computer: 'wc-beta',
        level: Level.ok,
        readouts: const [
          Readout('CPU', '12%'),
          Readout('MEMORY', '61%'),
          Readout('DISK /', '72%', level: Level.warn),
          Readout('NETWORK', '1.2 MB/S'),
        ],
        noRemote: 'wc-beta has not published a tailnet address.',
        places: const [DeskPlace('home', 'My room', here: true), DeskPlace('store', 'Music store', icon: DeskIcon.store), DeskPlace('dorm', 'Dorm', icon: DeskIcon.places)],
        goTo: goTo,
      );

  Future<void> shot(WidgetTester tester, String name) async {
    if (shots == null) return;
    await tester.runAsync(() async {
      final b = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
      final img = await b.toImage(pixelRatio: tester.view.devicePixelRatio);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(shots).createSync(recursive: true);
      File('$shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> boot(WidgetTester tester, Size logical, double dpr, {DeskHost? h, List<String> open = const []}) async {
    tester.view.physicalSize = logical * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    await fonts(tester);
    final hh = h ?? host();
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => RepaintBoundary(key: const ValueKey('shot'), child: child),
      home: Builder(builder: (context) => Scaffold(body: Center(child: TextButton(onPressed: () => openDesk(context, hh, startOpen: open, from: const Rect.fromLTWH(100, 100, 200, 150)), child: const Text('room'))))),
    ));
    await tester.tap(find.text('room'));
    await tester.pumpAndSettle();
  }

  test('one desktop pixel is a whole number of device pixels', () {
    final laptop = deskMetrics(const Size(1400, 900), 1);
    expect(laptop.scale, 2);
    expect(laptop.size, const Size(700, 450));
    final pixel = deskMetrics(const Size(412, 915), 2.625);
    expect(pixel.scale * 2.625, 3);
    expect(pixel.size.width, 360);
  });

  testWidgets('laptop: boots, opens programs from icons and Start, Esc leaves', (tester) async {
    await boot(tester, const Size(1400, 900), 1, open: ['system', 'auctions']);
    expect(find.byType(RetroDesk), findsOneWidget);
    expect(find.text('Goodwill Auctions'), findsWidgets);
    await shot(tester, 'laptop-1-desktop');

    // Start menu lists the programs and Shut Down.
    await tester.tap(find.byKey(const ValueKey('start')));
    await tester.pump();
    expect(find.text('Shut Down...'), findsOneWidget);
    expect(find.text('Deal Sorter'), findsWidgets);
    await shot(tester, 'laptop-2-start-menu');

    // Places opens from the Start menu.
    await tester.tap(find.text('Places').last);
    await tester.pump();
    expect(find.text('Music store'), findsWidgets);
    await shot(tester, 'laptop-3-places');

    // Terminal without a reachable computer says why, in a message box.
    await tester.tap(find.byKey(const ValueKey('start')));
    await tester.pump();
    await tester.tap(find.text('Terminal').last);
    await tester.pumpAndSettle();
    expect(find.text('wc-beta has not published a tailnet address.'), findsOneWidget);
    await shot(tester, 'laptop-4-message');
    await tester.tap(find.text('OK'));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(RetroDesk), findsNothing);
    expect(find.text('room'), findsOneWidget);
  });

  testWidgets('a place leaves the desktop and goes there', (tester) async {
    DeskPlace? went;
    late BuildContext root;
    final h = host(goTo: (p) {
      went = p;
      Navigator.of(root).pop();
    });
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await fonts(tester);
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        root = context;
        return TextButton(onPressed: () => openDesk(context, h, startOpen: const ['places']), child: const Text('room'));
      }),
    ));
    await tester.tap(find.text('room'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('place-store')));
    await tester.pumpAndSettle();
    expect(went?.id, 'store');
    expect(find.byType(RetroDesk), findsNothing);
  });

  testWidgets('phone: windows fill the narrow desktop, a tap opens an icon', (tester) async {
    await boot(tester, const Size(412, 915), 2.625);
    await shot(tester, 'phone-1-desktop');
    await tester.tap(find.byKey(const ValueKey('icon-system')));
    await tester.pumpAndSettle();
    expect(find.text('ALL GOOD'), findsOneWidget);
    await shot(tester, 'phone-2-system');
  });

  testWidgets('phone drawn edge to edge: the desk stays clear of the status and gesture bars', (tester) async {
    const dpr = 2.625;
    tester.view.padding = const FakeViewPadding(top: 24 * dpr, bottom: 48 * dpr);
    await boot(tester, const Size(412, 915), dpr);
    await shot(tester, 'phone-3-insets');
    final start = tester.getRect(find.byKey(const ValueKey('start')));
    final icon = tester.getRect(find.byKey(const ValueKey('icon-system')));
    expect(start.bottom, lessThanOrEqualTo(915 - 48));
    expect(icon.top, greaterThanOrEqualTo(24));
    await tester.tap(find.byKey(const ValueKey('start')));
    await tester.pumpAndSettle();
    expect(find.text('Shut Down...'), findsOneWidget);
  });

  testWidgets('scraper results fill the auctions table', (tester) async {
    await boot(tester, const Size(1400, 900), 1, open: ['auctions']);
    final st = tester.state<AuctionsViewState>(find.byType(AuctionsView));
    final list = [
      for (var i = 0; i < 30; i++)
        Listing({'title': 'Fender-style electric bass, sunburst #$i', 'price': '\$${(12 + i * 3.5).toStringAsFixed(2)}', 'bids': '${i % 7}', 'time_left': '${i % 5}h ${i * 7 % 60}m', 'buy_it_now': i % 6 == 0, 'page': 1 + i ~/ 15}),
    ];
    st.show(list, file: 'guitars-basses-20261211.json');
    await tester.pump();
    expect(find.text('Fender-style electric bass, sunburst #0'), findsOneWidget);
    await shot(tester, 'laptop-5-auctions');
  });

  testWidgets('Run scrape asks the server through the shared folder, never SSH', (tester) async {
    final dir = Directory.systemTemp.createTempSync('goodwill');
    addTearDown(() => dir.deleteSync(recursive: true));
    final g = GoodwillFiles(dir.path);
    // The server's heartbeat, as goodwill_worker.py writes it.
    Directory(g.dir).createSync(recursive: true);
    File('${g.dir}/status.json').writeAsStringSync(jsonEncode({'by': 'wc-beta', 't': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'state': 'idle'}));
    await boot(tester, const Size(1400, 900), 1, h: host(folder: dir.path), open: ['auctions']);
    final st = tester.state<AuctionsViewState>(find.byType(AuctionsView));
    st.runScrape();
    await tester.pumpAndSettle();
    expect(find.textContaining('wc-beta is ready'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'computers-electronics');
    await tester.tap(find.text('Run'));
    await tester.pump();
    // No sign-in box: this host has no SSH at all, and none was asked for.
    expect(find.text('Connect'), findsNothing);
    final reqs = Directory('${g.dir}/requests').listSync().whereType<File>().toList();
    expect(reqs, hasLength(1));
    final req = jsonDecode(reqs.single.readAsStringSync()) as Map;
    expect(req['category'], 'computers-electronics');
    expect(req['from'], 'Pixel');
    expect(st.running, isTrue);
    // The worker answers and the results sync in.
    final id = req['id'] as String;
    Directory('${g.dir}/results').createSync();
    File('${g.dir}/results/computers-electronics-20261212-215421.json').writeAsStringSync(jsonEncode([
      {'title': 'Dell OptiPlex 7050 SFF i5', 'price': '\$41.00', 'bids': '6', 'time_left': '1d 2h', 'url': 'https://shopgoodwill.com/item/286448586', 'page': 1},
    ]));
    Directory('${g.dir}/answers').createSync();
    File('${g.dir}/answers/$id.json').writeAsStringSync(jsonEncode({'id': id, 'ok': true, 'category': 'computers-electronics', 'file': 'computers-electronics-20261212-215421.json', 'count': 1}));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(st.running, isFalse);
    expect(find.text('Dell OptiPlex 7050 SFF i5'), findsOneWidget);
  });

  test('newest Goodwill results by the name\'s stamp; odd names are never read', () {
    final dir = Directory.systemTemp.createTempSync('goodwill');
    addTearDown(() => dir.deleteSync(recursive: true));
    final g = GoodwillFiles(dir.path);
    expect(g.latest(), isNull);
    Directory('${g.dir}/results').createSync(recursive: true);
    File('${g.dir}/results/guitars-basses-20261212-090000.json').writeAsStringSync('[1]');
    File('${g.dir}/results/computers-20261211-230000.json').writeAsStringSync('[2]');
    File('${g.dir}/results/.computers-20261213-000000.json.tmp').writeAsStringSync('[3]');
    expect(g.latest()!.$1, 'guitars-basses-20261212-090000.json');
    expect(g.latest(name: 'computers-20261211-230000.json')!.$2, '[2]');
    expect(g.latest(name: '../status.json'), isNull);
    final id = g.request('guitars', '2', from: 'laptop', now: DateTime.utc(2026, 12, 12));
    expect(jsonDecode(File('${g.dir}/requests/$id.json').readAsStringSync()), {'id': id, 'category': 'guitars', 'pages': '2', 'from': 'laptop', 't': 1797033600});
    expect(g.statusAge(), isNull);
  });

  test('scraper reports: only ShopGoodwill item links open; bad rows are dropped', () {
    final (rows, dropped) = readListings(jsonEncode([
      {'title': 'Bass', 'price': '\$20.00', 'url': 'https://shopgoodwill.com/item/123'},
      {'title': 'Elsewhere', 'url': 'https://evil.example/item/1'},
      {'title': 'Sneaky', 'url': 'https://user@shopgoodwill.com:444/item/2'},
      {'title': 'No link'},
      'junk',
    ]));
    expect(rows.map((r) => r.title), ['Bass', 'No link']);
    expect(dropped, 3);
    expect(rows.first.page.toString(), 'https://shopgoodwill.com/item/123');
    expect(rows.last.page, isNull);
    expect(() => readListings('{"a": 1}'), throwsFormatException);
    final p = chatGptPrompt(rows, category: 'guitars', at: DateTime.utc(2026, 12, 12));
    expect(p, contains('Do not bid or buy.'));
    expect(p, contains('- Bass | \$20.00'));
    expect(p, contains('Category: guitars'));
  });

  testWidgets('links open in the desktop\'s own Web Browser window', (tester) async {
    inAppBrowser = () => true;
    browserEngine = (start, view) => ColoredBox(color: const Color(0xFFFFFFFF), child: Padding(padding: const EdgeInsets.all(8), child: RText('page $start', key: const ValueKey('page'))));
    addTearDown(() => inAppBrowser = () => false);
    await boot(tester, const Size(1400, 900), 1, open: ['auctions']);
    final st = tester.state<AuctionsViewState>(find.byType(AuctionsView));
    st.show([Listing({'title': 'Vintage bass amp head', 'price': '\$45.00', 'bids': '3', 'time_left': '2h 10m', 'url': 'https://shopgoodwill.com/item/287001234'})], file: 'amplifiers.json');
    await tester.pump();
    await tester.tap(find.text('Vintage bass amp head'));
    await tester.pump(const Duration(milliseconds: 400)); // past the double-tap wait
    await tester.tap(find.text('Open item'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is RText && w.text == 'page https://shopgoodwill.com/item/287001234'), findsOneWidget);
    expect(find.text('Web Browser'), findsWidgets);
    final browser = tester.state<DeskState>(find.byType(RetroDesk)).windows.where((w) => w.app.id == 'browser').single;
    // A second link goes to the same window.
    await browse(tester.state<DeskState>(find.byType(RetroDesk)), Uri.https('chatgpt.com', '/'), external: (_) async => false);
    await tester.pumpAndSettle();
    expect(tester.state<DeskState>(find.byType(RetroDesk)).windows.where((w) => w.app.id == 'browser').single, same(browser));
    expect((browser.data['view'] as BrowserViewState).url.host, 'chatgpt.com');
    await shot(tester, 'laptop-6-browser');
  });
}
