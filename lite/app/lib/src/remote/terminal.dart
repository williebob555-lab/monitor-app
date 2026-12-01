import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:xterm/xterm.dart';

import '../room/pixels.dart';
import '../theme.dart';
import 'session.dart';

/// A terminal session on a monitor's glass (docs/REMOTE-SCREEN.md),
/// wrapping xterm.dart over dartssh2. It runs only while it is on screen:
/// it closes after [remoteIdle] without input and when the app leaves the
/// screen, and says on the glass when it drops and reconnects.
class RemoteTerminal extends StatefulWidget {
  const RemoteTerminal({
    super.key,
    required this.target,
    required this.user,
    required this.signIn,
    required this.pins,
    required this.onClosed,
    this.connect = connectRemote,
  });

  final RemoteTarget target;
  final String user;
  final SignInKey signIn;
  final HostPins pins;

  /// Called with the reason when the session ends (idle, app hidden, error).
  final ValueChanged<String> onClosed;

  /// The connection (tests replace the address rule, never the checks).
  final Future<SSHClient> Function(RemoteTarget, {required String user, required SignInKey key, required HostPins pins, required Future<bool> Function(String) confirmNewKey, int port, Duration timeout, bool allowAnyAddressForTests}) connect;

  @override
  State<RemoteTerminal> createState() => RemoteTerminalState();
}

class RemoteTerminalState extends State<RemoteTerminal> with WidgetsBindingObserver {
  final terminal = Terminal(maxLines: 3000);
  final controller = TerminalController();
  final _terminalFocus = FocusNode();
  SSHClient? _client;
  SSHSession? _session;
  String? status = 'Connecting…';
  Timer? _idle;
  bool _closed = false, _reconnecting = false;
  int _retries = 0;

