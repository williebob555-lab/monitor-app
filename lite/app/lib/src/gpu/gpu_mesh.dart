// The room as triangles for the GPU renderer (gpu_room.dart), built from
// the live room: the shell in the room's own finishes, every part of every
// object (and the gear in open-frame racks) with the CPU renderer's
// per-face palette tone, which object it belongs to, how it is painted
// (panel artwork, a tiled finish or wood grain) through one texture atlas,
// doors and windows on the walls, and the room's lamps.
//
// Per vertex, 20 floats: position (3, mm), normal (3), colour (3), owner
// (1: 0 the shell, 1 + index into [GpuMesh.owners]), face point in mm (2),
// mm per texture repeat (2), atlas rect of the finest level in atlas
// pixels (4), shine (1), mode (1: 0 plain, 1 artwork clamped, 2 tiled
// finish, 3 wood grain, 4 glass). Glass comes last, after every opaque
// triangle, so it can be drawn over the scene, blended, without writing
// depth.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:monitor_core/monitor_core.dart' hide Pattern;

import '../room/pixel_profiles.dart';
import '../room/pixels.dart';
import '../room/scene.dart' show skyAt;

/// Levels kept per atlas image: full, 1/2, 1/4, 1/8 (box filtered).
const atlasLevels = 4;

/// The atlas is always this square (the shader has it as a constant).
const atlasSize = 2048;

/// Floats per vertex.
const gpuVertexFloats = 20;

/// A lamp for the GPU shader, in mm.
class GpuLight {
  const GpuLight(this.at, this.dir, this.cone, this.power, this.range, this.tint);
  final P3 at;

  /// Which way it shines; (0, 0, 0) all round.
  final P3 dir;

  /// Cosine of the cone's half angle.
  final double cone, power, range;
  final (double, double, double) tint;
}

/// The room ready for the GPU.
class GpuMesh {
  GpuMesh._(this.vertices, this.triangles, this.glass, this.atlas, this.lights, this.owners, this.room, this.footprints, this.atlasKey);

  /// What is in [atlas] and where: two meshes with the same key have the
  /// same atlas (moving a thing doesn't change it), so it is uploaded once.
  final String atlasKey;

  final Float32List vertices;
  final int triangles, glass;

  /// [atlasSize] x [atlasSize] RGBA.
  final Uint8List atlas;
  final List<GpuLight> lights;

  /// Owner n (n >= 1) is owners[n - 1]: the object a tap on it means.
  final List<RoomObject> owners;

  /// left, right, height, mm.
  final (double, double, double) room;

  /// Floor footprints (a0, b0, a1, b1, mm) of what stands on the floor and
  /// reaches above the knee: the walker keeps out of these.
  final List<(double, double, double, double)> footprints;

  /// How sharply a part catches light: 0 matte; metal 24; glass, screens
  /// and lenses 60, the sharper the glint.
  static double shine(String color, [String? decor]) {
    if (decor == 'glass' || decor == 'screen' || decor == 'clear') return 60;
    const metal = {'steel', 'chrome', 'nickel', 'metal', 'silver', 'brass', 'gold', 'screw', 'bolt', 'fret', 'frets', 'string', 'strings', 'hardware', 'aluminium', 'aluminum'};
    if (color == 'glass' || color == 'lens') return 60;
    if (metal.contains(color)) return 24;
    return 0;
  }

  /// A key that changes whenever anything that is drawn changes: rebuild
  /// the mesh when it does.
  static String signature(Room room) {
    final key = StringBuffer('${room.id}|${room.left}|${room.right}|${room.height}|${room.layout}|${room.floor}|${room.wallLeft}|${room.wallRight}|${room.extra['ceiling']}');
    for (final o in room.objects) {
      key.write('|${o.id},${o.shape},${o.kind},${o.a},${o.b},${o.z},${o.rot},${o.w},${o.d},${o.h},${o.on},${o.own}');
      for (final slot in o.slots) {
        key.write('|slot:${slot.toJson()}');
      }
    }
    return key.toString();
  }

