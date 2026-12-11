// Spike: can the phone draw the packed music store (322 objects, about
// 120k triangles, 36 lamps) at 60 fps on the GPU, at the pixel-art grid?
//
// The store is drawn with Flutter GPU into a small texture (320 art
// pixels across the short side) with a real depth buffer, lit per pixel
// in the store's banded, dithered style, then scaled up with sharp pixels.
// Tap the floor to walk there, drag to look; W A S D or the arrow keys on
// a computer. (The AUTO build walks a loop instead.) On screen: frames per second,
// frame interval and GPU raster times (median and 95th percentile).
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:vector_math/vector_math.dart' as vm;

void main() => runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: Spike()));

class Spike extends StatefulWidget {
  const Spike({super.key});
  @override
  State<Spike> createState() => _SpikeState();
}

class _SpikeState extends State<Spike> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  _Store? _store;
  String? _error;
  ui.Image? _image;
  final _intervals = <double>[], _encode = <double>[], _raster = <double>[], _build = <double>[];
  Duration? _last;
  int _copies = 1;
  bool _fine = false;
  double _t = 0;
  double _logged = 0;

  // Walking, with no on-screen joystick: tap a spot on the floor to walk
  // there, drag anywhere to look around. On a computer, W A S D (or the
  // arrow keys) walk and a mouse drag looks. Eye height 1.6 m.
  _Walker? _walker;
  final _pointers = <int, (Offset, Offset, Duration, double)>{}; // id -> (down at, last, when, distance moved)
  Offset _look = Offset.zero;
  final _dropped = <String>[];
  final _keys = FocusNode()..requestFocus();

  /// Built with --dart-define=AUTO=true (the emulator check): steps the
  /// store through x1, x2 and x4 every 10 s and logs the numbers.
  static const _auto = bool.fromEnvironment('AUTO');

  /// The AUTO run's review shots: the CPU store's three views, then the
  /// case view's unlit paint, paint modes and owners (to find a wrong
  /// surface's cause from the screenshots alone).
  static const _shots = [
    _Shot('view-1-corner', 0, 0),
    _Shot('view-2-guitar-wall', 1, 0),
    _Shot('view-3-case', 2, 0),
    _Shot('debug-3-paint', 2, 1),
    _Shot('debug-3-modes', 2, 2),
    _Shot('debug-3-owners', 2, 3),
    _Shot('debug-atlas', 2, 4),
    _Shot('debug-1-cover', 0, 5),
  ];
  int _shotIndex = -1, _shotFrames = 0;
  bool get _reviewing => _auto && _t >= 32;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    _load();
  }

  Future<void> _load() async {
    try {
      final bin = await rootBundle.load('assets/store.bin');
      final info = jsonDecode(await rootBundle.loadString('assets/store.json')) as Map<String, Object?>;
      info['atlasBytes'] = await rootBundle.load('assets/atlas.bin');
      final lib = await gpu.ShaderLibrary.fromAsset('build/shaderbundles/store.shaderbundle');
      if (lib == null) throw StateError('shader bundle missing');
      _store = _Store(bin, info, lib);
      _ticker.start();
    } catch (e, s) {
      setState(() => _error = '$e\n$s');
    }
  }

  void _timings(List<ui.FrameTiming> ts) {
    for (final t in ts) {
      _raster.add(t.rasterDuration.inMicroseconds / 1000);
      _build.add(t.buildDuration.inMicroseconds / 1000);
    }
    _trim(_raster);
    _trim(_build);
  }

  void _trim(List<double> l) {
    if (l.length > 240) l.removeRange(0, l.length - 240);
  }

  // A Ticker stops for good when its callback throws (it never schedules
  // the next tick), so everything here is caught and shown on screen. The
  // first ticks on Android can come before the window has a size; those
  // are skipped instead of drawing into a 0 x 0 target.
  void _tick(Duration now) {
    try {
      _frame(now);
    } catch (e, s) {
      // The stress copies (several draws of the whole store in one pass)
      // failed on the Pixel's Vulkan backend ("Failed to append draw");
      // drop back to one store and keep going rather than stop.
      if (_copies > 1) {
        debugPrint('SPIKE copies $_copies failed, back to 1: $e');
        _copies = 1;
        return;
      }
      // Then the newest passes, one at a time, noted on screen so the
      // screenshot says which one this phone could not draw.
      final store = _store;
      final at = store?.stage ?? '';
      if (store != null && store.useCover) {
        store.useCover = false;
        setState(() => _dropped.add('shade under shelves (failed in $at: $e)'));
        return;
      }
      if (store != null && store.useGlass) {
        store.useGlass = false;
        setState(() => _dropped.add('glass (failed in $at: $e)'));
        return;
      }
      if (store != null && store.useOutline) {
        store.useOutline = false;
        setState(() => _dropped.add('outline and pixel finish (failed in $at: $e)'));
        return;
      }
      if (store != null && !store.usePlain) {
        store.usePlain = true;
        setState(() => _dropped.add('textures and lamp light: plain colours instead (failed in $at: $e)'));
        return;
      }
      _ticker.stop();
      setState(() => _error = '${_dropped.map((d) => 'Turned off: $d\n').join()}Failed in ${_store?.stage}: $e\n$s');
    }
  }

  void _frame(Duration now) {
    final store = _store;
    if (store == null || !mounted) return;
    if (_last != null) {
      final dt = (now - _last!).inMicroseconds / 1000;
      _intervals.add(dt);
      _trim(_intervals);
      _t += dt / 1000;
    }
    if (_t - _logged >= 5) {
      _logged = _t;
      debugPrint('SPIKE t=${_t.toStringAsFixed(0)}s copies=$_copies grid=${_image?.width}x${_image?.height} '
          'interval=${_stat(_intervals)} raster=${_stat(_raster)} build=${_stat(_build)} encode=${_stat(_encode)}');
      if (_auto) {
        final next = _t < 10 ? 1 : (_t < 20 ? 2 : (_t < 32 ? 4 : 1));
        if (next != _copies) {
          _copies = next;
          _intervals.clear();
          _raster.clear();
          _encode.clear();
        }
      }
    }
    _last = now;
    final size = MediaQuery.sizeOf(context);
    if (size.shortestSide < 1) return;
    // About 240 art pixels across the short side: chunky, the pixel-art
    // look, at the cost of detail far away.
    final k = _fine ? 1.0 : 240 / size.shortestSide;
    final w = (size.width * k).round(), h = (size.height * k).round();
    final sw = Stopwatch()..start();
    // AUTO, after the timing run: the review shots, 10 s each. Each logs
    // 'SPIKE shot N' once it has been on screen a few frames, which the
    // emulator script waits for before it takes the screenshot.
    _Shot? shot;
    if (_auto && _t >= 32) {
      final i = (_t - 32) ~/ 10;
      if (i < _shots.length) {
        shot = _shots[i];
        _shotFrames = i == _shotIndex ? _shotFrames + 1 : 0;
        _shotIndex = i;
        if (_shotFrames == 3) debugPrint('SPIKE shot $i ${shot.name}');
      } else if (_shotIndex < _shots.length) {
        _shotIndex = _shots.length;
        debugPrint('SPIKE shots done');
      }
    }
    final walker = _walker ??= _Walker(store);
    if (!_auto && _last != null) {
      final dt = math.min(.05, (_intervals.isEmpty ? 16 : _intervals.last) / 1000);
      final keys = HardwareKeyboard.instance.logicalKeysPressed;
      bool down(LogicalKeyboardKey a, LogicalKeyboardKey b) => keys.contains(a) || keys.contains(b);
      final ws = (down(LogicalKeyboardKey.keyW, LogicalKeyboardKey.arrowUp) ? 1.0 : 0.0) - (down(LogicalKeyboardKey.keyS, LogicalKeyboardKey.arrowDown) ? 1.0 : 0.0);
      final ad = (down(LogicalKeyboardKey.keyD, LogicalKeyboardKey.arrowRight) ? 1.0 : 0.0) - (down(LogicalKeyboardKey.keyA, LogicalKeyboardKey.arrowLeft) ? 1.0 : 0.0);
      walker.step(dt, ws == 0 && ad == 0 ? null : Offset(ad, -ws), _look == Offset.zero ? null : _look);
      _look = Offset.zero;
    }
    final img = store.render(w, h, _t, _copies,
        view: shot == null ? (_auto ? null : walker.view) : _Store.views[shot.view], debug: shot?.debug ?? 0);
    _encode.add(sw.elapsedMicroseconds / 1000);
    _trim(_encode);
    setState(() => _image = img);
  }


  @override
  void dispose() {
    _ticker.dispose();
    SchedulerBinding.instance.removeTimingsCallback(_timings);
    super.dispose();
  }

  static String _stat(List<double> l) {
    if (l.isEmpty) return '-';
    final s = [...l]..sort();
    double q(double f) => s[math.min(s.length - 1, (s.length * f).floor())];
    return '${q(.5).toStringAsFixed(1)} / ${q(.95).toStringAsFixed(1)} ms';
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final img = _image;
    final fps = _intervals.isEmpty ? 0 : 1000 / (_intervals.reduce((a, b) => a + b) / _intervals.length);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        if (img != null) Positioned.fill(child: RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.none)),
        Positioned.fill(
          child: KeyboardListener(
            focusNode: _keys,
            autofocus: true,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _pointers[e.pointer] = (e.localPosition, e.localPosition, e.timeStamp, 0),
              onPointerMove: (e) {
                final p = _pointers[e.pointer];
                if (p == null) return;
                _look += e.localPosition - p.$2;
                _pointers[e.pointer] = (p.$1, e.localPosition, p.$3, p.$4 + (e.localPosition - p.$2).distance);
              },
              onPointerUp: (e) {
                final p = _pointers.remove(e.pointer);
                // A tap (short, barely moved): walk to that spot on the floor.
                if (p == null || p.$4 > 12 || e.timeStamp - p.$3 > const Duration(milliseconds: 350)) return;
                final size = MediaQuery.sizeOf(context);
                _walker?.walkTo(e.localPosition.dx / size.width, e.localPosition.dy / size.height, size.width / size.height);
              },
              onPointerCancel: (e) => _pointers.remove(e.pointer),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: DefaultTextStyle(
              style: const TextStyle(color: Colors.white, fontSize: 13, fontFamily: 'monospace', backgroundColor: Color(0xaa000000)),
              child: _error == null && _reviewing
                  ? const SizedBox.shrink()
                  : _error != null
                  ? SingleChildScrollView(child: Text('Error: $_error'))
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('GPU store spike  ${fps.toStringAsFixed(0)} fps'),
                      for (final d in _dropped) Text('Turned off: $d'),
                      Text('objects ${store?.objects ?? 0} x$_copies, triangles ${(store?.triangles ?? 0) * _copies}, lamps ${store?.lights ?? 0}'),
                      Text('grid ${img?.width ?? 0}x${img?.height ?? 0}${_fine ? ' (full res)' : ' (art pixels)'}'),
                      Text('frame interval p50/p95  ${_stat(_intervals)}'),
                      Text('GPU raster     p50/p95  ${_stat(_raster)}'),
                      Text('UI build       p50/p95  ${_stat(_build)}'),
                      Text('encode+submit  p50/p95  ${_stat(_encode)}'),
                    ]),
            ),
          ),
        ),
        if (!_reviewing) Positioned(
          right: 8,
          bottom: 24,
          child: Column(children: [
            FilledButton(onPressed: () => setState(() => _fine = !_fine), child: Text(_fine ? 'Full res' : 'Art pixels')),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => setState(() => _store?.flipV = !(_store?.flipV ?? false)), child: const Text('Flip')),
          ]),
        ),
      ]),
    );
  }
}

