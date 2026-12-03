import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../device_page.dart';
import '../remote/open.dart';
import '../remote/session.dart';
import '../remote/terminal.dart';
import '../state.dart';
import '../theme.dart';
import 'editor.dart';
import 'finish_picker.dart';
import 'panel_art.dart';
import 'pixels.dart';
import 'room_icon.dart';
import 'scene.dart';
import 'shapes.dart';

const _musicPlacements = <(String, String, double, double, String?)>[
  ('bass-stand', 'bass-floor-stand', 520, 650, null),
  ('bass', 'schecter-stiletto-studio-5', 520, 650, 'bass-stand'),
  ('pedal', 'line-6-pod-go', 855, 1040, null),
  ('amp', 'fender-rumble-40-v3', 1020, 510, null),
  ('audio-rack', 'tecmojo-11120102-16u', 1840, 495, null),
  ('mic-stand', 'tripod-mic-stand', 1470, 1200, null),
  ('mic', 'xlr-handheld-reference', 1470, 1200, 'mic-stand'),
];

/// Where the camera is: the whole room, one object, one rack slot, or a
/// monitor's screen. Back steps out one level.
class RoomFocus {
  const RoomFocus.room()
      : object = null,
        slot = null,
        screen = false;
  const RoomFocus.object(this.object)
      : slot = null,
        screen = false;
  const RoomFocus.slot(this.object, this.slot) : screen = false;
  const RoomFocus.screen(this.object)
      : slot = null,
        screen = true;
  final String? object;
  final RackSlot? slot;
  final bool screen;
}

/// The live readings and status the scene paints, from the app state.
RoomLive liveFrom(AppState st) => RoomLive(
      root: st.folder.exists ? st.folder.root : null,
      level: (id) => st.statusOf(id)?.level,
      name: (id) => st.names[id]?.replaceFirst(RegExp(r'^wc-'), ''),
      value: (id, key) => st.statusOf(id)?.fresh == true
          ? readValue(st.reports[id] ?? st.things[id]?.report, key)
          : null,
      services: (id) => servicesOf(st, id),
    );

/// Containers on device [id] (directly, or in its Compose projects), by
/// name, for the service lights on the unit.
List<String> servicesOf(AppState st, String id) {
  final projects = {for (final t in st.things.values) if (t.report.node?.type == 'compose-project' && t.report.node?.parent == id) t.id};
  final out = [
    for (final t in st.things.values)
      if (t.report.node?.type == 'container' && (t.report.node?.parent == id || projects.contains(t.report.node?.parent))) t,
  ]..sort((a, b) => a.report.name.compareTo(b.report.name));
  return [for (final t in out) t.id];
}

class RoomPage extends StatefulWidget {
  const RoomPage(this.state, {super.key, this.initial, this.roomActions = const [], this.roomReadouts});
  final AppState state;

  /// A room to show instead of the saved one (tests, previews).
  final Room? initial;
  final List<Widget> roomActions;
  final Widget? roomReadouts;

  /// The scene's paint widget, for tests and screenshots.
  static const sceneKey = ValueKey('room-scene');

  @override
  State<RoomPage> createState() => RoomPageState();
}