  /// Builds the mesh for [room]. [isOn] says whether a lamp-like object
  /// (a screen, a lamp without a modelled bulb) is lit.
  /// [priceTags] by object id: what each tag on a thing that could be
  /// bought says (the price, and how old it is).
  static GpuMesh build(Room room, {GpuMesh? previous, bool Function(RoomObject o)? isOn, Map<String, (String, String)> priceTags = const {}}) {
    final b = _Builder();
    final (l, r, h) = (room.left, room.right, room.height);

    // The shell, facing in, in the room's own finishes. The shader hides
    // shell faces seen from behind, so from above the near walls never
    // block the view in.
    (int, (double, double), (int, int, int, int)) finish(String key, Pattern p) =>
        (2, (p.$1 * p.$3, p.$2 * p.$3), b.pattern(key, p));
    final (_, lw, rw) = roomShell(room);
    final fp = floorPattern(room.floor);
    // The floor facing up (roomShell's floor faces down: its normal is
    // down x right).
    b.face(Face('floor', (0, 0, 0), (0, r, 0), (l, 0, 0)), px('warm', 1), paint: finish('floor:${room.floor}', fp));
    if (room.walled) {
      for (final f in [lw, rw, ...roomEnclosure(room)]) {
        if (f.side == 'ceiling') {
          final c = room.extra['ceiling'];
          b.face(f, (c is! String || c == 'open-black') ? px('grey', 0) : px('grey', 9));
          continue;
        }
        final name = f.side == 'right-wall' ? room.wallRight : room.wallLeft;
        b.face(f, px('grey', 6), paint: finish('wall:$name', wallPattern(name)));
      }
      // Doors and windows, set into the left (b = 0) and right (a = 0)
      // walls, a few mm proud of them.
      final (sky, glow) = skyAt(DateTime.now());
      for (final o in room.objects.where((o) => o.kind == 'door' || o.kind == 'window')) {
        final Face Function(double inset, double lift) at;
        if (o.b < 150) {
          at = (k, lift) => Face('opening', (o.a + o.w / 2 - k, lift, o.z + o.h - k), (-(o.w - 2 * k), 0, 0), (0, 0, -(o.h - 2 * k)));
        } else if (o.a < 150) {
          at = (k, lift) => Face('opening', (lift, o.b - o.w / 2 + k, o.z + o.h - k), (0, o.w - 2 * k, 0), (0, 0, -(o.h - 2 * k)));
        } else {
          continue;
        }
        if (o.kind == 'door') {
          b.face(at(0, 2), px('warm', 3));
          b.face(at(40, 4), px('warm', 4));
        } else {
          b.face(at(0, 2), px('grey', 9));
          b.face(at(40, 4), sky, glow: true);
          // The glow low in the pane, and the glazing bars over it.
          final pane = at(40, 5);
          final g = pane.height * .25;
          b.face(Face('opening', _plus(pane.origin, _scale(pane.down, (pane.height - g) / pane.height)), pane.right, _scale(pane.down, g / pane.height)), glow, glow: true);
          final bars = at(40, 6);
          b.face(Face('opening', _plus(bars.origin, _scale(bars.down, .5 - 10 / bars.height)), bars.right, _scale(bars.down, 20 / bars.height)), px('grey', 9));
          b.face(Face('opening', _plus(bars.origin, _scale(bars.right, .5 - 10 / bars.width)), _scale(bars.right, 20 / bars.width), bars.down), px('grey', 9));
        }
      }
    }

    // Every object (doors and windows are in the walls), and the gear in
    // open-frame racks as the rack's own (a tap on it is a tap on the rack).
    final owners = <RoomObject>[];
    final lights = <GpuLight>[];
    final bulbs = <String>{};
    final glass = <(Face, int)>[];
    final footprints = <(double, double, double, double)>[];
    for (final o in room.objects) {
      if (o.kind == 'door' || o.kind == 'window') continue;
      owners.add(o);
      b.owner = owners.length;
      final things = [o, if (o.kind == 'rack') ...rackGear(room, o)];
      var box = [1e9, 1e9, 1e9, -1e9, -1e9, -1e9];
      for (final t in things) {
        final lit = _object(room, t, b, lights, glass, box);
        if (lit) bulbs.add(o.id);
      }
      final tag = priceTags[o.id];
      if (tag != null && o.ownership == 'buy') _priceTag(room, o, tag, b);
      if (box[2] < 150 && box[5] > 450 && box[0] > 60 && box[1] > 60 && box[3] < l - 60 && box[4] < r - 60) footprints.add((box[0], box[1], box[3], box[4]));
    }
    // The room's own sources: lamps without a modelled bulb, screens that
    // are on, daylight through windows.
    for (final s in roomLights(room, isOn: (o) => !bulbs.contains(o.id) && (isOn?.call(o) ?? o.kind == 'lamp'))) {
      lights.add(GpuLight(s.at, s.dir ?? (0, 0, 0), s.cone, s.power, s.range, s.tint));
    }
    final opaque = b.triangles;
    // The CPU renderer's glass tint (cyan 4); the shader adds its bands.
    for (final (f, o) in glass) {
      b.owner = o;
      b.face(f, px('cyan', 4), paint: (4, (1.0, 1.0), (0, 0, 1, 1)));
    }
    return GpuMesh._(b.done(), b.triangles, b.triangles - opaque, b.atlas.bake(previous), lights, owners, (l, r, h), footprints, b.atlas.key);
  }