/// First-person walking through the store: where the eye is and where it
/// looks, kept out of walls and out of anything standing on the floor
/// (each object's footprint, from the store's own triangles).
class _Walker {
  _Walker(_Store store)
      : _room = store.room,
        _blocks = store.footprints() {
    x = _room[0] / 2;
    y = _room[1] * .55;
    // Start clear of anything.
    for (var i = 0; i < 40 && _blocked(x, y); i++) {
      x += 150;
    }
    debugPrint('SPIKE walker at ${x.round()},${y.round()} footprints ${_blocks.length}');
  }

  final List<double> _room;
  final List<(double, double, double, double)> _blocks;
  double x = 0, y = 0, yaw = -math.pi / 2, pitch = -.08;

  static const _body = 250.0; // mm, half the width of a person
  static const _speed = 1400.0; // mm a second at full stick

  (double, double, double, double, double) get view => (x, y, 1600, yaw * 180 / math.pi, -pitch * 180 / math.pi);

  /// Where a tap sends the walker: the floor point under screen point
  /// ([u], [v], 0 to 1 across and down), if the floor is there.
  (double, double)? _target;

  void walkTo(double u, double v, double aspect) {
    final t = math.tan(_Store.fovY(aspect) / 2);
    final cp = math.cos(pitch), sp = math.sin(pitch);
    final f = (math.cos(yaw) * cp, math.sin(yaw) * cp, sp);
    final r = (math.sin(yaw), -math.cos(yaw), 0.0);
    final up = (-math.cos(yaw) * sp, -math.sin(yaw) * sp, cp);
    final nx = (2 * u - 1) * t * aspect, ny = (1 - 2 * v) * t;
    final d = (f.$1 + r.$1 * nx + up.$1 * ny, f.$2 + r.$2 * nx + up.$2 * ny, f.$3 + r.$3 * nx + up.$3 * ny);
    if (d.$3 > -1e-3) return; // at or above the horizon: no floor there
    final k = 1600 / -d.$3;
    _target = (x + d.$1 * k, y + d.$2 * k);
  }

