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
import 'package:monitor_core/monitor_core.dart';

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
    'Rules drag, save disabled, confirm enable and restore desktop preferences',
    (t) async {
      t.view.physicalSize = const Size(1600, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        await (FontLoader(
          'MonitorTerminal',
        )..addFont(rootBundle.load('assets/fonts/MonitorTerminal.ttf'))).load();
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
      });
      final st = fixture(t);
      final host = DeskHost(computer: 'Laptop', state: st, deviceId: 'laptop');
      Future<DeskState> boot() async {
        await t.pumpWidget(
          MaterialApp(
            home: RepaintBoundary(
              key: const ValueKey('capture'),
              child: DeskPage(
                host: host,
                link: DeskLink(host),
                settings: DeskSettings(st.host.stateDir)..load(),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        return t.state<DeskState>(find.byType(RetroDesk));
      }

      final d = await boot();
      Future<void> press(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Future<void> tap(String text) => press(find.text(text).last);
      Finder key(String s) => find.byKey(ValueKey(s));
      Future<void> enter(String k, String v) async {
        await t.enterText(
          find.descendant(of: key(k), matching: find.byType(EditableText)),
          v,
        );
        await t.pump();
      }

      final old = t.getCenter(key('icon-tasks'));
      await t.drag(key('icon-tasks'), const Offset(0, 125));
      await t.pumpAndSettle();
      expect(t.getCenter(key('icon-tasks')), isNot(old));
      expect(d.active, isNull);
      d.personalize();
      await t.pumpAndSettle();
      await press(key('color-Plum'));
      await press(key('pin-power'));
      await shot(t, 'properties');
      await tap('OK');
      expect(key('icon-power'), findsOneWidget);
      final w = d.open('rules')!;
      await t.pumpAndSettle();
      await t.drag(
        find.descendant(
          of: key('win-${w.serial}'),
          matching: find.text('Rules'),
        ),
        const Offset(150, 60),
      );
      await t.pumpAndSettle();
      expect(w.rect.left, greaterThan(40));
      await tap('New rule');
      await enter('Rule name', 'High load on battery');
      await press(key('tray-value'));
      await enter('threshold', '85');
      await tap('Add / Apply');
      await press(key('tray-not'));
      await press(key('tray-value'));
      await enter('field-path', 'battery.charging');
      await tap('==');
      await enter('threshold', 'true');
      await tap('Add / Apply');
      await press(key('tray-notify'));
      await tap('OK');
      await t.dragFrom(
        t.getCenter(key('tray-annotate')),
        t.getCenter(find.text('+').last) - t.getCenter(key('tray-annotate')),
      );
      await t.pumpAndSettle();
      final last = find.text('Add note').first,
          first = find.text('Reason').first;
      await t.ensureVisible(last);
      await t.pumpAndSettle();
      await t.dragFrom(
        t.getCenter(last),
        t.getCenter(first) - t.getCenter(last),
      );
      await t.pumpAndSettle();
      await shot(t, 'circuit');
      await press(key('preview-rule'));
      expect(find.textContaining('Laptop: No match'), findsOneWidget);
      expect(RuleSet.load(st.folder.root).rules, isEmpty);
      await tap('OK');
      await tap('Save off');
      Rule saved() => RuleSet.load(st.folder.root).rules.single;
      expect(saved().enabled, isFalse);
      expect(saved().then.first['type'], 'annotate');
      expect(
        describeLogic(saved().when['expr'] as Map),
        contains('AND NOT (battery.charging == true)'),
      );
      await shot(t, 'table');
      await tap('Off');
      await tap('Cancel');
      expect(saved().enabled, isFalse);
      await tap('Off');
      await tap('Enable');
      expect(saved().enabled, isTrue);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump();
      final next = await boot();
      expect(key('icon-power'), findsOneWidget);
      expect(next.wallpaper, 'Plum');
      expect(next.open('rules')!.rect, w.rect);
      await t.pump();
      t.view.physicalSize = const Size(720, 1440);
      t.view.devicePixelRatio = 2;
      await t.pumpAndSettle();
      await tap('High load on battery');
      expect(find.text('Charging'), findsOneWidget);
      await shot(t, 'phone-rules');
      await tap('Cancel');
      expect(saved().enabled, isTrue);
    },
  );
  testWidgets(
    'Desktop tools read real reports, keep independent targets and handle stale or missing data',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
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
      await t.tap(find.byKey(const ValueKey('choose-device')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('source-alpha')));
      await t.pumpAndSettle();
      expect(d.active!.label, 'Task Manager - wc-alpha');
      await t.tap(find.byKey(const ValueKey('choose-device')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('source-laptop')));
      await t.pumpAndSettle();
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
      await shot(t, 'device-picker');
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
      final dir = st.folder.deviceDir('laptop');
      Directory('$dir/history/detail').createSync(recursive: true);
      File('$dir/history/detail/${detailName(now)}').writeAsStringSync(
        jsonEncode({'t': now.millisecondsSinceEpoch ~/ 1000, 'cpu': 31}),
      );
      st.folder.log('laptop', 'Collector started');
      appendEvents(dir, [
        Event(
          now.subtract(const Duration(seconds: 5)),
          'peer.offline',
          subject: 'alpha',
        ),
      ]);
      for (final (tool, text) in [
        ('history', 'cpu 31'),
        ('maintenance', 'Collector started'),
        ('events', 'peer.offline'),
      ]) {
        final window = d.open(tool)!;
        await t.pump();
        for (
          var i = 0;
          i < 50 && find.textContaining(text).evaluate().isEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await t.pump();
        }
        expect(find.textContaining(text), findsWidgets, reason: tool);
        d.close(window);
        await t.pump();
      }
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
