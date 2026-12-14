import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../desk/desk.dart';
import '../device_page.dart';
import '../gpu/gpu_mesh.dart';
import '../gpu/gpu_painter.dart';
import '../gpu/gpu_room.dart';
import '../remote/open.dart';
import '../remote/session.dart';
import '../remote/terminal.dart';
import '../state.dart';
import '../theme.dart';
import 'editor.dart';
import 'finish_picker.dart';
import 'indicators.dart';
import 'inventory_sort.dart';
import 'panel_art.dart';
import 'palette.dart';
import 'pixels.dart';
import 'room_icon.dart';
import 'scene.dart';
import 'shapes.dart';
import 'acks.dart';
import 'cable_sheet.dart';
import 'up_close.dart';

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
      staleFor: (id) {
        final s = st.statusOf(id);
        return s == null || s.fresh ? null : s.age;
      },
      restarts: (id) => _restarts(st, id),
      notes: (id) => _notes(st, id),
      arrived: (id) => _arrived(st, id),
      latency: () => linkOf(st.reports[st.host.id], (id) => st.statusOf(id)?.fresh == true),
      seen: (id, level) => Acks.levelSeen(st.folder.exists ? st.folder.root : null, id, level),
    );

/// How quick [r]'s links to the devices that are up ([up]) are: the
/// middle ping (or TCP handshake) in ms, and how many of them answered
/// nothing. Null with no peers to say.
({double? ms, int lost})? linkOf(Report? r, bool Function(String id) up) {
  if (r == null) return null;
  final times = <double>[];
  var lost = 0, any = false;
  for (final MapEntry(:key, :value) in r.peers.entries) {
    if (!up(key)) continue;
    any = true;
    if ((value.pingMs ?? value.tcpMs) case final ms?) {
      times.add(ms.toDouble());
    } else if (value.unreachable) {
      lost++;
    }
  }
  if (!any) return null;
  times.sort();
  return (ms: times.isEmpty ? null : times[times.length ~/ 2], lost: lost);
}

/// When each device's newest readings were seen arrive, by the time in
/// them: the first look only learns it (no capsule for what was already
/// there when the room opened).
final _seen = <String, (DateTime, DateTime?)>{};
Duration? _arrived(AppState st, String id) {
  final t = (st.reports[id] ?? st.things[id]?.report)?.time;
  if (t == null) return null;
  final was = _seen[id];
  if (was == null) {
    _seen[id] = (t, null);
    return null;
  }
  if (was.$1 != t) _seen[id] = (t, DateTime.now());
  final at = _seen[id]!.$2;
  return at == null ? null : DateTime.now().difference(at);
}

/// What alerts said about each device in the last [_noteFor], newest
/// first, read from the rules' firing logs at most once a minute (the
/// painter asks every frame).
const _noteFor = Duration(hours: 6);
(DateTime, Map<String, List<String>>)? _noteCache;
List<String> _notes(AppState st, String id) {
  final now = DateTime.now();
  final hit = _noteCache;
  if (hit != null && now.difference(hit.$1) < const Duration(minutes: 1)) return hit.$2[id] ?? const [];
  final by = <String, List<(num, String)>>{};
  if (st.folder.exists) {
    try {
      final dir = Directory(RuleSet.dir(st.folder.root));
      for (final d in dir.existsSync() ? dir.listSync().whereType<Directory>() : const <Directory>[]) {
        final rule = d.uri.pathSegments.where((x) => x.isNotEmpty).last;
        for (final line in firedLines(st.folder.root, rule)) {
          final t = line['t'], subject = line['subject'];
          if (t is! num || subject is! String) continue;
          // Seen to with "Got it": put away.
          if (Acks.noteSeen(st.folder.root, subject, t)) continue;
          if (now.difference(DateTime.fromMillisecondsSinceEpoch((t * 1000).round())) > _noteFor) continue;
          final words = line['notify'] ?? line['why'] ?? line['name'];
          final ago = now.difference(DateTime.fromMillisecondsSinceEpoch((t * 1000).round()));
          final when = ago.inMinutes < 60 ? '${ago.inMinutes} min ago' : '${ago.inHours} h ago';
          if (words is String) (by[subject] ??= []).add((t, '$words ($when)'));
        }
      }
    } catch (_) {
      // A half-synced log: no notes this minute.
    }
  }
  final out = {
    for (final MapEntry(:key, :value) in by.entries) key: [for (final (_, w) in (value..sort((a, b) => b.$1.compareTo(a.$1)))) w],
  };
  _noteCache = (now, out);
  return out[id] ?? const [];
}

/// A container's `ct.restarts` pattern, read at most once a minute (the
/// painter asks every frame; the file changes every 6 hours).
final _restartCache = <String, (DateTime, double?)>{};
double? _restarts(AppState st, String id) {
  if (!id.startsWith('ctr-')) return null;
  final now = DateTime.now();
  final hit = _restartCache[id];
  if (hit != null && now.difference(hit.$1) < const Duration(minutes: 1)) return hit.$2;
  final v = readPatterns(st.dirOf(id))?.patterns.where((p) => p.key == 'ct.restarts').firstOrNull?.value;
  _restartCache[id] = (now, v);
  return v;
}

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
  const RoomPage(this.state, {super.key, this.initial, this.roomActions = const [], this.roomReadouts, this.onSettings, this.onNetwork, this.bootToDesk = false});
  final AppState state;

  /// Setup and the devices map, opened from the monitor's desktop.
  final VoidCallback? onSettings, onNetwork;

  /// Opens on the main monitor's desktop, already zoomed in (Wilson
  /// 2026-12-12: the app "should open to the desktop", and going to the
  /// room "will just zoom out").
  final bool bootToDesk;

  /// A room to show instead of the saved one (tests, previews).
  final Room? initial;
  final List<Widget> roomActions;
  final Widget? roomReadouts;

  /// The scene's paint widget, for tests and screenshots.
  static const sceneKey = ValueKey('room-scene');

  @override
  State<RoomPage> createState() => RoomPageState();
}

class RoomPageState extends State<RoomPage> with TickerProviderStateMixin, WidgetsBindingObserver {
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

  /// Standing inside a closed space (the music store), first person:
  /// where, which way and how far down the person is looking.
  double _walkA = 0, _walkB = 0, _walkYaw = 270, _walkPitch = 6;

  /// True while walking around inside a closed space (not editing).
  bool get inside => room.closed && !editing;

  /// Stands at ([a], [b]) looking along [yaw] / [pitch] (tests).
  @visibleForTesting
  void setStandingForTest({required double a, required double b, required double yaw, double pitch = 6}) {
    setState(() {
      stack.removeRange(1, stack.length);
      _walkA = a;
      _walkB = b;
      _walkYaw = yaw;
      _walkPitch = pitch;
      cam = viewFor(focus);
    });
  }

  /// Stands at the entrance of a closed space, looking in.
  void _enter() {
    _walkA = room.left / 2;
    _walkB = room.right - 900;
    _walkYaw = 270;
    _walkPitch = 6;
  }

  /// Zoom on the whole-room views (1 = everything fits), and how far the
  /// view has been slid along the floor (mm) while zoomed in. Pinch, the
  /// mouse wheel or the +/- buttons (Wilson 2026-12-01: "no way to zoom").
  double _zoom = 1;
  (double, double) _pan = (0, 0);
  double _zoomStart = 1;
  static const minZoom = 0.5, maxZoom = 6.0;

  /// How far the corner view turns either way: two fingers twisting, or
  /// the right mouse button (Wilson 2026-12-06: "It locks my camera so
  /// much"); one finger slides the view instead.
  static const maxOrbit = 30.0;

  /// A slide of the view kept over the room, so it can't be lost.
  (double, double) _panInside(double a, double b) {
    final t = roomViewpoint(room, _size.width, _size.height, yaw: RoomCamera.cornerYaw + _orbit).target;
    return ((t.$1 + a).clamp(0.0, room.left) - t.$1, (t.$2 + b).clamp(0.0, room.right) - t.$2);
  }

  /// How far the corner view is tilted from its usual angle, degrees (up
  /// is more from above): two fingers dragged up or down together, or the
  /// right mouse button dragged up or down (Wilson 2026-12-07: "I want to
  /// be able to tilt the 2.5D camera up or down").
  double _tilt = 0;
  static const minTilt = -17.0, maxTilt = 33.0;

  void _tiltBy(double degrees) {
    if (!roomLevel || plan || inside || _glide.isAnimating || stack.length != 1) return;
    setState(() {
      _tilt = (_tilt + degrees).clamp(minTilt, maxTilt);
      cam = viewFor(focus);
    });
  }

  /// Turns the corner view by [degrees].
  void _turn(double degrees) {
    if (!roomLevel || plan || inside || _glide.isAnimating || stack.length != 1) return;
    setState(() {
      _orbit = (_orbit + degrees).clamp(-maxOrbit, maxOrbit);
      cam = viewFor(focus);
    });
  }

  RoomCamera _zoomed(RoomCamera v) =>
      RoomCamera(target: (v.target.$1 + _pan.$1, v.target.$2 + _pan.$2, v.target.$3), yaw: v.yaw, pitch: v.pitch, zoom: v.zoom * _zoom);

  /// Zooms to [z], keeping the room under [at] (screen px from the centre)
  /// where it is.
  void setZoom(double z, {Offset at = Offset.zero}) {
    final c = cam;
    if (c == null || _glide.isAnimating || inside) return;
    final nz = z.clamp(minZoom, maxZoom);
    if ((nz - _zoom).abs() < 1e-4) return;
    final k = 1 - _zoom / nz;
    final (da, db) = floorDelta(c, at.dx * k, at.dy * k);
    setState(() {
      _zoom = nz;
      _pan = _panInside(_pan.$1 - da, _pan.$2 - db);
      cam = viewFor(focus);
    });
  }

  final _paletteKey = GlobalKey();
  final _sceneBox = GlobalKey();

  /// A thing from the room is over the palette.
  bool _overPalette = false;

