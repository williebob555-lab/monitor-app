import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_lite/src/desk/desktop.dart';
import 'package:monitor_lite/src/desk/icons.dart';
import 'package:monitor_lite/src/desk/retro.dart';
import 'package:xterm/xterm.dart';

// Wilson 2026-12-14: "I either can't type in the terminal, or it's not
// showing up". The desktop's Terminal asks for the sign-in in a dialog,
// then puts the terminal up; the keys must go to the terminal.

/// The Terminal window as the desktop builds it: a sign-in dialog first,
/// then the terminal (xterm's TerminalView, as RemoteTerminal draws it).
class _Term extends StatefulWidget {
  const _Term(this.desk, this.terminal);
  final DeskState desk;
  final Terminal terminal;
  @override
  State<_Term> createState() => _TermState();
}

class _TermState extends State<_Term> {
  bool ready = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final user = TextEditingController();
      await widget.desk.dialog<bool>('Sign in', (done) => Column(mainAxisSize: MainAxisSize.min, children: [RTextBox(user, autofocus: true), RButton.text('OK', onPressed: () => done(true))]));
      if (mounted) setState(() => ready = true);
    });
  }

  @override
  Widget build(BuildContext context) => ready ? TerminalView(widget.terminal, autofocus: true, hardwareKeyboardOnly: true) : const SizedBox();
}

void main() {
  testWidgets('after signing in, typing goes into the desktop Terminal', (tester) async {
    final terminal = Terminal();
    final typed = StringBuffer();
    terminal.onOutput = typed.write;
    await tester.pumpWidget(MaterialApp(home: RetroDesk(machine: 'Laptop', apps: [
      DeskApp(id: 'terminal', title: 'Terminal', icon: DeskIcon.terminal, build: (d, _) => _Term(d, terminal)),
    ])));
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    desk.open('terminal');
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(TerminalView), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pump();
    expect(typed.toString(), 'ls');
  });

  testWidgets('the desktop size: Ctrl - and Ctrl +, Ctrl and the wheel, Ctrl 0, and it is kept', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1536, 864));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetDevicePixelRatio);
    final kept = <int?>[];
    await tester.pumpWidget(MaterialApp(home: RetroDesk(machine: 'Laptop', apps: const [], onPixelScale: kept.add)));
    await tester.pump();
    final desk = tester.state<DeskState>(find.byType(RetroDesk));
    expect((desk.pixels, desk.size), (2, const Size(960, 540)));
    Future<void> ctrl(LogicalKeyboardKey k) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(k);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await ctrl(LogicalKeyboardKey.minus);
    expect((desk.pixels, desk.size), (1, const Size(1920, 1080)));
    await ctrl(LogicalKeyboardKey.equal);
    await ctrl(LogicalKeyboardKey.equal);
    expect(desk.pixels, 3);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    tester.binding.handlePointerEvent(const PointerScrollEvent(position: Offset(400, 300), scrollDelta: Offset(0, 40)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(desk.pixels, 2);
    await ctrl(LogicalKeyboardKey.digit0);
    expect(desk.wantPixels, isNull);
    expect(kept, [1, 2, 3, 2, null]);
  });
}
