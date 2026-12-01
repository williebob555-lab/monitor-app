// The terminal widget on a real SSH server (see remote_session_test.dart
// for REMOTE_SSH_TEST); skipped without one.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/remote/session.dart';
import 'package:monitor_lite/src/remote/terminal.dart';
import 'package:monitor_lite/src/theme.dart';
import 'package:xterm/xterm.dart';

void main() {
  final env = Platform.environment['REMOTE_SSH_TEST']?.split(':');

  testWidgets('typing goes to the computer and its answer shows; leaving the app closes the session', (tester) async {
    final (auth, hostPub) = (env![1], env[2]);
    final state = Directory.systemTemp.createTempSync('term');
    addTearDown(() => state.deleteSync(recursive: true));
    final own = RemoteKeys(state.path, 'tablet', home: '/nonexistent').own();
    File(auth).writeAsStringSync('${own.publicLine}\n');
    final t = RemoteTarget(id: 'beta', name: 'wc-beta', ip: '127.0.0.1', hostKeys: [fingerprintOfPublicKeyLine(File(hostPub).readAsStringSync())!], up: true);
    String? closed;
    final screenshot = Platform.environment['REMOTE_TERMINAL_SHOT'];
    final glass = GlobalKey();
    if (screenshot != null) {
      await tester.runAsync(() async {
        final loader = FontLoader('MonitorTerminal')..addFont(rootBundle.load('assets/fonts/MonitorTerminal.ttf'));
        await loader.load();
      });
    }
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: RepaintBoundary(
          key: glass,
          child: SizedBox(
          width: 390,
          height: 265,
          child: RemoteTerminal(
            target: t,
            user: 'wilson',
            signIn: own,
            pins: HostPins(state.path),
            onClosed: (w) => closed = w,
            connect: (t, {required user, required key, required pins, required confirmNewKey, port = 22, timeout = const Duration(seconds: 12), allowAnyAddressForTests = false}) =>
                connectRemote(t, user: user, key: key, pins: pins, confirmNewKey: confirmNewKey, port: int.parse(env[0]), allowAnyAddressForTests: true),
          ),
          ),
        ),
      ),
    ));
    final s = tester.state<RemoteTerminalState>(find.byType(RemoteTerminal));
    String screen() => s.terminal.buffer.lines.toList().map((l) => l.toString()).join('\n');
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 50 && !ok(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
      }
    }

    final ctrlButton = find.widgetWithText(OutlinedButton, 'Ctrl');
    await until(() => screen().contains('ready') && tester.widget<OutlinedButton>(ctrlButton).onPressed != null);
    expect(s.status, isNull, reason: 'connected');
    expect(closed, isNull);
    expect(find.text('Esc'), findsOneWidget);
    expect(tester.getSize(find.widgetWithText(OutlinedButton, 'Esc')).height, greaterThanOrEqualTo(44));
    expect(tester.widget<TerminalView>(find.byType(TerminalView)).textStyle.fontFamily, 'MonitorTerminal');
    expect(tester.widget<OutlinedButton>(ctrlButton).onPressed, isNotNull);
    await tester.tap(ctrlButton);
    await tester.pump();
    expect(s.ctrl, isTrue);
    s.terminal.textInput('a');
    await tester.pump();
    expect(s.ctrl, isFalse);
    final pipe = find.byTooltip('Pipe');
    await tester.ensureVisible(pipe);
    await tester.pumpAndSettle();
    await tester.tap(pipe);
    await tester.pump();
    s.terminal.textInput('hello');
    s.terminal.keyInput(TerminalKey.enter);
    await until(() => screen().contains('echo: |hello'));
    expect(screen(), contains('echo: |hello'));
    if (screenshot != null) {
      await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Esc'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary = glass.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File(screenshot).writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
      });
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(closed, contains('left the screen'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, skip: env == null);

  testWidgets('ten minutes without input closes the session; a refusal is said on the glass', (tester) async {
    final state = Directory.systemTemp.createTempSync('term2');
    addTearDown(() => state.deleteSync(recursive: true));
    final own = RemoteKeys(state.path, 'tablet', home: '/nonexistent').own();
    final t = RemoteTarget(id: 'beta', name: 'wc-beta', ip: '100.100.1.1', hostKeys: const [], up: true);
    final closed = <String>[];
    Widget term(Future<SSHClient> Function() c) => MaterialApp(
          home: Scaffold(
            body: RemoteTerminal(
              key: UniqueKey(),
              target: t,
              user: 'wilson',
              signIn: own,
              pins: HostPins(state.path),
              onClosed: closed.add,
              connect: (t, {required user, required key, required pins, required confirmNewKey, port = 22, timeout = const Duration(seconds: 12), allowAnyAddressForTests = false}) => c(),
            ),
          ),
        );
    // Still connecting (it never answers): the idle limit still applies.
    await tester.pumpWidget(term(() => Completer<SSHClient>().future));
    await tester.pump(remoteIdle - const Duration(seconds: 1));
    expect(closed, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(closed.single, contains('without input'));
    // A refused session closes with its reason.
    await tester.pumpWidget(term(() async => throw RemoteRefused(changedKeySentence('wc-beta'))));
    await tester.pump();
    expect(closed.last, contains('different key'));
  });
}