class RoomPageState extends State<RoomPage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late Room room;

  /// True until the room has been written to the shared folder: it is the
  /// starter room made from the device files.
  bool starter = false;
  RoomStore? store;
  final stack = <RoomFocus>[const RoomFocus.room()];
  bool editing = false;

  /// While editing: the floor plan from above instead of the corner view.
  bool plan = false;
  String? selected;

  RoomCamera? cam;
  RoomCamera? _from, _to;
  late final AnimationController _glide = AnimationController(vsync: this, duration: const Duration(milliseconds: 650))
    ..addListener(() => setState(() => cam = _from!.lerp(_to!, easeInOut(_glide.value))));
  Size _size = Size.zero;
  double _dpr = 2;
  final panels = <String, PanelArt>{};

  /// Panel art on shape faces (`panel:<name>`), by name.
  final faceArt = <String, PanelArt>{};

  /// Every shape the tray offers; built-ins until the rest have loaded.
  ShapeCatalog catalog = ShapeCatalog.builtin();
  // Room-view orbit: how far the person has turned the corner view.
  double _orbit = 0;

  /// Zoom on the whole-room views (1 = everything fits), and how far the
  /// view has been slid along the floor (mm) while zoomed in. Pinch, the
  /// mouse wheel or the +/- buttons (Wilson 2026-12-01: "no way to zoom").
  double _zoom = 1;
  (double, double) _pan = (0, 0);
  double _zoomStart = 1;
  static const minZoom = 0.7, maxZoom = 6.0;

  RoomCamera _zoomed(RoomCamera v) =>
      RoomCamera(target: (v.target.$1 + _pan.$1, v.target.$2 + _pan.$2, v.target.$3), yaw: v.yaw, pitch: v.pitch, zoom: v.zoom * _zoom);

  /// Zooms to [z], keeping the room under [at] (screen px from the centre)
  /// where it is.
  void setZoom(double z, {Offset at = Offset.zero}) {
    final c = cam;
    if (c == null || _glide.isAnimating) return;
    final nz = z.clamp(minZoom, maxZoom);
    if ((nz - _zoom).abs() < 1e-4) return;
    final k = 1 - _zoom / nz;
    final (da, db) = floorDelta(c, at.dx * k, at.dy * k);
    setState(() {
      _zoom = nz;
      if (_zoom <= 1.0001) {
        _pan = (0, 0);
      } else {
        _pan = (_pan.$1 - da, _pan.$2 - db);
      }
      cam = viewFor(focus);
    });
  }

  /// Fingers on the glass, for pinching.
  final _fingers = <int, Offset>{};
  double? _pinchFrom;

  void _finger(int id, Offset? at) {
    if (at == null) {
      _fingers.remove(id);
    } else {
      _fingers[id] = at;
    }
    if (_fingers.length < 2) {
      _pinchFrom = null;
      return;
    }
    final [a, b, ...] = _fingers.values.toList();
    final dist = (a - b).distance;
    if (_pinchFrom == null) {
      // A second finger: whatever the first was dragging stays put.
      _pinchFrom = dist;
      _zoomStart = _zoom;
      final o = _dragging == null ? null : room.object(_dragging!);
      if (o != null) {
        setState(() => moveClear(room, o, _objStart.$1, _objStart.$2));
      }
      _dragging = null;
      return;
    }
    if (roomLevel && _pinchFrom! > 1) setZoom(_zoomStart * dist / _pinchFrom!, at: (a + b) / 2 - Offset(_size.width / 2, _size.height / 2));
  }

  /// Whole-room views (the corner, the plan) can be zoomed and slid.
  bool get roomLevel => editing || stack.length == 1;

  AppState get st => widget.state;
  RoomFocus get focus => stack.last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    st.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _spinWhenNeeded());
    Textures.loadFor(room.floor, room.wallLeft, room.wallRight).then((_) {
      if (mounted) setState(() {});
    });
    loadShapes(st.folder.exists ? st.folder.root : null, st.host.id).then((c) {
      if (!mounted) return;
      setState(() => catalog = c);
      _loadPanels();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _spinTimer?.cancel();
    st.removeListener(_changed);
    _glide.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    _loadPanels();
    setState(() {});
    _spinWhenNeeded();
  }

  // ---- the floating "!" turns only while it is seen ----

  double spin = 0;
  Timer? _spinTimer;
  bool _onScreen = true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _onScreen = state == AppLifecycleState.resumed;
    _spinWhenNeeded();
  }

  /// About 8 frames a second, and none at all when nothing is wrong, the
  /// app is in the background or the screen is off.
  void _spinWhenNeeded() {
    final want = _onScreen && mounted && !editing && alertsIn(room, live).isNotEmpty;
    if (want && _spinTimer == null) {
      _spinTimer = Timer.periodic(const Duration(milliseconds: 125), (_) {
        if (!mounted) return;
        setState(() => spin = (spin + 0.05) % 1);
      });
    } else if (!want && _spinTimer != null) {
      _spinTimer!.cancel();
      _spinTimer = null;
    }
  }

  void _load() {
    store = st.folder.exists ? RoomStore(st.folder.root, st.host.id) : null;
    // The corner room first: it is the main room; project areas after.
    final saved = widget.initial ?? (store?.list()?..sort((a, b) => (a.walled ? 0 : 1).compareTo(b.walled ? 0 : 1)))?.firstOrNull;
    if (saved != null) {
      room = saved;
      starter = false;
    } else {
      room = starterRoom(st.reports, st.things, panels: _panelNames());
      starter = true;
    }
    _loadPanels();
  }

  /// Names of the panels drawn in `<root>/panels/`.
  List<String> _panelNames() {
    final d = Directory('${st.folder.root}/panels');
    if (!st.folder.exists || !d.existsSync()) return const [];
    return [
      for (final e in d.listSync())
        if (e is Directory && File('${e.path}/panel.json').existsSync()) e.uri.pathSegments.where((x) => x.isNotEmpty).last
    ];
  }

  void _loadPanels() {
    final root = st.folder.exists ? st.folder.root : null;
    if (root == null) return;
    for (final o in room.objects.where((o) => o.kind == 'rack')) {
      for (final s in o.slots) {
        final dir = panelDirFor(root, s);
        final key = RoomPainter.slotKey(o, s);
        if (dir == null) {
          final bundled = PanelArt.bundledFor(s);
          if (bundled == null) {
            panels.remove(key);
          } else {
            panels[key] = bundled;
          }
          continue;
        }
        PanelArt.load(dir).then((a) {
          if (!mounted || a == null || identical(panels[key], a)) return;
          setState(() => panels[key] = a);
        });
      }
    }
    // Panel art a shape puts on a face.
    final names = {
      for (final o in room.objects)
        for (final p in room.library.forObject(o.shape, o.kind).parts)
          for (final d in p.faces.values)
            if (d.startsWith('panel:')) d.substring(6)
    };
    for (final n in names) {
      PanelArt.load('$root/panels/$n').then((a) {
        if (!mounted || a == null || identical(faceArt[n], a)) return;
        setState(() => faceArt[n] = a);
      });
    }
  }

  /// Where the camera should be for [f] on the current screen.
  RoomCamera viewFor(RoomFocus f) {
    final w = _size.width, h = _size.height;
    if (editing) {
      return _zoomed(plan
          ? roomViewpoint(room, w, h, pitch: 90, whole: true)
          : roomViewpoint(room, w, h, yaw: RoomCamera.cornerYaw + _orbit, pitch: 40, whole: true));
    }
    final o = f.object == null ? null : room.object(f.object!);
    if (o == null) return _zoomed(roomViewpoint(room, w, h, yaw: RoomCamera.cornerYaw + _orbit));
    if (f.screen) return screenViewpoint(room, o, w, h);
    if (f.slot != null) return _crisp(slotViewpoint(room, o, f.slot!, w, h));
    final v = objectViewpoint(room, o, w, h);
    return o.kind == 'rack' ? _crisp(v) : v;
  }

  /// At a rack, panel pixels land on whole screen pixels.
  RoomCamera _crisp(RoomCamera v) => v.pitch == 0 ? v.withZoom(crispZoom(v.zoom, _dpr, upTo: 1.18)) : v;

  void glideTo(RoomFocus f, {bool push = true}) {
    setState(() {
      if (push) stack.add(f);
      _from = cam ?? viewFor(f);
      _to = viewFor(f);
    });
    _glide.forward(from: 0);
  }

  /// Cables between things, from the device files' declared links.
  List<RoomCable> get cables => roomCables(room, [...st.reports.values, for (final t in st.things.values) t.report]);

  // ---- remote screen (docs/REMOTE-SCREEN.md) ----

  /// The terminal open on the focused monitor's glass, if any.
  (RemoteTarget, OpenRequest)? terminal;

  /// Why the last session ended or didn't open, shown on the info card.
  String? remoteNote;

  /// The computer [monitor] shows, as a session target, or why not.
  (RemoteTarget?, String?) remoteFor(RoomObject monitor) {
    final id = monitor.shows == null ? null : live.running([monitor.shows!, ...?room.objectFor(monitor.shows!)?.ids]);
    final r = id == null ? null : st.reports[id];
    if (r == null) return (null, 'This screen is not linked to a computer.');
    final allowed = remoteTargetNames(st.folder.exists ? st.folder.root : null);
    final why = whyNotRemote(r, allowed);
    if (why != null) return (null, why);
    final lvl = st.statusOf(r.id)?.level;
    final t = remoteTarget(r, allowed, up: lvl != null && lvl != Level.inactive)!;
    return (t, t.up ? null : '${r.name} is not reporting right now; a session will probably not answer.');
  }

  RemoteKeys get remoteKeys => RemoteKeys(st.host.stateDir, st.host.name);
  HostPins get hostPins => HostPins(st.host.stateDir);

  Future<void> openTerminal(RoomObject monitor) async {
    final (t, why) = remoteFor(monitor);
    if (t == null) {
      setState(() => remoteNote = why);
      return;
    }
    try {
      final req = await confirmOpen(context, t, keys: remoteKeys, pins: hostPins, phone: st.host.kind == 'android');
      if (req == null || !mounted) return;
      setState(() {
        remoteNote = null;
        terminal = (t, req);
      });
    } on RemoteRefused catch (e) {
      setState(() => remoteNote = e.message);
    }
  }

  /// Whether something answers at Guacamole's address (tests replace it).
  Future<bool> Function(Uri) probeGuacamole = (u) async {
    try {
      final s = await Socket.connect(u.host, u.port, timeout: const Duration(seconds: 3));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  };

  /// Opens the browser at the page (tests replace it).
  Future<bool> Function(Uri) launch = (u) => launchUrl(u, mode: LaunchMode.externalApplication);

  /// Whether [monitor]'s computer has a desktop to open (wc-desktop).
  bool hasDesktop(RoomObject monitor) {
    final t = remoteFor(monitor).$1;
    return t != null && whyNoDesktop(t.name, desktopNames(st.folder.exists ? st.folder.root : null)) == null;
  }

  /// The computer's desktop through Guacamole on wc-beta, in the browser
  /// (Flutter has no web view on Linux; docs/REMOTE-SCREEN.md). Until
  /// Guacamole runs, says so on the card and opens nothing.
  Future<void> openDesktop(RoomObject monitor) async {
    final (t, why) = remoteFor(monitor);
    final root = st.folder.exists ? st.folder.root : null;
    final no = t == null ? why : whyNoDesktop(t.name, desktopNames(root));
    if (no != null) {
      setState(() => remoteNote = no);
      return;
    }
    final host = st.reports.values.where((r) => r.name == guacamoleHost).firstOrNull;
    final (base, bad) = guacamoleBase(setting: guacamoleSetting(root), hostIp: host?.tailscaleIp);
    if (base == null) {
      setState(() => remoteNote = bad);
      return;
    }
    setState(() => remoteNote = 'Looking for Guacamole on $guacamoleHost…');
    if (!await probeGuacamole(base)) {
      if (mounted) setState(() => remoteNote = desktopNotSetUp('${base.host}:${base.port}'));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Open ${t!.name}\'s desktop?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: const BoxDecoration(color: C.bg, border: panelBorder),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Guacamole on $guacamoleHost', style: pixelLabel),
                  const SizedBox(height: 4),
                  SelectableText('${base.host}:${base.port}', style: const TextStyle(fontFamily: 'monospace', color: C.flow)),
                ],
              ),
            ),
            const SizedBox(height: 10),
            const Text('Your browser opens this desktop over the tailnet. Sign in to Guacamole in the browser.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Open in browser')),
        ],
      ),
    );
    if (ok != true || !mounted) {
      if (mounted) setState(() => remoteNote = null);
      return;
    }
    final opened = await launch(guacamoleClientUrl(base, t!.name));
    if (mounted) setState(() => remoteNote = opened ? 'Opened in the browser.' : 'The browser did not open ${base.host}:${base.port}.');
  }

  void closeTerminal([String? why]) {
    if (!mounted) return;
    setState(() {
      terminal = null;
      remoteNote = why;
    });
  }

  /// The monitor's glass on screen (logical px), for the session to fill.
  Rect? glassRect(RoomObject monitor) {
    final c = cam;
    if (c == null) return null;
    final parts = boxesOf(room, monitor);
    final screen = parts.where((b) => b.part == 'screen').firstOrNull ?? parts.last;
    final front = screen.faces().firstWhere((f) => f.side == 'front');
    final pts = [for (final p in front.corners) c.project(p)];
    double minX = pts.map((p) => p.$1).reduce((a, b) => a < b ? a : b), maxX = pts.map((p) => p.$1).reduce((a, b) => a > b ? a : b);
    double minY = pts.map((p) => p.$2).reduce((a, b) => a < b ? a : b), maxY = pts.map((p) => p.$2).reduce((a, b) => a > b ? a : b);
    final r = Rect.fromLTRB(minX, minY, maxX, maxY).shift(Offset(_size.width / 2, _size.height / 2));
    return r.deflate(r.shortestSide * 0.03);
  }

  /// One level out; false when already at the room.
  bool back() {
    if (terminal != null) {
      closeTerminal();
      return true;
    }
    if (editing) {
      setState(() => editing = false);
      _retarget();
      return true;
    }
    if (stack.length <= 1) return false;
    stack.removeLast();
    glideTo(stack.last, push: false);
    return true;
  }

  void _retarget() {
    _from = cam;
    _to = viewFor(focus);
    if (_from == null) {
      cam = _to;
      return;
    }
    _glide.forward(from: 0);
  }

  /// What was drawn on screen at the last paint: taps land on the thing
  /// that is visibly there (a bass string, not the air around it).
  final hits = RoomHits();

  RoomObject? _pick(RoomCamera c, double x, double y) => hits.sees(c) ? hits.objectAt(x, y) : pick(room, c, x, y);

  void _tap(Offset p) {
    final x = p.dx - _size.width / 2, y = p.dy - _size.height / 2;
    final c = cam;
    if (c == null || _glide.isAnimating) return;
    if (editing) {
      final o = _pick(c, x, y);
      if (o != null) {
        setState(() => selected = o.id);
        return;
      }
      // An empty wall or the floor: change its finish.
      final surface = pickSurface(room, c, x, y);
      setState(() => selected = null);
      if (surface != null) chooseFinish(surface);
      return;
    }
    final f = focus;
    final cur = f.object == null ? null : room.object(f.object!);
    if (f.screen && cur != null && (glassRect(cur)?.contains(p) ?? false)) {
      if (terminal == null) openTerminal(cur);
      return;
    }
    if (cur != null && cur.kind == 'rack' && !f.screen) {
      final s = pickSlot(room, cur, c, x, y);
      if (s != null) {
        if (f.slot == s) {
          _openDetails(s.observes);
        } else if (f.slot == null) {
          glideTo(RoomFocus.slot(cur.id, s));
        } else {
          stack[stack.length - 1] = RoomFocus.slot(cur.id, s);
          glideTo(stack.last, push: false);
        }
        return;
      }
    }
    final o = _pick(c, x, y);
    if (o == null) {
      back();
      return;
    }
    if (cur != null && o.id == cur.id) {
      if (o.kind == 'monitor' && !f.screen) {
        glideTo(RoomFocus.screen(o.id));
      } else if (o.ids.isNotEmpty) {
        _openDetails(live.running(o.ids));
      }
      return;
    }
    // Things on the desk: walk up to the thing itself.
    if (f.object != null) stack.removeRange(1, stack.length);
    glideTo(RoomFocus.object(o.id));
  }

  RoomLive get live => liveFrom(st);

  void _openDetails(String? id) {
    if (id == null || (st.reports[id] == null && st.things[id] == null)) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DevicePage(st, id)));
  }

  // ---- editing ----

  String? _dragging;
  Offset _dragStart = Offset.zero;
  (double, double) _objStart = (0, 0);

  void _dragStartAt(Offset p) {
    final c = cam;
    if (!editing || c == null) {
      _dragging = null;
      return;
    }
    final o = _pick(c, p.dx - _size.width / 2, p.dy - _size.height / 2);
    _dragging = o?.id;
    if (o != null) {
      _dragStart = p;
      _objStart = (o.a, o.b);
      setState(() => selected = o.id);
    }
  }

  void _dragUpdate(Offset p, Offset delta) {
    final c = cam;
    if (c == null) return;
    if (_dragging == null && roomLevel && _zoom > 1.0001 && !_glide.isAnimating) {
      // Zoomed in: the finger slides the view along the floor.
      final (da, db) = floorDelta(c, delta.dx, delta.dy);
      setState(() {
        _pan = (_pan.$1 - da, _pan.$2 - db);
        cam = viewFor(focus);
      });
      return;
    }
    if (!editing || (_dragging == null && !plan)) {
      // Turn the corner view a little; never far enough to lose the walls.
      if (stack.length == 1 && !_glide.isAnimating && !plan) {
        setState(() {
          _orbit = (_orbit - delta.dx * 0.25).clamp(-35.0, 35.0);
          cam = viewFor(focus);
        });
      }
      return;
    }
    final o = _dragging == null ? null : room.object(_dragging!);
    if (o == null) return;
    // Slide along the floor under the finger, from any angle.
    final d = p - _dragStart;
    final (da, db) = floorDelta(c, d.dx, d.dy);
    // Pushed like furniture: it slides along what it meets and never
    // passes into it (Wilson 2026-12-01: "it lets me clip things into
    // other things").
    setState(() => moveClear(room, o, ((_objStart.$1 + da) / 10).roundToDouble() * 10, ((_objStart.$2 + db) / 10).roundToDouble() * 10));
  }

  void _dragEnd() {
    final o = _dragging == null ? null : room.object(_dragging!);
    _dragging = null;
    if (o == null) return;
    // Back against a wall when dropped near one, and inside the room; but
    // never into something else.
    setState(() {
      final before = (o.a, o.b, o.rot);
      final clear = collisions(room, o).isEmpty;
      settle(room, o);
      if (clear && collisions(room, o).isNotEmpty) {
        o.a = before.$1;
        o.b = before.$2;
        o.rot = before.$3;
      }
      snapToNeighbours(room, o);
    });
    o.guess = false;
    save();
  }

  String? saveError;

  /// Writes the room to the shared folder (a new revision).
  void save() {
    final s = store;
    if (s == null) {
      setState(() => saveError = 'No Monitor folder yet: set it up in Setup to keep your room.');
      return;
    }
    try {
      room = s.put(room);
      starter = false;
      saveError = null;
    } catch (e) {
      saveError = 'Could not save: $e';
    }
    _loadPanels();
    setState(() {});
  }

  Future<void> editObject(RoomObject o) async {
    final changed = await editRoomObject(context, room, o, names: _names());
    if (changed == null) return;
    setState(() {
      final i = room.objects.indexWhere((x) => x.id == o.id);
      if (changed.isEmpty) {
        room.objects.removeAt(i);
        selected = null;
      } else {
        room.objects[i] = changed.single..guess = false;
      }
    });
    save();
  }

  /// Takes [o] out of the room, with an undo. Things standing on it come
  /// off with it and go back with it.
  void removeObject(RoomObject o) {
    final i = room.objects.indexOf(o);
    final riders = [for (final x in room.objects) if (x.on == o.id) x];
    setState(() {
      room.objects.removeWhere((x) => x.id == o.id || x.on == o.id);
      selected = null;
    });
    save();
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(
      content: Text('Removed ${o.name}${riders.isEmpty ? '' : ' and what was on it'}'),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          if (!mounted) return;
          setState(() {
            room.objects.insert(i.clamp(0, room.objects.length), o);
            room.objects.addAll(riders);
            selected = o.id;
          });
          save();
        },
      ),
    ));
  }

  /// Puts a new [kind] in the middle of the floor, selected, ready to drag.
  void addObject(String kind) {
    final (w, d, h) = defaultSizes[kind] ?? (400.0, 400.0, 400.0);
    final o = RoomObject(
      id: roomObjectId(room, kind),
      kind: kind,
      name: kind[0].toUpperCase() + kind.substring(1).replaceAll('-', ' '),
      a: room.left / 2,
      b: room.right / 2,
      w: w,
      d: d,
      h: kind == 'rack' ? rackHeightMm(12) : h,
      units: kind == 'rack' ? 12 : null,
    );
    setState(() {
      room.objects.add(o);
      selected = o.id;
    });
    save();
  }

  /// Puts [def] in the middle of the floor at its own size, selected.
  void addShape(ShapeDef def) {
    final o = RoomObject(
      id: roomObjectId(room, def.id),
      kind: def.kind,
      name: def.name,
      a: room.left / 2,
      b: room.right / 2,
      w: def.size.$1,
      d: def.size.$2,
      h: def.size.$3,
      shape: def.id == def.kind ? null : def.id,
      units: def.kind == 'rack' ? rackModelUnits(def) : null,
    );
    setState(() {
      room.objects.add(o);
      selected = o.id;
    });
    _loadPanels();
    save();
  }

  /// The full list of shapes (equipment sets, your own, make one).
  Future<void> browseShapes() async {
    final s = await pickShape(context, catalog, root: st.folder.exists ? st.folder.root : null, me: st.host.id);
    if (s != null) addShape(s);
  }

  // ---- spaces ----

  /// Every space in the folder: the corner room and project areas.
  List<Room> spaces() => (store?.list() ?? [room])..sort((a, b) => (a.walled ? 0 : 1).compareTo(b.walled ? 0 : 1));

  void switchTo(Room r) {
    setState(() {
      room = r;
      starter = false;
      selected = null;
      stack.removeRange(1, stack.length);
      _orbit = 0;
    });
    Textures.loadFor(room.floor, room.wallLeft, room.wallRight).then((_) {
      if (mounted) setState(() {});
    });
    _loadPanels();
    _retarget();
  }

  /// Makes a new space and goes there.
  Future<void> newSpace({String name = 'Projects', String layout = 'open', bool musicSetup = false}) async {
    final s = store;
    if (s == null) {
      setState(() => saveError = 'No Monitor folder yet: set it up in Setup to keep your spaces.');
      return;
    }
    final probe = Room(id: 'x', name: '');
    final id = roomObjectId(probe, name).replaceAll('.', '-');
    var unique = id;
    for (var n = 2; s.get(unique) != null; n++) {
      unique = '$id-$n';
    }
    final r = Room(
      id: unique, name: name, layout: layout,
      left: layout == 'open' ? 2400 : 3600,
      right: layout == 'open' ? 1800 : 3600,
      floor: musicSetup ? 'carpet-blue' : (layout == 'open' ? 'concrete' : 'planks-oak'),
    );
    if (musicSetup) {
      for (final (id, shapeId, a, b, on) in _musicPlacements) {
        final shape = catalog.library[shapeId];
        if (shape == null) {
          setState(() => saveError = 'The music setup is missing a shape. Reopen the room to reload the catalog.');
          return;
        }
        final (w, d, h) = shape.size;
        r.objects.add(RoomObject(id: id, shape: shapeId, kind: shape.kind, name: shape.name, a: a, b: b, w: w, d: d, h: h, on: on));
      }
      final rack = r.object('audio-rack')!;
      rack.units = 16;
      rack.slots.add(RackSlot(u: (10, 10), name: 'MOTU 828 (2024)', product: 'motu-828-2024'));
    }
    if (starter) save(); // keep the main room before leaving it
    switchTo(s.put(r));
  }

  Future<void> chooseSpace() async {
    final all = spaces();
    final picked = await showModalBottomSheet<Object>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Spaces', style: pixelTitle)),
          for (final r in all)
            ListTile(
              leading: Icon(r.walled ? Icons.meeting_room_outlined : Icons.space_dashboard_outlined),
              title: Text(r.name),
              subtitle: Text('${r.walled ? 'Room' : 'Open space'}, ${r.objects.length} thing${r.objects.length == 1 ? '' : 's'}'),
              selected: r.id == room.id,
              onTap: () => Navigator.of(context).pop(r),
            ),
          ListTile(leading: const Icon(Icons.add), title: const Text('New project space'), onTap: () => Navigator.of(context).pop('new')),
          if (_musicPlacements.every((p) => catalog.library[p.$2] != null))
            ListTile(
              leading: const Icon(Icons.music_note),
              title: const Text('New music setup'),
              subtitle: const Text('Bass, POD Go, reference amp and mic, and rack-mounted 828'),
              onTap: () => Navigator.of(context).pop('music'),
            ),
        ]),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked is Room) {
      if (picked.id != room.id) switchTo(picked);
      return;
    }
    if (picked == 'music') {
      await newSpace(name: 'Music setup', musicSetup: true);
      return;
    }
    final name = TextEditingController(text: 'Projects');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New project space'),
        content: TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Make it')),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) await newSpace(name: name.text.trim());
  }

  /// The finish picker for 'floor', 'left-wall' or 'right-wall'.
  Future<void> chooseFinish(String surface) async {
    final floor = surface == 'floor';
    final current = floor ? room.floor : (surface == 'left-wall' ? room.wallLeft : room.wallRight);
    final picked = await pickFinish(context, floor: floor, current: current, title: floor ? 'Floor' : (surface == 'left-wall' ? 'Left wall' : 'Right wall'));
    if (picked == null || !mounted) return;
    setState(() {
      if (floor) {
        room.floor = picked.finish;
      } else if (picked.bothWalls) {
        room.wallLeft = room.wallRight = picked.finish;
      } else if (surface == 'left-wall') {
        room.wallLeft = picked.finish;
      } else {
        room.wallRight = picked.finish;
      }
    });
    save();
  }

  Future<void> editRoomSize() async {
    final ok = await editRoom(context, room);
    if (ok == true) {
      save();
      _retarget();
    }
  }

  Map<String, String> _names() => {
        for (final e in st.names.entries) e.key: e.value,
      };

  // ---- building ----

  @override
  Widget build(BuildContext context) {
    final f = focus;
    final o = f.object == null ? null : room.object(f.object!);
    final problems = editing ? room.check() : const <String>[];
    return PopScope(
      canPop: stack.length <= 1 && !editing && terminal == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back();
      },
      child: Scaffold(
        backgroundColor: px('grey', 1),
        appBar: AppBar(
          backgroundColor: px('grey', 1),
          title: o != null && !editing
              ? Text(o.name, overflow: TextOverflow.ellipsis)
              : InkWell(
                  key: const ValueKey('space-switcher'),
                  onTap: chooseSpace,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(editing ? 'Edit ${room.name}' : room.name, overflow: TextOverflow.ellipsis)),
                    const RoomIcon(RoomGlyph.down),
                  ]),
                ),
          leading: stack.length > 1 || editing
              ? IconButton(tooltip: 'Step back', onPressed: back, icon: const RoomIcon(RoomGlyph.back))
              : null,
          actions: [
            if (!editing && stack.length == 1) ...widget.roomActions,
            if (terminal != null)
              IconButton(tooltip: 'Close the session', onPressed: closeTerminal, icon: const RoomIcon(RoomGlyph.close))
            else if (!editing)
              IconButton(
                tooltip: 'Edit the room',
                icon: const RoomIcon(RoomGlyph.edit),
                onPressed: () {
                  setState(() {
                    editing = true;
                    stack.removeRange(1, stack.length);
                  });
                  _retarget();
                },
              ),
            if (editing) ...[
              IconButton(
                tooltip: plan ? 'Corner view' : 'Floor plan',
                icon: RoomIcon(plan ? RoomGlyph.corner : RoomGlyph.plan),
                onPressed: () {
                  setState(() => plan = !plan);
                  _retarget();
                },
              ),
              IconButton(tooltip: 'Room size', icon: const RoomIcon(RoomGlyph.ruler), onPressed: editRoomSize),
              IconButton(tooltip: 'Done', icon: const RoomIcon(RoomGlyph.done), onPressed: back),
            ],
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(children: [
            if (widget.roomReadouts case final readouts?)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: (MediaQuery.sizeOf(context).height * .18).clamp(0.0, 144.0)),
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: readouts,
                ),
              ),
            Expanded(child: ClipRect(child: _scene(o, f, problems))),
          ]),
        ),
      ),
    );
  }

  Widget _scene(RoomObject? o, RoomFocus f, List<String> problems) =>
      LayoutBuilder(builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          _dpr = MediaQuery.devicePixelRatioOf(context);
          if (size != _size) {
            _size = size;
            if (!_glide.isAnimating) cam = viewFor(focus);
          }
          final roomLinks = editing ? cables : const <RoomCable>[];
          return Stack(children: [
            Positioned.fill(
              child: Listener(
              onPointerDown: (e) => _finger(e.pointer, e.localPosition),
              onPointerMove: (e) => _finger(e.pointer, e.localPosition),
              onPointerUp: (e) => _finger(e.pointer, null),
              onPointerCancel: (e) => _finger(e.pointer, null),
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && roomLevel) setZoom(_zoom * math.exp(-e.scrollDelta.dy / 500), at: e.localPosition - Offset(_size.width / 2, _size.height / 2));
              },
              child: GestureDetector(
                // Drags start where the finger went down, so a quick drag
                // still moves the thing under it.
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: (d) => _tap(d.localPosition),
                // One finger drags (a thing, or the view); two pinch to zoom
                // (the Listener above), and then the drag stands still.
                onPanStart: (d) => _fingers.length > 1 ? null : _dragStartAt(d.localPosition),
                onPanUpdate: (d) => _fingers.length > 1 ? null : _dragUpdate(d.localPosition, d.delta),
                onPanEnd: (_) => _dragEnd(),
                onDoubleTap: editing && selected != null ? () => editObject(room.object(selected!)!) : null,
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: RoomPage.sceneKey,
                    painter: cam == null
                        ? null
                        : RoomPainter(
                            room: room,
                            cam: cam!,
                            live: live,
                            panels: panels,
                            faceArt: faceArt,
                            cables: roomLinks,
                            focus: editing ? null : f.object,
                            selected: selected,
                            editing: editing,
                            dpr: _dpr,
                            spin: spin,
                            pixel: RoomPainter.pixelFor(size, close: !editing && f.object != null),
                            hits: hits,
                          ),
                  ),
                ),
              ),
              ),
            ),
            if ((starter && !editing && stack.length == 1) || saveError != null)
              Positioned(left: 12, right: 12, top: 8, child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (starter && !editing && stack.length == 1)
                  _StarterNote(onKeep: save, onEdit: () {
                    setState(() => editing = true);
                    _retarget();
                  }),
                if (saveError case final error?)
                  Padding(padding: const EdgeInsets.only(top: 4), child: _Note(error, C.fault)),
              ])),
            // On the right edge, half way down: clear of the notes at the top
            // and the editing tray at the bottom.
            if (roomLevel && cam != null)
              Positioned(
                right: 8,
                top: size.height * 0.36,
                child: _ZoomButtons(
                  zoom: _zoom,
                  onIn: () => setZoom(_zoom * 1.4),
                  onOut: () => setZoom(_zoom / 1.4),
                  onReset: () => setZoom(1),
                ),
              ),
            if (editing)
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: _EditBar(
                  selected: selected == null ? null : room.object(selected!),
                  problems: problems,
                  onAdd: addObject,
                  onMore: browseShapes,
                  onEdit: () => editObject(room.object(selected!)!),
                  onRemove: () => removeObject(room.object(selected!)!),
                  onTurn: () {
                    final s = room.object(selected!)!;
                    setState(() {
                      s.rot = (s.rot + 90) % 360;
                      s.guess = false;
                      settle(room, s);
                    });
                    save();
                  },
                ),
              ),
            if (terminal != null && o != null && f.screen && !_glide.isAnimating && glassRect(o) != null)
              Positioned.fromRect(
                rect: glassRect(o)!,
                child: RemoteTerminal(
                  key: ValueKey('terminal-${terminal!.$1.id}'),
                  target: terminal!.$1,
                  user: terminal!.$2.user,
                  signIn: terminal!.$2.signIn,
                  pins: hostPins,
                  onClosed: (reason) {
                    if (terminal != null) closeTerminal(reason);
                  },
                ),
              )
            else if (!editing && o != null)
              Positioned(left: 12, right: 12, bottom: 12, child: _InfoCard(page: this, object: o, focus: f)),
          ]);
        });
}