  /// Sticky Ctrl from the touch key row: applies to the next key.
  bool ctrl = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    terminal.onOutput = (data) {
      _touch();
      if (ctrl && data.length == 1) {
        final c = data.toLowerCase().codeUnitAt(0);
        setState(() => ctrl = false);
        terminal.charInput(c, ctrl: true);
        return;
      }
      _session?.write(utf8.encode(data));
    };
    terminal.onResize = (w, h, pw, ph) => _session?.resizeTerminal(w, h, pw, ph);
    _open();
    _touch();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Nothing runs off screen: leaving the app ends the session.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached) close('Closed when the app left the screen.');
  }

  void _touch() {
    _idle?.cancel();
    _idle = Timer(remoteIdle, () => close('Closed after ${remoteIdle.inMinutes} minutes without input.'));
  }

  Future<void> _open() async {
    try {
      final client = await widget.connect(widget.target, user: widget.user, key: widget.signIn, pins: widget.pins, confirmNewKey: _confirmKey);
      if (_closed) {
        client.close();
        return;
      }
      final session = await client.shell(pty: SSHPtyConfig(width: terminal.viewWidth, height: terminal.viewHeight));
      _client = client;
      _session = session;
      _retries = 0;
      setState(() => status = null);
      session.stdout.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(terminal.write);
      session.stderr.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(terminal.write);
      session.done.then((_) => _dropped(null));
      client.done.then((_) => _dropped(null), onError: (Object e) => _dropped(e));
    } on RemoteRefused catch (e) {
      close(e.message);
    } catch (e) {
      _dropped(e);
    }
  }

  /// A dropped connection reconnects on its own (three tries), and says so.
  void _dropped(Object? e) {
    if (_closed || _reconnecting) return;
    _reconnecting = true;
    _session = null;
    _client?.close();
    _client = null;
    if (_retries >= 3) {
      _reconnecting = false;
      close('The connection to ${widget.target.name} dropped and did not come back${e == null ? '' : ' ($e)'}.');
      return;
    }
    _retries++;
    if (mounted) setState(() => status = 'Connection dropped. Reconnecting ($_retries of 3)…');
    Future<void>.delayed(Duration(seconds: 2 * _retries), () {
      _reconnecting = false;
      if (!_closed) _open();
    });
  }

  Future<bool> _confirmKey(String fingerprint) async {
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('First session to ${widget.target.name}'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.target.name} has not published its key. Compare this fingerprint with the key on the computer.',
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: const BoxDecoration(color: C.bg, border: panelBorder),
              child: SelectableText(
                fingerprint,
                style: const TextStyle(fontFamily: 'monospace', color: C.flow),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'On ${widget.target.name}, ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub prints the fingerprint. This device remembers the key and refuses a different one later.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Don\'t connect'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('It matches, connect'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void close(String why) {
    if (_closed) return;
    _closed = true;
    _idle?.cancel();
    _session?.close();
    _client?.close();
    widget.onClosed(why);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    close('Closed.');
    _terminalFocus.dispose();
    super.dispose();
  }

  void _key(TerminalKey k) {
    _touch();
    terminal.keyInput(k, ctrl: ctrl);
    if (ctrl) setState(() => ctrl = false);
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final ready = status == null && !_closed;
    final fontSize = 8 * (1.5 * ratio).round() / ratio;
    return ColoredBox(
      color: px('grey', 0),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  TerminalView(
                    terminal,
                    controller: controller,
                    focusNode: _terminalFocus,
                    autofocus: true,
                    readOnly: !ready,
                    theme: _theme,
                    textStyle: TerminalStyle(
                      fontFamily: 'MonitorTerminal',
                      fontSize: fontSize,
                    ),
                    padding: const EdgeInsets.all(6),
                  ),
                  if (status != null)
                    Positioned(
                      left: 8,
                      right: 8,
                      top: 8,
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: const BoxDecoration(
                            color: C.surface,
                            border: panelBorder,
                          ),
                          child: Text(
                            status!,
                            style: const TextStyle(color: C.warn, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // The keys a tablet's keyboard doesn't have.
            if (constraints.maxHeight >= 72)
              Container(
                decoration: const BoxDecoration(
                  color: C.surface,
                  border: panelBorder,
                ),
                height: 50,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _btn('Esc', ready, () => _key(TerminalKey.escape)),
                      _btn('Tab', ready, () => _key(TerminalKey.tab)),
                      _btn(
                        'Ctrl',
                        ready,
                        () => setState(() => ctrl = !ctrl),
                        toggled: ctrl,
                      ),
                      _btn(
                        '←',
                        ready,
                        () => _key(TerminalKey.arrowLeft),
                        tip: 'Left arrow',
                      ),
                      _btn(
                        '↑',
                        ready,
                        () => _key(TerminalKey.arrowUp),
                        tip: 'Up arrow',
                      ),
                      _btn(
                        '↓',
                        ready,
                        () => _key(TerminalKey.arrowDown),
                        tip: 'Down arrow',
                      ),
                      _btn(
                        '→',
                        ready,
                        () => _key(TerminalKey.arrowRight),
                        tip: 'Right arrow',
                      ),
                      _btn(
                        '|',
                        ready,
                        () => terminal.textInput('|'),
                        tip: 'Pipe',
                      ),
                      _btn(
                        '~',
                        ready,
                        () => terminal.textInput('~'),
                        tip: 'Tilde',
                      ),
                      _btn(
                        '/',
                        ready,
                        () => terminal.textInput('/'),
                        tip: 'Slash',
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _btn(
    String label,
    bool enabled,
    VoidCallback onTap, {
    bool? toggled,
    String? tip,
  }) {
    final active = toggled == true;
    final button = Semantics(
      toggled: toggled,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: active ? C.flow : C.raised,
          foregroundColor: active ? C.line : C.text,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: const TextStyle(
            fontFamily: 'MonitorTerminal',
            fontSize: 12,
          ),
        ),
        onPressed: enabled
            ? () {
                onTap();
                _terminalFocus.requestFocus();
              }
            : null,
        child: Text(label),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: tip == null ? button : Tooltip(message: tip, child: button),
    );
  }

  static final _theme = TerminalTheme(
    cursor: px('cyan', 3),
    selection: px('blue', 2),
    foreground: px('grey', 12),
    background: px('grey', 0),
    black: px('grey', 0),
    red: px('red', 2),
    green: px('green', 2),
    yellow: px('amber', 3),
    blue: px('blue', 3),
    magenta: px('violet', 3),
    cyan: px('cyan', 2),
    white: px('grey', 11),
    brightBlack: px('grey', 6),
    brightRed: px('red', 3),
    brightGreen: px('green', 3),
    brightYellow: px('amber', 4),
    brightBlue: px('blue', 4),
    brightMagenta: px('violet', 4),
    brightCyan: px('cyan', 3),
    brightWhite: px('grey', 13),
    searchHitBackground: px('amber', 2),
    searchHitBackgroundCurrent: px('amber', 3),
    searchHitForeground: px('grey', 0),
  );
}
