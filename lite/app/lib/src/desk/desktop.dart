import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'retro.dart';

/// One program on the desktop: its icon, name, first window size and what
/// fills its window.
class DeskApp {
  const DeskApp({required this.id, required this.title, required this.icon, required this.build, this.size = const Size(420, 300), this.menus, this.onDesktop = true, this.single = true, this.action, this.maximized = false});
  final String id, title;
  final DeskIcon icon;
  final Size size;
  final Widget Function(DeskState desk, DeskWindow win) build;

  /// Menu bar entries (File, View, …) and what each item does.
  final List<DeskMenu> Function(DeskState desk, DeskWindow win)? menus;
  final bool onDesktop;

  /// Only one window of it at a time (opening again brings it forward).
  final bool single;

  /// Runs instead of opening a window (Shut Down, travel).
  final void Function(DeskState desk)? action;

  /// Opens filling the desktop on every screen (the Web Browser: pages
  /// want the room).
  final bool maximized;
}

class DeskMenu {
  const DeskMenu(this.title, this.items);
  final String title;
  final List<DeskMenuItem?> items; // null = separator
}

class DeskMenuItem {
  const DeskMenuItem(this.label, this.onPressed, {this.checked = false});
  final String label;
  final VoidCallback? onPressed;
  final bool checked;
}

/// A window on the desktop, in desktop pixels.
class DeskWindow {
  DeskWindow(this.app, this.rect, this.serial);
  final DeskApp app;
  Rect rect;
  final int serial;
  bool minimized = false, maximized = false;
  String? title;

  /// What each app keeps while its window is open.
  final Map<String, Object?> data = {};
  String get label => title ?? app.title;
}

/// Desktop pixel size of the screen: one desktop pixel is a whole number
/// of device pixels ([pixels], so the font's pixels land on device
/// pixels). Unless chosen ([want], clamped to what fits), a phone gets
/// about 360 desktop pixels across its short side and a bigger screen at
/// least 450 (a 1080p laptop 960x540: Wilson 2026-12-14, 640x360 made
/// "everything way too big"), never under 2 device pixels each.
({double scale, Size size, int pixels, int most}) deskMetrics(Size logical, double ratio, {int? want}) {
  final short = math.min(logical.width, logical.height) * ratio;
  final most = math.max(1, (short / 240).floor());
  final auto = math.max(2, (short / (math.min(logical.width, logical.height) < 600 ? 360 : 450)).floor());
  final s = (want ?? auto).clamp(1, most);
  return (scale: s / ratio, size: Size((logical.width * ratio / s).floorToDouble(), (logical.height * ratio / s).floorToDouble()), pixels: s, most: most);
}

class RetroDesk extends StatefulWidget {
  const RetroDesk({super.key, required this.apps, required this.machine, this.tray, this.onShutDown, this.welcome, this.startOpen = const [], this.pixelScale, this.onPixelScale, this.readPreference, this.writePreference});
  final String Function(String)? readPreference;
  final void Function(String, String)? writePreference;
  final List<DeskApp> apps;

  /// Device pixels per desktop pixel, as chosen (null: automatic).
  final int? pixelScale;

  /// Keeps a new choice (Ctrl +/-, Ctrl and the wheel, a trackpad pinch,
  /// Settings > Display).
  final ValueChanged<int?>? onPixelScale;

  /// The computer this screen belongs to (shown on the Start menu banner).
  final String machine;

  /// The tray light: green, amber or red for how the computer is doing.
  final Widget? tray;
  final VoidCallback? onShutDown;
  final String? welcome;

  /// Apps to open on boot (tests, screenshots).
  final List<String> startOpen;
  @override
  State<RetroDesk> createState() => DeskState();
}

class DeskState extends State<RetroDesk> {
  final windows = <DeskWindow>[]; // back to front
  DeskWindow? active;
  bool startOpen = false;
  String? selectedIcon;
  (DeskWindow, int)? openMenu;
  int _serial = 0, busy = 0;
  Size size = const Size(640, 360);

  /// The desktop's size: device pixels per desktop pixel, chosen (null:
  /// automatic), what it is now and the most this screen takes.
  late int? wantPixels = widget.pixelScale;
  int pixels = 2, mostPixels = 4;