class _Note extends StatelessWidget {
  const _Note(this.text, this.colour);
  final String text;
  final Color colour;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: px('grey', 2), border: Border.all(color: colour)),
        child: Text(text, style: TextStyle(color: px('grey', 11), fontSize: 13)),
      );
}

class _StarterNote extends StatelessWidget {
  const _StarterNote({required this.onKeep, required this.onEdit});
  final VoidCallback onKeep, onEdit;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        decoration: const BoxDecoration(color: C.surface, border: panelBorder),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('A first guess at your room. Edit to correct sizes and positions.',
              style: TextStyle(color: C.text, fontSize: 13)),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(spacing: 8, children: [
              TextButton(onPressed: onEdit, child: const Text('Edit')),
              TextButton(onPressed: onKeep, child: const Text('Keep this room')),
            ]),
          ),
        ]),
      );
}

class _EditBar extends StatelessWidget {
  const _EditBar({required this.selected, required this.problems, required this.onAdd, required this.onMore, required this.onEdit, required this.onTurn, required this.onRemove});
  final RoomObject? selected;
  final List<String> problems;
  final ValueChanged<String> onAdd;
  final VoidCallback onMore, onEdit, onTurn, onRemove;
  @override
  Widget build(BuildContext context) {
    final s = selected;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: const BoxDecoration(color: C.surface, border: panelBorder),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        // The tray: tap a thing to put it in the room, then drag it.
        SizedBox(
          height: 40,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  avatar: const Icon(Icons.search, size: 16),
                  label: const Text('More things', style: pixelLabel),
                  shape: const RoundedRectangleBorder(),
                  onPressed: onMore,
                ),
              ),
              for (final k in roomKinds)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    label: Text(kindLabel(k), style: pixelLabel),
                    shape: const RoundedRectangleBorder(),
                    onPressed: () => onAdd(k),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        if (s == null)
          Text('Drag things to move them; near a wall they back onto it. Tap a wall or the floor to change it.',
              style: TextStyle(color: px('grey', 10), fontSize: 13))
        else
          Row(children: [
            Expanded(
              child: Text('${s.name}${s.guess ? ' (guessed)' : ''}\n${roomDimensions(s.w, s.d, s.h)}',
                  style: TextStyle(color: px('grey', 11), fontSize: 13)),
            ),
            IconButton(tooltip: 'Turn', onPressed: onTurn, icon: const Icon(Icons.rotate_90_degrees_cw_outlined)),
            IconButton(tooltip: 'Change', onPressed: onEdit, icon: const Icon(Icons.tune)),
            IconButton(tooltip: 'Remove', onPressed: onRemove, icon: Icon(Icons.delete_outline, color: px('red', 3))),
          ]),
        for (final p in problems.take(3)) Text(p, style: TextStyle(color: px('amber', 3), fontSize: 12)),
      ]),
    );
  }
}