  /// A paper price tag, as the CPU renderer hangs it (RoomPainter
  /// _priceTags): on a thread from big things, as a shelf label in front of
  /// small ones. Its face is drawn into the atlas at two texels a mm.
  static void _priceTag(Room room, RoomObject o, (String, String) tag, _Builder b) {
    final base = room.baseOf(o);
    final (fa, fb) = o.front;
    final (xa, xb) = o.across;
    P3 at(double x, double y, double z) => (o.a + xa * x + fa * y, o.b + xb * x + fb * y, base + z);
    final small = o.h < 150;
    const tw = 64.0, th = 40.0;
    final x = small ? 0.0 : o.w * .22;
    final y = small ? o.d / 2 + 24 : o.d / 2 + 4;
    final top = small ? th : math.min(o.h * .14, 160.0);
    final tagTop = small ? th : top - 22;
    final front = Face('front', at(x - tw / 2, y, tagTop), (xa * tw, xb * tw, 0.0), (0.0, 0.0, -th));
    final back = Face('back', at(x + tw / 2, y - .5, tagTop), (-xa * tw, -xb * tw, 0.0), (0.0, 0.0, -th));
    final (price, note) = tag;
    final key = 'tag:$price|$note';
    var rect = b.atlas.rects[key];
    if (rect == null) {
      const k = 2; // texels a mm
      const w = 64 * k, h = 40 * k;
      final rgba = Uint8List(w * h * 4);
      void rectFill(double x0, double y0, double rw, double rh, Color c) {
        final v = c.toARGB32();
        for (var yy = (y0 * k).round(); yy < ((y0 + rh) * k).round(); yy++) {
          for (var xx = (x0 * k).round(); xx < ((x0 + rw) * k).round(); xx++) {
            if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
            final o = (yy * w + xx) * 4;
            rgba
              ..[o] = (v >> 16) & 255
              ..[o + 1] = (v >> 8) & 255
              ..[o + 2] = v & 255
              ..[o + 3] = 255;
          }
        }
      }

      rectFill(0, 0, 64, 40, px('grey', 13));
      rectFill(0, 0, 64, 5, px('red', 2));
      rectFill(64 / 2 - 2.5, 7, 5, 5, px('grey', 11));
      final dot = math.min(3.0, (64 - 8) / math.max(1, pixelTextWidth(price, 1)));
      final px0 = (64 - pixelTextWidth(price, dot)) / 2;
      font5x7.draw(price, 0, 0, (gx, gy) => rectFill(px0 + gx * dot, 14 + gy * dot, dot, dot, px('grey', 1)));
      final d2 = math.min(1.6, (64 - 6) / math.max(1, pixelTextWidth(note, 1, font: font3x5)));
      final nx = (64 - pixelTextWidth(note, d2, font: font3x5)) / 2;
      font3x5.draw(note, 0, 0, (gx, gy) => rectFill(nx + gx * d2, 40 - 5 * d2 - 3 + gy * d2, d2, d2, px('grey', 6)));
      rect = b.atlas.add(key, w, h, rgba);
    }
    b.face(front, px('grey', 13), gloss: 10, paint: (1, (tw, th), rect));
    b.face(back, px('grey', 11));
    if (!small) {
      // The thread up to where it is tied on, both sides.
      b.face(Face('strand', at(x - .6, y, top), (xa * 1.2, xb * 1.2, 0.0), (0.0, 0.0, -(top - tagTop))), px('grey', 10));
      b.face(Face('strand', at(x + .6, y, top), (-xa * 1.2, -xb * 1.2, 0.0), (0.0, 0.0, -(top - tagTop))), px('grey', 10));
    }
  }

  /// Triangles for things that change every frame (the status solids on
  /// things, which pulse and turn): (the room-level thing it belongs to,
  /// face, colour, glows), drawn with the room by [GpuRoomRenderer.render].
  static Float32List extra(List<(RoomObject, Face, Color, bool)> faces, List<RoomObject> owners) {
    final b = _Builder();
    for (final (o, f, c, glow) in faces) {
      b.owner = owners.indexOf(o) + 1;
      b.face(f, c, glow: glow, gloss: glow ? 0 : 24);
    }
    return b.done();
  }