  bool _overPaletteAt(Offset global) {
    final box = _paletteKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).inflate(8).contains(global);
  }

  /// The thing under the mouse pointer, named while it is there.
  String? _hover;

  void _hoverAt(Offset p) {
    final c = cam;
    if (c == null || _glide.isAnimating) return;
    final id = pick(room, c, p.dx - _size.width / 2, p.dy - _size.height / 2)?.id;
    if (id != _hover) setState(() => _hover = id);
  }

  /// The thing being dragged in from the palette, while it is over the room.
  String? _incoming;

  /// A picture from the palette over the room at [global]: the thing is in
  /// the room already, under the finger, standing where it would land.
  void _incomingMove(ShapeDef def, Offset global) {
    final c = cam;
    final box = context.findRenderObject() as RenderBox?;
    final scene = _sceneBox.currentContext?.findRenderObject() as RenderBox?;
    if (c == null || box == null || scene == null) return;
    RoomPalette.overRoom.value = true;
    final local = scene.globalToLocal(global);
    final (a, b) = floorAt(c, local.dx - _size.width / 2, local.dy - _size.height / 2);
    setState(() {
      var o = _incoming == null ? null : room.object(_incoming!);
      if (o == null) {
        o = _newFrom(def, a, b);
        room.objects.add(o);
        _incoming = o.id;
        selected = o.id;
      }
      o.on = null;
      moveClear(room, o, (a / 10).roundToDouble() * 10, (b / 10).roundToDouble() * 10);
      landOn(room, o);
    });
  }

  void _incomingLeave() {
    RoomPalette.overRoom.value = false;
    if (_incoming == null) return;
    setState(() {
      room.objects.removeWhere((x) => x.id == _incoming);
      if (selected == _incoming) selected = null;
      _incoming = null;
    });
  }

  void _incomingDrop() {
    RoomPalette.overRoom.value = false;
    final o = _incoming == null ? null : room.object(_incoming!);
    _incoming = null;
    if (o == null) return;
    final d = o.shape == null ? null : catalog.library.shapes[o.shape];
    if (d != null) RoomPalette.used(d);
    setState(() {
      settle(room, o);
      if (collisions(room, o).isNotEmpty) _clearSpot(o);
      snapToNeighbours(room, o);
      o.guess = false;
      selected = o.id;
    });
    _loadPanels();
    save();
  }

  /// A new object for [def] at (a, b), at the shape's own size.
  RoomObject _newFrom(ShapeDef def, double a, double b) => RoomObject(
        id: roomObjectId(room, def.id),
        kind: def.kind,
        name: def.name,
        a: a,
        b: b,
        w: def.size.$1,
        d: def.size.$2,
        h: def.size.$3,
        shape: def.id == def.kind ? null : def.id,
        units: def.kind == 'rack' ? rackModelUnits(def) : null,
      );

  /// Moves [o] to the nearest free spot of floor, looking outward from
  /// where it is in rings of 100 mm.
  void _clearSpot(RoomObject o) {
    final (a0, b0) = (o.a, o.b);
    for (var r = 100.0; r < 4000; r += 100) {
      for (var k = 0; k < 16; k++) {
        final t = k * math.pi / 8;
        o.a = (a0 + r * math.cos(t)).clamp(o.w / 2, math.max(o.w / 2, room.left - o.w / 2));
        o.b = (b0 + r * math.sin(t)).clamp(o.d / 2, math.max(o.d / 2, room.right - o.d / 2));
        if (collisions(room, o).isEmpty) return;
      }
    }
    o.a = a0;
    o.b = b0;
  }

  /// Fingers on the glass, for pinching.
  final _fingers = <int, Offset>{};
  double? _pinchFrom;
  double _twistFrom = 0, _orbitFrom = 0;
  Offset? _midFrom;
  double _tiltFrom = 0;

  void _finger(int id, Offset? at) {
    if (at == null) {
      _fingers.remove(id);
    } else {
      _fingers[id] = at;
    }
    if (_fingers.length < 2) {
      _pinchFrom = null;
      _midFrom = null;
      if (_twistThing != null) {
        _twistThing = null;
        save();
      }
      return;
    }
    final [a, b, ...] = _fingers.values.toList();
    final dist = (a - b).distance;
    if (_pinchFrom == null) {
      // A second finger: whatever the first was dragging stays put.
      _pinchFrom = dist;
      _zoomStart = _zoom;
      _twistFrom = (b - a).direction;
      _orbitFrom = _orbit;
      _midFrom = (a + b) / 2;
      _tiltFrom = _tilt;
      final o = _dragging == null ? null : room.object(_dragging!);
      _twistThing = null;
      if (o != null && editing && !hangs(o)) {
        // Holding a thing, the second finger turns it (Wilson 2026-12-07:
        // "I need much more granular rotation").
        _twistThing = (o.id, o.rot);
      } else if (o != null) {
        setState(() => moveClear(room, o, _objStart.$1, _objStart.$2));
      }
      _dragging = null;
      return;
    }
    if (_twistThing case (final id, final rot0)?) {
      final o = room.object(id);
      if (o == null) return;
      var twist = (b - a).direction - _twistFrom;
      if (twist > math.pi) twist -= 2 * math.pi;
      if (twist < -math.pi) twist += 2 * math.pi;
      // 5 degree steps, catching on the eighths.
      var to = ((rot0 + twist * 180 / math.pi) / 5).roundToDouble() * 5;
      final eighth = (to / 45).roundToDouble() * 45;
      if ((to - eighth).abs() <= 5) to = eighth;
      turnTo(o, to);
      return;
    }
    if (roomLevel && _pinchFrom! > 1) setZoom(_zoomStart * dist / _pinchFrom!, at: (a + b) / 2 - Offset(_size.width / 2, _size.height / 2));
    // Twisting two fingers turns the corner view.
    var twist = (b - a).direction - _twistFrom;
    if (twist > math.pi) twist -= 2 * math.pi;
    if (twist < -math.pi) twist += 2 * math.pi;
    if (twist.abs() > 0.05) _turn(_orbitFrom - twist * 180 / math.pi - _orbit);
    // Both fingers moving up or down together, not apart: tilt.
    if (_midFrom case final m0? when (dist / _pinchFrom! - 1).abs() < 0.15) {
      final dy = ((a + b) / 2 - m0).dy;
      if (dy.abs() > 8) _tiltBy(_tiltFrom + dy * 0.2 - _tilt);
    }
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
    _waitingForDesk = widget.bootToDesk && !review;
    if (_waitingForDesk) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _bootDesk());
    } else {
      _startScene();
    }
  }

  // A cold launch goes straight to the desktop. Do not draw the room,
  // upload textures or start animation timers behind that opaque route.
  bool _waitingForDesk = false;
  bool _bootStore = false;
  late final _shapes = loadShapes(st.folder.exists ? st.folder.root : null, st.host.id);

  void _startScene() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _spinWhenNeeded());
    Textures.loadFor(room.floor, room.wallLeft, room.wallRight).then((_) {
      if (mounted) setState(() {});
    });
    // The GPU draws the room where this device can (CPU otherwise).
    GpuRoomRenderer.load().then((r) {
      _logGpuOnce(r == null ? 'off, the CPU draws the room (${GpuRoomRenderer.whyNot ?? 'unknown'})' : 'on');
      if (!mounted || r == null) return;
      r.onDrop = (what) => st.host.log('GPU room: turned off $what');
      r.onNote = (note) {
        try {
          st.host.log('GPU room: $note');
        } catch (_) {} // a test's stand-in host may not log
      };
      if (review) {
        r.probe().then((p) => debugPrint('GPU room: self-test: $p'),
            onError: (Object e) => debugPrint('GPU room: self-test failed: $e'));
      }
      r.onReady = () {
        if (mounted) setState(() {});
      };
      setState(() => _gpu = r);
    });
    if (review) _review();
    _shapes.then((c) {
      if (!mounted) return;
      setState(() => catalog = c);
      _loadPanels();
    });
  }

  /// Says once per run whether the GPU draws the room, so a slow room can
  /// be told apart in the device log without asking (CPU path ~10x slower).
  static bool _gpuLogged = false;
  void _logGpuOnce(String how) {
    if (_gpuLogged) return;
    _gpuLogged = true;
    try {
      st.host.log('GPU room: $how');
    } catch (_) {} // a test's stand-in host may not log

  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _spinTimer?.cancel();
    st.removeListener(_changed);
    _glide.dispose();
    _walker.dispose();
    _noticeTimer?.cancel();
    _gpu?.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted || _waitingForDesk) return;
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
    final want = !_waitingForDesk && _onScreen && mounted && !editing && (alertsIn(room, live).isNotEmpty || signsIn(room, live).any((s) => s.moves));
    if (want && _spinTimer == null) {
      _spinTimer = Timer.periodic(const Duration(milliseconds: 125), (_) {
        if (!mounted) return;
        // Nothing to turn while the desktop (or any page) covers the room:
        // each tick redraws the whole room.
        if (ModalRoute.of(context)?.isCurrent == false) return;
        setState(() => spin = (spin + 0.05) % 1);
      });
    } else if (!want && _spinTimer != null) {
      _spinTimer!.cancel();
      _spinTimer = null;
    }
  }

  /// Products in the shared folder (model/products), whose offers are the
  /// prices on the tags.
  Map<String, Product> products = {};

  /// What each could-buy thing's tag says: the price, and its shop and age
  /// or "no price yet".
  Map<String, (String, String)> get priceTags {
    final now = DateTime.now().toUtc();
    return {
      for (final o in room.objects)
        if (o.ownership == 'buy')
          o.id: switch (PriceTag.of(o.product == null ? null : products[o.product])) {
            final t when t.price == null => ('?', 'NO PRICE YET'),
            final t => (t.label, '${t.shop!.toUpperCase()} ${(t.age(now) ?? '').toUpperCase()}'.trim()),
          },
    };
  }

  /// The card's line about a could-buy thing's price: where it came from
  /// and when, or that there is none yet.
  String priceLine(RoomObject o) {
    final t = PriceTag.of(o.product == null ? null : products[o.product]);
    if (t.price == null) return 'Could buy. No price yet: the tag fills in when Amazon, eBay or Walmart has one.';
    final age = t.age(DateTime.now().toUtc());
    final how = t.source == 'entered' ? 'entered by hand' : 'fetched';
    return 'Could buy. ${t.label} at ${t.shop}${age == null ? '' : ', seen ${age == 'today' ? 'today' : '$age ago'}'} ($how).';
  }

  /// Carries [o] home (Wilson 2026-12-03: take items home to the room):
  /// it leaves the store (its spot on the shelf or floor is empty), stands
  /// in the main room on a clear bit of floor near the middle, still
  /// wearing its price tag, and the view goes home and walks up to it, so
  /// you see where it went. The note offers to put it back.
  void takeHome(RoomObject o) {
    final s = store;
    final home = spaces().where((r) => r.walled && !r.closed).firstOrNull;
    if (s == null || home == null) {
      setState(() => saveError = 'No room of yours to take it to yet.');
      return;
    }
    final shop = room;
    final j = o.toJson()
      ..['id'] = roomObjectId(home, o.shape ?? o.kind)
      ..['at'] = [home.left / 2, home.right / 2]
      ..remove('on')
      ..remove('z');
    final c = RoomObject.fromJson(j)!..z = 0;
    home.objects.add(c);
    // A clear spot: rings out from the middle until it touches nothing.
    final (a0, b0) = (c.a, c.b);
    var clear = collisions(home, c).isEmpty;
    for (var r = 200.0; r <= 3000 && !clear; r += 200) {
      for (var k = 0; k < 12 && !clear; k++) {
        final t = k * math.pi / 6;
        c.a = (a0 + math.cos(t) * r).clamp(c.w / 2, home.left - c.w / 2);
        c.b = (b0 + math.sin(t) * r).clamp(c.d / 2, home.right - c.d / 2);
        clear = collisions(home, c).isEmpty;
      }
    }
    settle(home, c, reach: 0);
    // Off the store's shelf, and anything standing on it with it.
    final carried = {o.id, for (final x in shop.objects) if (x.on == o.id) x.id};
    final left = [for (final x in shop.objects) if (carried.contains(x.id)) x];
    shop.objects.removeWhere((x) => carried.contains(x.id));
    try {
      s.put(shop);
      final saved = s.put(home);
      switchTo(saved);
      final placed = saved.object(c.id);
      if (placed != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && cam != null) glideTo(RoomFocus.object(placed.id));
        });
      }
      _notify('${o.name} is home now, price tag and all.', undo: () {
        // Back on its shelf in the store, and out of the room.
        final shopNow = s.get(shop.id) ?? shop;
        shopNow.objects.addAll(left);
        s.put(shopNow);
        final homeNow = s.get(home.id) ?? saved;
        homeNow.objects.removeWhere((x) => x.id == c.id);
        switchTo(s.put(homeNow));
      });
      setState(() => saveError = null);
    } catch (e) {
      setState(() => saveError = 'Could not carry it home: $e');
    }
  }

  /// Marks [o] as his: the tag comes off.
  /// Puts a price typed in by hand on [o]'s tag (and on every thing in
  /// the store of the same product): [price] dollars at [shop], seen now.
  /// Written to the shared product file, so every device's tag shows it.
  void setPrice(RoomObject o, String shop, double price, {String? url}) {
    final id = o.product;
    if (id == null || !st.folder.exists) return;
    try {
      final ps = ProductStore(st.folder.root, st.host.id);
      final p = ps.get(id) ?? products[id] ?? Product(id: id, name: o.name);
      enterPrice(p, shop, price, url: url, now: DateTime.now());
      final saved = ps.put(p);
      setState(() {
        products = {...products, id: saved};
        saveError = null;
      });
      final t = PriceTag.of(saved);
      _notify('${o.name}: ${t.label} at ${t.shop} on its tag.');
    } catch (e) {
      setState(() => saveError = 'Could not save the price: $e');
    }
  }

  /// Asks for a price for [o]: open the thing on Amazon, eBay or Walmart,
  /// then type what it costs there.
  Future<void> askPrice(RoomObject o) async {
    final p = o.product == null ? null : products[o.product];
    final query = shopQuery(p, o.name);
    final t = PriceTag.of(p);
    var shop = t.shop?.toLowerCase() ?? 'amazon';
    final amount = TextEditingController(text: t.price == null ? '' : t.price!.toStringAsFixed(2));
    final picked = await showDialog<(String, double)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) {
          double? value() {
            final v = double.tryParse(amount.text.replaceAll(RegExp(r'[\$,\s]'), ''));
            return v != null && v > 0 ? v : null;
          }

          return AlertDialog(
            title: Text('Price of ${o.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Look it up, then type what it costs there.', style: TextStyle(color: px('grey', 10), fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final e in approvedShops.entries)
                    PxButton(e.value, key: ValueKey('shop-${e.key}'), on: shop == e.key, onPressed: () {
                      set(() => shop = e.key);
                      launchUrl(shopSearch(e.key, query), mode: LaunchMode.externalApplication).catchError((_) => false);
                    }),
                ]),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('price-amount'),
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'Price at ${approvedShops[shop]} (\$)'),
                  onChanged: (_) => set(() {}),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
              TextButton(
                key: const ValueKey('price-save'),
                onPressed: value() == null ? null : () => Navigator.of(context).pop((shop, value()!)),
                child: const Text('Put it on the tag'),
              ),
            ],
          );
        },
      ),
    );
    if (picked != null && mounted) setPrice(o, picked.$1, picked.$2);
  }

  void markOwned(RoomObject o) {
    setState(() => o.own = 'owned');
    save();
  }

  /// The main corner room first, then closed spaces (the store), then
  /// open project areas.
  static int _spaceOrder(Room r) => r.closed ? 1 : (r.walled ? 0 : 2);

  void _load() {
    store = st.folder.exists ? RoomStore(st.folder.root, st.host.id) : null;
    try {
      products = st.folder.exists ? {for (final p in ProductStore(st.folder.root, st.host.id).list()) p.id: p} : {};
    } catch (_) {
      products = {};
    }
    // The corner room first: it is the main room; project areas after.
    final saved = widget.initial ?? (store?.list()?..sort((a, b) => _spaceOrder(a).compareTo(_spaceOrder(b))))?.firstOrNull;
    if (saved != null) {
      room = saved;
      starter = false;
      // Things the app placed by guess, saved before the editor kept
      // things apart, are moved out of each other (and saved that way).
      if (widget.initial == null) {
        // Then it comes to rest (OBJECT-RULES): nothing floating, off the
        // edge of what it stands on, or inside something; again only the
        // app's own guesses move.
        // Anything an older app let behind a wall comes back in first.
        final inside = bringInside(room).isNotEmpty;
        final untangled = untangleGuesses(room) || inside;
        final settled = settleRoom(room, only: (o) => o.guess);
        if (untangled || settled.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => save(record: false));
      }
    } else {
      room = starterRoom(st.reports, st.things, panels: _panelNames());
      starter = true;
    }
    _history();
    if (!widget.bootToDesk || review) _loadPanels();
  }

  // ---- undo ----

  /// The room as it was before each change, newest last, and the changes
  /// undone (Wilson 2026-12-07: "Undo also does nothing").
  final _undo = <String>[], _redo = <String>[];
  String _was = '';

  /// What the room holds, without the save's own bookkeeping.
  String _snapshot() => jsonEncode({...room.toJson()}..removeWhere((k, _) => k == 'rev' || k == 't' || k == 'by'));

  /// Starts a fresh history from the room as it is now.
  void _history() {
    _undo.clear();
    _redo.clear();
    _was = _snapshot();
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() => _step(_undo, _redo);
  void redo() => _step(_redo, _undo);

  void _step(List<String> from, List<String> to) {
    if (from.isEmpty) return;
    _toPlace = null;
    _closeNotice();
    final now = _snapshot();
    final back = Room.fromJson(jsonDecode(from.removeLast()));
    if (back == null) return;
    to.add(now);
    back
      ..shapes = room.shapes
      ..rev = room.rev
      ..by = room.by
      ..time = room.time;
    setState(() {
      room = back;
      if (selected != null && room.object(selected!) == null) selected = null;
      _slotDrag = null;
      _dragging = null;
      _rackTarget = null;
    });
    save(record: false);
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
          : roomViewpoint(room, w, h, yaw: RoomCamera.cornerYaw + _orbit, pitch: 40 + _tilt, whole: true));
    }
    final o = f.object == null ? null : room.object(f.object!);
    if (room.closed) {
      final focal = firstPersonFocal(w, h);
      if (o == null) return RoomCamera.eye(eye: (_walkA, _walkB, eyeHeight), yaw: _walkYaw, pitch: _walkPitch, focal: focal);
      final s = standBefore(room, o, w, h);
      return RoomCamera.eye(eye: (s.a, s.b, s.eye), yaw: s.yaw, pitch: s.pitch, focal: focal);
    }
    if (o == null) return _zoomed(roomViewpoint(room, w, h, yaw: RoomCamera.cornerYaw + _orbit, pitch: RoomCamera.roomPitch + _tilt));
    if (f.screen) return screenViewpoint(room, o, w, h);
    // The up-close card covers the bottom of the screen: what is looked
    // at goes above it (the UPS at U1 of a rack sat under the card).
    final below = _cardHeight ?? (h * 0.2).clamp(90.0, 200.0);
    if (f.slot != null) return _crisp(slotViewpoint(room, o, f.slot!, w, h, below: below));
    final v = objectViewpoint(room, o, w, h, below: below);
    return o.kind == 'rack' ? _crisp(v) : v;
  }

  /// At a rack, panel pixels land on whole screen pixels.
  RoomCamera _crisp(RoomCamera v) => v.pitch == 0 ? v.withZoom(crispZoom(v.zoom, _dpr, upTo: 1.18)) : v;

  void glideTo(RoomFocus f, {bool push = true}) {
    setState(() {
      crate = null;
      if (push) stack.add(f);
      _from = cam ?? viewFor(f);
      _to = viewFor(f);
    });
    _glide.forward(from: 0);
  }

  /// Cables between things, from the device files' declared links.
  List<RoomCable> get cables => roomCables(room, [...st.reports.values, for (final t in st.things.values) t.report]);

  // ---- remote screen (docs/REMOTE-SCREEN.md) ----

  /// The container whose crate was tapped on the poster in focus: the
  /// up-close readout speaks for it instead of the poster's computer.
  String? crate;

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

  /// The computer behind [monitor] as a retro desktop, full screen (Wilson
  /// 2026-12-11: the monitor opens "a mock desktop" instead of a direct
  /// SSH session, and "going through the computer should be the main
  /// interface for the app": places, the store and settings are on it).
  /// The monitor the desktop boots on: the one showing this device, else
  /// one showing any computer, else any monitor.
  RoomObject? get mainMonitor {
    final mons = room.objects.where((o) => o.kind == 'monitor').toList();
    bool mine(RoomObject o) => o.shows != null && live.running([o.shows!, ...?room.objectFor(o.shows!)?.ids]) == st.host.id;
    return mons.where(mine).firstOrNull ?? mons.where((o) => o.shows != null).firstOrNull ?? mons.firstOrNull;
  }

  /// At launch: straight onto the main monitor's screen, its desktop
  /// already up full screen, with no camera move to see.
  Future<void> _bootDesk() async {
    if (!mounted) return;
    final m = room.closed ? null : mainMonitor;
    if (m != null) {
      setState(() {
        stack
          ..removeRange(1, stack.length)
          ..add(RoomFocus.screen(m.id));
        cam = viewFor(focus);
      });
    }
    try {
      await openComputer(m, boot: true);
    } finally {
      if (mounted && _bootStore) {
        // A new store is persisted on first entry. Stock it only after
        // the bundled instruments are available.
        final loaded = await _shapes;
        if (mounted) {
          catalog = loaded;
          openStore();
        }
      }
      if (mounted) {
        setState(() => _waitingForDesk = false);
        _startScene();
      }
    }
  }

  /// Back from the desktop to the room: the desktop has shrunk into the
  /// glass; the camera keeps pulling back to the whole room, one move.
  void _zoomOutToRoom() {
    if (!mounted || stack.length <= 1) return;
    stack.removeRange(1, stack.length);
    glideTo(stack.last, push: false);
  }

  Future<void> openComputer(RoomObject? monitor, {bool boot = false}) async {
    if (monitor == null) {
      await openDesk(context, DeskHost(computer: st.host.name, stateDir: st.host.stateDir, folder: st.host.folder, device: st.host.name, openSettings: widget.onSettings, openNetwork: widget.onNetwork, places: _deskPlaces(), goTo: _deskGo), instant: boot);
      return;
    }
    final (t, why) = remoteFor(monitor);
    final id = monitor.shows == null ? null : live.running([monitor.shows!, ...?room.objectFor(monitor.shows!)?.ids]);
    final r = id == null ? null : st.reports[id];
    final names = {for (final x in st.reports.values) x.id: x.name};
    final g = boot ? null : glassRect(monitor);
    await openDesk(
      context,
      DeskHost(
        computer: r?.name ?? monitor.name,
        report: r,
        readouts: r == null ? const [] : readoutsOf(r, names),
        level: r == null ? null : st.statusOf(r.id)?.level,
        target: t,
        noRemote: why,
        keys: remoteKeys,
        pins: hostPins,
        phone: st.host.kind == 'android',
        places: _deskPlaces(),
        goTo: _deskGo,
        openSettings: widget.onSettings,
        openNetwork: widget.onNetwork,
        hasRemoteDesktop: hasDesktop(monitor),
        openRemoteDesktop: () => openDesktop(monitor),
        stateDir: st.host.stateDir,
        log: st.host.log,
        folder: st.host.folder,
        device: st.host.name,
      ),
      from: g,
      instant: boot,
    );
    // Shut Down, Esc or the Room icon: zoom on out to the room.
    if (mounted && !_travelled) _zoomOutToRoom();
    _travelled = false;
  }

  bool _travelled = false;

  List<DeskPlace> _deskPlaces() {
    final rooms = spaces();
    // The starter room isn't saved yet, but it is still a place to go.
    if (!room.closed && !rooms.any((x) => x.id == room.id)) rooms.insert(0, room);
    return [
      for (final x in rooms) DeskPlace(x.id, x.name.isEmpty ? x.id : x.name, icon: x.id == storeId ? DeskIcon.store : DeskIcon.room, here: x.id == room.id),
      if (!rooms.any((x) => x.id == storeId)) const DeskPlace(storeId, 'Music store', icon: DeskIcon.store),
    ];
  }

  void _deskGo(DeskPlace p) {
    final here = p.id == room.id;
    _travelled = !here;
    Navigator.of(context).pop();
    if (here) return; // the room you are in: zoom out to it
    if (p.id == storeId) {
      if (_waitingForDesk) {
        setState(() => _bootStore = true);
      } else {
        openStore();
      }
    } else {
      final to = spaces().where((x) => x.id == p.id).firstOrNull;
      if (to != null) switchTo(to);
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
      RoomPalette.full.value = false;
      setState(() => editing = false);
      _retarget();
      return true;
    }
    if (stack.length <= 1) return false;
    stack.removeLast();
    glideTo(stack.last, push: false);
    return true;
  }

  /// The room as drawn: up close, without what stands between the camera
  /// and the thing looked at (a chair in front of a rack hid its gear).
  Room get drawn {
    final id = focus.object;
    if (editing || room.closed || id == null) return room;
    final o = room.object(id);
    if (o == null) return room;
    final key = '$id|${identityHashCode(room)}|${room.objects.length}|${o.a},${o.b},${o.rot}';
    if (_drawnKey != key) {
      final hide = inFrontOf(room, o);
      _drawnRoom = hide.isEmpty ? room : cutaway(room, hide);
      _drawnKey = key;
    }
    return _drawnRoom!;
  }

  String? _drawnKey;
  Room? _drawnRoom;

  /// The up-close card's height with its margin, as last laid out.
  double? _cardHeight;
  final _cardKey = GlobalKey();

  /// After a frame: when the card came out a different height than the
  /// view left room for, the view moves so what is looked at clears it.
  void _measureCard() {
    if (!mounted) return;
    final box = _cardKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final height = box.size.height + 24;
    if ((height - (_cardHeight ?? 0)).abs() <= 12) return;
    _cardHeight = height;
    if (editing || room.closed || focus.object == null || focus.screen) return;
    // Mid-glide, it just ends there instead; at rest, it glides over.
    if (_glide.isAnimating) {
      _to = viewFor(focus);
    } else {
      setState(_retarget);
    }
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

  /// Built with --dart-define=ROOM_REVIEW=true (the CI emulator check):
  /// shows the room, then the store from its review views, logging
  /// 'REVIEW shot N name' as each is on screen for the screenshot script.
  static const review = bool.fromEnvironment('ROOM_REVIEW');

  Future<void> _review() async {
    Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    for (var i = 0; i < 40 && _gpu == null; i++) {
      await wait(500);
    }
    await wait(6000);
    var n = 0;
    Future<void> shot(String name) async {
      if (!mounted) return;
      setState(() {});
      await wait(2500);
      final g = _gpu;
      debugPrint('REVIEW shot ${n++} $name gpu=${onGpu ? 'on' : 'off'} '
          'triangles=${g?.mesh?.triangles} dropped=${g?.dropped.join('; ') ?? 'no renderer'}');
      await wait(3000);
    }

    await shot('app-room');
    if (!mounted) return;
    openStore();
    await wait(4000);
    for (final (name, eye, yaw, pitch) in storeViews(room)) {
      if (!mounted) return;
      setStandingForTest(a: eye.$1, b: eye.$2, yaw: yaw, pitch: pitch);
      await shot('app-store-$name');
    }
    debugPrint('REVIEW shots done');
  }

  /// The GPU renderer (lib/src/gpu), or null where this device draws on
  /// the CPU. Arranging is drawn by it too (cables and the floor grid as
  /// loose faces, the outlines over it).
  GpuRoomRenderer? _gpu;

  /// True while the GPU draws the room.
  bool get onGpu => _gpu != null && !_gpu!.failed;

  /// While arranging on the GPU: the cables and the floor grid, each
  /// about one art pixel thick at this zoom.
  Float32List _editFaces(Size size, List<RoomCable> cables) {
    final c = cam!;
    final art = RoomPainter.snapPixel(RoomPainter.pixelFor(size, close: false), _dpr);
    final mmPerArt = art / c.zoom;
    bool turnedLeft(Face x) => x.normal.$1 * .45 + x.normal.$2 * .89 > 0;
    return GpuMesh.loose([
      for (final f in floorGridFaces(room, width: mmPerArt)) (0, f, px('warm', 1)),
      for (final (_, f, colour) in cableFaces(cables, radius: math.max(3.0, 1.1 * mmPerArt), turnedLeft: turnedLeft)) (0, f, colour),
    ]);
  }

  /// The GPU mesh matching the room as it is now: built again when
  /// anything drawn changes (a thing moved, a price, a screen on or off).
  void _gpuMesh() {
    final g = _gpu!;
    final tags = priceTags;
    final lv = live;
    bool on(RoomObject o) {
      if (o.kind == 'lamp') return true;
      final ids = o.ids;
      return ids.isNotEmpty && lv.levelOfAll(ids) != Level.inactive;
    }

    final key = StringBuffer(GpuMesh.signature(drawn))
      ..write('|${identityHashCode(catalog)}|${Textures.shapeFacesDone}');
    for (final MapEntry(key: id, value: tag) in tags.entries) {
      key.write('|$id=${tag.$1}/${tag.$2}');
    }
    for (final o in room.objects) {
      if (o.ids.isNotEmpty && on(o)) key.write('|on:${o.id}');
    }
    final k = key.toString();
    if (g.meshKey == k) return;
    final clock = Stopwatch()..start();
    g.setMesh(GpuMesh.build(drawn, isOn: on, priceTags: tags, previous: g.mesh), k);
    debugPrint('GPU room: mesh ${g.mesh!.triangles} triangles, ${g.mesh!.lights.length} lamps, ${clock.elapsedMilliseconds} ms');
  }

  /// What was drawn on screen at the last paint: taps land on the thing
  /// that is visibly there (a bass string, not the air around it).
  final hits = RoomHits();

  RoomObject? _pick(RoomCamera c, double x, double y) =>
      (hits.sees(c) ? hits.objectAt(x, y) : pick(drawn, c, x, y)) ?? (editing ? pickOpening(room, c, x, y) : null);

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
      // Off everything: a tap with something picked just lets go of it
      // (2.9.0 opened the wall menu on a slightly missed tap); with
      // nothing picked, an empty wall or the floor offers its finish.
      if (selected != null) {
        setState(() => selected = null);
        return;
      }
      final surface = pickSurface(room, c, x, y);
      if (surface != null) chooseFinish(surface);
      return;
    }
    if (inside) {
      _tapInside(c, x, y);
      return;
    }
    // A floating "!" is a thing too: a tap on it walks up to what it is
    // over, and the readout there says what is wrong (2.9.x ignored it).
    if (_alertAt(c, x, y) case final o?) {
      if (focus.object != o.id) {
        if (focus.object != null) stack.removeRange(1, stack.length);
        glideTo(RoomFocus.object(o.id));
      }
      // Over a poster, the "!" is for a container: go straight to its crate.
      if (o.kind == 'poster') setState(() => crate = troubledCrates(o).firstOrNull);
      return;
    }
    final f = focus;
    final cur = f.object == null ? null : room.object(f.object!);
    // On a poster up close, a crate stands for its container.
    if (cur != null && cur.kind == 'poster' && !f.screen) {
      final id = _crateAt(cur, c, x, y);
      if (id != null) {
        setState(() => crate = crate == id ? null : id);
        return;
      }
    }
    if (f.screen && cur != null && (glassRect(cur)?.contains(p) ?? false)) {
      if (terminal == null) openComputer(cur);
      return;
    }
    if (cur != null && cur.kind == 'rack' && !f.screen) {
      final s = pickSlot(room, cur, c, x, y);
      if (s != null) {
        if (f.slot == s) {
          // Already up close: the readout is here; nothing to open.
        } else if (f.slot == null) {
          glideTo(RoomFocus.slot(cur.id, s));
        } else {
          stack[stack.length - 1] = RoomFocus.slot(cur.id, s);
          glideTo(stack.last, push: false);
        }
        return;
      }
    }
    var o = _pick(c, x, y);
    if (o == null) {
      back();
      return;
    }
    // A cabinet with a rack in it: the rack is what there is to look at
    // (Wilson's Tecmojo enclosures said only their name up close).
    if (o.kind == 'cabinet') {
      final inner = room.objects.where((x) => x.on == o!.id && x.kind == 'rack').firstOrNull;
      if (inner != null) o = inner;
    }
    if (cur != null && o.id == cur.id) {
      // Up close already: the readings and buttons are on the readout
      // below; a second tap no longer leaves the room for a dashboard
      // page (Wilson 2026-12-06: "not just a shell of the tile menu").
      if (o.kind == 'monitor' && !f.screen) glideTo(RoomFocus.screen(o.id));
      return;
    }
    // Things on the desk: walk up to the thing itself.
    if (f.object != null) stack.removeRange(1, stack.length);
    glideTo(RoomFocus.object(o.id));
  }

  /// First person: a tap on a thing walks up to it; on the floor, walks
  /// there at walking pace, looking the same way (stopping short of
  /// anything in the way), as the GPU store test does (Wilson 2026-12-07:
  /// its controls are right, the old store camera's were not).
  void _tapInside(RoomCamera c, double x, double y) {
    final o = _pick(c, x, y);
    if (o != null) {
      if (focus.object == o.id) return;
      _walkGoal = null;
      _standHere(c);
      stack.removeRange(1, stack.length);
      glideTo(RoomFocus.object(o.id));
      return;
    }
    final spot = floorUnder(c, x, y);
    if (spot == null) return;
    setState(() {
      _standHere(c);
      stack.removeRange(1, stack.length);
      cam = viewFor(focus);
    });
    // Round shelves and cases to the spot (or the nearest place to stand
    // beside what was tapped); straight on to where the way stops when
    // there is no way round.
    final from = (c.eye.$1, c.eye.$2);
    final path = walkPath(room, from, spot);
    _walkPath = path.isNotEmpty ? path : [walkTarget(room, from, spot)];
    _startWalking();
  }

  static final _walkKeys = {
    LogicalKeyboardKey.keyW, LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyS, LogicalKeyboardKey.keyD,
    LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight,
  };

  /// Where a tap on the floor is walking to: the turns still ahead, the
  /// last one being the spot itself.
  List<(double, double)> _walkPath = const [];
  (double, double)? get _walkGoal => _walkPath.isEmpty ? null : _walkPath.first;
  set _walkGoal((double, double)? v) => _walkPath = v == null ? const [] : [v];
  late final Ticker _walker = createTicker(_walkTick);
  Duration? _walkLast;

  /// Walking pace, mm a second.
  static const walkSpeed = 1400.0;

  void _startWalking() {
    if (_walker.isActive) return;
    _walkLast = null;
    _walker.start();
  }

  void _stopWalking() {
    _walker.stop();
    _walkLast = null;
  }

  /// One step of walking: toward the tapped spot, or by the keys held
  /// (which win), sliding along whatever is in the way.
  void _walkTick(Duration now) {
    final dt = _walkLast == null ? 1 / 60 : math.min(.05, (now - _walkLast!).inMicroseconds / 1e6);
    _walkLast = now;
    final c = cam;
    if (!inside || c == null || !mounted) return _stopWalking();
    if (_glide.isAnimating) return;
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    bool down(LogicalKeyboardKey a, LogicalKeyboardKey b) => keys.contains(a) || keys.contains(b);
    final ws = (down(LogicalKeyboardKey.keyW, LogicalKeyboardKey.arrowUp) ? 1.0 : 0.0) - (down(LogicalKeyboardKey.keyS, LogicalKeyboardKey.arrowDown) ? 1.0 : 0.0);
    final ad = (down(LogicalKeyboardKey.keyD, LogicalKeyboardKey.arrowRight) ? 1.0 : 0.0) - (down(LogicalKeyboardKey.keyA, LogicalKeyboardKey.arrowLeft) ? 1.0 : 0.0);
    final goal = _walkGoal;
    if (ws == 0 && ad == 0 && goal == null) return _stopWalking();
    _standHere(c);
    if (stack.length > 1) stack.removeRange(1, stack.length);
    var a = _walkA, b = _walkB;
    bool free(double x, double y) => standable(room, x, y) || !standable(room, a, b);
    final step = walkSpeed * dt;
    if (ws != 0 || ad != 0) {
      _walkGoal = null;
      final y = _walkYaw * math.pi / 180;
      final len = math.sqrt(ws * ws + ad * ad);
      final da = (math.cos(y) * ws + math.sin(y) * ad) / len * step;
      final db = (math.sin(y) * ws - math.cos(y) * ad) / len * step;
      if (free(a + da, b)) a += da;
      if (free(a, b + db)) b += db;
    } else if (goal != null) {
      final ea = goal.$1 - a, eb = goal.$2 - b, d = math.sqrt(ea * ea + eb * eb);
      if (d <= step) {
        a = goal.$1;
        b = goal.$2;
        _walkPath = _walkPath.sublist(1);
      } else {
        a += ea / d * step;
        b += eb / d * step;
      }
    }
    setState(() {
      _walkA = a;
      _walkB = b;
      cam = viewFor(focus);
    });
  }

  /// Makes where the camera is now the place the person stands (after
  /// walking up to something, before turning or walking on).
  void _standHere(RoomCamera c) {
    if (!c.perspective) return;
    _walkA = c.eye.$1;
    _walkB = c.eye.$2;
    _walkYaw = c.yaw;
    _walkPitch = c.pitch;
  }

  /// The mouse wheel walks forward and back the way you are looking.
  void _stepForward(double mm) {
    final c = cam;
    if (c == null || _glide.isAnimating) return;
    setState(() {
      _standHere(c);
      stack.removeRange(1, stack.length);
      final y = _walkYaw * math.pi / 180;
      final (a, b) = walkTarget(room, (_walkA, _walkB), (_walkA + math.cos(y) * mm, _walkB + math.sin(y) * mm));
      _walkA = a;
      _walkB = b;
      cam = viewFor(focus);
    });
  }

  RoomLive get live => liveFrom(st);

  /// Opens the creative inventory: editing, with the palette open as the
  /// full grid of everything that can go in the room.
  void openInventory() {
    RoomPalette.full.value = true;
    if (editing) return;
    setState(() {
      editing = true;
      stack.removeRange(1, stack.length);
    });
    _retarget();
  }

  void clearCrate() => setState(() => crate = null);

  void selectCrate(String id) => setState(() => crate = id);

  /// The containers on [poster]'s computer that are in trouble, faults
  /// first.
  List<String> troubledCrates(RoomObject poster) {
    final host = poster.observes == null ? null : live.running([poster.observes!]);
    if (host == null) return const [];
    final bad = [
      for (final id in live.services(host))
        if (live.level(id) case final l? when l == Level.warn || l == Level.fault) (id, l),
    ]..sort((a, b) => (a.$2 == Level.fault ? 0 : 1).compareTo(b.$2 == Level.fault ? 0 : 1));
    return [for (final (id, _) in bad) id];
  }

  /// Opens a container's own page (the quantum files' FileBrowser, Pi-hole)
  /// in the browser: looking only, nothing on the server changes.
  Future<void> openPage(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    _notify(ok ? 'Opened ${uri.host}:${uri.port} in the browser.' : 'The browser did not open ${uri.host}:${uri.port}.');
  }

  /// The thing whose floating "!" is under ([x], [y]) (logical px from
  /// the centre), where the painter draws it (scene.dart _alerts).
  RoomObject? _alertAt(RoomCamera c, double x, double y) {
    RoomObject? best;
    var bestD = 26.0 * 26.0;
    for (final (o, _) in alertsIn(room, live)) {
      if (focus.object != null && focus.object != o.id) continue;
      final (ax, ay, _) = c.project((o.a, o.b, room.baseOf(o) + o.h + 160));
      // The mark is about 1.5 of its 14 px size tall above that point.
      final d = math.pow(ax - x, 2) + math.pow(ay - 10 - y, 2);
      if (d < bestD) {
        bestD = d.toDouble();
        best = o;
      }
    }
    return best;
  }

  /// The container whose crate is under ([x], [y]) on [poster]'s face.
  String? _crateAt(RoomObject poster, RoomCamera c, double x, double y) {
    for (final b in boxesOf(room, poster)) {
      for (final f in b.faces()) {
        if (f.side != 'front' || !f.visibleFor(c)) continue;
        final (ox, oy, _) = c.project(f.origin);
        final (rx, ry, _) = c.project((f.origin.$1 + f.right.$1, f.origin.$2 + f.right.$2, f.origin.$3 + f.right.$3));
        final (dx, dy, _) = c.project((f.origin.$1 + f.down.$1, f.origin.$2 + f.down.$2, f.origin.$3 + f.down.$3));
        // Screen = origin + u*R + v*D (the room camera is orthographic).
        final ax = rx - ox, ay = ry - oy, bx = dx - ox, by = dy - oy;
        final det = ax * by - ay * bx;
        if (det.abs() < 1e-6) continue;
        final px0 = x - ox, py0 = y - oy;
        final u = (px0 * by - py0 * bx) / det, v = (ax * py0 - ay * px0) / det;
        if (u < 0 || u > 1 || v < 0 || v > 1) continue;
        return crateAt(live, poster, f.width, f.height, u * f.width, v * f.height);
      }
    }
    return null;
  }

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
    _grab = null;
    _slotDrag = null;
    _rackTarget = null;
    // A unit in a rack: it is the unit that moves, up and down the rails
    // or out of the rack.
    if (o != null && o.kind == 'rack') {
      if (pickSlot(room, o, c, p.dx - _size.width / 2, p.dy - _size.height / 2) case final s?) {
        _slotDrag = (o, s);
        _slotOff = false;
        _dragging = null;
        setState(() {
          selected = o.id;
          _rackTarget = (o.id, s.u.$1, s.u.$2);
        });
        return;
      }
    }
    if (o != null && hangs(o)) {
      // Where on the thing the finger took hold (see _grab).
      if (wallAt(room, c, p.dx - _size.width / 2, p.dy - _size.height / 2) case final w? when w.wall == (o.rot == 90 ? 'right' : 'left')) {
        _grab = (w.wall, (w.wall == 'left' ? o.a : o.b) - w.along, o.z + o.h / 2 - w.z);
      }
    }
    if (o != null) {
      _dragStart = p;
      _objStart = (o.a, o.b);
      setState(() => selected = o.id);
    }
  }

  /// For a thing on a wall: the wall, and where on it the finger holds
  /// it (along and up, from its centre).
  (String, double, double)? _grab;

  /// The rack unit being moved, and whether the finger has left the rack
  /// (let go there, it comes out and stands on the floor).
  (RoomObject, RackSlot)? _slotDrag;
  bool _slotOff = false;
  Offset _slotAt = Offset.zero;

  /// Where rack gear would go if let go now: the rack and its units, shown
  /// as an outline on the rack's front.
  (String, int, int)? _rackTarget;

  /// Moves the rack unit being dragged to the free units under [p].
  void _slotMove(RoomCamera c, Offset p) {
    final (rack, s) = _slotDrag!;
    final at = p - Offset(_size.width / 2, _size.height / 2);
    _slotAt = at;
    final u = rackUnitAt(room, rack, c, at.dx, at.dy);
    setState(() {
      _slotOff = u == null && pickSlot(room, rack, c, at.dx, at.dy) == null && _pick(c, at.dx, at.dy)?.id != rack.id;
      if (u == null) return;
      if (rackSpotNear(rack, u, s.units, except: s) case final spot? when (spot.$1 - u).abs() <= 1) {
        s.u = spot;
        _rackTarget = (rack.id, spot.$1, spot.$2);
      }
    });
  }

  /// Where [o] (rack gear) would mount if let go at [p]: the free units
  /// nearest the finger on the rack under it.
  (String, int, int)? _mountAt(RoomCamera c, RoomObject o, Offset p) {
    if (!mountsInRack(room, o)) return null;
    final at = p - Offset(_size.width / 2, _size.height / 2);
    for (final rack in room.objects) {
      if (rack.kind != 'rack' || rack.units == null) continue;
      final u = rackUnitAt(room, rack, c, at.dx, at.dy);
      if (u == null) continue;
      if (rackSpotNear(rack, u, rackUnitsOf(o)) case final spot?) return (rack.id, spot.$1, spot.$2);
    }
    return null;
  }

  void _dragUpdate(Offset p, Offset delta, {Offset? global}) {
    final c = cam;
    if (c == null) return;
    // A thing dragged over the palette goes back in it when let go.
    if (inside) {
      if (_glide.isAnimating) return;
      // Drag to look around: the view follows the finger like grabbing
      // the scene, standing where you are.
      setState(() {
        _standHere(c);
        stack.removeRange(1, stack.length);
        // The GPU store test's rates: about a third of a degree a pixel
        // across, a quarter up and down.
        _walkYaw = (_walkYaw + delta.dx * 0.344) % 360;
        _walkPitch = (_walkPitch - delta.dy * 0.229).clamp(-50.0, 60.0);
        cam = viewFor(focus);
      });
      return;
    }
    if (_slotDrag != null) {
      _slotMove(c, p);
      return;
    }
    final over = _dragging != null && global != null && _overPaletteAt(global);
    if (over != _overPalette) setState(() => _overPalette = over);
    if (_dragging == null && roomLevel && !_glide.isAnimating) {
      // One finger slides the view along the floor, at any zoom (Wilson
      // 2026-12-06: "I need panning, not rotating (with one finger)").
      final (da, db) = floorDelta(c, delta.dx, delta.dy);
      setState(() {
        _pan = _panInside(_pan.$1 - da, _pan.$2 - db);
        cam = viewFor(focus);
      });
      return;
    }
    if (!editing || _dragging == null) return;
    final o = _dragging == null ? null : room.object(_dragging!);
    if (o == null) return;
    // Rack gear over a rack: shown where it would mount.
    final mount = _mountAt(c, o, p);
    if (mount != _rackTarget) setState(() => _rackTarget = mount);
    // Over a wall, things that can hang go up on it under the finger;
    // wall things over the floor stay on the nearest wall (Wilson
    // 2026-12-06: "it doesn't let me put things up on the walls").
    if (isOpening(o) && plan) {
      // On the plan a door or window slides along the wall nearest the
      // finger; it never leaves the walls.
      final at = p - Offset(_size.width / 2, _size.height / 2);
      final (fa, fb) = floorAt(c, at.dx, at.dy);
      setState(() => placeOpening(room, o, wall: fb <= fa ? 'left' : 'right', along: fb <= fa ? fa : fb));
      return;
    }
    if (canHang(o) && !plan) {
      final at = p - Offset(_size.width / 2, _size.height / 2);
      var w = wallAt(room, c, at.dx, at.dy);
      // Something standing goes up only when lifted clear above itself, so
      // a screen slid along the desk doesn't jump onto the wall behind it.
      if (w != null && !hangs(o) && w.z < room.baseOf(o) + o.h + 100) w = null;
      if (w == null && wallKinds.contains(o.kind)) {
        final (fa, fb) = floorAt(c, at.dx, at.dy);
        w = fb <= fa ? (wall: 'left', along: fa, z: room.baseOf(o) + o.h / 2) : (wall: 'right', along: fb, z: room.baseOf(o) + o.h / 2);
      }
      if (w != null) {
        // Held where it was grabbed: a window taken by its top edge does
        // not jump to centre on the finger.
        if (_grab == null || _grab!.$1 != w.wall) _grab = (w.wall, 0.0, 0.0);
        final (_, ga, gz) = _grab!;
        setState(() {
          final before = (o.a, o.b, o.rot);
          hangOn(room, o, w!.wall, w.along + ga, w.z + gz);
          var turn = (o.rot - before.$3) % 360;
          if (turn > 180) turn -= 360;
          carryRiders(room, o, o.a - before.$1, o.b - before.$2, turn: turn);
          _objStart = (o.a, o.b);
          _dragStart = p;
        });
        return;
      }
      if (hangs(o)) {
        // Off the wall and back down to the floor, from where the finger is.
        final (fa, fb) = floorAt(c, at.dx, at.dy);
        unhang(o);
        _objStart = (fa, fb);
        _dragStart = p;
      }
    }
    // Slide along the floor under the finger, from any angle.
    final d = p - _dragStart;
    final (da, db) = floorDelta(c, d.dx, d.dy);
    // Pushed like furniture: it slides along what it meets and never
    // passes into it (Wilson 2026-12-01: "it lets me clip things into
    // other things").
    setState(() {
      final (a0, b0) = (o.a, o.b);
      moveClear(room, o, ((_objStart.$1 + da) / 10).roundToDouble() * 10, ((_objStart.$2 + db) / 10).roundToDouble() * 10);
      // What stands on it comes along (Wilson 2026-12-03: the desk left
      // its monitors in the air), and it rises onto a desk or drops to
      // the floor as it passes over them (the laptop floated off the desk).
      carryRiders(room, o, o.a - a0, o.b - b0);
      landOn(room, o);
    });
  }

  /// Turns [o] by [deg] (a quarter by default), and what stands on it
  /// with it. Things on a wall keep their backs to it.
  void turnObject(RoomObject o, [double deg = 90]) {
    turnTo(o, o.rot + deg);
    save();
  }

  /// Turns [o] to [deg] without saving (a slider or a twist saves once,
  /// at the end, so Undo takes the whole turn back).
  void turnTo(RoomObject o, double deg) {
    if (hangs(o)) return;
    // A thing seated in its stand turns with the stand.
    final h = o.on == null ? null : room.object(o.on!);
    if (h != null && holds(room, h, o)) {
      deg += h.rot - o.rot;
      o = h;
    }
    var turn = (deg - o.rot) % 360;
    if (turn > 180) turn -= 360;
    if (turn.abs() < 1e-6) return;
    // Turned into something, it stays as it was: nothing ends up inside
    // anything (what stands on it turns with it and is checked too).
    final problems = checkRoomReality(room).length;
    final was = [for (final x in room.objects) (x, x.a, x.b, x.z, x.rot, x.on)];
    var blocked = false;
    setState(() {
      final before = (o.a, o.b);
      o.rot = ((o.rot + turn) % 360 * 10).roundToDouble() / 10;
      settle(room, o, keepTurn: true);
      carryRiders(room, o, o.a - before.$1, o.b - before.$2, turn: turn);
      if (checkRoomReality(room).length > problems) {
        for (final (x, a, b, z, rot, on) in was) {
          x
            ..a = a
            ..b = b
            ..z = z
            ..rot = rot
            ..on = on;
        }
        blocked = true;
      } else {
        o.guess = false;
      }
    });
    if (blocked && notice == null) _notify('No room to turn ${o.name} there: move it out a little first');
  }

  /// Moves what is picked down (-1) or up (1) a place: under the desk,
  /// into the shelf below, back onto the top.
  void stepPicked(int dir) {
    final o = editing && selected != null ? room.object(selected!) : null;
    if (o == null) return;
    var moved = false;
    setState(() => moved = stepLevel(room, o, dir));
    if (moved) save();
  }

  /// Where [o] is, in words: "On Desk", "Under Desk", "In Shelf, 2 of 5".
  String? whereIs(RoomObject o) {
    final spots = spotsFor(room, o);
    if (spots.length < 2) return null;
    final i = spotIndex(o, spots);
    if (i < 0) return null;
    final s = spots[i];
    if (s.on == null) return s.under == null ? 'On the floor' : 'Under ${room.object(s.under!)?.name ?? 'it'}';
    final x = room.object(s.on!)!;
    final n = room.levelsOf(x).length;
    return s.level == 0 ? 'On ${x.name}' : 'In ${x.name}, ${n - s.level} of $n';
  }

  /// Gives [o] another of its family's colours: [v]'s model, same place.
  void recolour(RoomObject o, ShapeDef v) {
    final was = o.shape == null ? null : catalog.library.shapes[o.shape];
    setState(() {
      if (was != null && o.name == was.name) o.name = v.name;
      o.shape = v.id;
    });
    _loadPanels();
    save();
  }

  /// [o]'s family in the inventory (its other colours), or empty.
  List<ShapeDef> coloursOf(RoomObject o) {
    final d = o.shape == null ? null : catalog.library.shapes[o.shape];
    if (d == null) return const [];
    final key = familyKey(d);
    final seen = <String>{};
    final out = [
      for (final (_, shapes) in catalog.groups)
        for (final x in shapes)
          if (familyKey(x) == key && seen.add(x.id)) x,
    ];
    return out.length > 1 ? out : const [];
  }

  /// Puts hotbar thing [i] (from 1) in the room again.
  void _hotbar(int i) {
    if (!editing) return;
    final ids = RoomPalette.recent.value;
    if (i > ids.length) return;
    if (catalog.library.shapes[ids[i - 1]] case final d?) addShape(d);
  }

  void _turnPicked(double deg) {
    final o = editing && selected != null ? room.object(selected!) : null;
    if (o != null) turnObject(o, deg);
  }

  /// A thing turned with two fingers while arranging: its id and its
  /// angle when the second finger came down.
  (String, double)? _twistThing;

  void _dragEnd() {
    if (_slotDrag case (final rack, final s)?) {
      _slotDrag = null;
      final c = cam;
      setState(() {
        _rackTarget = null;
        if (_slotOff && c != null) {
          // Out of the rack, onto the floor where it was let go.
          final (a, b) = floorAt(c, _slotAt.dx, _slotAt.dy);
          final o = unmountFromRack(room, rack, s, a, b);
          moveClear(room, o, a, b);
          settle(room, o);
          selected = o.id;
        }
      });
      save();
      return;
    }
    final o = _dragging == null ? null : room.object(_dragging!);
    _dragging = null;
    if (o == null) return;
    if (_rackTarget case (final id, final lo, final hi)? when !_overPalette) {
      final rack = room.object(id);
      setState(() {
        _rackTarget = null;
        if (rack != null && rackFree(rack, lo, hi)) {
          mountInRack(room, rack, o, (lo, hi));
          selected = rack.id;
        }
      });
      if (rack != null) {
        save();
        return;
      }
    }
    if (_overPalette) {
      setState(() => _overPalette = false);
      // Back where it was picked up, so Undo puts it there.
      final (a0, b0) = (o.a, o.b);
      o.a = _objStart.$1;
      o.b = _objStart.$2;
      carryRiders(room, o, o.a - a0, o.b - b0);
      landOn(room, o);
      removeObject(o);
      return;
    }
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
      var turn = (o.rot - before.$3) % 360;
      if (turn > 180) turn -= 360;
      carryRiders(room, o, o.a - before.$1, o.b - before.$2, turn: turn);
    });
    o.guess = false;
    save();
  }

  String? saveError;

  /// A short note at the top (what Take home did); gone after a few seconds.
  String? notice;
  Timer? _noticeTimer;

  /// What the note's Undo does, while it shows.
  VoidCallback? _noticeUndo;

  /// A note at the top, clear of every control: it goes by itself after a
  /// few seconds, or at a tap (Wilson 2026-12-06: the Removed notes
  /// couldn't be closed, covered the controls, and wanted a swipe down).
  void _notify(String text, {VoidCallback? undo}) {
    _noticeTimer?.cancel();
    setState(() {
      notice = text;
      _noticeUndo = undo;
    });
    _noticeTimer = Timer(Duration(seconds: undo == null ? 4 : 6), _closeNotice);
  }

  void _closeNotice() {
    _noticeTimer?.cancel();
    if (mounted) {
      setState(() {
        notice = null;
        _noticeUndo = null;
      });
    }
  }

  /// The devices [o] (or [id] on it) shows trouble or notes about that
  /// you haven't seen to yet, and the level each is at.
  Map<String, Level?> unseenAbout(RoomObject o, String? id) {
    final ids = <String>{
      ?id,
      if (id == null && o.kind == 'rack') for (final s in o.slots) ?s.observes,
    };
    for (final h in [...ids]) {
      ids.addAll(live.services(h));
    }
    return {
      for (final d in ids)
        if (live.level(d) case final l when (l == Level.warn || l == Level.fault) && !live.seen(d, l!) || live.notes(d).isNotEmpty) d: l,
    };
  }

  /// "Got it": the notes and "!" for [devices] go away until something new
  /// happens (Wilson 2026-12-07: statuses "should go away when I address
  /// them").
  void gotIt(Map<String, Level?> devices) {
    if (!st.folder.exists) return;
    try {
      Acks.add(st.folder.root, st.host.id, devices);
    } catch (e) {
      _notify('Could not save that: $e');
      return;
    }
    _noteCache = null;
    setState(() {});
  }

  /// Writes the room to the shared folder (a new revision).
  void save({bool record = true}) {
    _toPlace = null;
    final now = _snapshot();
    if (now != _was) {
      if (record) {
        _undo.add(_was);
        if (_undo.length > 100) _undo.removeAt(0);
        _redo.clear();
      }
      _was = now;
    }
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
    final riders = [for (final x in room.objects) if (x.on == o.id) x];
    setState(() {
      room.objects.removeWhere((x) => x.id == o.id || x.on == o.id);
      selected = null;
    });
    save();
    _notify('Removed ${o.name}${riders.isEmpty ? '' : ' and what was on it'}', undo: () {
      if (!mounted) return;
      undo();
      setState(() => selected = room.object(o.id) == null ? null : o.id);
    });
  }

  /// The cables on [o]: plug one of your Inventory cables (or one not in
  /// it) from a socket here to one elsewhere, or unplug one. The room hangs
  /// it at its own length and says when it's too short.
  Future<void> cablesFor(RoomObject o) async {
    var items = const <Item>[];
    try {
      if (st.folder.exists) items = ModelStore(st.folder.root, st.host.id).list();
    } catch (e) {
      debugPrint('room: inventory unreadable: $e');
    }
    if (!mounted) return;
    final action = await showCableSheet(context, room: room, object: o, items: items);
    if (!mounted || action == null) return;
    switch (action) {
      case PlugAction(:final cable):
        setState(() => plugCable(room, cable));
        save();
        final hung = cables.where((c) => c.id == cable.id).firstOrNull;
        final why = cableProblems(room)[cable.id];
        final short = hung?.route?.shortBy ?? 0;
        _notify(
            why != null
                ? 'That cable can\'t go there: $why'
                : short > 0
                    ? 'Plugged in, but it\'s ${lengthText(short)} too short for that route'
                    : 'Plugged in${cable.length == null ? ' (length estimated)' : ', ${lengthText(cable.length)}'}',
            undo: () {
          if (mounted) undo();
        });
      case UnplugAction(:final id):
        setState(() => unplugCable(room, id));
        save();
        _notify('Unplugged', undo: () {
          if (mounted) undo();
        });
    }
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
    // Doors and windows go into a wall, where they are drawn and picked
    // (2.10 left them mid-floor, invisible: "nothing will happen").
    if (isOpening(o)) placeOpening(room, o);
    setState(() {
      room.objects.add(o);
      selected = o.id;
    });
    save();
  }

  /// Puts [def] at its own size in the free spot nearest the middle of the
  /// floor, selected (2.9.0 dropped it into whatever was there).
  void addShape(ShapeDef def) {
    RoomPalette.used(def);
    final o = _newFrom(def, room.left / 2, room.right / 2);
    setState(() {
      room.objects.add(o);
      if (collisions(room, o).isNotEmpty) _clearSpot(o);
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

  // ---- devices that aren't in the room ----

  bool get _showToPlace => editing && !_toPlaceHidden && stack.length == 1 && toPlace.isNotEmpty;

  List<DeviceToPlace>? _toPlace;
  DateTime? _toPlaceAt;

  /// Put away for this edit (its x), back next time.
  bool _toPlaceHidden = false;

  /// The devices that report but stand in no room (2.11's rebuilt rooms
  /// lost the UPS, the audio interface, the phone, the tablet: with the
  /// room the main interface, they had nowhere to show their status).
  /// Read again at most every 3 s.
  List<DeviceToPlace> get toPlace {
    final now = DateTime.now();
    if (_toPlace == null || _toPlaceAt == null || now.difference(_toPlaceAt!) > const Duration(seconds: 3)) {
      final rooms = [for (final r in spaces()) if (r.id != room.id) r, room];
      _toPlace = room.closed ? const [] : devicesToPlace(rooms, st.reports, st.things);
      _toPlaceAt = now;
    }
    return _toPlace!;
  }

  /// Puts [ds] in the room where each belongs (rack gear in a rack's free
  /// units, a phone on the desk, a tower under it), saved, with Undo.
  void putInRoom(List<DeviceToPlace> ds) {
    if (ds.isEmpty) return;
    final said = <String>[], wheres = <String>[];
    RoomObject? last;
    setState(() {
      for (final d in ds) {
        final (where, o) = placeDevice(room, d);
        said.add('${d.name} $where');
        wheres.add(where);
        last = o;
      }
      if (ds.length == 1 && last != null) selected = last!.id;
      _toPlace = null;
    });
    _loadPanels();
    save();
    // Several: how many went where ("2 in Tecmojo rack, 6 on Desk"), not
    // a paragraph of names.
    final counts = <String, int>{};
    for (final w in wheres) {
      final k = w.replaceFirst(RegExp(r', U\d+(-\d+)?$'), '');
      counts[k] = (counts[k] ?? 0) + 1;
    }
    _notify(ds.length == 1 ? 'Put ${said.single}.' : 'Put ${ds.length} devices in: ${[for (final e in counts.entries) '${e.value} ${e.key}'].join(', ')}.', undo: undo);
  }

  /// The list of devices not in the room, each with Put in.
  Future<void> chooseToPlace() async {
    final list = toPlace;
    final picked = await showModalBottomSheet<List<DeviceToPlace>>(
      context: context,
      backgroundColor: C.surface,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), children: [
            Row(children: [
              const Expanded(child: Text('Not in any room yet', style: TextStyle(color: C.text, fontSize: 15))),
              PxButton('Put all in', key: const ValueKey('put-all-in'), onPressed: () => Navigator.pop(context, list)),
            ]),
            const SizedBox(height: 4),
            Text('Each goes where it belongs: rack gear in a free rack unit, a phone, tablet or laptop on the desk, a computer under it. Move it after if it lives somewhere else.',
                style: TextStyle(color: px('grey', 9), fontSize: 12)),
            const SizedBox(height: 8),
            for (final d in list)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.name, style: const TextStyle(color: C.text, fontSize: 14)),
                      Text(_toPlaceWords(d), style: TextStyle(color: px('grey', 9), fontSize: 12)),
                    ]),
                  ),
                  PxButton('Put in', key: ValueKey('put-in-${d.id}'), onPressed: () => Navigator.pop(context, [d])),
                ]),
              ),
          ]),
        ),
      ),
    );
    if (picked != null && mounted) putInRoom(picked);
  }

  // ---- spaces ----

  /// Every space in the folder: the corner room and project areas.
  List<Room> spaces() => (store?.list() ?? [room])..sort((a, b) => _spaceOrder(a).compareTo(_spaceOrder(b)));

  void switchTo(Room r) {
    setState(() {
      room = r;
      _history();
      starter = false;
      selected = null;
      stack.removeRange(1, stack.length);
      _orbit = 0;
      _zoom = 1;
      _pan = (0, 0);
      if (r.closed) _enter();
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

  /// Goes into the music store, stocking it the first time.
  void openStore() {
    final s = store;
    var r = s?.get(storeId);
    if (r == null) {
      r = musicStore(catalog.library);
      if (r.objects.isEmpty) {
        _notify('Store models are still loading. Try again in a moment.');
        return;
      }
      if (s != null) {
        if (starter) save(); // keep the main room before leaving it
        r = s.put(r);
      }
    }
    switchTo(r);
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
          if (!all.any((r) => r.id == storeId))
            ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: const Text('Music store'),
              subtitle: const Text('Walk in and browse guitars, racks and cases'),
              onTap: () => Navigator.of(context).pop('store'),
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
    if (picked == 'store') {
      openStore();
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
    if (_waitingForDesk) {
      _size = MediaQuery.sizeOf(context);
      _dpr = MediaQuery.devicePixelRatioOf(context);
      return ColoredBox(
        color: C.surface,
        child: _bootStore ? const Center(child: CircularProgressIndicator()) : null,
      );
    }
    if (onGpu) {
      try {
        _gpuMesh();
        // Taps pick by the shapes' boxes: the GPU keeps no list of what
        // it drew where.
        hits.clear();
      } catch (e, s) {
        debugPrint('GPU room: mesh failed: $e\n$s');
        _gpu!.failed = true;
      }
    }
    final f = focus;
    final o = f.object == null ? null : room.object(f.object!);
    final problems = editing ? room.check() : const <String>[];
    return CallbackShortcuts(
      bindings: {
        // E opens and folds the inventory, as in creative-mode games.
        const SingleActivator(LogicalKeyboardKey.keyE): () => editing && RoomPalette.full.value ? RoomPalette.full.value = false : openInventory(),
        const SingleActivator(LogicalKeyboardKey.escape): back,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): redo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): redo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): redo,
        // R turns what is picked 15 degrees, Shift+R back; with Alt, 1 degree.
        // Page Down puts what is picked a place lower (under the desk, into
        // the shelf below), Page Up a place higher.
        const SingleActivator(LogicalKeyboardKey.pageDown): () => stepPicked(-1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => stepPicked(1),
        const SingleActivator(LogicalKeyboardKey.keyR): () => _turnPicked(15),
        // 1 to 9 put the hotbar's things in again.
        for (var i = 1; i <= 9; i++) SingleActivator(LogicalKeyboardKey(0x00000000030 + i)): () => _hotbar(i),
        const SingleActivator(LogicalKeyboardKey.keyR, shift: true): () => _turnPicked(-15),
        const SingleActivator(LogicalKeyboardKey.keyR, alt: true): () => _turnPicked(1),
        const SingleActivator(LogicalKeyboardKey.keyR, alt: true, shift: true): () => _turnPicked(-1),
      },
      child: Focus(
      autofocus: true,
      // W A S D or the arrow keys walk, standing inside (the GPU store's
      // controls, Wilson 2026-12-07).
      onKeyEvent: (_, e) {
        if (inside && e is KeyDownEvent && _walkKeys.contains(e.logicalKey)) _startWalking();
        return KeyEventResult.ignored;
      },
      child: PopScope(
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
            else if (!editing) ...[
              IconButton(
                key: const ValueKey('open-inventory'),
                tooltip: 'Things to put in the room (E)',
                icon: const Icon(Icons.inventory_2_outlined, size: 20),
                onPressed: openInventory,
              ),
              IconButton(
                tooltip: 'Edit the room',
                icon: const RoomIcon(RoomGlyph.edit),
                onPressed: () {
                  setState(() {
                    editing = true;
                    _toPlaceHidden = false;
                    stack.removeRange(1, stack.length);
                  });
                  _retarget();
                },
              ),
            ],
            if (editing) ...[
              IconButton(key: const ValueKey('undo'), tooltip: 'Undo (Ctrl+Z)', icon: const RoomIcon(RoomGlyph.undo), onPressed: canUndo ? undo : null),
              IconButton(key: const ValueKey('redo'), tooltip: 'Redo (Ctrl+Shift+Z)', icon: const RoomIcon(RoomGlyph.redo), onPressed: canRedo ? redo : null),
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
    ),
    ),
    );
  }

  Widget _scene(RoomObject? o, RoomFocus f, List<String> problems) =>
      LayoutBuilder(builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          _dpr = MediaQuery.devicePixelRatioOf(context);
          if (size != _size || cam == null) {
            _size = size;
            if (!_glide.isAnimating) cam = viewFor(focus);
          }
          final roomLinks = editing ? cables : const <RoomCable>[];
          return Stack(children: [
            Positioned.fill(
              child: DragTarget<ShapeDef>(
              onWillAcceptWithDetails: (_) => editing,
              onMove: (d) => _incomingMove(d.data, d.offset + const Offset(42, 46)),
              onLeave: (_) => _incomingLeave(),
              onAcceptWithDetails: (_) => _incomingDrop(),
              builder: (context, _, _) => Listener(
              onPointerDown: (e) => _finger(e.pointer, e.localPosition),
              onPointerMove: (e) {
                if (e.kind == PointerDeviceKind.mouse && e.buttons & kSecondaryMouseButton != 0) {
                  _turn(-e.delta.dx * 0.25);
                  _tiltBy(e.delta.dy * 0.2);
                  return;
                }
                _finger(e.pointer, e.localPosition);
              },
              onPointerUp: (e) => _finger(e.pointer, null),
              onPointerCancel: (e) => _finger(e.pointer, null),
              onPointerHover: (e) => _hoverAt(e.localPosition),
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && inside) {
                  _stepForward(-e.scrollDelta.dy * 2);
                } else if (e is PointerScrollEvent && roomLevel) {
                  setZoom(_zoom * math.exp(-e.scrollDelta.dy / 500), at: e.localPosition - Offset(_size.width / 2, _size.height / 2));
                }
              },
              child: GestureDetector(
                // Drags start where the finger went down, so a quick drag
                // still moves the thing under it.
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: (d) => _tap(d.localPosition),
                // One finger drags (a thing, or the view); two pinch to zoom
                // (the Listener above), and then the drag stands still.
                onPanStart: (d) => _fingers.length > 1 ? null : _dragStartAt(d.localPosition),
                onPanUpdate: (d) => _fingers.length > 1 ? null : _dragUpdate(d.localPosition, d.delta, global: d.globalPosition),
                onPanEnd: (_) => _dragEnd(),
                onDoubleTap: editing && selected != null ? () => editObject(room.object(selected!)!) : null,
                child: RepaintBoundary(
                  key: _sceneBox,
                  child: CustomPaint(
                    painter: cam == null || !onGpu
                        ? null
                        : GpuRoomPainter(
                            renderer: _gpu!,
                            cam: cam!,
                            dpr: _dpr,
                            // About 240 art pixels across the short side
                            // standing inside (the GPU store's chunky look);
                            // the room's own density otherwise.
                            pixel: inside ? size.shortestSide / 240 : RoomPainter.pixelFor(size, close: !editing && f.object != null),
                            // A closed store is dim between its lamps; a room
                            // keeps its daylight.
                            ambient: room.closed ? .36 : .7,
                            // The status solids on things, which move.
                            extra: editing
                                ? () => _editFaces(size, roomLinks)
                                : () => GpuMesh.extra([
                                      for (final (_, host, face, colour, glow) in statusFaces(drawn, live, focus: f.object, spin: spin,
                                          turnedLeft: (x) => x.normal.$1 * .45 + x.normal.$2 * .89 > 0))
                                        (host, face, colour, glow),
                                    ], _gpu!.mesh?.owners ?? const []),
                            onMissed: () => WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) setState(() {});
                            }),
                          ),
                    child: CustomPaint(
                    key: RoomPage.sceneKey,
                    painter: cam == null
                        ? null
                        : RoomPainter(
                            drawScene: !onGpu,
                            room: drawn,
                            cam: cam!,
                            live: live,
                            panels: panels,
                            faceArt: faceArt,
                            cables: roomLinks,
                            focus: editing ? null : f.object,
                            selected: selected,
                            hover: _hover,
                            editing: editing,
                            dpr: _dpr,
                            spin: spin,
                            // Standing inside, one art grid at every distance:
                            // things show more detail as you walk up to them
                            // because they are bigger, never by switching
                            // levels (no popping).
                            pixel: inside ? size.shortestSide / 360 : RoomPainter.pixelFor(size, close: !editing && f.object != null),
                            hits: hits,
                            priceTags: priceTags,
                            crate: crate,
                            rackTarget: editing ? _rackTarget : null,
                          ),
                  ),
                  ),
                ),
              ),
              ),
            ),
            ),
            if ((starter && !editing && stack.length == 1) || saveError != null || notice != null || _showToPlace)
              Positioned(left: 12, right: 12, top: 8, child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_showToPlace && notice == null)
                  _ToPlaceNote(toPlace, onOpen: chooseToPlace, onClose: () => setState(() => _toPlaceHidden = true)),
                if (starter && !editing && stack.length == 1)
                  _StarterNote(onKeep: save, onEdit: () {
                    setState(() => editing = true);
                    _retarget();
                  }),
                if (saveError case final error?)
                  Padding(padding: const EdgeInsets.only(top: 4), child: _Note(error, C.fault)),
                if (notice case final n?)
                  Padding(padding: const EdgeInsets.only(top: 4), child: _Note(n, px('green', 3), onClose: _closeNotice, undo: _noticeUndo)),
              ])),
            // On the right edge, half way down: clear of the notes at the top
            // and the editing tray at the bottom.
            if (roomLevel && cam != null && !inside)
              Positioned(
                right: 8,
                top: size.height * 0.36,
                child: _ZoomButtons(
                  zoom: _zoom,
                  moved: _pan != (0.0, 0.0) || _orbit != 0 || _tilt != 0,
                  onIn: () => setZoom(_zoom * 1.4),
                  onOut: () => setZoom(_zoom / 1.4),
                  onReset: () => setState(() {
                    _zoom = 1;
                    _pan = (0, 0);
                    _orbit = 0;
                    _tilt = 0;
                    cam = viewFor(focus);
                  }),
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
                  catalog: catalog,
                  onPick: (d) => addShape(d),
                  paletteKey: _paletteKey,
                  putAway: _overPalette,
                  root: st.folder.exists ? st.folder.root : null,
                  onEdit: () => editObject(room.object(selected!)!),
                  onRemove: () => removeObject(room.object(selected!)!),
                  onCables: selected == null || room.object(selected!) == null || socketsOf(room, room.object(selected!)!).isEmpty ? null : () => cablesFor(room.object(selected!)!),
                  onTurn: (deg) => turnObject(room.object(selected!)!, deg),
                  onTurning: (deg) => turnTo(room.object(selected!)!, deg),
                  onTurned: save,
                  where: selected == null || room.object(selected!) == null ? null : whereIs(room.object(selected!)!),
                  onStep: stepPicked,
                  colours: selected == null || room.object(selected!) == null ? const [] : coloursOf(room.object(selected!)!),
                  onColour: (v) => recolour(room.object(selected!)!, v),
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
              Positioned(left: 12, right: 12, bottom: 12, child: Builder(builder: (context) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _measureCard());
                return KeyedSubtree(key: _cardKey, child: _InfoCard(page: this, object: o, focus: f));
              })),
          ]);
        });
}

