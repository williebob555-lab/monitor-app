// The terminal widget on a real SSH server (see remote_session_test.dart
// for REMOTE_SSH_TEST); skipped without one.
import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/remote/session.dart';
import 'package:monitor_lite/src/remote/terminal.dart';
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
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 600,
          height: 400,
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
    ));
    final s = tester.state<RemoteTerminalState>(find.byType(RemoteTerminal));
    String screen() => s.terminal.buffer.lines.toList().map((l) => l.toString()).join('\n');
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 50 && !ok(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
      }
    }

    await until(() => screen().contains('ready'));
    expect(s.status, isNull, reason: 'connected');
    expect(find.text('Esc'), findsOneWidget);
    s.terminal.textInput('hello');
    s.terminal.keyInput(TerminalKey.enter);
    await until(() => screen().contains('echo: hello'));
    expect(screen(), contains('echo: hello'));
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