  /// Loose faces drawn with the room each frame, by owner number (0: the
  /// room itself): cables and the floor grid while arranging.
  static Float32List loose(List<(int, Face, Color)> faces) {
    final b = _Builder();
    for (final (owner, f, c) in faces) {
      b.owner = owner;
      b.face(f, c);
    }
    return b.done();
  }

  /// Adds [o]'s parts; true if it has a modelled bulb.
  static bool _object(Room room, RoomObject o, _Builder b, List<GpuLight> lights, List<(Face, int)> glass, List<double> box) {
    final shape = room.library.forObject(o.shape, o.kind);
    final solids = PixelProfiles.of(shape);
    final fine = !solids.isEmpty || shape.tags.contains('fine detail');
    final parts = boxesOf(room, o);
    final facesOf = [for (final part in parts) solids.allFaces(part) ?? part.faces()];
    var bulb = false;
    // Parts flush with each other (a grille or a panel set into a
    // cabinet's front) share a plane, and the depth test flickers between
    // them. The smaller face is lifted half a millimetre off the plane per
    // face under it, so the detail always wins.
    (String, double) plane(Face f) {
      final n = f.normal, p = f.origin;
      return ('${n.$1.toStringAsFixed(2)},${n.$2.toStringAsFixed(2)},${n.$3.toStringAsFixed(2)}', n.$1 * p.$1 + n.$2 * p.$2 + n.$3 * p.$3);
    }

    final number = Map<Face, int>.identity();
    final sharing = <String, List<(int, double, double)>>{};
    for (final fs in facesOf) {
      for (final f in fs) {
        final (n, d) = plane(f);
        final id = number[f] = number.length;
        sharing.putIfAbsent('$n@${d.round()}', () => []).add((id, d, f.width * f.height));
      }
    }
    double liftOf(Face f) {
      final k = number[f]!;
      final (n, d) = plane(f);
      final mine = f.width * f.height;
      final under = <int>{};
      for (final r in [d.round() - 1, d.round(), d.round() + 1]) {
        for (final (j, dj, a) in sharing['$n@$r'] ?? const <(int, double, double)>[]) {
          if (j != k && (dj - d).abs() < 1 && (a > mine || (a == mine && j < k))) under.add(j);
        }
      }
      return under.length * .5;
    }

    // The CPU renderer's tone per face. Modelled parts: tops two steps
    // lighter, bottoms one darker, faces turned toward the room's light
    // one lighter. Plain boxes: tops +2, bottoms -2, toward the light +1,
    // away -1; inside a hollow part -2 (top) or -3.
    bool toward(Face f) => f.normal.$1 * .45 + f.normal.$2 * .89 > 0;
    int tone(Face f, SceneBox part) {
      final nz = f.normal.$3;
      if (fine) return nz > .55 ? 2 : (nz < -.55 ? -1 : (toward(f) ? 1 : 0));
      if (part.inner.contains(f.side)) return f.side == 'top' ? -2 : -3;
      return switch (f.side) { 'top' => 2, 'bottom' => -2, _ => toward(f) ? 1 : -1 };
    }

    for (final (k, part) in parts.indexed) {
      final (ramp, step) = part.ink;
      for (final f in facesOf[k]) {
        for (final p in f.corners) {
          box[0] = math.min(box[0], p.$1);
          box[1] = math.min(box[1], p.$2);
          box[2] = math.min(box[2], p.$3);
          box[3] = math.max(box[3], p.$1);
          box[4] = math.max(box[4], p.$2);
          box[5] = math.max(box[5], p.$3);
        }
        final d = part.decorOn(f.side);
        if (d == 'clear') {
          glass.add((f, b.owner));
          continue;
        }
        if (d == 'light') {
          bulb = true;
          b.face(f, px('amber', 4), glow: true);
          final c = f.corners;
          final mid = (
            c.map((p) => p.$1).reduce((x, y) => x + y) / c.length,
            c.map((p) => p.$2).reduce((x, y) => x + y) / c.length,
            c.map((p) => p.$3).reduce((x, y) => x + y) / c.length,
          );
          final n = f.normal;
          final at = (mid.$1 + n.$1 * 20, mid.$2 + n.$2 * 20, mid.$3 + n.$3 * 20);
          // Coloured light, so the scene gets its colour from its lamps
          // rather than from boosted paint: warm spots, cool LED strips in
          // the cases, amber pendants.
          final (deg, power, range, tint) = shape.tags.contains('spotlight')
              // Bright enough to throw a real pool on the walls and the
              // guitars from the ceiling, 3 to 4 m away.
              ? (28.0, 5.0, 8000.0, (1.0, .84, .6))
              : shape.tags.contains('led strip')
                  ? (80.0, .45, 1400.0, (.7, .86, 1.0))
                  : (70.0, 2.6, 9000.0, (1.0, .76, .5));
          lights.add(GpuLight(at, n, math.cos(deg * math.pi / 180), power, range, tint));
          continue;
        }
        final col = px(ramp, step + tone(f, part));
        final art = d != null && d.startsWith('panel:') ? Textures.shapePixels(d.substring(6)) : null;
        // Every painted or lacquered surface catches a soft, broad glint
        // that slides across it as you move; metal and glass sharper.
        final gloss = math.max(shine(ramp, d), 10.0);
        if (art != null && art.width > 0) {
          b.face(f, col, gloss: gloss, lift: liftOf(f), paint: (1, (f.width, f.height), b.atlas.add(d!, art.width, art.height, art.rgba)));
        } else if (d == 'wood') {
          b.face(f, col, lift: liftOf(f), paint: (3, (1.0, 1.0), (0, 0, 1, 1)));
        } else {
          b.face(f, col, gloss: gloss, lift: liftOf(f));
        }
      }
    }
    return bulb;
  }
}

