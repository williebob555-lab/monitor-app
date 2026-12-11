import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/desktop_auctions.dart';
import 'package:monitor_lite/src/room/monitor_desktop.dart';
import 'package:monitor_lite/src/room/up_close.dart';

const report = r'''
[{"title":"Bass cabinet","price":"$45.00","bids":2,"ends_approx_utc":"2026-12-11T18:00:00Z",
"buy_it_now":false,"url":"https://shopgoodwill.com/item/123"}]
''';

void main() {
  test('reads a real scraper-shaped export and rejects an external link', () {
    final row = readAuctionRows(report).single;
    expect(row.title, 'Bass cabinet');
    expect(row.price, r'$45.00');
    expect(row.ends, '2026-12-11 18:00 UTC');
    expect(row.url.toString(), 'https://shopgoodwill.com/item/123');
    expect(
      () => readAuctionRows(
        report.replaceFirst('shopgoodwill.com', 'example.com'),
      ),
      throwsFormatException,
    );
  });

  testWidgets('opens the six desktop tools and hands a scrape to Deal Sorter', (
    tester,
  ) async {
    if (Platform.environment.containsKey('RETRO_DESKTOP_SHOT')) {
      await tester.runAsync(() async {
        final loader = FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf'));
        await loader.load();
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
      });
    }
    final remote = RemoteTarget(
      id: 'beta',
      name: 'wc-beta',
      ip: '100.70.1.2',
      hostKeys: [],
      up: true,
    );
    final calls = <(String, AuctionCategory)>[];
    final launches = <Uri>[];
    String? prompt;
    final boundary = GlobalKey();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          prompt = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: boundary,
            child: SizedBox(
              width: 640,
              height: 480,
              child: MonitorDesktop(
                exit: () {},
                terminal: null,
                endTerminal: () {},
                startTerminal: () {},
                openRemoteDesktop: () {},
                remoteNote: null,
                desktopNote: null,
                sshReason: null,
                desktopAvailable: true,
                scrape: (host, category) async {
                  calls.add((host.id, category));
                  return AuctionRun(
                    host.name,
                    category,
                    DateTime.utc(2026, 12, 11),
                    readAuctionRows(report),
                  );
                },
                scrapeTargets: [remote],
                systemName: 'wc-beta',
                systemStatus: 'Online',
                readings: const [Readout('CPU', '14%')],
                openSystem: () {},
                syncedFolder: r'C:\sync\monitor',
                fileServices: [
                  ('Quantum Files', Uri.parse('http://100.70.1.2:8080')),
                ],
                openLink: (uri) async {
                  launches.add(uri);
                  return true;
                },
              ),
            ),
          ),
        ),
      ),
    );

    for (final name in [
      'Terminal',
      'Remote Desktop',
      'Goodwill Auctions',
      'Deal Sorter',
      'System',
      'Files',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(tester.getSize(find.byType(MonitorDesktop)), const Size(640, 480));

    Future<void> capture(String suffix) async {
      if (Platform.environment['RETRO_DESKTOP_SHOT'] case final path?) {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(path.replaceFirst('.png', '$suffix.png'))
              .writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }
    }

    await capture('');

    Future<void> open(String name) async {
      await tester.tap(find.text(name).first);
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    }

    await open('System');
    expect(find.text('14%'), findsOneWidget);
    await close();
    await open('Files');
    await open('Quantum Files');
    expect(launches.single.host, '100.70.1.2');
    await close();
    await open('Goodwill Auctions');
    await open('Run scrape');
    expect(calls, [('beta', AuctionCategory.guitars)]);
    expect(find.text('Bass cabinet'), findsOneWidget);
    await capture('-auctions');
    await tester.tap(find.byTooltip('Minimize'));
    await tester.pumpAndSettle();
    expect(find.text('Bass cabinet'), findsNothing);

    await open('Start');
    await tester.tap(find.text('Deal Sorter').last);
    await tester.pumpAndSettle();
    await open('Copy for ChatGPT');
    expect(prompt, contains('Bass cabinet'));
    expect(prompt, isNot(contains('wc-beta')));
    await close();
    await open('Goodwill Auctions');
    expect(find.text('Bass cabinet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