class _Note extends StatelessWidget {
  const _Note(this.text, this.colour, {this.onClose, this.undo});
  final String text;
  final Color colour;

  /// Tapping the note (or its x) puts it away.
  final VoidCallback? onClose;
  final VoidCallback? undo;
  @override
  Widget build(BuildContext context) => GestureDetector(
        key: onClose == null ? null : const ValueKey('room-note'),
        onTap: onClose,
        child: Container(
          padding: EdgeInsets.fromLTRB(10, onClose == null ? 10 : 4, 4, onClose == null ? 10 : 4),
          decoration: BoxDecoration(color: px('grey', 2), border: Border.all(color: colour)),
          child: Row(children: [
            Expanded(child: Text(text, style: TextStyle(color: px('grey', 11), fontSize: 13))),
            if (undo != null) Padding(padding: const EdgeInsets.only(left: 6), child: PxButton('Undo', onPressed: undo)),
            if (onClose != null) IconButton(tooltip: 'Close', visualDensity: VisualDensity.compact, icon: Icon(Icons.close, size: 16, color: px('grey', 9)), onPressed: onClose),
          ]),
        ),
      );
}

/// How [d] would go in, in words.
String _toPlaceWords(DeviceToPlace d) => switch (d.kind) {
      'rack' => 'In a free rack unit (${d.units} U), or ${d.alone == 'audio-interface' ? 'on the desk' : 'on the floor'} with no rack room',
      'audio-interface' => 'On the desk',
      'tower' => 'Under the desk',
      'phone' || 'tablet' || 'laptop' => 'On the desk',
      _ => 'On the floor',
    };

