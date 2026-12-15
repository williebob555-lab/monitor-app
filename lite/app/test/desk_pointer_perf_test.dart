import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/desk/icons.dart';

/// Native cursor motion must not wait for a Flutter frame.
void main() {
  testWidgets('display scaling keeps a displaced window and its menu reachable', (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var chosen = false;
    await tester.pumpWidget(MaterialApp(home: RetroDesk(machine: 'Laptop', apps: [
      DeskApp(id: 'test', title: 'Notes', icon: DeskIcon.file,
        build: (_, _) => const SizedBox.expand(),
        menus: (_, _) => [DeskMenu('Options', [
          for (var i = 0; i < 20; i++) DeskMenuItem('Command $i', () => chosen = true),
        ])]),
    ])));
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    final win = desk.open('test')!;
    const original = Rect.fromLTWH(280, 145, 420, 300);
    win.rect = original;
    await tester.pump();
    final window = find.byKey(ValueKey('win-${win.serial}'));
    final before = tester.getRect(window);
    desk.setPixels(4);
    await tester.pump();
    final resized = tester.getRect(window);
    expect(resized.right, lessThanOrEqualTo(1440));
    expect(resized.bottom, lessThanOrEqualTo(960 - 28 * 4));
    await tester.tap(find.text('Options'));
    await tester.pump();
    await tester.ensureVisible(find.text('Command 19'));
    await tester.pump();
    await tester.tap(find.text('Command 19'));
    await tester.pump();
    expect(chosen, isTrue);
    desk.setPixels(null);
    await tester.pump();
    expect(tester.getRect(window), before);
    expect(win.rect, original);
  });

  testWidgets('mouse moves use the system cursor and leave windows alone', (tester) async {
    var builds = 0;
    final apps = [
      DeskApp(
        id: 'count',
        title: 'Counter',
        icon: DeskIcon.system,
        build: (desk, win) => Builder(builder: (context) {
          builds++;
          return const SizedBox.expand();
        }),
      ),
    ];
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: RetroDesk(apps: apps, machine: 'wc-laptop', startOpen: const ['count'])));
    await tester.pump();
    expect(builds, greaterThan(0));
    final before = builds;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 300));
    for (var i = 0; i < 60; i++) {
      await mouse.moveTo(Offset(300.0 + i * 3, 300.0 + i));
      await tester.pump();
    }
    expect(builds, before, reason: 'window contents rebuilt ${builds - before} times for 60 mouse moves');
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);
    final grip = find.byWidgetPredicate((w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeUpLeftDownRight);
    await mouse.moveTo(tester.getCenter(grip));
    await tester.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.resizeUpLeftDownRight);
    await mouse.removePointer();
    await tester.pump(const Duration(seconds: 61));
    expect(builds, before, reason: 'clock changes must not rebuild open programs');
  });
}