P3 _plus(P3 a, P3 b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);
P3 _scale(P3 a, double k) => (a.$1 * k, a.$2 * k, a.$3 * k);

class _Builder {
  final atlas = _Atlas();
  var _v = Float32List(1 << 16);
  int _n = 0;
  int owner = 0;

  int get triangles => _n ~/ (3 * gpuVertexFloats);

  Float32List done() => Float32List.sublistView(_v, 0, _n);

  void _room(int more) {
    if (_n + more <= _v.length) return;
    var size = _v.length;
    while (size < _n + more) {
      size *= 2;
    }
    _v = Float32List(size)..setRange(0, _n, _v);
  }

  (int, int, int, int) pattern(String key, Pattern p) {
    final hit = atlas.rects[key];
    if (hit != null) return hit;
    final (w, h, _, at) = p;
    final px = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final c = at(x, y).toARGB32(), o = (y * w + x) * 4;
        px
          ..[o] = (c >> 16) & 255
          ..[o + 1] = (c >> 8) & 255
          ..[o + 2] = c & 255
          ..[o + 3] = 255;
      }
    }
    return atlas.add(key, w, h, px, wrap: true);
  }

  /// Face [f] as triangles: [col] its colour; [paint] how it is painted
  /// (mode, mm per repeat, atlas rect); [glow] lit by itself.
  void face(Face f, Color col, {bool glow = false, double gloss = 0, double lift = 0, (int, (double, double), (int, int, int, int))? paint}) {
    var c = f.corners;
    if (c.length < 3) return;
    if (lift != 0) {
      final n = f.normal;
      c = [for (final p in c) (p.$1 + n.$1 * lift, p.$2 + n.$2 * lift, p.$3 + n.$3 * lift)];
    }
    final n = glow ? (0.0, 0.0, 0.0) : f.normal;
    final argb = col.toARGB32();
    final cr = ((argb >> 16) & 255) / 255, cg = ((argb >> 8) & 255) / 255, cb = (argb & 255) / 255;
    final o = f.origin;
    final ru = f.width == 0 ? (0.0, 0.0, 0.0) : (f.right.$1 / f.width, f.right.$2 / f.width, f.right.$3 / f.width);
    final du = f.height == 0 ? (0.0, 0.0, 0.0) : (f.down.$1 / f.height, f.down.$2 / f.height, f.down.$3 / f.height);
    // An image the atlas had no room for: the plain colour instead.
    if (paint != null && paint.$1 < 3 && paint.$3 == (0, 0, 1, 1)) paint = null;
    final (mode, (sw, sh), (ax, ay, aw, ah)) = paint ?? (0, (1.0, 1.0), (0, 0, 1, 1));
    _room((c.length - 2) * 3 * gpuVertexFloats);
    final v = _v;
    void vert(P3 p) {
      final rel = (p.$1 - o.$1, p.$2 - o.$2, p.$3 - o.$3);
      var i = _n;
      v[i++] = p.$1;
      v[i++] = p.$2;
      v[i++] = p.$3;
      v[i++] = n.$1;
      v[i++] = n.$2;
      v[i++] = n.$3;
      v[i++] = cr;
      v[i++] = cg;
      v[i++] = cb;
      v[i++] = owner.toDouble();
      v[i++] = rel.$1 * ru.$1 + rel.$2 * ru.$2 + rel.$3 * ru.$3;
      v[i++] = rel.$1 * du.$1 + rel.$2 * du.$2 + rel.$3 * du.$3;
      v[i++] = sw;
      v[i++] = sh;
      v[i++] = ax.toDouble();
      v[i++] = ay.toDouble();
      v[i++] = aw.toDouble();
      v[i++] = ah.toDouble();
      v[i++] = gloss;
      v[i++] = mode.toDouble();
      _n = i;
    }

    for (var i = 1; i + 1 < c.length; i++) {
      vert(c[0]);
      vert(c[i]);
      vert(c[i + 1]);
    }
  }
}