/// In editing, the devices that aren't in the room: names, Put in, x.
class _ToPlaceNote extends StatelessWidget {
  const _ToPlaceNote(this.list, {required this.onOpen, required this.onClose});
  final List<DeviceToPlace> list;
  final VoidCallback onOpen, onClose;
  @override
  Widget build(BuildContext context) {
    final names = [for (final d in list.take(4)) d.name, if (list.length > 4) '${list.length - 4} more'].join(', ');
    return Container(
      key: const ValueKey('to-place'),
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(color: px('grey', 2), border: Border.all(color: px('amber', 3))),
      child: Row(children: [
        Expanded(
          child: Text('${list.length} ${list.length == 1 ? 'device isn\'t' : 'devices aren\'t'} in any room: $names',
              style: TextStyle(color: px('grey', 11), fontSize: 13)),
        ),
        Padding(padding: const EdgeInsets.only(left: 6), child: PxButton('Put in', key: const ValueKey('open-to-place'), onPressed: onOpen)),
        IconButton(tooltip: 'Not now', visualDensity: VisualDensity.compact, icon: Icon(Icons.close, size: 16, color: px('grey', 9)), onPressed: onClose),
      ]),
    );
  }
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
  const _EditBar({
    required this.selected,
    required this.problems,
    required this.onAdd,
    required this.onMore,
    required this.onEdit,
    this.onCables,
    required this.onTurn,
    required this.onTurning,
    required this.onTurned,
    required this.onRemove,
    required this.onStep,
    required this.onColour,
    this.colours = const [],
    this.where,
    required this.catalog,
    required this.onPick,
    required this.paletteKey,
    this.putAway = false,
    this.root,
  });
  final RoomObject? selected;
  final List<String> problems;
  final ValueChanged<String> onAdd;
  final ShapeCatalog catalog;
  final ValueChanged<ShapeDef> onPick;
  final GlobalKey paletteKey;
  final bool putAway;
  final String? root;
  final VoidCallback onMore, onEdit, onRemove, onTurned;

  /// Plug or unplug cables on the selected thing (null: it has no sockets).
  final VoidCallback? onCables;
  final ValueChanged<double> onTurn, onTurning;
  final ValueChanged<int> onStep;

  /// The picked thing's other colours, to pick from on it.
  final List<ShapeDef> colours;
  final ValueChanged<ShapeDef> onColour;

  /// Where the picked thing is, when it could be somewhere else here too
  /// (on, in or under what it stands over).
  final String? where;
  @override
  Widget build(BuildContext context) {
    final s = selected;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: const BoxDecoration(color: C.surface, border: panelBorder),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        // The palette: pictures of things to drag into the room, and the
        // place to drag them back to.
        RoomPalette(key: paletteKey, catalog: catalog, onTap: onPick, onMore: onMore, putAway: putAway, root: root, onDoor: () => onAdd('door'), onWindow: () => onAdd('window')),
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
            if (where != null) ...[
              IconButton(key: const ValueKey('step-down'), tooltip: 'A place lower: under, or the shelf below (Page Down)', visualDensity: VisualDensity.compact, onPressed: () => onStep(-1), icon: const Icon(Icons.keyboard_double_arrow_down, size: 20)),
              Flexible(child: Text(where!, key: const ValueKey('where'), overflow: TextOverflow.ellipsis, style: TextStyle(color: px('grey', 11), fontSize: 13))),
              IconButton(key: const ValueKey('step-up'), tooltip: 'A place higher (Page Up)', visualDensity: VisualDensity.compact, onPressed: () => onStep(1), icon: const Icon(Icons.keyboard_double_arrow_up, size: 20)),
            ],
            if (onCables != null) IconButton(key: const ValueKey('cables'), tooltip: 'Cables', onPressed: onCables, icon: const Icon(Icons.cable)),
            IconButton(tooltip: 'Change', onPressed: onEdit, icon: const Icon(Icons.tune)),
            IconButton(tooltip: 'Remove', onPressed: onRemove, icon: Icon(Icons.delete_outline, color: px('red', 3))),
          ]),
        if (s != null && colours.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Wrap(key: const ValueKey('colours'), spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('Colour', style: TextStyle(color: px('grey', 10), fontSize: 12)),
              for (final v in colours)
                Tooltip(
                  message: variantName(v) ?? v.name,
                  child: InkWell(
                    key: ValueKey('colour-${v.id}'),
                    onTap: () => onColour(v),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: px(swatchOf(v).$1, swatchOf(v).$2),
                        border: Border.all(color: v.id == s.shape ? px('cyan', 4) : px('grey', 7), width: v.id == s.shape ? 2 : 1),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        // Turning to the degree: 15 degree steps, or the slider for any
        // angle (R and Shift+R on a keyboard, Alt for 1 degree; two fingers
        // twist a thing held on a touch screen).
        if (s != null && !hangs(s))
          Row(key: const ValueKey('turn-row'), children: [
            IconButton(key: const ValueKey('turn-left'), tooltip: 'Turn left 15° (Shift+R)', visualDensity: VisualDensity.compact, onPressed: () => onTurn(-15), icon: const Icon(Icons.rotate_left, size: 20)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(trackHeight: 2, overlayShape: SliderComponentShape.noOverlay),
                child: Slider(
                  key: const ValueKey('turn-slider'),
                  value: math.min(359, s.rot % 360),
                  max: 359,
                  divisions: 359,
                  onChanged: onTurning,
                  onChangeEnd: (_) => onTurned(),
                ),
              ),
            ),
            SizedBox(width: 44, child: Text('${(s.rot % 360).round()}°', textAlign: TextAlign.right, style: TextStyle(color: px('grey', 11), fontSize: 13))),
            IconButton(key: const ValueKey('turn-right'), tooltip: 'Turn right 15° (R)', visualDensity: VisualDensity.compact, onPressed: () => onTurn(15), icon: const Icon(Icons.rotate_right, size: 20)),
          ]),
        for (final p in problems.take(3)) Text(p, style: TextStyle(color: px('amber', 3), fontSize: 12)),
      ]),
    );
  }
}

