import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_lite/src/desk/desk.dart';
import 'package:monitor_lite/src/desk/apps.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/desk/retro.dart';

import 'room_page_test.dart' show fixture;

Future<void> shot(WidgetTester t, String name) async {
  final dir = Platform.environment['DESK_SHOTS'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image = await t
        .renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('capture')),
        )
        .toImage(pixelRatio: t.view.devicePixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets(
    'Desktop tools read real reports, keep independent targets and handle stale or missing data',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        await (FontLoader('Inter')..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
        await (FontLoader(
          'MonitorTerminal',
        )..addFont(rootBundle.load('assets/fonts/MonitorTerminal.ttf'))).load();
      });
      final st = fixture(t);
      final file = File('${st.folder.deviceDir("laptop")}/now.json');
      final data = jsonDecode(file.readAsStringSync()) as Map;
      final now = DateTime.now();
      data['disk'] = {'used': 125000000000, 'total': 500000000000};
      data['net'] = {'type': 'Wi-Fi', 'rxBps': 24000, 'txBps': 521};
      data['readings'] = [
        {'key': 'sys.cpu', 'value': 'Intel Core i7', 'label': 'Processor'},
        {'key': 'sys.cores', 'value': 12, 'label': 'Threads'},
        {'key': 'temp.cpu', 'value': 52, 'label': 'Temperature', 'unit': '°C'},
        {'key': 'drive.D', 'value': 68, 'label': 'D: (1 TB)', 'unit': '%'},
        {
          'key': 'disk.health',
          'value': null,
          'src': 'unknown',
          'note': 'Export unavailable',
        },
        {'key': 'custom.power', 'value': 11.5, 'src': 'estimated', 'unit': 'W'},
      ];
      void update(int seconds, int cpu) {
        data['t'] = now.millisecondsSinceEpoch / 1000 - seconds;
        data['cpu']['pct'] = cpu;
        file.writeAsStringSync(jsonEncode(data));
        st.refresh(force: true);
      }

      st.live.clear();
      for (int i = 60; i >= 0; i--) {
        update(i * 5, 20 + (i * 7) % 17 + (i > 20 && i < 30 ? 46 : 0));
      }
      final host = DeskHost(computer: 'Laptop', state: st, deviceId: 'laptop');
      await t.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: const ValueKey('capture'),
            child: DeskPage(
              host: host,
              link: DeskLink(host),
              settings: DeskSettings(null),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final d = t.state<DeskState>(find.byType(RetroDesk));
      await t.tap(find.byKey(const ValueKey('icon-tasks')));
      await t.pumpAndSettle();
      expect(find.text('20.0%'), findsOneWidget);
      await shot(t, 'tasks');
      update(-1, 67);
      await t.pump();
      expect(find.text('67.0%'), findsOneWidget);
      await t.tap(find.text('Collector'));
      await t.pump();
      expect(find.text('Monitor collector'), findsOneWidget);
      await t.tap(find.text('Workloads'));
      await t.pump();
      expect(find.text('No workloads reported.'), findsOneWidget);
      final disk = d.open('disks')!;
      await t.pumpAndSettle();
      expect(find.text('25.0%'), findsOneWidget);
      expect(find.text('Unknown'), findsOneWidget);
      await shot(t, 'disks');
      d.minimize(disk);
      d.open('power');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('choose-device')).last);
      await t.pump();
      await t.tap(find.byKey(const ValueKey('source-alpha')));
      await t.pump();
      expect(find.text('CPS UPS OR500'), findsOneWidget);
      expect(find.text('100 %'), findsOneWidget);
      d.open('network');
      await t.pump();
      expect(find.text('Wi-Fi'), findsOneWidget);
      final e = d.open('explorer')!;
      await t.pump();
      await t.enterText(find.byType(EditableText), 'custom.power');
      await t.pump();
      expect(find.text('11.5 W'), findsOneWidget);
      expect(find.text('estimated'), findsOneWidget);
      update(9000, 0);
      await t.pump();
      expect(find.textContaining('STALE -'), findsWidgets);
      file.deleteSync();
      st.refresh(force: true);
      await t.pump();
      expect(find.textContaining('No report for laptop'), findsWidgets);
      expect(find.text('11.5 W'), findsNothing);
      expect(find.text('CPS UPS OR500'), findsOneWidget);
      d.close(e);
      for (final w in d.windows.toList()) {
        d.close(w);
      }
      t.view.physicalSize = const Size(720, 1440);
      t.view.devicePixelRatio = 2;
      await t.pump();
      update(0, 41);
      for (final name in [
        'devices',
        'phone',
        'audio',
        'disks',
        'network',
        'power',
        'tasks',
      ]) {
        final w = d.open(name)!;
        await t.pumpAndSettle();
        expect(w.maximized, isTrue);
        if (name == 'tasks') await shot(t, 'phone-tasks');
        expect(t.takeException(), isNull);
        d.close(w);
        await t.pump();
      }
    },
  );
}