/// Zoom in, out, and back to the whole room.
class _ZoomButtons extends StatelessWidget {
  const _ZoomButtons({required this.zoom, required this.onIn, required this.onOut, required this.onReset});
  final double zoom;
  final VoidCallback onIn, onOut, onReset;

  @override
  Widget build(BuildContext context) {
    Widget b(String tip, IconData icon, VoidCallback? on) => Container(
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(color: px('grey', 2), border: Border.all(color: px('grey', 4))),
          child: IconButton(tooltip: tip, onPressed: on, icon: Icon(icon, size: 20), visualDensity: VisualDensity.compact),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      b('Zoom in', Icons.add, zoom < _RoomZoom.max - 1e-3 ? onIn : null),
      b('Zoom out', Icons.remove, zoom > _RoomZoom.min + 1e-3 ? onOut : null),
      if ((zoom - 1).abs() > 1e-3) b('Whole room', Icons.fit_screen_outlined, onReset),
    ]);
  }
}

abstract final class _RoomZoom {
  static const min = RoomPageState.minZoom, max = RoomPageState.maxZoom;
}

/// What the camera is looking at, in words, with the way in.
class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.page, required this.object, required this.focus});
  final RoomPageState page;
  final RoomObject object;
  final RoomFocus focus;

  @override
  Widget build(BuildContext context) {
    final st = page.st;
    final slot = focus.slot;
    String title;
    String? id;
    if (slot != null) {
      id = slot.observes;
      title = slot.name ?? (id == null ? 'Empty' : st.names[id] ?? id);
    } else if (object.kind == 'monitor') {
      id = object.shows == null ? null : page.live.running([object.shows!, ...?page.room.objectFor(object.shows!)?.ids]);
      title = id == null ? object.name : 'Screen of ${st.names[id] ?? id}';
    } else {
      id = page.live.running(object.ids);
      title = object.name;
    }
    final status = id == null ? null : st.statusOf(id);
    final lines = <String>[
      if (status != null) '${status.title}. ${status.detail}',
      if (object.kind == 'rack' && slot == null)
        '${object.slots.length} in ${object.units ?? '?'}U. Tap a unit to look closer.',
      if (focus.screen && page.remoteNote != null) page.remoteNote!,
      if (focus.screen && page.remoteNote == null && page.remoteFor(object).$2 != null) page.remoteFor(object).$2!,
      if (id == null && object.kind != 'rack') 'Not linked to a device. Link it under Edit.',
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      decoration: const BoxDecoration(color: C.surface, border: panelBorder),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          if (status != null) ...[
            SizedBox.square(dimension: 8, child: ColoredBox(color: C.of(status.level))),
            const SizedBox(width: 8),
          ],
          Expanded(child: Text(title, style: pixelTitle)),
        ]),
        for (final l in lines) Text(l, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: px('grey', 10), fontSize: 13)),
        // Wraps on a phone: Back, Terminal, Desktop and Details don't fit one row.
        SizedBox(
          width: double.infinity,
          child: Wrap(alignment: WrapAlignment.end, children: [
            TextButton(onPressed: page.back, child: const Text('Back')),
            if (focus.screen && page.remoteFor(object).$1 != null)
              TextButton(onPressed: () => page.openTerminal(object), child: const Text('Terminal')),
            if (focus.screen && page.hasDesktop(object))
              TextButton(onPressed: () => page.openDesktop(object), child: const Text('Desktop')),
            if (id != null && (st.reports[id] != null || st.things[id] != null))
              TextButton(onPressed: () => page._openDetails(id), child: const Text('Details')),
          ]),
        ),
      ]),
    );
  }
}