  void step(double dt, Offset? stick, Offset? look) {
    if (look != null) {
      // Grab the scene, as the app's room does: drag right and the view
      // turns left, drag down and it looks up.
      yaw += look.dx * .006;
      pitch = (pitch + look.dy * .004).clamp(-1.1, .9);
    }
    if (stick != null) {
      _target = null;
    } else if (_target case (final tx, final ty)) {
      // Walk toward the tapped spot; stop there, or where something is in
      // the way.
      final ex = tx - x, ey = ty - y, d = math.sqrt(ex * ex + ey * ey);
      final stepLen = _speed * dt;
      if (d <= stepLen) {
        if (!_blocked(tx, ty)) {
          x = tx;
          y = ty;
        }
        _target = null;
        return;
      }
      final nx = x + ex / d * stepLen, ny = y + ey / d * stepLen;
      final ox = x, oy = y;
      if (!_blocked(nx, y)) x = nx;
      if (!_blocked(x, ny)) y = ny;
      if (x == ox && y == oy) _target = null;
      return;
    }
    if (stick == null) return;
    final fwd = (-stick.dy).clamp(-1.0, 1.0), side = stick.dx.clamp(-1.0, 1.0);
    final dx = (math.cos(yaw) * fwd + math.sin(yaw) * side) * _speed * dt;
    final dy = (math.sin(yaw) * fwd - math.cos(yaw) * side) * _speed * dt;
    // Slide along whatever is in the way, one axis at a time.
    if (!_blocked(x + dx, y)) x += dx;
    if (!_blocked(x, y + dy)) y += dy;
  }