/// Images packed in rows; each image's level chain lies side by side.
class _Atlas {
  final rects = <String, (int, int, int, int)>{};
  int _x = 0, _y = 0, _row = 0;

  String get key => [for (final e in rects.entries) '${e.key}=${e.value}'].join('|');
  final _sources = <(int, int, int, int, Uint8List, bool)>[];

  /// Adds [w] x [h] pixels [src] (RGBA) under [key]; [wrap] for tiling
  /// finishes (their filtered levels wrap around). An image that no longer
  /// fits is left out (its faces show their plain colour).
  (int, int, int, int) add(String key, int w, int h, Uint8List src, {bool wrap = false}) {
    final hit = rects[key];
    if (hit != null) return hit;
    var span = 0, width = w;
    for (var k = 0; k < atlasLevels; k++) {
      span += width;
      width = math.max(1, width ~/ 2);
    }
    if (span > atlasSize) return rects[key] = (0, 0, 1, 1);
    if (_x + span > atlasSize) {
      _x = 0;
      _y += _row;
      _row = 0;
    }
    if (_y + h > atlasSize) return rects[key] = (0, 0, 1, 1);
    _sources.add((_x, _y, w, h, src, wrap));
    final rect = (_x, _y, w, h);
    _x += span;
    _row = math.max(_row, h);
    return rects[key] = rect;
  }

  // Layout needs only dimensions. Filter and pack pixels only when the
  // picture set changes, never for a move or a lighting change.
  Iterable<(int, int, Uint8List)> _levels(int w, int h, Uint8List src, bool wrap) sync* {
    yield (w, h, src);
    for (var k = 1; k < atlasLevels; k++) {
      final (pw, ph, p) = (w, h, src);
      final nw = math.max(1, pw ~/ 2), nh = math.max(1, ph ~/ 2);
      final out = Uint8List(nw * nh * 4);
      for (var y = 0; y < nh; y++) {
        for (var x = 0; x < nw; x++) {
          // Premultiplied average of the 2 x 2 texels under this one.
          var r = 0, g = 0, b = 0, a = 0;
          for (var j = 0; j < 2; j++) {
            for (var i = 0; i < 2; i++) {
              var sx = x * 2 + i, sy = y * 2 + j;
              sx = wrap ? sx % pw : math.min(sx, pw - 1);
              sy = wrap ? sy % ph : math.min(sy, ph - 1);
              final o = (sy * pw + sx) * 4;
              final al = p[o + 3];
              r += p[o] * al;
              g += p[o + 1] * al;
              b += p[o + 2] * al;
              a += al;
            }
          }
          final o = (y * nw + x) * 4;
          if (a > 0) {
            out[o] = r ~/ a;
            out[o + 1] = g ~/ a;
            out[o + 2] = b ~/ a;
          }
          out[o + 3] = a ~/ 4;
        }
      }
      yield (nw, nh, out);
      w = nw;
      h = nh;
      src = out;
    }
  }

  Uint8List bake(GpuMesh? previous) {
    if (previous != null && previous.atlasKey == key) return previous.atlas;
    final out = Uint8List(atlasSize * atlasSize * 4);
    for (final (x0, y0, width, height, pixels, wrap) in _sources) {
      var x = x0;
      for (final (w, h, p) in _levels(width, height, pixels, wrap)) {
        for (var y = 0; y < h; y++) {
          final offset = ((y0 + y) * atlasSize + x) * 4;
          out.setRange(offset, offset + w * 4, p, y * w * 4);
        }
        x += w;
      }
    }
    return out;
  }
}