/// Zoom in, out, and back to the whole room.
class _ZoomButtons extends StatelessWidget {
  const _ZoomButtons({required this.zoom, this.moved = false, required this.onIn, required this.onOut, required this.onReset});
  final double zoom;

  /// The view has been slid or turned.
  final bool moved;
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
      if ((zoom - 1).abs() > 1e-3 || moved) b('Whole room', Icons.fit_screen_outlined, onReset),
    ]);
  }
}

abstract final class _RoomZoom {
  static const min = RoomPageState.minZoom, max = RoomPageState.maxZoom;
}

/// Whether [o] is the kind of thing that reports (so an unlinked one is
/// worth a word): computers, screens and gear with a USB or network line,
/// never furniture, panels, stands, instruments or speakers (Wilson's
/// rack enclosures said "Not linked to a device" up close).
bool _devicey(RoomObject o) => const {
      'monitor', 'tower', 'laptop', 'phone', 'tablet', 'mini-pc', 'server', 'nas', 'router', 'switch', 'ups', 'audio-interface', 'mixer', 'receiver', 'camera', 'file-cabinet',
    }.contains(o.kind);

/// A status detail without the bookkeeping count ("18 of 20 readings
/// available; the rest say why not."), which says nothing up close.
String _plain(String detail) => detail.replaceAll(RegExp(r'\s*\d+ of \d+ readings available; the rest say why not\.?'), '').trim();