  bool _blocked(double px, double py) {
    if (px < _body || py < _body || px > _room[0] - _body || py > _room[1] - _body) return true;
    for (final (x0, y0, x1, y1) in _blocks) {
      if (px > x0 - _body && px < x1 + _body && py > y0 - _body && py < y1 + _body) return true;
    }
    return false;
  }
}

/// One review shot: its name (the screenshot's file), which view, which
/// review aid (0 none, 1 unlit paint, 2 paint modes, 3 owners).
class _Shot {
  const _Shot(this.name, this.view, this.debug);
  final String name;
  final int view, debug;
}

/// The store on the GPU: one vertex buffer of triangles (position,
/// normal, colour), one pipeline, a depth buffer.
class _Store {
  _Store(ByteData bin, Map<String, Object?> info, gpu.ShaderLibrary lib)
      : triangles = info['triangles'] as int,
        glass = (info['glass'] as int?) ?? 0,
        objects = info['objects'] as int,
        room = [for (final x in info['room'] as List) (x as num).toDouble()],
        _lights = (info['lights'] as List).cast<Map<String, Object?>>(),
        lights = (info['lights'] as List).length {
    _bin = bin;
    _vertices = gpu.gpuContext.createDeviceBufferWithCopy(bin);
    final vert = lib['StoreVertex']!, frag = lib['StoreFragment']!;
    _pipeline = gpu.gpuContext.createRenderPipeline(vert, frag);
    _frameSlot = vert.getUniformSlot('FrameInfo');
    _fragSlot = frag.getUniformSlot('FragInfo');
    _fragInfo = _packLights();
    // The texture atlas: every panel's artwork and the floor and wall
    // finishes, each with its coarser levels beside it.
    final size = [for (final x in info['atlas'] as List) (x as num).toInt()];
    _atlas = gpu.gpuContext.createTexture(gpu.StorageMode.hostVisible, size[0], size[1]);
    _atlas.overwrite(info['atlasBytes']! as ByteData);
    _atlasTex = frag.getUniformSlot('atlas_tex');
    if (size[0] != 2048 || size[1] != 2048) throw StateError('atlas must be 2048 x 2048 (store.frag kAtlas), got $size');
    debugPrint('SPIKE uniforms size=${_fragSlot.sizeInBytes} eye=${_fragSlot.getMemberOffsetInBytes('eye')} '
        'settings=${_fragSlot.getMemberOffsetInBytes('settings')} light_pos=${_fragSlot.getMemberOffsetInBytes('light_pos')} '
        'light_dir=${_fragSlot.getMemberOffsetInBytes('light_dir')} light_tint=${_fragSlot.getMemberOffsetInBytes('light_tint')} '
        'room=${_fragSlot.getMemberOffsetInBytes('room')}');
    _heightTex = frag.getUniformSlot('height_tex');
    final roomAt = _fragSlot.getMemberOffsetInBytes('room') ?? 32;
    _fragInfo
      ..setFloat32(roomAt, room[0] / 1000, Endian.little)
      ..setFloat32(roomAt + 4, room[1] / 1000, Endian.little);
    _heightPipeline = gpu.gpuContext.createRenderPipeline(vert, lib['HeightFragment']!);
    _idPipeline = gpu.gpuContext.createRenderPipeline(vert, lib['IdFragment']!);
    _plainPipeline = gpu.gpuContext.createRenderPipeline(vert, lib['PlainFragment']!);
    final quad = lib['QuadVertex']!, outline = lib['OutlineFragment']!;
    _outlinePipeline = gpu.gpuContext.createRenderPipeline(quad, outline);
    _outlineInfo = outline.getUniformSlot('OutlineInfo');
    _colourTex = outline.getUniformSlot('colour_tex');
    _idTex = outline.getUniformSlot('id_tex');
    _quad = gpu.gpuContext.createDeviceBufferWithCopy(ByteData.sublistView(Float32List.fromList([-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1])));
  }

