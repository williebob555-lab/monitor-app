// The room and the store drawn on the GPU (Flutter GPU, Impeller): one
// vertex buffer of the room's triangles (gpu_mesh.dart) drawn at the
// pixel-art grid with a real depth buffer, lit per pixel by the room's
// lamps in hard bands, then an outline pass that inks each object's edge
// and finishes the colours. Either camera works: the first-person eye
// (the store) and the room's overhead corner view (orthographic).
//
// Where Flutter GPU is not there (Impeller off, as on some desktops) or a
// pass fails on a device, [GpuRoomRenderer.load] returns null or the
// renderer turns that pass off; with nothing left it reports [failed] and
// the room is drawn on the CPU as before.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:monitor_core/monitor_core.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'gpu_mesh.dart';

class GpuRoomRenderer {
  GpuRoomRenderer._(this._lib);

  /// The renderer, or null where this device can't draw with Flutter GPU.
  static Future<GpuRoomRenderer?> load() async {
    try {
      final lib = await gpu.ShaderLibrary.fromAsset('build/shaderbundles/room.shaderbundle');
      if (lib == null) {
        whyNot = 'no shader library';
        return null;
      }
      final r = GpuRoomRenderer._(lib);
      r._setUp();
      return r;
    } catch (e) {
      debugPrint('GPU room: not available ($e)');
      whyNot = '$e'.split('\n').first;
      return null;
    }
  }

  /// Why [load] gave no renderer, for the device log.
  static String? whyNot;

  final gpu.ShaderLibrary _lib;
  late final gpu.RenderPipeline _pipeline, _plainPipeline, _flatPipeline, _idPipeline, _heightPipeline, _outlinePipeline, _copyPipeline;
  late final gpu.UniformSlot _frameSlot, _fragSlot, _atlasTex, _heightTex, _outlineInfo, _colourTex, _idTex;
  late final gpu.UniformSlot _plainFrame, _plainAtlas, _idFrame, _heightFrame, _copySrc;
  late final gpu.DeviceBuffer _quad;
  final _host = gpu.gpuContext.createHostBuffer();

  void _setUp() {
    final vert = _lib['StoreVertex']!, frag = _lib['StoreFragment']!;
    _pipeline = gpu.gpuContext.createRenderPipeline(vert, frag);
    final plain = _lib['PlainFragment']!;
    _plainPipeline = gpu.gpuContext.createRenderPipeline(vert, plain);
    _plainAtlas = plain.getUniformSlot('atlas_tex');
    _flatPipeline = gpu.gpuContext.createRenderPipeline(vert, _lib['FlatFragment']!);
    _idPipeline = gpu.gpuContext.createRenderPipeline(vert, _lib['IdFragment']!);
    _heightPipeline = gpu.gpuContext.createRenderPipeline(vert, _lib['HeightFragment']!);
    _frameSlot = vert.getUniformSlot('FrameInfo');
    _plainFrame = _frameSlot;
    _idFrame = _frameSlot;
    _heightFrame = _frameSlot;
    _fragSlot = frag.getUniformSlot('FragInfo');
    _atlasTex = frag.getUniformSlot('atlas_tex');
    _heightTex = frag.getUniformSlot('height_tex');
    final quad = _lib['QuadVertex']!, outline = _lib['OutlineFragment']!;
    _outlinePipeline = gpu.gpuContext.createRenderPipeline(quad, outline);
    _outlineInfo = outline.getUniformSlot('OutlineInfo');
    _colourTex = outline.getUniformSlot('colour_tex');
    _idTex = outline.getUniformSlot('id_tex');
    final copy = _lib['CopyFragment']!;
    _copyPipeline = gpu.gpuContext.createRenderPipeline(quad, copy);
    _copySrc = copy.getUniformSlot('src_tex');
    _quad = gpu.gpuContext.createDeviceBufferWithCopy(ByteData.sublistView(Float32List.fromList([-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1])));
    // Review builds can start on a fallback look: --dart-define=GPU_LOOK=plain|flat.
    const look = String.fromEnvironment('GPU_LOOK');
    if (look == 'plain' || look == 'flat') usePlain = true;
    if (look == 'flat') useFlat = true;
    _imageTexture(Uint8List.fromList([0, 0, 255, 255]), 1, 1).then((t) {
      if (t != null) _noCoverImage = t;
    });
  }