/// What the camera is looking at, up close: its name and status lamp,
/// what is wrong when something is, its important readings on a dark
/// readout, the buttons it has (its own settings, opening its page or
/// files, a terminal on a screen, take home from the store), and a small
/// link to everything recorded about it.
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
    if (page.crate case final c?) {
      id = c;
      title = '${(st.names[c] ?? c).replaceFirst(RegExp(r'^ctr-[0-9a-f]+-'), '')} (container)';
    } else if (slot != null) {
      id = slot.observes;
      title = slot.name ?? (id == null ? 'Empty' : st.names[id] ?? id);
    } else if (object.kind == 'monitor') {
      id = object.shows == null ? null : page.live.running([object.shows!, ...?page.room.objectFor(object.shows!)?.ids]);
      title = id == null ? object.name : 'Screen of ${st.names[id] ?? id}';
    } else {
      id = page.live.running(object.ids);
      title = object.name;
      // Which device it is, when its name doesn't say ("Laptop" that is
      // wc-beta): the readings are that device's.
      final device = id == null ? null : (st.names[id] ?? id).replaceFirst(RegExp(r'^wc-'), '');
      if (device != null && !object.name.toLowerCase().contains(device.toLowerCase())) title = '${object.name} · $device';
    }
    final status = id == null ? null : st.statusOf(id);
    final report = status?.report;
    final trouble = status != null && (status.level == Level.warn || status.level == Level.fault);
    final readouts = report == null ? const <Readout>[] : readoutsOf(report, st.names, away: st.away);
    final open = report == null ? null : openableAt(report, hostIp: st.reports[st.things[report.id]?.host]?.tailscaleIp);
    final poster = object.kind == 'poster' && page.crate == null;
    final lines = <String>[
      // The readout says the numbers; words only when there are none.
      if (status != null && !trouble && (readouts.isEmpty || poster)) '${status.title}. ${_plain(status.detail)}',
      if (object.kind == 'rack' && slot == null) '${object.slots.length} in ${object.units ?? '?'}U. Tap a unit to look closer.',
      if (poster && status != null) 'Tap a crate to look at that container.',
      if (id != null) for (final n in page.live.notes(id).take(3)) 'Note: $n',
      if (focus.screen && page.remoteNote != null) page.remoteNote!,
      if (focus.screen && page.remoteNote == null && page.remoteFor(object).$2 != null) page.remoteFor(object).$2!,
      if (object.ownership == 'buy') page.priceLine(object),
      if (object.ownership == 'virtual') 'Virtual: here for the look, not real gear.',
      if (id == null && _devicey(object) && object.ownership == 'owned' && !page.room.closed) 'Not linked to a device. Link it under Edit.',
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
      decoration: const BoxDecoration(color: C.surface, border: panelBorder),
      // The words and numbers scroll when there are many (a phone); the
      // buttons stay in reach below them.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (status != null) ...[SizedBox.square(dimension: 8, child: ColoredBox(color: C.of(status.level))), const SizedBox(width: 8)],
                      Expanded(child: Text(title, style: pixelTitle)),
                    ],
                  ),
                  // What is wrong comes first, in the colour of the floating "!".
                  if (trouble)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '! ${status.title}. ${_plain(status.detail)}',
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: C.of(status.level), fontSize: 13),
                      ),
                    ),
                  // A poster names its containers in trouble; a tap goes to the crate.
                  if (poster)
                    for (final c in page.troubledCrates(object))
                      if (st.statusOf(c) case final cs?)
                        InkWell(
                          onTap: () => page.selectCrate(c),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '! ${(st.names[c] ?? c).replaceFirst(RegExp(r'^ctr-[0-9a-f]+-'), '')}: ${cs.title}. ${cs.detail}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: C.of(cs.level), fontSize: 13),
                            ),
                          ),
                        ),
                  if (!poster) ReadoutStrip(readouts),
                  for (final l in lines)
                    Text(
                      l,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: px('grey', 10), fontSize: 13),
                    ),
                  if (report != null && !poster) ObjectControls(st, report),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                if (page.unseenAbout(object, id) case final todo when todo.isNotEmpty) PxButton('Got it', key: const ValueKey('got-it'), onPressed: () => page.gotIt(todo)),
                if (id != null && (st.reports[id] != null || st.things[id] != null)) PxButton('Everything', quiet: true, onPressed: () => page._openDetails(id)),
                PxButton('Back', quiet: true, onPressed: page.crate != null ? page.clearCrate : page.back),
                if (open != null) PxButton(object.kind == 'cabinet' || object.kind == 'file-cabinet' ? 'Open the files' : 'Open its page', onPressed: () => page.openPage(open)),
                if (object.ownership == 'buy' && page.room.closed) PxButton('Take home', onPressed: () => page.takeHome(object)),
                if (object.ownership == 'buy') PxButton('Price', key: const ValueKey('price'), onPressed: () => page.askPrice(object)),
                if (object.ownership == 'buy') PxButton('I own this', onPressed: () => page.markOwned(object)),
                if (focus.screen) PxButton('Computer', key: const ValueKey('open-desk'), onPressed: () => page.openComputer(object)),
                if (focus.screen && page.hasDesktop(object)) PxButton('Desktop', onPressed: () => page.openDesktop(object)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