  /// Bigger (+1: bigger pixels, so bigger everything) or smaller.
  void sizeStep(int by) => setPixels((pixels + by).clamp(1, mostPixels));

  void setPixels(int? p) {
    setState(() => wantPixels = p);
    widget.onPixelScale?.call(p);
  }

  double _pinch = 1;
  final _dialogs = <_DialogFrame>[];
  final focus = FocusNode(debugLabel: 'desk');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final id in widget.startOpen) {
        open(id);
      }
    });
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  DeskApp? app(String id) => widget.apps.where((a) => a.id == id).firstOrNull;

  /// Opens [id]'s window (or brings it forward), or runs its action.
  DeskWindow? open(String id, {String? title}) {
    final a = app(id);
    if (a == null) return null;
    if (a.action != null) {
      setState(() => startOpen = false);
      a.action!(this);
      return null;
    }
    if (a.single) {
      final w = windows.where((w) => w.app.id == id).firstOrNull;
      if (w != null) {
        bringForward(w);
        return w;
      }
    }
    final n = windows.length;
    final w0 = math.min(a.size.width, size.width - 8), h0 = math.min(a.size.height, size.height - 36);
    final x = math.max(4.0, math.min(40.0 + n * 18, size.width - w0 - 4)), y = math.max(4.0, math.min(16.0 + n * 18, size.height - 30 - h0));
    final w = DeskWindow(a, Rect.fromLTWH(x.floorToDouble(), y.floorToDouble(), w0, h0), _serial++)..title = title;
    // A narrow screen (the phone) opens windows filling the desktop.
    w.maximized = a.maximized || size.width < 480;
    final saved = pref('window.${a.id}').split(',').map(double.tryParse).whereType<double>().where((v) => v.isFinite).toList();
    if (size.width >= 480 && a.single && saved.length == 5 && saved[2] >= 160 && saved[3] >= 90) {
      w.rect = Rect.fromLTWH(saved[0], saved[1], saved[2], saved[3]);
      w.maximized = saved[4] == 1;
    }
    setState(() {
      windows.add(w);
      active = w;
      startOpen = false;
      openMenu = null;
    });
    return w;
  }

  void bringForward(DeskWindow w) => setState(() {
        windows.remove(w);
        windows.add(w);
        w.minimized = false;
        active = w;
        startOpen = false;
      });

  void close(DeskWindow w) => setState(() {
        windows.remove(w);
        if (openMenu?.$1 == w) openMenu = null;
        active = windows.where((x) => !x.minimized).lastOrNull;
      });

  void minimize(DeskWindow w) => setState(() {
        if (openMenu?.$1 == w) openMenu = null;
        w.minimized = true;
        active = windows.where((x) => !x.minimized).lastOrNull;
      });

  void toggleMax(DeskWindow w) => setState(() { w.maximized = !w.maximized; remember(w); });

  void retitle(DeskWindow w, String? t) => setState(() => w.title = t);

  /// Shows the hourglass while [work] runs.
  Future<T> withBusy<T>(Future<T> Function() work) async {
    setState(() => busy++);
    try {
      return await work();
    } finally {
      if (mounted) setState(() => busy--);
    }
  }

  /// A modal box over the desktop; [build] gets a function that closes it
  /// with a result.
  Future<T?> dialog<T>(String title, Widget Function(void Function([T? result]) done) build, {DeskIcon? icon}) {
    final c = Completer<T?>();
    late _DialogFrame entry;
    void done([T? r]) {
      if (c.isCompleted) return;
      setState(() => _dialogs.remove(entry));
      c.complete(r);
    }

    entry = _DialogFrame(key: UniqueKey(), title: title, onClose: () => done(), child: build(done));
    setState(() {
      _dialogs.add(entry);
      startOpen = false;
    });
    return c.future;
  }

  /// A message box with buttons; the button's label comes back.
  Future<String?> message(String title, String text, {DeskIcon icon = DeskIcon.help, List<String> buttons = const ['OK']}) => dialog<String>(
        title,
        (done) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              DeskIconView(icon, scale: 2),
              const SizedBox(width: 12),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: math.min(300, size.width - 90)), child: RText(text, maxLines: null)),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 6, children: [for (final b in buttons) RButton.text(b, onPressed: () => done(b))]),
          ]),
        ),
      );

  void shutDown() {
    setState(() => startOpen = false);
    widget.onShutDown?.call();
  }

  bool _dismissOverlay() {
    if (_dialogs.isNotEmpty) {
      _dialogs.last.onClose();
    } else if (startOpen || openMenu != null) {
      setState(() {
        startOpen = false;
        openMenu = null;
      });
    } else {
      return false;
    }
    return true;
  }

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      if (!_dismissOverlay()) shutDown();
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isControlPressed) {
      final k = e.logicalKey;
      if (k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.add || k == LogicalKeyboardKey.numpadAdd) {
        sizeStep(1);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract) {
        sizeStep(-1);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.digit0 || k == LogicalKeyboardKey.numpad0) {
        setPixels(null);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // Keep the desk inside the safe area: on phones drawn edge to edge the
    // status bar, camera cutout and gesture bar would otherwise sit on top of
    // the taskbar and the top of windows. The margins stay desk-dark.
    final safe = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return PopScope<void>(
      canPop: _dialogs.isEmpty && !startOpen && openMenu == null && active == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_dismissOverlay() && active != null) minimize(active!);
      },
      child: ColoredBox(
        color: W.dark,
        child: Padding(
          padding: safe.copyWith(bottom: math.max(safe.bottom, keyboard)),
          child: LayoutBuilder(builder: (context, box) => _build(context, box.biggest)),
        ),
      ),
    );
  }

  Widget _build(BuildContext context, Size room) {
    final mq = MediaQuery.of(context);
    final m = deskMetrics(room, mq.devicePixelRatio, want: wantPixels);
    size = m.size;
    pixels = m.pixels;
    mostPixels = m.most;
    return Material(
      type: MaterialType.transparency,
      child: MouseRegion(
      cursor: busy > 0 ? SystemMouseCursors.wait : SystemMouseCursors.basic,
      child: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: _key,
        child: ColoredBox(
          color: W.dark,
          child: Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: m.size.width * m.scale,
              height: m.size.height * m.scale,
              child: FittedBox(
                fit: BoxFit.fill,
                child: SizedBox.fromSize(
                  size: m.size,
                  child: MediaQuery(
                    data: mq.copyWith(size: m.size, padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero, viewInsets: EdgeInsets.zero, textScaler: TextScaler.noScaling),
                    child: Listener(
                      // Ctrl and the wheel, or a pinch on a trackpad, size
                      // the desktop (a page in the Web Browser takes them
                      // first, for its own zoom).
                      onPointerSignal: (e) {
                        if (e is! PointerScrollEvent || !HardwareKeyboard.instance.isControlPressed || e.scrollDelta.dy == 0) return;
                        GestureBinding.instance.pointerSignalResolver.register(e, (_) => sizeStep(e.scrollDelta.dy < 0 ? 1 : -1));
                      },
                      onPointerPanZoomStart: (_) => _pinch = 1,
                      onPointerPanZoomUpdate: (e) => _pinch = e.scale,
                      onPointerPanZoomEnd: (_) {
                        if (_pinch > 1.25) sizeStep(1);
                        if (_pinch < 0.8) sizeStep(-1);
                        _pinch = 1;
                      },
                      child: RepaintBoundary(child: _screen()),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _screen() {
    final work = Size(size.width, size.height - 28);
    return Stack(clipBehavior: Clip.hardEdge, children: [
      // The desktop itself: tapping it drops selection and menus.
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() {
            selectedIcon = null;
            startOpen = false;
            openMenu = null;
          }),
          onSecondaryTap: personalize,
          onLongPress: personalize,
          child: ColoredBox(color: backgrounds[wallpaper] ?? W.desktop),
        ),
      ),
      Positioned(left: 0, top: 0, width: work.width, height: work.height, child: _icons(work)),
      if (widget.welcome != null && windows.isEmpty)
        Positioned(right: 8, bottom: 36, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: math.min(260, size.width - 100)), child: RText(widget.welcome!, color: W.white, maxLines: null, align: TextAlign.right))),
      for (final w in windows)
        _window(w, work),
      if (openMenu != null) ..._menuDrop(openMenu!.$1, openMenu!.$2, work),
      Positioned(left: 0, right: 0, bottom: 0, height: 28, child: _taskbar()),
      if (startOpen)
        Positioned(
          left: 2,
          bottom: 26,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: work.height),
            child: SingleChildScrollView(child: _startMenu()),
          ),
        ),
      if (_dialogs.isNotEmpty) ...[
        const Positioned.fill(child: AbsorbPointer(child: SizedBox.expand())),
        Positioned.fill(child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: size.width - 4, maxHeight: size.height - 4), child: _dialogs.last))),
      ],
    ]);
  }

  // ---- desktop icons ----

  static const backgrounds = {
    'Teal': W.desktop, 'Navy': W.navy, 'Pine': Color(0xff004a32),
    'Plum': Color(0xff602050), 'Slate': Color(0xff394555), 'Black': W.dark,
  };

  String pref(String key) => widget.readPreference?.call(key) ?? '';
  void save(String key, String value) => widget.writePreference?.call(key, value);
  late String wallpaper = pref('background');
  late final order = pref('order').split(',').where((id) => id.isNotEmpty).toSet().toList();
  late final pinned = {for (final a in widget.apps)
    a.id: switch (pref('pin.${a.id}')) { '1' => true, '0' => false, _ => a.onDesktop }};

  void remember(DeskWindow w) {
    if (size.width < 480 || !w.app.single) return;
    final r = w.rect;
    save('window.${w.app.id}', [r.left, r.top, r.width, r.height, w.maximized ? 1 : 0].join(','));
  }

  void personalize() {
    dialog<void>('Desktop Properties', (done) => StatefulBuilder(builder: (context, update) {
      void change(VoidCallback fn) { setState(fn); update(() {}); }
      return SizedBox(width: math.min(268, size.width - 14), child: Padding(
        padding: const EdgeInsets.all(7),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const RText('Background', bold: true),
          const SizedBox(height: 3),
          Wrap(spacing: 2, children: [
            for (final e in backgrounds.entries)
              Semantics(label: e.key, child: RButton(
                key: ValueKey('color-${e.key}'), width: 33, padding: const EdgeInsets.all(2),
                down: (backgrounds[wallpaper] ?? W.desktop) == e.value,
                onPressed: () => change(() {wallpaper = e.key; save('background', e.key);}),
                child: ColoredBox(color: e.value, child: const SizedBox.expand()))),
          ]),
          const SizedBox(height: 6),
          const RText('Desktop shortcuts', bold: true),
          const RText('Drag icons to arrange. All programs stay on Start.', maxLines: null),
          const SizedBox(height: 3),
          SizedBox(height: math.min(174, size.height * .4), child: RField(child: RScroll(child: Column(children: [
            for (final a in widget.apps.where((a) => a.id != 'shutdown'))
              RButton(flat: true, key: ValueKey('pin-${a.id}'), onPressed: () => change(() {
                pinned[a.id] = !(pinned[a.id] ?? a.onDesktop);
                save('pin.${a.id}', pinned[a.id]! ? '1' : '0');
              }), child: Row(children: [
                RText(pinned[a.id] == true ? '[X]  ' : '[ ]  '), DeskIconView(a.icon),
                const SizedBox(width: 5), Expanded(child: RText(a.title)),
              ])),
          ])))),
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            RButton.text('Defaults', onPressed: () => change(() {
              wallpaper = ''; order.clear(); save('order',''); save('background','');
              for (final a in widget.apps) {
                pinned[a.id] = a.onDesktop;
                save('pin.${a.id}', ''); save('window.${a.id}', '');
              }
            })),
            const SizedBox(width: 5), RButton.text('OK', onPressed: done),
          ]),
        ]),
      ));
    }));
  }

  Widget _icons(Size work) {
    final visible = {for (final a in widget.apps) if (pinned[a.id] ?? a.onDesktop) a.id: a};
    final apps = [for (final id in {...order, ...visible.keys}) if (visible.containsKey(id)) visible[id]!];
    const cellW = 70.0, cellH = 58.0;
    final perCol = math.max(1, ((work.height - 6) / cellH).floor());
    final columns = math.max(1, ((work.width - 4) / cellW).floor());
    return Stack(children: [
      for (var i = 0; i < math.min(apps.length, columns * perCol); i++)
        Positioned(
          key: ValueKey('tile-${apps[i].id}'),
          left: 4 + (i ~/ perCol) * cellW,
          top: 6 + (i % perCol) * cellH,
          width: cellW,
          child: _DeskIconTile(
            onMove: (delta) {
              final col = (i ~/ perCol + (delta.dx / cellW).round()).clamp(0, columns - 1);
              final row = (i % perCol + (delta.dy / cellH).round()).clamp(0, perCol - 1);
              final to = math.min(apps.length - 1, col * perCol + row);
              if (to == i) return;
              setState(() {
                apps.insert(to, apps.removeAt(i));
                order..clear()..addAll(apps.map((a) => a.id));
                save('order', order.join(','));
              });
            },
            app: apps[i],
            selected: selectedIcon == apps[i].id,
            onSelect: () => setState(() {
              selectedIcon = apps[i].id;
              startOpen = false;
              openMenu = null;
            }),
            // A mouse opens with a double click, a finger with one tap.
            onOpen: () => open(apps[i].id),
          ),
        ),
    ]);
  }

  // ---- windows ----

  // Project the saved rectangle into the available space. A temporary
  // keyboard or scale change must not overwrite the user's layout.
  Rect _fit(Rect rect, Size work) {
    final width = math.min(rect.width, work.width);
    final height = math.min(rect.height, work.height);
    return Rect.fromLTWH(
      rect.left.clamp(0.0, work.width - width),
      rect.top.clamp(0.0, work.height - height),
      width,
      height,
    );
  }

  Rect _bounds(DeskWindow w, Size work) =>
      w.maximized ? Rect.fromLTWH(-2, -2, work.width + 4, work.height + 4) : _fit(w.rect, work);

  Widget _window(DeskWindow w, Size work) {
    final r = _bounds(w, work);
    final isActive = active == w && _dialogs.isEmpty;
    final menus = w.app.menus?.call(this, w) ?? [DeskMenu('File', [DeskMenuItem('Close', () => close(w))])];
    return Positioned.fromRect(
      key: ValueKey('win-${w.serial}'),
      rect: r,
      // Each window on its own layer: dragging or typing in one leaves the
      // others' pixels alone.
      child: Visibility(
        visible: !w.minimized,
        maintainState: true,
        child: RepaintBoundary(child: Listener(
        onPointerDown: (_) {
          if (active != w || windows.last != w) bringForward(w);
        },
        child: Bevelled(
          bevel: Bevel.window,
          padding: const EdgeInsets.all(1),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _titleBar(w, isActive, work),
            if (menus.isNotEmpty) _menuBar(w, menus),
            // Each window its own focus scope: a field or terminal that asks
            // for the keys when it appears gets them, though the desktop
            // already has the focus (Wilson 2026-12-14: typing in the
            // Terminal after signing in went nowhere; the desktop kept it).
            Expanded(child: ClipRect(child: KeyedSubtree(key: ValueKey('body-${w.serial}'), child: FocusScope(debugLabel: 'window ${w.serial}', child: w.app.build(this, w))))),
            if (!w.maximized)
              Align(
                alignment: Alignment.centerRight,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeUpLeftDownRight,
                  child: GestureDetector(
                    onPanEnd: (_) => remember(w),
                    onPanUpdate: (d) => setState(() {
                      final current = _bounds(w, work);
                      w.rect = Rect.fromLTWH(
                        current.left, current.top,
                        math.min(work.width - current.left, math.max(160, current.width + d.delta.dx)),
                        math.min(work.height - current.top, math.max(90, current.height + d.delta.dy)),
                      );
                    }),
                    child: const SizedBox(width: 14, height: 14, child: CustomPaint(painter: _GripPainter())),
                  ),
                ),
              ),
          ]),
        ),
        )),
      ),
    );
  }

  Widget _titleBar(DeskWindow w, bool on, Size work) => GestureDetector(
        onDoubleTap: () => toggleMax(w),
        onPanEnd: (_) => remember(w),
        onPanUpdate: w.maximized
            ? null
            : (d) => setState(() {
                  w.rect = _fit(_bounds(w, work).shift(d.delta), work);
                }),
        child: Container(
          height: 18,
          padding: const EdgeInsets.only(left: 2, right: 2),
          color: on ? W.navy : W.greyTitle,
          child: Row(children: [
            DeskIconView(w.app.icon),
            const SizedBox(width: 3),
            Expanded(child: RText(w.label, color: on ? W.white : W.light, bold: true)),
            _capButton(_Cap.min, () => minimize(w)),
            _capButton(w.maximized ? _Cap.restore : _Cap.max, () => toggleMax(w)),
            const SizedBox(width: 2),
            _capButton(_Cap.close, () => close(w)),
          ]),
        ),
      );

  Widget _capButton(_Cap c, VoidCallback onTap) => RButton(
        width: 16,
        height: 14,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        child: PixelArt(_capArt[c]!),
      );

  Widget _menuBar(DeskWindow w, List<DeskMenu> menus) => SizedBox(
        height: 18,
        child: Row(children: [
          for (var i = 0; i < menus.length; i++)
            GestureDetector(
              onTapDown: (_) => setState(() => openMenu = openMenu?.$1 == w && openMenu?.$2 == i ? null : (w, i)),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                color: openMenu?.$1 == w && openMenu?.$2 == i ? W.navy : null,
                child: RText(menus[i].title, color: openMenu?.$1 == w && openMenu?.$2 == i ? W.white : W.dark),
              ),
            ),
        ]),
      );

  List<Widget> _menuDrop(DeskWindow w, int i, Size work) {
    final menus = w.app.menus?.call(this, w) ?? [DeskMenu('File', [DeskMenuItem('Close', () => close(w))])];
    if (i >= menus.length || !windows.contains(w)) return const [];
    final r = _bounds(w, work);
    var left = r.left + 3;
    for (var k = 0; k < i; k++) {
      left += _textWidth(menus[k].title) + 12;
    }
    final items = menus[i].items;
    final width = math.min(work.width, items.fold<double>(0, (w, item) =>
        item == null ? w : math.max(w, _textWidth(item.label) + 48)));
    final height = math.min(work.height, 6.0 + items.length * 17);
    return [
      Positioned(
        left: left.clamp(0.0, work.width - width),
        top: (r.top + 39).clamp(0.0, work.height - height),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: height),
          child: SingleChildScrollView(child: _Popup(items: [
          for (final it in menus[i].items)
            if (it == null)
              null
            else
              (it.label, null, it.onPressed == null
                  ? null
                  : () {
                      setState(() => openMenu = null);
                      it.onPressed!();
                    }, it.checked)
          ])),
        ),
      ),
    ];
  }

  double _textWidth(String s) {
    final tp = TextPainter(text: TextSpan(text: s, style: rs()), textDirection: TextDirection.ltr)..layout();
    final width = tp.width;
    tp.dispose();
    return width;
  }

  // ---- taskbar + start ----

  Widget _taskbar() {
    return Container(
      decoration: const BoxDecoration(color: W.face, border: Border(top: BorderSide(color: W.light))),
      padding: const EdgeInsets.fromLTRB(2, 3, 2, 2),
      child: Column(children: [
        Container(height: 1, color: W.white),
        const SizedBox(height: 1),
        Expanded(
          child: Row(children: [
            RButton(
              key: const ValueKey('start'),
              down: startOpen,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              height: 22,
              onPressed: () => setState(() {
                startOpen = !startOpen;
                openMenu = null;
              }),
              child: Row(mainAxisSize: MainAxisSize.min, children: [const DeskIconView(DeskIcon.logo), const SizedBox(width: 2), RText('Start', bold: true)]),
            ),
            const SizedBox(width: 3),
            Expanded(
              child: LayoutBuilder(builder: (context, c) {
                final each = windows.isEmpty ? 0.0 : (c.maxWidth / windows.length - 2).clamp(36.0, 150.0);
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                  for (final w in windows)
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: RButton(
                        key: ValueKey('task-${w.serial}'),
                        down: active == w && !w.minimized,
                        width: each,
                        height: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        onPressed: () => active == w && !w.minimized ? minimize(w) : bringForward(w),
                        child: Row(children: [
                          DeskIconView(w.app.icon),
                          const SizedBox(width: 3),
                          if (each > 40) Expanded(child: RText(w.label, bold: active == w && !w.minimized)),
                        ]),
                      ),
                    ),
                  ]),
                );
              }),
            ),
            Bevelled(
              bevel: Bevel.thinSunken,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (widget.tray != null) ...[widget.tray!, const SizedBox(width: 5)],
                const _DeskClock(),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _startMenu() {
    final items = widget.apps.where((a) => a.id != 'shutdown').toList();
    final shut = app('shutdown');
    return Bevelled(
      bevel: Bevel.window,
      padding: const EdgeInsets.all(1),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // The banner down the side, with the computer's name.
          Container(
            width: 21,
            color: W.shadow,
            alignment: Alignment.bottomCenter,
            padding: const EdgeInsets.only(bottom: 6),
            child: RotatedBox(
              quarterTurns: 3,
              child: Text.rich(TextSpan(children: [
                TextSpan(text: 'Monitor', style: rs(color: W.white, bold: true, size: 16)),
                TextSpan(text: ' ${widget.machine}', style: rs(color: W.light, size: 8)),
              ])),
            ),
          ),
          IntrinsicWidth(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final a in items) _startItem(a),
              if (shut != null) ...[const Padding(padding: EdgeInsets.symmetric(vertical: 2), child: Groove()), _startItem(shut)],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _startItem(DeskApp a) => _HoverRow(
        height: math.max(22, math.min(34, (size.height - 60) / (widget.apps.length + 1))).floorToDouble(),
        onTap: () => open(a.id),
        builder: (hot) => Row(children: [
          const SizedBox(width: 4),
          DeskIconView(a.icon, scale: size.height > 420 ? 2 : 1),
          const SizedBox(width: 8),
          RText(a.id == 'shutdown' ? 'Shut Down...' : a.title, color: hot ? W.white : W.dark),
          const SizedBox(width: 16),
        ]),
      );
}

class _DeskClock extends StatefulWidget {
  const _DeskClock();

  @override
  State<_DeskClock> createState() => _DeskClockState();
}

class _DeskClockState extends State<_DeskClock> {
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    timer = Timer(Duration(milliseconds: 60000 - now.millisecondsSinceEpoch % 60000), () {
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final hh = now.hour % 12 == 0 ? 12 : now.hour % 12;
    return RText('$hh:${now.minute.toString().padLeft(2, '0')} ${now.hour < 12 ? 'AM' : 'PM'}');
  }
}

class _DeskIconTile extends StatefulWidget {
  final ValueChanged<Offset> onMove;
  const _DeskIconTile({required this.onMove, required this.app, required this.selected, required this.onSelect, required this.onOpen});
  final DeskApp app;
  final bool selected;
  final VoidCallback onSelect, onOpen;
  @override
  State<_DeskIconTile> createState() => _DeskIconTileState();
}

class _DeskIconTileState extends State<_DeskIconTile> {
  DateTime? _last;
  PointerDeviceKind? kind;
  Offset drag = Offset.zero;
  @override
  Widget build(BuildContext context) => GestureDetector(
        key: ValueKey('icon-${widget.app.id}'),
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => _last = null,
        onPanUpdate: (e) => setState(() => drag += e.delta),
        onPanCancel: () => setState(() => drag = Offset.zero),
        onPanEnd: (_) {
          widget.onMove(drag);
          setState(() => drag = Offset.zero);
        },
        onTapDown: (event) => kind = event.kind,
        onTap: () {
          final t = DateTime.now();
          final twice = _last != null && t.difference(_last!) < const Duration(milliseconds: 450);
          _last = t;
          widget.onSelect();
          if (twice || kind != PointerDeviceKind.mouse) {
            _last = null;
            widget.onOpen();
          }
        },
        child: Transform.translate(offset: drag, child: Column(children: [
          Stack(children: [
            DeskIconView(widget.app.icon, scale: 2),
            if (widget.selected) Positioned.fill(child: ColoredBox(color: W.navy.withValues(alpha: 0.5))),
          ]),
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            decoration: widget.selected ? BoxDecoration(color: W.navy, border: Border.all(color: W.tooltip, width: 1)) : null,
            child: RText(widget.app.title, color: W.white, maxLines: 2, align: TextAlign.center),
          ),
        ])),
      );
}

/// A menu: rows of label + optional icon; null = separator.
class _Popup extends StatelessWidget {
  const _Popup({required this.items});
  final List<(String, DeskIcon?, VoidCallback?, bool)?> items;
  @override
  Widget build(BuildContext context) => Bevelled(
        bevel: Bevel.window,
        padding: const EdgeInsets.all(1),
        child: IntrinsicWidth(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final it in items)
              if (it == null)
                const Padding(padding: EdgeInsets.symmetric(vertical: 3, horizontal: 1), child: Groove())
              else
                _HoverRow(
                  height: 17,
                  onTap: it.$3,
                  builder: (hot) => Padding(
                    padding: const EdgeInsets.only(left: 6, right: 20),
                    child: Row(children: [
                      SizedBox(width: 12, child: it.$4 ? RText('*', color: hot ? W.white : W.dark) : null),
                      Flexible(child: RText(it.$1, color: it.$3 == null ? W.shadow : (hot ? W.white : W.dark))),
                    ]),
                  ),
                ),
          ]),
        ),
      );
}

class _HoverRow extends StatefulWidget {
  const _HoverRow({required this.builder, required this.onTap, required this.height});
  final Widget Function(bool hot) builder;
  final VoidCallback? onTap;
  final double height;
  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool hot = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => hot = true),
        onExit: (_) => setState(() => hot = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => hot = true),
          onTap: widget.onTap,
          child: Container(height: widget.height, color: hot && widget.onTap != null ? W.navy : null, child: widget.builder(hot && widget.onTap != null)),
        ),
      );
}

