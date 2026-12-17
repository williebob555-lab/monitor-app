import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_lite/src/desk/apps.dart';
import 'package:monitor_lite/src/desk/browser.dart';
import 'package:monitor_lite/src/desk/deal_sorter.dart';
import 'package:monitor_lite/src/desk/desk.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/desk/goodwill_files.dart';
import 'package:monitor_lite/src/desk/goodwill_scrape.dart';
import 'package:monitor_lite/src/desk/retro.dart';
import 'package:monitor_lite/src/room/up_close.dart';
import 'package:monitor_core/monitor_core.dart';

/// The retro desktop (Wilson 2026-12-11): boots full screen, opens its
/// programs, travels to places, and shuts down back to where it came from.
/// Set `DESK_SHOTS=<dir>` to also write screenshots at laptop and phone sizes.
void main() {
  testWidgets('Back and Escape dismiss overlays, Back preserves work on the taskbar', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RetroDesk(machine: 'Phone', apps: [
      DeskApp(id: 'notes', title: 'Notes', icon: DeskIcon.file, build: (_, _) => const TextField()),
    ])));
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    final win = desk.open('notes')!;
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'unsaved');
    final answer = desk.message('Cancel', 'Leave?');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(await answer, isNull);
    expect(desk.active, win);
    final second = desk.message('Cancel', 'Leave?');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(await second, isNull);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(win.minimized, isTrue);
    desk.open('notes');
    await tester.pump();
    expect(find.text('unsaved'), findsOneWidget);
  });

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
    // A 1080p laptop at 125 %: 960x540, not 640x360 (Wilson 2026-12-14:
    // "way too big"), and it can go smaller or bigger.
    final hd = deskMetrics(const Size(1536, 864), 1.25);
    expect((hd.pixels, hd.size), (2, const Size(960, 540)));
    expect(deskMetrics(const Size(1536, 864), 1.25, want: 1).size, const Size(1920, 1080));
    expect(deskMetrics(const Size(1536, 864), 1.25, want: 9).pixels, hd.most);
    expect(hd.most, 4);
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

  testWidgets('small screen keeps Start and crowded taskbar reachable', (tester) async {
    await boot(tester, const Size(360, 700), 2);
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    for (final id in ['system', 'auctions', 'places', 'settings', 'remote']) {
      desk.open(id);
    }
    await tester.pump();
    expect(desk.windows.length, greaterThanOrEqualTo(5));
    final top = desk.windows.last;
    final last = find.byKey(ValueKey('task-${top.serial}'));
    await tester.ensureVisible(last);
    await tester.pump();
    await tester.tap(last);
    await tester.pump();
    expect(top.minimized, isTrue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('start')));
    await tester.pump();
    await tester.ensureVisible(find.text('Shut Down...'));
    await tester.pump();
    await tester.tap(find.text('Shut Down...'));
    await tester.pumpAndSettle();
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
    await tester.tap(find.text('Fender-style electric bass, sunburst #2'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(st.selected, 2);
    st.show(list.take(1).toList(), file: 'new.json');
    await tester.pump();
    expect(st.selected, isNull);
  });

  testWidgets('Run scrape reads the site on this device and saves to the shared folder, no SSH', (tester) async {
    final dir = Directory.systemTemp.createTempSync('goodwill');
    addTearDown(() => dir.deleteSync(recursive: true));
    final fake = FakeGoodwillPage(lastPage: 3);
    newScrapePage = () => fake;
    canScrapeHere = () => true;
    addTearDown(() {
      newScrapePage = WebPage.new;
      canScrapeHere = () => Platform.isAndroid || Platform.isWindows;
    });
    await boot(tester, const Size(1400, 900), 1, h: host(folder: dir.path), open: ['auctions']);
    final st = tester.state<AuctionsViewState>(find.byType(AuctionsView));
    st.runScrape();
    // The category list is read once (one page load) and kept for every device.
    for (var i = 0; i < 20 && find.byKey(const ValueKey('category-list')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(cachedCategories(dir.path).map((c) => c.slug), ['computers']);
    // A list to pick from, grouped, with a Find box: no guessing slugs.
    expect(find.text('All ${goodwillGroups.first.$1}'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'electronics');
    await tester.pump();
    expect(find.text('All ${goodwillGroups.first.$1}'), findsNothing);
    expect(find.text('Computers'), findsOneWidget);
    await tester.tap(find.text('All Computers & Electronics'));
    await tester.pump(const Duration(milliseconds: 350)); // past the double-tap wait
    expect(find.text('Category: All Computers & Electronics'), findsOneWidget);
    await shot(tester, 'laptop-5b-pick-category');
    await tester.enterText(find.byType(EditableText).at(1), 'all');
    await tester.tap(find.text('Run'));
    // The fake page answers at once; the waits and 1.5 s pauses are test time.
    for (var i = 0; i < 40 && st.running; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(st.running, isFalse);
    // No sign-in box: nothing here uses SSH.
    expect(find.text('Connect'), findsNothing);
    expect(fake.opened.map((u) => '${u.path}${u.hasQuery ? '?${u.query}' : ''}'), ['/home', '/categories/computers-electronics', '/categories/computers-electronics?p=2', '/categories/computers-electronics?p=3']);
    expect(fake.closed, isTrue);
    expect(st.items, hasLength(5)); // 6 cards, one repeated across a page turn
    expect(find.text('Dell OptiPlex 7050 #1-0'), findsOneWidget);
    final saved = Directory('${dir.path}/goodwill/results').listSync().map((f) => f.uri.pathSegments.last).toList()..sort();
    expect(saved, hasLength(2));
    expect(saved.first, matches(r'^computers-electronics-\d{8}-\d{6}\.csv$'));
    final rows = jsonDecode(File('${dir.path}/goodwill/results/${saved.last}').readAsStringSync()) as List;
    expect(rows.first['page'], 1);
    expect(rows.first['price_value'], 41.0);
    expect(rows.first['category'], 'computers-electronics');
    expect(GoodwillFiles(dir.path).latest()!.$1, saved.last);
  });

  testWidgets('Stop ends a scrape early and keeps what was read', (tester) async {
    final dir = Directory.systemTemp.createTempSync('goodwill');
    addTearDown(() => dir.deleteSync(recursive: true));
    saveCategories(dir.path, const [GoodwillCategory('Musical Instruments', 'Guitars & Basses', 'guitars-basses')]);
    final fake = FakeGoodwillPage(lastPage: 30);
    newScrapePage = () => fake;
    canScrapeHere = () => true;
    addTearDown(() {
      newScrapePage = WebPage.new;
      canScrapeHere = () => Platform.isAndroid || Platform.isWindows;
    });
    await boot(tester, const Size(1400, 900), 1, h: host(folder: dir.path), open: ['auctions']);
    final st = tester.state<AuctionsViewState>(find.byType(AuctionsView));
    st.runScrape();
    await tester.pump();
    await tester.pump();
    // The saved list is used: no page load before the picker.
    expect(fake.opened, isEmpty);
    expect(find.text('Category: Guitars & Basses'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).at(1), 'all');
    await tester.tap(find.text('Run'));
    for (var i = 0; i < 40 && st.pages < 2; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(st.running, isTrue);
    await tester.tap(find.text('Stop').first);
    for (var i = 0; i < 20 && st.running; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(st.running, isFalse);
    expect(fake.opened.length, lessThan(5));
    expect(fake.closed, isTrue);
    expect(st.items, isNotEmpty);
    expect(Directory('${dir.path}/goodwill/results').listSync(), hasLength(2));
  });

  test('category picker list: every group, then its categories; cache rejects bad slugs', () {
    final list = pickList(const [GoodwillCategory('Musical Instruments', 'Guitars & Basses', 'guitars-basses')]);
    expect(list.length, goodwillGroups.length + 1);
    final i = list.indexWhere((c) => c.slug == 'musical-instruments');
    expect(list[i].name, 'All Musical Instruments');
    expect(list[i + 1].slug, 'guitars-basses');
    final dir = Directory.systemTemp.createTempSync('goodwill');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(cachedCategories(dir.path), isEmpty);
    File('${dir.path}/goodwill/categories.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'categories': [{'group': 'A', 'name': 'Ok', 'slug': 'ok-1'}, {'group': 'A', 'name': 'Bad', 'slug': '../x'}]}));
    expect(cachedCategories(dir.path).map((c) => c.slug), ['ok-1']);
  });

  test('Deal Sorter merges result sets, tracks prices, sorts by wants', () {
    final dir = Directory.systemTemp.createTempSync('deals');
    addTearDown(() => dir.deleteSync(recursive: true));
    final now = DateTime.utc(2026, 12, 14, 12);
    Map<String, Object?> row(int id, String title, double price, int hoursLeft, DateTime at) => {
          'item_id': '$id', 'title': title, 'price': '\$${price.toStringAsFixed(2)}', 'price_value': price, 'bids': '1',
          'url': 'https://shopgoodwill.com/item/$id', 'captured_utc': at.toIso8601String(), 'ends_approx_utc': now.add(Duration(hours: hoursLeft)).toIso8601String(), 'category': 'guitars-basses',
        };
    final r = Directory('${dir.path}/goodwill/results')..createSync(recursive: true);
    final t1 = now.subtract(const Duration(hours: 5)), t2 = now.subtract(const Duration(hours: 1));
    File('${r.path}/guitars-basses-20261214-070000.json').writeAsStringSync(jsonEncode([row(1, 'Fender Squier bass', 20, 3, t1), row(2, 'Yamaha acoustic guitar', 15, 30, t1)]));
    File('${r.path}/guitars-basses-20261214-110000.json').writeAsStringSync(jsonEncode([
      row(1, 'Fender Squier bass', 35, 3, t2),
      row(3, 'Broken bass for parts', 5, 2, t2),
      row(4, 'Ended guitar', 1, -1, t2),
      {'title': 'Elsewhere', 'url': 'https://evil.example/item/9', 'captured_utc': t2.toIso8601String()},
    ]));
    File('${r.path}/half-synced-20261214-120000.json').writeAsStringSync('[{"title"');
    final book = DealBook(dir.path);
    final all = book.load();
    expect(all.map((d) => d.id).toSet(), {'1', '2', '3', '4'});
    final squier = all.firstWhere((d) => d.id == '1');
    expect(squier.price, 35);
    expect(squier.rise, 15);
    book.saveWants(const [Want('bass', max: 40, not: 'parts')]);
    final wants = book.wants();
    expect(wants.single.toString(), 'bass, up to \$40, not parts');
    expect(sortDeals(all, DealView.matches, wants, now).map((d) => d.id), ['1']);
    expect(sortDeals(all, DealView.endingSoon, wants, now).map((d) => d.id), ['3', '1']);
    expect(sortDeals(all, DealView.cheapest, wants, now).map((d) => d.id), ['3', '2', '1']);
    expect(sortDeals(all, DealView.rising, wants, now).map((d) => d.id), ['1']);
    expect(sortDeals(all, DealView.all, wants, now).map((d) => d.id), isNot(contains('4')));
    expect(squier.leftAt(now), '3h 0m');
  });

  test('Matches ranks by the wants: words, price, typical price, bids, time', () {
    final now = DateTime.utc(2026, 12, 15, 16);
    Deal deal(int id, String title, double price, {int bids = 0, int hours = 10, String set = 'amplifiers-effects-20261215-105244'}) {
      final d = Deal({'item_id': '$id', 'title': title, 'price_value': price, 'bids': '$bids', 'ends_approx_utc': now.add(Duration(hours: hours)).toIso8601String()});
      d.sets.add(set);
      return d;
    }
    final all = [
      deal(1, 'Fender Frontman 10G Guitar Amplifier', 10),
      deal(2, 'Fender Frontman 15G Amplifier', 30, bids: 12),
      deal(3, 'Fender Mustang Amplifier for parts', 5),
      deal(4, 'Boss DS-1 Distortion Pedal', 20),
      deal(5, 'Fender Champion 100 Amplifier', 90),
      deal(6, 'Peavey Amplifier', 8),
      deal(7, 'Fender Rumble 15 Bass Amp', 12, set: 'computers-20261214-112936'),
    ];
    const wants = [Want('fender amp', max: 60, not: 'parts')];
    final ranked = rankDeals(all, wants, now);
    // "amp" finds "Amplifier"; parts, over-the-most and non-Fender are out.
    expect(ranked.map((d) => d.id), ['1', '7', '2']);
    expect(ranked.first.score, greaterThan(ranked.last.score));
    expect(ranked.first.why, contains('2 of 2 words'));
    expect(ranked.first.why, contains('typical'));
    expect(rankDeals(all, const [], now), hasLength(all.length));
    expect(newestSet(all), 'amplifiers-effects-20261215-105244');
    expect(setLabel('amplifiers-effects-20261215-105244'), 'amplifiers-effects, 15 Dec 10:52');
  });

  test('Automatic ranking compares model prices and copies every item once', () {
    final now = DateTime.utc(2026, 12, 15);
    final all = DealBook.merge([
      for (var i = 1; i <= 251; i++)
        {
          'url': 'https://shopgoodwill.com/item/$i?tracking=1',
          'title': i == 1 ? 'Boss DD7 for parts' : 'Boss DD7',
          'category': 'pedals',
          if (i != 3) 'price_value': i,
          'bids': '0',
          'ends_approx_utc': now.add(Duration(hours: i == 251 ? -1 : 2)).toIso8601String(),
        },
      {'url': 'https://shopgoodwill.com/item/2'},
    ]);
    final ranked = sortDeals(all, DealView.best, const [Want('unrelated')], now);
    expect(ranked, hasLength(250));
    expect(ranked.first.price, 2);
    expect(ranked.first.why, contains('median'));
    expect(all[0].score, lessThan(all[99].score));
    expect(all[2].score, lessThan(all[99].score));
    final copy = chatGptPrompt(all, now);
    expect(copy, isNot(contains('tracking')));
    expect(copy, contains('Ended auctions'));
    expect(RegExp(r'/item/(\d+)').allMatches(copy).map((m) => int.parse(m[1]!)), unorderedEquals(List.generate(251, (i) => i + 1)));
  });

  Future<void> waitForDeals(WidgetTester tester, SorterViewState sorter) async {
    for (var i = 0; i < 100 && sorter.loading != null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(sorter.loading, isNull);
    await tester.pumpAndSettle();
  }

  testWidgets('Sort deals follows unsaved results when reopened, without a host or SSH', (tester) async {
    await boot(tester, const Size(360, 740), 2, open: ['auctions']);
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    final auctions = tester.state<AuctionsViewState>(find.byType(AuctionsView));
    Future<void> sort(int id) async {
      auctions.show([Listing({'title': 'Bass $id', 'url': 'https://shopgoodwill.com/item/$id'})], file: 'unsaved');
      await tester.pump();
      await tester.tap(find.text('Sort deals'));
      await tester.pumpAndSettle();
      final sorter = tester.state<SorterViewState>(find.byType(SorterView));
      await waitForDeals(tester, sorter);
      expect(sorter.shown.single.title, 'Bass $id');
      expect(sorter.shown.single.bids, isNull);
      expect(find.text('Connect'), findsNothing);
    }
    await sort(1);
    desk.minimize(desk.active!);
    await tester.pump();
    await sort(2);
    expect(desk.windows.where((w) => w.app.id == 'sorter'), hasLength(1));
    final sorter = tester.state<SorterViewState>(find.byType(SorterView));
    expect(sorter.view, DealView.best);
    expect(sorter.shown.single.score, greaterThan(0));
    sorter.show(DealView.rising);
    await tester.pump();
    expect(sorter.shown, isEmpty);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    await tester.tap(find.text('Copy all'));
    await tester.pumpAndSettle();
    expect(copied, contains('https://shopgoodwill.com/item/2'));
    expect(copied, isNot(contains('budget I provide')));
  });

  testWidgets('expired deals explain the empty view and lead back to Auctions', (tester) async {
    final dir = Directory.systemTemp.createTempSync('expired-deals');
    addTearDown(() => dir.deleteSync(recursive: true));
    saveResults(dir.path, 'guitars-basses', [
      for (var i = 1; i <= 2; i++)
        {'title': 'Old guitar $i', 'url': 'https://shopgoodwill.com/item/$i', 'ends_approx_utc': '2020-12-14T00:00:00Z'},
    ]);
    await boot(tester, const Size(360, 740), 2, h: host(folder: dir.path), open: ['sorter']);
    final sorter = tester.state<SorterViewState>(find.byType(SorterView));
    await waitForDeals(tester, sorter);
    expect(sorter.all, hasLength(2), reason: sorter.note);
    expect(find.textContaining('All 2 saved listings appear to have ended'), findsWidgets, reason: sorter.note);
    await tester.tap(find.text('Open Goodwill Auctions'));
    await tester.pumpAndSettle();
    expect(find.byType(AuctionsView), findsOneWidget);
    expect(find.text('Run scrape'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
  });

  testWidgets('Deal Sorter opens on the synced results, no SSH', (tester) async {
    final dir = Directory.systemTemp.createTempSync('deals');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ends = DateTime.now().toUtc().add(const Duration(hours: 4)).toIso8601String();
    File('${dir.path}/goodwill/results/guitars-basses-20261214-110000.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode([
        {'item_id': '1', 'title': 'Fender Squier bass', 'price': r'$35.00', 'price_value': 35.0, 'bids': '3', 'url': 'https://shopgoodwill.com/item/1', 'captured_utc': DateTime.now().toUtc().toIso8601String(), 'ends_approx_utc': ends},
      ]));
    // An older scrape whose listings haven't ended: only shown under All saved.
    File('${dir.path}/goodwill/results/computers-20261213-090000.json').writeAsStringSync(jsonEncode([
      {'item_id': '9', 'title': 'Dell OptiPlex', 'price': r'$20.00', 'price_value': 20.0, 'url': 'https://shopgoodwill.com/item/9', 'captured_utc': '2026-12-13T14:00:00Z', 'ends_approx_utc': ends},
    ]));
    await boot(tester, const Size(1400, 900), 1, h: host(folder: dir.path), open: ['sorter']);
    await tester.pump();
    final st = tester.state<SorterViewState>(find.byType(SorterView));
    await waitForDeals(tester, st);
    expect(st.shown.single.title, 'Fender Squier bass');
    expect(st.note, contains('from guitars-basses, 14 Dec 11:00'));
    expect(find.text('Connect'), findsNothing);
    expect(st.all, hasLength(2));
    await tester.tap(find.text('All saved'));
    await tester.pump();
    expect(st.shown, hasLength(2));
    await tester.tap(find.text('Newest scrape'));
    await tester.pump();
    expect(st.shown, hasLength(1));
    await tester.tap(find.text('Wants...').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'squier');
    await tester.enterText(find.byType(EditableText).at(1), '3..5');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Enter a valid maximum price.'), findsOneWidget);
    expect(DealBook(dir.path).wants(), isEmpty);
    await tester.enterText(find.byType(EditableText).at(1), r'$40');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsNothing);
    expect(DealBook(dir.path).wants().single.words, 'squier');
    expect(DealBook(dir.path).wants().single.max, 40);
    expect(st.view, DealView.matches);
    expect(st.shown.single.title, 'Fender Squier bass');
    expect(st.shown.single.score, greaterThan(50));
    expect(find.text('Score'), findsOneWidget);
    expect(find.text('Fender Squier bass'), findsOneWidget);
    await shot(tester, 'laptop-6-deal-sorter');
  });

  testWidgets('a paginator without cards must wait for the listings', (tester) async {
    final page = FakeGoodwillPage(lastPage: 1)..emptyPolls = 12;
    final scraper = GoodwillScraper(page);
    final pending = scraper.scrape('guitars-basses');
    for (var i = 0; i < 18; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(await pending, hasLength(2));
    expect(page.emptyPolls, 0);
    await expectLater(scraper.scrape('../home'), throwsArgumentError);
    expect(page.opened, hasLength(1));
  });

  test('Goodwill helpers: categories by word, time left, CSV like the Python tool', () {
    const cats = [GoodwillCategory('Musical Instruments', 'Guitars & Basses', 'guitars-basses'), GoodwillCategory('Computers & Electronics', 'Computers', 'computers'), GoodwillCategory('Computers & Electronics', 'Computer Components', 'computer-components')];
    expect(findCategory(cats, 'guitars').$1?.slug, 'guitars-basses');
    expect(findCategory(cats, '2').$1?.slug, 'computers');
    expect(findCategory(cats, 'Computers').$1?.slug, 'computers');
    expect(findCategory(cats, 'computers-electronics').$1?.slug, 'computers-electronics');
    expect(findCategory(cats, 'comp').$2.length, 2);
    expect(findCategory(cats, 'zzz').$2, isEmpty);
    expect(parseTimeLeft('1d 3h'), const Duration(days: 1, hours: 3));
    expect(parseTimeLeft('1m 23s'), const Duration(minutes: 1, seconds: 23));
    expect(parseTimeLeft(''), isNull);
    expect(parsePrice(r' $1,066.50 '), 1066.5);
    final dir = Directory.systemTemp.createTempSync('goodwill');
    addTearDown(() => dir.deleteSync(recursive: true));
    final name = saveResults(dir.path, 'guitars-basses', [
      {'title': 'Mark II 41" Guitar, natural', 'price': r'$59.99', 'buy_it_now': true, 'url': 'https://shopgoodwill.com/item/1'},
    ], at: DateTime(2026, 12, 13, 1, 2, 3));
    expect(name, 'guitars-basses-20261213-010203.json');
    final csv = File('${dir.path}/goodwill/results/guitars-basses-20261213-010203.csv').readAsStringSync();
    expect(csv.split('\r\n')[1], r'"Mark II 41"" Guitar, natural",$59.99,,,,True,https://shopgoodwill.com/item/1,,,,,');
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
    final p = chatGptPrompt([for (final r in rows) Deal(r.j)], DateTime.utc(2026, 12, 12));
    expect(p, contains('Do not bid or buy.'));
    expect(p, contains('Bass | 20.00'));
    expect(p, isNot(contains('https://shopgoodwill.com/item/123?')));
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

  testWidgets('the Web Browser: one thin toolbar, opens full, zooms, and the trackpad scrolls the page', (tester) async {
    inAppBrowser = () => true;
    browserOwnScroll = () => true;
    browserEngine = (start, view) => ColoredBox(color: const Color(0xFFFFFFFF), child: RText('page $start', key: const ValueKey('page')));
    addTearDown(() {
      inAppBrowser = () => false;
      browserOwnScroll = () => Platform.isWindows;
    });
    await boot(tester, const Size(1400, 900), 1, open: ['browser']);
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    final w = desk.windows.single;
    expect(w.maximized, isTrue);
    final view = w.data['view'] as BrowserViewState;
    final scripts = <String>[];
    view.scripts = (js) async => scripts.add(js);
    // The page gets nearly all of the window (Wilson 2026-12-14).
    final page = tester.getRect(find.byKey(const ValueKey('page')).first);
    final win = tester.getRect(find.byType(BrowserView));
    expect(page.height / win.height, greaterThan(0.88));
    expect(page.top - win.top, lessThan(28 * desk.context.size!.height / desk.size.height));

    // Zoom: + steps to 110 %, Ctrl and the wheel too, and the % resets.
    await tester.tap(find.byKey(const ValueKey('zoom-in')));
    await tester.pump();
    expect(view.zoom, 1.1);
    expect(find.text('110%'), findsOneWidget);
    expect(scripts.last, contains("style.zoom = '1.1'"));
    final mid = tester.getCenter(find.byKey(const ValueKey('page')).first);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    tester.binding.handlePointerEvent(PointerScrollEvent(position: mid, scrollDelta: const Offset(0, -50)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(view.zoom, 1.25);
    await tester.tap(find.byKey(const ValueKey('zoom-reset')));
    await tester.pump();
    expect(view.zoom, 1.0);
    expect(scripts.last, contains("style.zoom = ''"));

    // A two-finger move up of a few pixels at a time scrolls the page down
    // by the same share of the view: small moves add up, none are lost.
    scripts.clear();
    tester.binding.handlePointerEvent(PointerPanZoomStartEvent(pointer: 7, position: mid));
    for (var i = 0; i < 10; i++) {
      tester.binding.handlePointerEvent(PointerPanZoomUpdateEvent(pointer: 7, position: mid, pan: Offset(0, -0.4 * (i + 1)), panDelta: const Offset(0, -0.4)));
    }
    tester.binding.handlePointerEvent(PointerPanZoomEndEvent(pointer: 7, position: mid));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 40));
    expect(scripts, isNotEmpty);
    final m = RegExp(r'\}\)\(([^,]+), ([^,]+), ([^,]+), ([^)]+)\)').firstMatch(scripts.join())!;
    final dy = scripts.map((j) => double.parse(RegExp(r'\}\)\(([^,]+), ([^,]+), ([^,]+), ([^)]+)\)').firstMatch(j)!.group(4)!)).reduce((a, b) => a + b);
    expect(double.parse(m.group(2)!), closeTo(0.5, 0.05)); // at the pointer
    // 4 screen pixels of finger travel: the page moves 4 screen pixels
    // (however big the desktop draws its pixels).
    final box = tester.renderObject<RenderBox>(find.byType(BrowserScroller));
    final perLocal = (box.localToGlobal(const Offset(1, 0)) - box.localToGlobal(Offset.zero)).dx;
    expect(dy * box.size.height * perLocal, closeTo(4.0, 0.01));
    expect(dy, greaterThan(0)); // fingers up: the page scrolls down
  });
}

/// shopgoodwill.com as the scraper sees it: answers the page readers'
/// JavaScript like the live site did on 2026-12-11/13.
class FakeGoodwillPage implements ScrapePage {
  FakeGoodwillPage({required this.lastPage});
  final int lastPage;
  int emptyPolls = 0;
  final opened = <Uri>[];
  bool closed = false;
  int get _page => int.tryParse(opened.last.queryParameters['p'] ?? '') ?? 1;

  @override
  Future<void> open(Uri url) async => opened.add(url);

  @override
  Future<String?> eval(String js) async {
    if (js.contains('pager:') && emptyPolls > 0) {
      emptyPolls--;
      return jsonEncode({'cards': 0, 'pager': true});
    }
    if (js.contains('pager:')) return jsonEncode({'cards': 2, 'pager': true, 'menu': 214});
    if (js.contains('nav-item-category .dropdown-menu')) {
      return jsonEncode([{'group': 'Computers & Electronics', 'name': 'Computers', 'slug': 'computers'}]);
    }
    final p = _page;
    // The first card of page 2 is page 1's last (a listing ended meanwhile).
    final ids = p == 2 ? ['1-1', '2-1'] : ['$p-0', '$p-1'];
    return jsonEncode({
      'items': [
        for (final id in ids) {'item_id': id, 'title': 'Dell OptiPlex 7050 #$id', 'price': r'$41.00', 'bids': '6', 'time_left': '1d 2h', 'buy_it_now': false, 'url': 'https://shopgoodwill.com/item/${id.hashCode.abs()}'},
      ],
      'summary': 'Showing ${p * 40 - 39} to ${p * 40} of 120 entries',
      'has_next': p < lastPage,
    });
  }

  @override
  Future<void> close() async => closed = true;
}