  late final gpu.Texture _atlas;
  late final gpu.UniformSlot _heightTex;

  /// Passes that can be turned off if this GPU fails to draw them.
  bool useCover = true, useGlass = true, useOutline = true, usePlain = false;

  /// Which pass was being recorded (named in an error).
  String stage = '';
  late final gpu.RenderPipeline _plainPipeline;

  /// Stands in for the overhead map when it is off: nothing above anywhere.
  late final gpu.Texture _noCover = (() {
    final t = gpu.gpuContext.createTexture(gpu.StorageMode.hostVisible, 1, 1);
    t.overwrite(ByteData.sublistView(Uint8List.fromList([0, 0, 255, 255])));
    return t;
  })();
  gpu.Texture get _coverTex => useCover ? _heights! : _noCover;
  late final gpu.RenderPipeline _heightPipeline;

  /// The overhead map ([_drawHeights]): drawn once, the store holds still.
  gpu.Texture? _heights;

  /// The height of the highest surface over each spot of the floor, seen
  /// straight down (height.frag); 2048 x 2048 over the room, about 5 mm a
  /// texel in a 10 m room.
  void _drawHeights(gpu.CommandBuffer cmd) {
    const size = 2048;
    final map = gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, size, size);
    final depth = gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, size, size, format: gpu.gpuContext.defaultDepthStencilFormat);
    final (l, r) = (room[0], room[1]);
    // Room x across, y up the map; higher z nearer (depth 1 - z / 4 m).
    final ortho = vm.Matrix4.zero()
      ..setEntry(0, 0, 2 / l)
      ..setEntry(0, 3, -1)
      ..setEntry(1, 1, 2 / r)
      ..setEntry(1, 3, -1)
      ..setEntry(2, 2, -1 / 4000)
      ..setEntry(2, 3, 1)
      ..setEntry(3, 3, 1);
    final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(
      gpu.ColorAttachment(texture: map, clearValue: vm.Vector4(0, 0, 1, 1)),
      depthStencilAttachment: gpu.DepthStencilAttachment(texture: depth, depthClearValue: 1),
    ));
    pass
      ..bindPipeline(_heightPipeline)
      ..setDepthWriteEnable(true)
      ..setDepthCompareOperation(gpu.CompareFunction.less)
      ..setCullMode(gpu.CullMode.none)
      ..bindVertexBuffer(gpu.BufferView(_vertices, offsetInBytes: 0, lengthInBytes: (triangles - glass) * _triangleBytes))
      ..bindUniform(_frameSlot, _host.emplace(ByteData.sublistView(Float32List.fromList(ortho.storage))))
      ..draw((triangles - glass) * 3);
    _heights = map;
  }
  late final gpu.UniformSlot _atlasTex;
  late final gpu.RenderPipeline _idPipeline, _outlinePipeline;
  late final gpu.UniformSlot _outlineInfo, _colourTex, _idTex;
  late final gpu.DeviceBuffer _quad;

  /// The scene's colour, owner+distance and depth targets, made again only
  /// when the size changes.
  (gpu.Texture, gpu.Texture, gpu.Texture)? _scene;
  (gpu.Texture, gpu.Texture, gpu.Texture) _sceneTargets(int w, int h) {
    final s = _scene;
    if (s != null && s.$1.width == w && s.$1.height == h) return s;
    return _scene = (
      gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h),
      gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h),
      gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h, format: gpu.gpuContext.defaultDepthStencilFormat),
    );
  }

  final int triangles, glass, objects, lights;
  late final ByteData _bin;

  /// Each object's footprint on the floor (x0, y0, x1, y1, mm), for those
  /// that stand on it and reach above the knee; things on the walls, up
  /// in the ceiling or low on the floor (a rug, a cable) are walked past.
  List<(double, double, double, double)> footprints() {
    final f = _bin.buffer.asFloat32List(_bin.offsetInBytes, _bin.lengthInBytes ~/ 4);
    final box = <int, List<double>>{};
    for (var i = 0; i + 20 <= (triangles - glass) * 60; i += 20) {
      final owner = f[i + 9].round();
      if (owner == 0) continue;
      final b = box.putIfAbsent(owner, () => [1e9, 1e9, 1e9, -1e9, -1e9, -1e9]);
      for (var k = 0; k < 3; k++) {
        b[k] = math.min(b[k], f[i + k]);
        b[k + 3] = math.max(b[k + 3], f[i + k]);
      }
    }
    return [
      for (final b in box.values)
        if (b[2] < 150 && b[5] > 450 && b[0] > 60 && b[1] > 60 && b[3] < room[0] - 60 && b[4] < room[1] - 60) (b[0], b[1], b[3], b[4]),
    ];
  }
  final List<double> room;
  final List<Map<String, Object?>> _lights;
  late final gpu.DeviceBuffer _vertices;
  late final gpu.RenderPipeline _pipeline;
  late final gpu.UniformSlot _frameSlot, _fragSlot;
  late final ByteData _fragInfo;
  final _host = gpu.gpuContext.createHostBuffer();
  final _targets = <(gpu.Texture, gpu.Texture)>[];
  int _flip = 0;

  ByteData _packLights() {
    final slot = _fragSlot;
    // eye, settings, room, 3 x 48 lights: 147 vec4s (std140).
    final bytes = ByteData(math.max(slot.sizeInBytes ?? 0, 16 * 3 + 48 * 48));
    final pos = slot.getMemberOffsetInBytes('light_pos') ?? 48;
    final dir = slot.getMemberOffsetInBytes('light_dir') ?? 48 + 768;
    final tint = slot.getMemberOffsetInBytes('light_tint') ?? 48 + 1536;
    final set = slot.getMemberOffsetInBytes('settings') ?? 16;
    void v4(int at, double x, double y, double z, double w) {
      bytes
        ..setFloat32(at, x, Endian.little)
        ..setFloat32(at + 4, y, Endian.little)
        ..setFloat32(at + 8, z, Endian.little)
        ..setFloat32(at + 12, w, Endian.little);
    }

    final n = math.min(48, _lights.length);
    // Ambient low enough that the lamps' colour shows; 6 bands; lit faces
    // up to 1.45 x.
    v4(set, .36, 6, n.toDouble(), 1.6);
    for (var i = 0; i < n; i++) {
      final l = _lights[i];
      List<double> f(String k) => [for (final x in l[k] as List) (x as num).toDouble()];
      final at = f('at'), d = f('dir'), t = f('tint');
      v4(pos + 16 * i, at[0] / 1000, at[1] / 1000, at[2] / 1000, (l['power'] as num).toDouble());
      v4(dir + 16 * i, d[0], d[1], d[2], (l['cone'] as num).toDouble());
      v4(tint + 16 * i, t[0], t[1], t[2], (l['range'] as num).toDouble() / 1000);
    }
    return bytes;
  }

  (gpu.Texture, gpu.Texture) _target(int w, int h) {
    _flip = (_flip + 1) % 2;
    while (_targets.length < 2) {
      _targets.add(_make(w, h));
    }
    var t = _targets[_flip];
    if (t.$1.width != w || t.$1.height != h) _targets[_flip] = t = _make(w, h);
    return t;
  }

  (gpu.Texture, gpu.Texture) _make(int w, int h) => (
        gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h),
        gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, 1, 1),
      );

  static const views = [
    (4300.0, 5200.0, 1600.0, 228.0, 8.0),
    (2600.0, 3600.0, 1600.0, 262.0, 6.0),
    (2500.0, 3300.0, 1600.0, 270.0, 28.0),
  ];

  /// One frame [t] seconds into the walk, [w] x [h] pixels; [view] holds
  /// the camera still at eye (a, b, z), yaw and pitch in degrees.
  ui.Image render(int w, int h, double t, int copies, {(double, double, double, double, double)? view, int debug = 0}) {
    final (output, _) = _target(w, h);
    final (color, ids, depth) = _sceneTargets(w, h);
    // The walk: a slow loop through the middle of the store at eye
    // height, looking ahead and a little across.
    final (l, r) = (room[0], room[1]);
    final a = t * .12;
    var eye = vm.Vector3(l / 2 + l * .32 * math.cos(a), r / 2 + r * .3 * math.sin(a), 1600);
    var yaw = a + math.pi / 2 + .5 * math.sin(t * .3);
    var pitch = -.12;
    // The CPU store's review views (storeViews in core store.dart), so the
    // two renderers can be compared picture for picture.
    if (view case final v?) {
      eye = vm.Vector3(v.$1, v.$2, v.$3);
      yaw = v.$4 * math.pi / 180;
      pitch = -v.$5 * math.pi / 180;
    }
    final look = vm.Vector3(math.cos(yaw) * math.cos(pitch), math.sin(yaw) * math.cos(pitch), math.sin(pitch));
    final viewM = vm.makeViewMatrix(eye, eye + look, vm.Vector3(0, 0, 1));
    // 50 degrees top to bottom on a portrait phone; depth 0 to 1.
    final fovY = _Store.fovY(w / h);
    final focal = h / 2 / math.tan(fovY / 2);
    // Near plane 100 mm (the walker keeps 250 mm from everything): 2.5 x
    // the depth precision of 40 mm, so close faces never trade places.
    final proj = _perspective(fovY, w / h, 100, 20000);

    final cmd = gpu.gpuContext.createCommandBuffer();
    stage = 'shade map';
    if (useCover && _heights == null) _drawHeights(cmd);
    final frag = ByteData(_fragInfo.lengthInBytes)..buffer.asUint8List().setAll(0, _fragInfo.buffer.asUint8List());
    final eyeAt = _fragSlot.getMemberOffsetInBytes('eye') ?? 0;
    frag
      ..setFloat32(eyeAt, eye.x / 1000, Endian.little)
      ..setFloat32(eyeAt + 4, eye.y / 1000, Endian.little)
      ..setFloat32(eyeAt + 8, eye.z / 1000, Endian.little)
      ..setFloat32(eyeAt + 12, focal, Endian.little);
    if (debug == 1 || debug == 2 || debug == 4 || debug == 5) {
      final set = _fragSlot.getMemberOffsetInBytes('settings') ?? 16;
      frag.setFloat32(set + 4, debug == 4 ? -3 : (debug == 5 ? -4 : -debug.toDouble()), Endian.little);
    }
    final fragView = _host.emplace(frag);
    final mvps = [
      for (var c = 0; c < copies; c++)
        // Extra copies stand beside the store (stress only).
        _host.emplace(ByteData.sublistView(Float32List.fromList((proj * viewM * vm.Matrix4.translationValues(0, c * (r + 500), 0)).storage))),
    ];

    // 1. The lit scene. 2. The same triangles again, writing which object
    // each pixel is and how far. 3. The outline over the lit scene.
    for (final (target, pipeline, clear) in [
      (color, usePlain ? _plainPipeline : _pipeline, vm.Vector4(.05, .05, .07, 1)),
      if (useOutline) (ids, _idPipeline, vm.Vector4(1, 1, 1, 1)),
    ]) {
      stage = pipeline == _idPipeline ? 'id pass' : (usePlain ? 'plain pass' : 'lit pass');
      final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(
        gpu.ColorAttachment(texture: target, clearValue: clear),
        depthStencilAttachment: gpu.DepthStencilAttachment(texture: depth, depthClearValue: 1),
      ));
      pass
        ..bindPipeline(pipeline)
        ..setDepthWriteEnable(true)
        ..setDepthCompareOperation(gpu.CompareFunction.less)
        ..setCullMode(gpu.CullMode.none);
      // Opaque triangles first; then (lit pass only) the glass, blended
      // over them, tested against depth but not writing it, so nothing
      // behind a pane is lost.
      final opaque = triangles - glass;
      for (final mvp in mvps) {
        pass
          ..bindVertexBuffer(gpu.BufferView(_vertices, offsetInBytes: 0, lengthInBytes: opaque * _triangleBytes))
          ..bindUniform(_frameSlot, mvp);
        if (pipeline == _pipeline) {
          pass
            ..bindUniform(_fragSlot, fragView)
            ..bindTexture(_atlasTex, _atlas)
            ..bindTexture(_heightTex, _coverTex);
        }
        pass.draw(opaque * 3);
      }
      if (pipeline == _pipeline && glass > 0 && useGlass) {
        stage = 'glass';
        pass
          ..setDepthWriteEnable(false)
          ..setColorBlendEnable(true)
          ..setColorBlendEquation(gpu.ColorBlendEquation());
        for (final mvp in mvps) {
          pass
            ..bindVertexBuffer(gpu.BufferView(_vertices, offsetInBytes: opaque * _triangleBytes, lengthInBytes: glass * _triangleBytes))
            ..bindUniform(_frameSlot, mvp)
            ..bindUniform(_fragSlot, fragView)
            ..bindTexture(_atlasTex, _atlas)
            ..bindTexture(_heightTex, _coverTex)
            ..draw(glass * 3);
        }
      }
    }
    if (!useOutline) {
      cmd.submit();
      _host.reset();
      return color.asImage();
    }
    stage = 'outline pass';
    final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(gpu.ColorAttachment(texture: output)));
    final info = ByteData(_outlineInfo.sizeInBytes ?? 32);
    final texel = _outlineInfo.getMemberOffsetInBytes('texel') ?? 0, ink = _outlineInfo.getMemberOffsetInBytes('ink') ?? 16;
    info
      ..setFloat32(texel, 1 / w, Endian.little)
      ..setFloat32(texel + 4, 1 / h, Endian.little)
      ..setFloat32(texel + 8, flipV ? 1 : 0, Endian.little)
      ..setFloat32(texel + 12, debug == 3 ? 1 : 0, Endian.little)
      // 0xff17131f, the CPU outline's ink.
      ..setFloat32(ink, 0x17 / 255, Endian.little)
      ..setFloat32(ink + 4, 0x13 / 255, Endian.little)
      ..setFloat32(ink + 8, 0x1f / 255, Endian.little)
      ..setFloat32(ink + 12, 1, Endian.little);
    pass
      ..bindPipeline(_outlinePipeline)
      ..bindUniform(_outlineInfo, _host.emplace(info))
      ..bindTexture(_colourTex, color)
      ..bindTexture(_idTex, ids)
      ..bindVertexBuffer(gpu.BufferView(_quad, offsetInBytes: 0, lengthInBytes: _quad.sizeInBytes))
      ..draw(6);
    cmd.submit();
    _host.reset();
    return output.asImage();
  }

  /// The camera's field of view top to bottom for a screen [aspect] (width
  /// / height) wide.
  static double fovY(double aspect) => 2 * math.atan(math.max(math.tan(25 * math.pi / 180), math.tan(37.5 * math.pi / 180)));

  /// Bytes per triangle in the vertex buffer (3 vertices of 20 floats).
  static const _triangleBytes = 3 * 20 * 4;

  /// Whether render targets read back upside down on this backend.
  bool flipV = false;

  /// A perspective projection with depth 0 (near) to 1 (far).
  static vm.Matrix4 _perspective(double fovY, double aspect, double near, double far) {
    final f = 1 / math.tan(fovY / 2);
    return vm.Matrix4.zero()
      ..setEntry(0, 0, f / aspect)
      ..setEntry(1, 1, f)
      ..setEntry(2, 2, far / (near - far))
      ..setEntry(2, 3, near * far / (near - far))
      ..setEntry(3, 2, -1);
  }
}