class _DialogFrame extends StatelessWidget {
  const _DialogFrame({super.key, required this.title, required this.onClose, required this.child});
  final String title;
  final VoidCallback onClose;
  final Widget child;
  @override
  Widget build(BuildContext context) => Bevelled(
        bevel: Bevel.window,
        padding: const EdgeInsets.all(1),
        child: IntrinsicWidth(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              color: W.navy,
              child: Row(children: [
                Expanded(child: RText(title, color: W.white, bold: true)),
                RButton(width: 16, height: 14, padding: EdgeInsets.zero, onPressed: onClose, child: PixelArt(_capArt[_Cap.close]!)),
              ]),
            ),
            Flexible(child: SingleChildScrollView(child: child)),
          ]),
        ),
      );
}

class _GripPainter extends CustomPainter {
  const _GripPainter();
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..isAntiAlias = false;
    for (var i = 0; i < 3; i++) {
      final o = 4.0 * i;
      for (var k = 0; k < 11 - o; k++) {
        p.color = W.white;
        c.drawRect(Rect.fromLTWH(s.width - 12 + o + k, s.height - 2 - k, 1, 1), p);
        p.color = W.shadow;
        c.drawRect(Rect.fromLTWH(s.width - 11 + o + k, s.height - 2 - k, 1, 1), p);
        c.drawRect(Rect.fromLTWH(s.width - 10 + o + k, s.height - 2 - k, 1, 1), p);
      }
    }
  }

  @override
  bool shouldRepaint(_GripPainter oldDelegate) => false;
}

enum _Cap { min, max, restore, close }

const _capArt = <_Cap, List<String>>{
  _Cap.min: ['........', '........', '........', '........', '........', '.kkkkkk.', '.kkkkkk.'],
  _Cap.max: ['kkkkkkkkk', 'kkkkkkkkk', 'k.......k', 'k.......k', 'k.......k', 'k.......k', 'k.......k', 'kkkkkkkkk'],
  _Cap.restore: ['..kkkkkk', '..kkkkkk', '..k....k', 'kkkkkk.k', 'kkkkkk.k', 'k....kkk', 'k....k..', 'kkkkkk..'],
  _Cap.close: ['kk....kk', '.kk..kk.', '..kkkk..', '...kk...', '..kkkk..', '.kk..kk.', 'kk....kk'],
};