  /// A self-test of which kinds of draw this GPU accepts, one tiny draw
  /// each, in words for the device log: the Pixel (Vulkan) refuses some
  /// ("Failed to append draw") that OpenGL ES draws, and this narrows down
  /// which ingredient it is (a depth buffer, a uniform in either stage, a
  /// texture, and which kind of texture).
  Future<String> probe() async {
    const n = 4;
    final results = <String>[];
    final image = await _imageTexture(Uint8List.fromList(List.filled(n * n * 4, 200)), n, n);
    gpu.Texture? copied;
    try {
      if (image != null) copied = image.mipLevelCount > 1 ? _oneLevel(image) : image;
      results.add('copy ${image == null ? 'no image' : 'ok (image mips ${image.mipLevelCount})'}');
    } catch (e) {
      results.add('copy FAIL $e');
    }
    gpu.Texture? host;
    try {
      host = gpu.gpuContext.createTexture(gpu.StorageMode.hostVisible, n, n)..overwrite(ByteData.sublistView(Uint8List.fromList(List.filled(n * n * 4, 200))));
    } catch (e) {
      results.add('host texture FAIL $e');
    }
    final target = gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, n, n);
    final depth = gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, n, n, format: gpu.gpuContext.defaultDepthStencilFormat);
    // One triangle over the target, in the room vertex format.
    final tri = Float32List(3 * gpuVertexFloats);
    for (final (i, (x, y)) in [(-1.0, -1.0), (3.0, -1.0), (-1.0, 3.0)].indexed) {
      final o = i * gpuVertexFloats;
      tri
        ..[o] = x
        ..[o + 1] = y
        ..[o + 5] = 1 // normal up
        ..[o + 6] = 1
        ..[o + 7] = 1
        ..[o + 8] = 1
        ..[o + 9] = 1 // owner
        ..[o + 12] = 1
        ..[o + 13] = 1
        ..[o + 16] = 1
        ..[o + 17] = 1
        ..[o + 19] = 1; // mode: art
    }
    final verts = gpu.gpuContext.createDeviceBufferWithCopy(ByteData.sublistView(tri));
    final frame = ByteData(_frameSlot.sizeInBytes ?? 96);
    final mvp = _frameSlot.getMemberOffsetInBytes('mvp') ?? 0;
    for (final i in [0, 5, 10, 15]) {
      frame.setFloat32(mvp + i * 4, 1, Endian.little);
    }
    final probeFrag = _lib['ProbeUniformFragment'];
    final probePipeline = probeFrag == null ? null : gpu.gpuContext.createRenderPipeline(_lib['StoreVertex']!, probeFrag);
    final probeSlot = probeFrag?.getUniformSlot('ProbeInfo');
    void one(String name, {required bool withDepth, required void Function(gpu.RenderPass p) bind, bool quad = false}) {
      try {
        final cmd = gpu.gpuContext.createCommandBuffer();
        final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(
          gpu.ColorAttachment(texture: target),
          depthStencilAttachment: withDepth ? gpu.DepthStencilAttachment(texture: depth, depthClearValue: 1) : null,
        ));
        if (withDepth) {
          pass
            ..setDepthWriteEnable(true)
            ..setDepthCompareOperation(gpu.CompareFunction.less);
        }
        bind(pass);
        if (quad) {
          pass
            ..bindVertexBuffer(gpu.BufferView(_quad, offsetInBytes: 0, lengthInBytes: _quad.sizeInBytes))
            ..draw(6);
        } else {
          pass
            ..bindVertexBuffer(gpu.BufferView(verts, offsetInBytes: 0, lengthInBytes: verts.sizeInBytes))
            ..draw(3);
        }
        cmd.submit();
        _host.reset();
        results.add('$name ok');
      } catch (e) {
        _host.reset();
        results.add('$name FAIL ${'$e'.replaceAll('Exception: ', '')}');
      }
    }

    ByteData info(int size) => ByteData(size)
      ..setFloat32(0, 1, Endian.little)
      ..setFloat32(4, 1, Endian.little)
      ..setFloat32(8, 1, Endian.little)
      ..setFloat32(12, 1, Endian.little);
    for (final withDepth in [true, false]) {
      final d = withDepth ? 'depth' : 'no depth';
      one('flat $d', withDepth: withDepth, bind: (p) => p
        ..bindPipeline(_flatPipeline)
        ..bindUniform(_frameSlot, _host.emplace(frame)));
      if (probePipeline != null && probeSlot != null) {
        one('frag uniform $d', withDepth: withDepth, bind: (p) => p
          ..bindPipeline(probePipeline)
          ..bindUniform(_frameSlot, _host.emplace(frame))
          ..bindUniform(probeSlot, _host.emplace(info(probeSlot.sizeInBytes ?? 16))));
      }
      for (final (kind, tex) in [('image', copied), ('host', host), ('target', _probeTarget(n))]) {
        if (tex == null) continue;
        one('texture($kind) $d', withDepth: withDepth, bind: (p) => p
          ..bindPipeline(_plainPipeline)
          ..bindUniform(_frameSlot, _host.emplace(frame))
          ..bindTexture(_plainAtlas, tex));
        one('quad texture($kind) $d', withDepth: withDepth, quad: true, bind: (p) => p
          ..bindPipeline(_copyPipeline)
          ..bindTexture(_copySrc, tex));
      }
    }
    if (copied != null) {
      one('outline (quad, uniform, 2 textures)', withDepth: false, quad: true, bind: (p) => p
        ..bindPipeline(_outlinePipeline)
        ..bindUniform(_outlineInfo, _host.emplace(info(_outlineInfo.sizeInBytes ?? 32)))
        ..bindTexture(_colourTex, copied!)
        ..bindTexture(_idTex, copied));
    }
    return results.join('; ');
  }

  /// A small render target with something drawn in it (to sample).
  gpu.Texture? _probeTarget(int n) {
    try {
      final t = gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, n, n);
      final cmd = gpu.gpuContext.createCommandBuffer();
      cmd.createRenderPass(gpu.RenderTarget.singleColor(gpu.ColorAttachment(texture: t, clearValue: vm.Vector4(.5, .5, .5, 1))));
      cmd.submit();
      return t;
    } catch (_) {
      return null;
    }
  }

  /// [src] copied texel for texel into a texture with one level (images
  /// come with a mip chain; the GPU would pick a level by itself where
  /// the shader jumps between the atlas's images, smearing them).
  /// Flutter GPU frees textures and buffers only when Dart's collector
  /// finalizes their handles, and it can't see GPU memory, so every new
  /// one is kept for a long while: the laptop grew to 2.7 GB (2026-12-12).
  /// Everything big is made once and written over: the vertex buffer
  /// (grown by half when too small), the host atlas, the shade map, the
  /// atlas copy.
  gpu.DeviceBuffer? _vertexStore;
  gpu.DeviceBuffer _vertexBuffer(ByteData data) {
    try {
      var b = _vertexStore;
      if (b == null || b.sizeInBytes < data.lengthInBytes) {
        b = _vertexStore = gpu.gpuContext.createDeviceBuffer(gpu.StorageMode.hostVisible, (data.lengthInBytes * 1.5).ceil());
      }
      if (b.overwrite(data)) return b;
    } catch (e) {
      _note('vertex-store', 'reusable vertex buffer failed (${'$e'.split('\n').first}), making one per mesh');
    }
    _vertexStore = null;
    return gpu.gpuContext.createDeviceBufferWithCopy(data);
  }

  /// Meshes and atlases made since the start (for the device log).
  static int meshBuilds = 0, atlasUploads = 0;

  gpu.Texture? _atlasCopy, _heightsMap, _heightsDepth;

  gpu.Texture _oneLevel(gpu.Texture src, {gpu.Texture? into}) {
    final out = into != null && into.width == src.width && into.height == src.height ? into : gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, src.width, src.height);
    final cmd = gpu.gpuContext.createCommandBuffer();
    final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(gpu.ColorAttachment(texture: out)));
    pass
      ..bindPipeline(_copyPipeline)
      ..bindTexture(_copySrc, src)
      ..bindVertexBuffer(gpu.BufferView(_quad, offsetInBytes: 0, lengthInBytes: _quad.sizeInBytes))
      ..draw(6);
    cmd.submit();
    return out;
  }

  /// A texture uploaded the way Flutter uploads its own images (a ui.Image
  /// wrapped for Flutter GPU), device-optimal on every backend. Textures
  /// written from the host (hostVisible + overwrite) work on OpenGL ES but
  /// are the prime suspect for Vulkan phones (the Pixel) failing the lit
  /// pass, which left the room in flat colours (Wilson 2026-12-12).
  /// Null where wrapping is not possible.
  static Future<gpu.Texture?> _imageTexture(Uint8List rgba, int w, int h) async {
    try {
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, done.complete);
      final image = await done.future;
      try {
        return gpu.Texture.fromImage(gpu.gpuContext, image);
      } finally {
        // The texture holds its own reference; the picture's handle would
        // otherwise keep 16+ MB until a garbage collection that may not
        // come (GPU memory is invisible to Dart's collector).
        image.dispose();
      }
    } catch (e) {
      debugPrint('GPU room: image texture not available ($e)');
      _imageWhyNot = '$e'.split('\n').first;
      return null;
    }
  }

  /// Passes turned off because this GPU failed to draw them, newest
  /// first; with all off ([failed]) the CPU draws the room.
  bool useCover = true, useGlass = true, useOutline = true, usePlain = false, useFlat = false;

  /// Called when an uploaded texture is ready (draw again to use it).
  VoidCallback? onReady;
  bool failed = false;

  /// Told each time a pass is turned off (what, and the error): the app
  /// writes it to the device's log, so a phone's failure can be read.
  void Function(String what)? onDrop;

  /// One-off notes for the device log: which atlas the room is drawn with,
  /// and why an upload failed (these used to go only to debugPrint, so a
  /// computer showing no textures left nothing to read; Wilson 2026-12-12).
  void Function(String note)? onNote;
  final _noted = <String>{};
  void _note(String key, String text) {
    if (_noted.add(key)) onNote?.call(text);
  }

  static String? _imageWhyNot;
  final dropped = <String>[];

  /// Which pass was being recorded (named in an error).
  String stage = '';

  GpuMesh? _mesh;
  String? _meshKey;
  gpu.DeviceBuffer? _vertices;
  gpu.Texture? _atlas, _atlasImage, _heights, _noCoverImage;
  String? _atlasKey;
  Timer? _upload;
  int _generation = 0;
  bool _uploadPending = false;
  bool get waitingForAtlas => _uploadPending;

  void dispose() {
    _upload?.cancel();
    _generation++;
    onReady = null;
    onDrop = null;
    onNote = null;
  }
  ByteData? _fragInfo;

  /// The mesh drawn; [key] names what it was built from (the room's
  /// signature), so the same room is not uploaded twice.
  String? get meshKey => _meshKey;
  GpuMesh? get mesh => _mesh;

  void setMesh(GpuMesh mesh, String key) {
    _mesh = mesh;
    _meshKey = key;
    meshBuilds++;
    _vertices = _vertexBuffer(ByteData.sublistView(mesh.vertices));
    // The atlas as an image texture; until it is ready (a few frames),
    // a host-written copy, whose failure doesn't count against the GPU.
    // The same pictures in the same places (a thing moved): keep the
    // uploaded atlas.
    final keep = _atlasKey == mesh.atlasKey && (_atlasImage != null || _uploadPending || _atlas != null);
    _atlasKey = mesh.atlasKey;
    if (keep) {
      _heights = null;
      _fragInfo = _packLights(mesh);
      return;
    }
    _atlasImage = null;
    _upload?.cancel();
    final generation = ++_generation;
    _uploadPending = true;
    try {
      final atlas = _atlas ?? gpu.gpuContext.createTexture(gpu.StorageMode.hostVisible, atlasSize, atlasSize);
      atlas.overwrite(ByteData.sublistView(mesh.atlas));
      _atlas = atlas;
      atlasUploads++;
    } catch (e) {
      _atlas = null;
      _note('host-atlas', 'host atlas texture failed: ${'$e'.split('\n').first}');
    }
    // A moment later, and only if this mesh is still the one drawn (while
    // something is dragged, or pictures arrive, meshes follow each other
    // fast; each upload is 16 MB).
    final pixels = mesh.atlas;
    _upload = Timer(const Duration(milliseconds: 250), () async {
      final t = await _imageTexture(pixels, atlasSize, atlasSize);
      if (generation != _generation) return;
      _uploadPending = false;
      try {
        if (t == null) throw StateError(_imageWhyNot ?? 'image upload failed');
        _atlasImage = t.mipLevelCount > 1 ? (_atlasCopy = _oneLevel(t, into: _atlasCopy)) : t;
        _note('atlas-ok', 'atlas uploaded as an image texture (${t.width}x${t.height}, ${t.mipLevelCount} mips, copied to 1)');
      } catch (e) {
        debugPrint('GPU room: could not copy the atlas ($e)');
        _note('atlas-copy', 'could not copy the atlas: ${'$e'.split('\n').first}');
        if (_atlas == null) {
          failed = true;
          _drop('both texture uploads failed, using CPU');
        }
      }
      onReady?.call();
    });
    _heights = null;
    _fragInfo = _packLights(mesh);
  }

  /// One frame through [cam] for a [logical]-sized view, [w] x [h] art
  /// pixels. [ambient]: the light level everywhere (a closed store is dim
  /// between its lamps; a room keeps its daylight). Null if a pass failed
  /// (it is turned off; the next frame tries without it).
  ///
  /// [extra]: triangles that change every frame (gpu_mesh.dart's format),
  /// drawn with the room's opaque ones.
  void _drop(String what) {
    dropped.add(what);
    onDrop?.call(what);
  }

  ui.Image? render(int w, int h, RoomCamera cam, ui.Size logical, {double ambient = .36, Float32List? extra}) {
    if (failed || _mesh == null) return null;
    final settled = !_uploadPending;
    if (!settled && _atlas == null) return null;
    try {
      return _render(w, h, cam, logical, ambient, extra);
    } catch (e) {
      _host.reset();
      final at = stage;
      debugPrint('GPU room: failed in $at: $e');
      // Still on the host-written textures: wait for the image ones
      // rather than turn anything off.
      if (!settled) return null;
      // Turn off what failed: the pass named, else the next in line.
      if (at == 'shade map' && useCover) {
        useCover = false;
        _drop('shade under shelves (failed in $at: $e)');
      } else if (at == 'glass' && useGlass) {
        useGlass = false;
        _drop('glass (failed in $at: $e)');
      } else if ((at.startsWith('id pass') || at == 'outline pass') && useOutline) {
        useOutline = false;
        _drop('outline (failed in $at: $e)');
      } else if (useCover) {
        useCover = false;
        _drop('shade under shelves (failed in $at: $e)');
      } else if (!usePlain) {
        // The lit pass itself: the plain textured look (glass and outline
        // stay while they work).
        usePlain = true;
        _drop('lamp light: plain textured look instead (failed in $at: $e)');
      } else if (useGlass) {
        useGlass = false;
        _drop('glass (failed in $at: $e)');
      } else if (useOutline) {
        useOutline = false;
        _drop('outline (failed in $at: $e)');
      } else if (!useFlat) {
        useFlat = true;
        _drop('textures: flat colours instead (failed in $at: $e)');
      } else {
        failed = true;
        _drop('everything (failed in $at: $e)');
      }
      return null;
    }
  }

  /// Bytes per triangle in the vertex buffer.
  static const _triangleBytes = 3 * gpuVertexFloats * 4;

  /// How far behind the overhead view's centre its stand-in eye is, mm:
  /// far enough that every direction to it is nearly the view's own.
  static const _farEye = 15000.0;

  ByteData _packLights(GpuMesh mesh) {
    final slot = _fragSlot;
    final bytes = ByteData(math.max(slot.sizeInBytes ?? 0, 16 * 3 + 48 * 48));
    final pos = slot.getMemberOffsetInBytes('light_pos') ?? 48;
    final dir = slot.getMemberOffsetInBytes('light_dir') ?? 48 + 768;
    final tint = slot.getMemberOffsetInBytes('light_tint') ?? 48 + 1536;
    final room = slot.getMemberOffsetInBytes('room') ?? 32;
    void v4(int at, double x, double y, double z, double w) {
      bytes
        ..setFloat32(at, x, Endian.little)
        ..setFloat32(at + 4, y, Endian.little)
        ..setFloat32(at + 8, z, Endian.little)
        ..setFloat32(at + 12, w, Endian.little);
    }

    // The brightest lamps if there are more than the shader holds.
    final lights = [...mesh.lights]..sort((a, b) => b.power.compareTo(a.power));
    final n = math.min(48, lights.length);
    for (var i = 0; i < n; i++) {
      final l = lights[i];
      v4(pos + 16 * i, l.at.$1 / 1000, l.at.$2 / 1000, l.at.$3 / 1000, l.power);
      v4(dir + 16 * i, l.dir.$1, l.dir.$2, l.dir.$3, l.cone);
      v4(tint + 16 * i, l.tint.$1, l.tint.$2, l.tint.$3, l.range / 1000);
    }
    v4(room, mesh.room.$1 / 1000, mesh.room.$2 / 1000, 0, 0);
    _lightCount = n;
    return bytes;
  }

  int _lightCount = 0;

  /// The scene's colour, owner+distance and depth targets, and two output
  /// targets used in turn, made again only when the size changes.
  (gpu.Texture, gpu.Texture, gpu.Texture)? _scene;
  final _outputs = <gpu.Texture>[];
  int _flip = 0;

  (gpu.Texture, gpu.Texture, gpu.Texture) _sceneTargets(int w, int h) {
    final s = _scene;
    if (s != null && s.$1.width == w && s.$1.height == h) return s;
    return _scene = (
      gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h),
      gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h),
      gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h, format: gpu.gpuContext.defaultDepthStencilFormat),
    );
  }

  gpu.Texture _output(int w, int h) {
    _flip = (_flip + 1) % 2;
    while (_outputs.length < 2) {
      _outputs.add(gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h));
    }
    var t = _outputs[_flip];
    if (t.width != w || t.height != h) _outputs[_flip] = t = gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, w, h);
    return t;
  }

  /// The height of the highest surface over each spot of the floor, seen
  /// straight down (height.frag), for the shade under shelves; drawn once
  /// per mesh.
  void _drawHeights(gpu.CommandBuffer cmd, GpuMesh mesh) {
    const size = 2048;
    final map = _heightsMap ??= gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, size, size);
    final depth = _heightsDepth ??= gpu.gpuContext.createTexture(gpu.StorageMode.devicePrivate, size, size, format: gpu.gpuContext.defaultDepthStencilFormat);
    final (l, r, _) = mesh.room;
    // Room a across, b up the map; higher z nearer (depth 1 - z / 4 m).
    // Column-major.
    final m = Float32List(16)
      ..[0] = 2 / l
      ..[12] = -1
      ..[5] = 2 / r
      ..[13] = -1
      ..[10] = -1 / 4000
      ..[14] = 1
      ..[15] = 1;
    final frame = ByteData(_frameSlot.sizeInBytes ?? 96);
    final at = _frameSlot.getMemberOffsetInBytes('mvp') ?? 0;
    for (var i = 0; i < 16; i++) {
      frame.setFloat32(at + i * 4, m[i], Endian.little);
    }
    // The eye far overhead (height.frag leaves the shell out anyway).
    final eyeAt = _frameSlot.getMemberOffsetInBytes('eye') ?? 80;
    frame
      ..setFloat32(eyeAt, l / 2, Endian.little)
      ..setFloat32(eyeAt + 4, r / 2, Endian.little)
      ..setFloat32(eyeAt + 8, 1e6, Endian.little)
      ..setFloat32(eyeAt + 12, 1, Endian.little);
    final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(
      gpu.ColorAttachment(texture: map, clearValue: vm.Vector4(0, 0, 1, 1)),
      depthStencilAttachment: gpu.DepthStencilAttachment(texture: depth, depthClearValue: 1),
    ));
    final opaque = mesh.triangles - mesh.glass;
    pass
      ..bindPipeline(_heightPipeline)
      ..setDepthWriteEnable(true)
      ..setDepthCompareOperation(gpu.CompareFunction.less)
      ..setCullMode(gpu.CullMode.none)
      ..bindVertexBuffer(gpu.BufferView(_vertices!, offsetInBytes: 0, lengthInBytes: opaque * _triangleBytes))
      ..bindUniform(_heightFrame, _host.emplace(frame))
      ..draw(opaque * 3);
    _heights = map;
  }

  late final gpu.Texture _noCover = (() {
    final t = gpu.gpuContext.createTexture(gpu.StorageMode.hostVisible, 1, 1);
    t.overwrite(ByteData.sublistView(Uint8List.fromList([0, 0, 255, 255])));
    return t;
  })();

  /// The camera as the vertex shader's FrameInfo (mvp, depth plane, eye)
  /// and the fragment shader's eye (metres) and focal length (art px per
  /// m at 1 m, as mm per art px = distance / focal).
  (ByteData, (double, double, double, double)) _camera(RoomCamera cam, ui.Size logical, int w, int h) {
    final (fa, fb) = cam.forward;
    final ph = cam.pitch * math.pi / 180;
    final s = math.sin(ph), c = math.cos(ph);
    // The view's axes in the room: right, up, depth (larger is farther).
    final right = (fb, -fa, 0.0);
    final up = (fa * s, fb * s, c);
    final depth = (fa * c, fb * c, -s);
    final t = cam.target;
    double dot(P3 a, P3 b) => a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3;
    final sx = cam.zoom / (logical.width / 2), sy = cam.zoom / (logical.height / 2);
    final m = Float32List(16); // column-major
    void row(int r, P3 v, double k) {
      m[r] = v.$1;
      m[4 + r] = v.$2;
      m[8 + r] = v.$3;
      m[12 + r] = k;
    }

    final P3 eye;
    final double plane;
    final double focal;
    if (cam.perspective) {
      eye = t;
      const near = 100.0, far = 40000.0;
      final a = far / (far - near), b = -near * far / (far - near);
      row(0, (right.$1 * sx, right.$2 * sx, 0), -dot(right, t) * sx);
      row(1, (up.$1 * sy, up.$2 * sy, up.$3 * sy), -dot(up, t) * sy);
      row(2, (depth.$1 * a, depth.$2 * a, depth.$3 * a), -dot(depth, t) * a + b);
      row(3, depth, -dot(depth, t));
      plane = -dot(depth, t);
      focal = cam.zoom * h / logical.height;
    } else {
      eye = (t.$1 - depth.$1 * _farEye, t.$2 - depth.$2 * _farEye, t.$3 - depth.$3 * _farEye);
      const range = 2 * _farEye;
      row(0, (right.$1 * sx, right.$2 * sx, 0), -dot(right, t) * sx);
      row(1, (up.$1 * sy, up.$2 * sy, up.$3 * sy), -dot(up, t) * sy);
      row(2, (depth.$1 / range, depth.$2 / range, depth.$3 / range), (-dot(depth, t) + _farEye) / range);
      row(3, (0, 0, 0), 1);
      plane = -dot(depth, t) + _farEye;
      focal = cam.zoom * h / logical.height * _farEye;
    }
    final frame = ByteData(_frameSlot.sizeInBytes ?? 96);
    final at = _frameSlot.getMemberOffsetInBytes('mvp') ?? 0;
    for (var i = 0; i < 16; i++) {
      frame.setFloat32(at + i * 4, m[i], Endian.little);
    }
    void v4(String name, int fallback, double x, double y, double z, double w) {
      final o = _frameSlot.getMemberOffsetInBytes(name) ?? fallback;
      frame
        ..setFloat32(o, x, Endian.little)
        ..setFloat32(o + 4, y, Endian.little)
        ..setFloat32(o + 8, z, Endian.little)
        ..setFloat32(o + 12, w, Endian.little);
    }

    v4('depth_plane', 64, depth.$1, depth.$2, depth.$3, plane);
    v4('eye', 80, eye.$1, eye.$2, eye.$3, 1);
    return (frame, (eye.$1 / 1000, eye.$2 / 1000, eye.$3 / 1000, focal));
  }

  ui.Image _render(int w, int h, RoomCamera cam, ui.Size logical, double ambient, Float32List? extra) {
    final mesh = _mesh!;
    final vertices = _vertices!;
    final output = _output(w, h);
    final (color, ids, depthTex) = _sceneTargets(w, h);
    final (frameData, eye) = _camera(cam, logical, w, h);

    final cmd = gpu.gpuContext.createCommandBuffer();
    stage = 'shade map';
    if (useCover && _heights == null) _drawHeights(cmd, mesh);
    final base = _fragInfo!;
    final frag = ByteData(base.lengthInBytes)..buffer.asUint8List().setAll(0, base.buffer.asUint8List());
    final eyeAt = _fragSlot.getMemberOffsetInBytes('eye') ?? 0;
    final set = _fragSlot.getMemberOffsetInBytes('settings') ?? 16;
    frag
      ..setFloat32(eyeAt, eye.$1, Endian.little)
      ..setFloat32(eyeAt + 4, eye.$2, Endian.little)
      ..setFloat32(eyeAt + 8, eye.$3, Endian.little)
      ..setFloat32(eyeAt + 12, eye.$4, Endian.little)
      // Ambient, 6 bands, lamp count, lit faces up to 1.6 x.
      ..setFloat32(set, ambient, Endian.little)
      ..setFloat32(set + 4, 6, Endian.little)
      ..setFloat32(set + 8, _lightCount.toDouble(), Endian.little)
      ..setFloat32(set + 12, 1.6, Endian.little);
    final fragView = _host.emplace(frag);
    final frame = _host.emplace(frameData);
    final cover = useCover ? _heights! : (_noCoverImage ?? _noCover);
    final atlas = _atlasImage ?? _atlas!;

    final opaque = mesh.triangles - mesh.glass;
    final lit = useFlat ? _flatPipeline : (usePlain ? _plainPipeline : _pipeline);
    final extraTriangles = extra == null ? 0 : extra.length ~/ (3 * gpuVertexFloats);
    final extraView = extraTriangles == 0 ? null : _host.emplace(ByteData.sublistView(extra!));
    // 1. The lit scene, glass blended over it. 2. The same triangles
    // again, writing which object each pixel is and how far. 3. The
    // outline over the lit scene.
    for (final (target, pipeline, clear) in [
      (color, lit, vm.Vector4(.05, .05, .07, 1)),
      if (useOutline) (ids, _idPipeline, vm.Vector4(1, 1, 1, 1)),
    ]) {
      stage = pipeline == _idPipeline ? 'id pass' : (useFlat ? 'flat pass' : (usePlain ? 'plain pass' : 'lit pass'));
      final pass = cmd.createRenderPass(gpu.RenderTarget.singleColor(
        gpu.ColorAttachment(texture: target, clearValue: clear),
        depthStencilAttachment: gpu.DepthStencilAttachment(texture: depthTex, depthClearValue: 1),
      ));
      pass
        ..bindPipeline(pipeline)
        ..setDepthWriteEnable(true)
        ..setDepthCompareOperation(gpu.CompareFunction.less)
        ..setCullMode(gpu.CullMode.none)
        ..bindVertexBuffer(gpu.BufferView(vertices, offsetInBytes: 0, lengthInBytes: opaque * _triangleBytes))
        ..bindUniform(pipeline == _idPipeline ? _idFrame : (usePlain ? _plainFrame : _frameSlot), frame);
      if (pipeline == _pipeline) {
        pass
          ..bindUniform(_fragSlot, fragView)
          ..bindTexture(_atlasTex, atlas)
          ..bindTexture(_heightTex, cover);
      } else if (pipeline == _plainPipeline) {
        pass.bindTexture(_plainAtlas, atlas);
      }
      pass.draw(opaque * 3);
      if (extraView != null) {
        stage = '$stage (status)';
        pass
          ..bindVertexBuffer(extraView)
          ..bindUniform(pipeline == _idPipeline ? _idFrame : (usePlain ? _plainFrame : _frameSlot), frame);
        if (pipeline == _pipeline) {
          pass
            ..bindUniform(_fragSlot, fragView)
            ..bindTexture(_atlasTex, atlas)
            ..bindTexture(_heightTex, cover);
        } else if (pipeline == _plainPipeline) {
          pass.bindTexture(_plainAtlas, atlas);
        }
        pass.draw(extraTriangles * 3);
      }
      if (pipeline == _pipeline && mesh.glass > 0 && useGlass) {
        stage = 'glass';
        pass
          ..setDepthWriteEnable(false)
          ..setColorBlendEnable(true)
          ..setColorBlendEquation(gpu.ColorBlendEquation())
          ..bindVertexBuffer(gpu.BufferView(vertices, offsetInBytes: opaque * _triangleBytes, lengthInBytes: mesh.glass * _triangleBytes))
          ..bindUniform(_frameSlot, frame)
          ..bindUniform(_fragSlot, fragView)
          ..bindTexture(_atlasTex, atlas)
          ..bindTexture(_heightTex, cover)
          ..draw(mesh.glass * 3);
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
      ..setFloat32(texel + 8, 0, Endian.little)
      ..setFloat32(texel + 12, 0, Endian.little)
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
}
