import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'panel_art.dart';
import 'pixel_profiles.dart';
import 'indicators.dart';
import 'pixels.dart';
import 'solid_art.dart';

/// What the scene shows live, looked up by telemetry id. The page builds it
/// from the app state; the painter only reads it.
class RoomLive {
  RoomLive({required this.level, required this.value, required this.name, this.root, List<String> Function(String id)? services, Duration? Function(String id)? staleFor, double? Function(String id)? restarts, List<String> Function(String id)? notes, Duration? Function(String id)? arrived, ({double? ms, int lost})? Function()? latency, bool Function(String id, Level level)? seen})
      : services = services ?? _none,
        seen = seen ?? _notSeen,
        latency = latency ?? _noLink,
        notes = notes ?? _none,
        arrived = arrived ?? _never,
        staleFor = staleFor ?? _never,
        restarts = restarts ?? _unknown;

  static List<String> _none(String id) => const [];
  static Duration? _never(String id) => null;
  static double? _unknown(String id) => null;
  static ({double? ms, int lost})? _noLink() => null;
  static bool _notSeen(String id, Level level) => false;

  /// You have already seen to [id] being at [level] ("Got it" up close):
  /// its "!" stays away until it changes or something new fires.
  final bool Function(String id, Level level) seen;

  /// How quick the links from this device to the others that are up are:
  /// the middle round trip (ms) and how many of them answer nothing; null
  /// when it doesn't know (the desk radio).
  final ({double? ms, int lost})? Function() latency;

  /// How long ago this device's newest readings came in, when that was
  /// seen happen (a capsule shoots up), null otherwise.
  final Duration? Function(String id) arrived;

  /// What the alerts that fired about a device lately said, newest
  /// first (its sticky notes).
  final List<String> Function(String id) notes;

  /// How long ago a device or thing last reported, when that is too long
  /// ago to trust (stale is not down); null while it is fresh.
  final Duration? Function(String id) staleFor;

  /// A container's starts per day over the last 7 days (its `ct.restarts`
  /// pattern), null when not known.
  final double? Function(String id) restarts;

  /// What a container's poster crate says about it.
  Crate crate(String id) => crateOf(
        name: (name(id) ?? id).replaceFirst(RegExp(r'^ctr-[0-9a-f]+-'), ''),
        state: value(id, 'ct.state'),
        status: value(id, 'ct.status'),
        health: value(id, 'ct.health'),
        cpu: value(id, 'ct.cpu'),
        mem: value(id, 'ct.mem'),
        http: value(id, 'ct.http'),
        image: value(id, 'ct.image'),
        url: value(id, 'ct.url'),
        staleFor: staleFor(id),
        restartsPerDay: restarts(id),
      );

  /// The services (containers) running on a device, by id: each gets its
  /// own small light on the unit, so status is on the thing itself.
  final List<String> Function(String id) services;

  /// Status of a device or thing, null when it has no files.
  final Level? Function(String id) level;

  /// A reading or field by key ("ups.charge", "cpu.pct"), null when absent.
  final Object? Function(String id, String key) value;
  final String? Function(String id) name;

  /// The shared folder, for panel art.
  final String? root;

  /// The best status of an object standing for several systems (dual
  /// boot): the running one.
  Level? levelOfAll(Iterable<String> ids) {
    Level? best;
    for (final id in ids) {
      final l = level(id);
      if (l == null) continue;
      if (best == null || best == Level.inactive) best = l;
    }
    return best;
  }

  /// The id among [ids] that is running now, else the first.
  String? running(Iterable<String> ids) =>
      ids.where((i) => level(i) != null && level(i) != Level.inactive).firstOrNull ?? ids.firstOrNull;
}

/// Paints a room as [cam] sees it. Everything is drawn in the room's own
/// millimetres through one matrix per face, with no smoothing, so pixel
/// art stays pixel art.
class RoomPainter extends CustomPainter {
  RoomPainter({
    required this.room,
    required this.cam,
    required this.live,
    required this.panels,
    this.faceArt = const {},
    this.cables = const [],
    this.focus,
    this.selected,
    this.hover,
    this.editing = false,
    this.tags = true,
    this.shell = true,
    this.dpr = 2,
    this.spin = 0,
    this.pixel = 0,
    this.openAll = false,
    this.hits,
    this.thumb = false,
    this.priceTags = const {},
    this.crate,
    this.drawScene = true,
    this.rackTarget,
  });

  /// False when the GPU draws the room itself (lib/src/gpu): this painter
  /// then adds only the name tags over it, on a clear background.
  final bool drawScene;

  /// The container picked on a poster up close: its row is framed.
  final String? crate;

  /// While arranging: rack gear on its way into a rack, or a unit being
  /// moved in one: the rack and the units it would take, outlined on the
  /// rack's front (the free units are outlined faintly).
  final (String, int, int)? rackTarget;

  final Room room;
  final RoomCamera cam;
  final RoomLive live;

  /// Loaded panel art by slot (rack id + bottom unit + face).
  final Map<String, PanelArt> panels;

  /// Panel art shapes put on a face (`panel:<name>`), by name.
  final Map<String, PanelArt> faceArt;

  /// Cables from the device files' links (`roomCables`).
  final List<RoomCable> cables;

  /// The object the camera has walked up to; its neighbours are dimmed.
  final String? focus;
  final String? selected;

  /// The thing under the mouse pointer (desktop): the only other thing
  /// that gets a name tag besides the selected one (Wilson 2026-12-03:
  /// no giant floating names above everything).
  final String? hover;
  final bool editing;
  final bool tags;
  final bool shell;
  final double dpr;

  /// Where the floating "!" over a problem is in its turn, 0 to 1. The
  /// page moves it only while the room is on screen and something is wrong.
  final double spin;

  /// Logical px per pixel of the art: the room is drawn this coarse and
  /// scaled up crisp. 0 (or one screen pixel) draws at full resolution.
  final double pixel;

  /// Draws drawers and trays pulled out (previews), not only while busy.
  final bool openAll;

  /// Filled in on every paint with what was drawn where, for picking.
  final RoomHits? hits;
  /// Just the thing, on nothing (the palette's pictures).
  final bool thumb;

  /// Price tags to hang on things that could be bought (`own: buy`), by
  /// object id: what the tag says ([PriceTag.label]) and, on its second
  /// line, how old the price is or "no price yet".
  final Map<String, (String, String)> priceTags;

  /// Open (drawers out) while the service it stands for is at work.
  bool _isOpen(RoomObject o) {
    if (openAll) return true;
    final id = o.observes;
    if (id == null) return false;
    final cpu = live.value(id, 'ct.cpu');
    return live.level(id) == Level.ok && cpu is num && cpu >= 5;
  }

  /// A good [pixel] for a [size] screen: about 320 art pixels across its
  /// short side in the room, finer when walked up to a rack or screen, whose
  /// panel art is already 1 px to the mm.
  static double pixelFor(Size size, {bool close = false}) => size.shortestSide / (close ? 360 : 300);

  static String slotKey(RoomObject rack, RackSlot s) => '${rack.id}/${s.u.$1}/${s.face}';

  /// One screen pixel's width in logical px, for 1 px lines.
  double get onePx => _pixel * dpr > 1.01 ? _pixel / 3 : 1 / dpr;

  /// [pixel] snapped so one art pixel is a whole number of device pixels:
  /// at 4.9 device px an art pixel, some art pixels came out 4 wide and
  /// some 5, and a phone's GPU smoothed the upscale (Wilson 2026-12-07:
  /// "zooming out is blurry, not pixellated").
  double get _pixel => snapPixel(pixel, dpr);

  static double snapPixel(double pixel, double dpr) => pixel <= 0 ? 0 : math.max(1, (pixel * dpr).round()) / dpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // The whole scene shares one high-definition art grid. Device scale
    // enlarges those pixels without smoothing across their boundaries.
    // [pixel] logical px to an art pixel; by default one art pixel per
    // logical px (the approved Studio-5 density).
    final k = _pixel > 0 ? 1 / _pixel : 1.0;
    final width = math.max(1, (size.width * k).ceil()), height = math.max(1, (size.height * k).ceil());
    final recorder = ui.PictureRecorder();
    final art = Canvas(recorder)..scale(k, k);
    final clock = Stopwatch()..start();
    _paintRoom(art, size);
    if (sceneTiming) sceneTimes['room'] = clock.elapsedMicroseconds / 1000;
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    if (sceneTiming) sceneTimes['image'] = clock.elapsedMicroseconds / 1000 - sceneTimes['room']!;
    try {
      // Upscaled through an image shader set to nearest-neighbour: phone
      // GPUs honour a shader's filter where drawImageRect's paint filter
      // can be dropped, and each art pixel covers exactly n x n device px.
      final m = Matrix4.diagonal3Values(1 / k, 1 / k, 1).storage;
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..isAntiAlias = false
          ..filterQuality = FilterQuality.none
          ..shader = ui.ImageShader(image, TileMode.clamp, TileMode.clamp, m, filterQuality: FilterQuality.none),
      );
    } finally {
      image.dispose();
      picture.dispose();
    }
    if (tags && focus == null) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      _tags(canvas, size);
      canvas.restore();
    }
  }

  (Offset, Offset)? _corner;

  void _paintRoom(Canvas canvas, Size size) {
    _corner = null;
    // The GPU draws the room and the status solids on it; only the name
    // tags (paint) go over it.
    if (!drawScene) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      _liveScreens(canvas, size);
      canvas.restore();
      if (editing && !thumb) _editOverGpu(canvas, size);
      return;
    }
    if (!thumb) canvas.drawRect(Offset.zero & size, fill(shell ? px('grey', 1) : const Color(0xff1c2131)));
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    final clock = Stopwatch()..start();
    final surfaces = <SceneSurface>[];
    // Drawn after the depth pass, over it: an open-frame rack's faceplates
    // and see-through panels have holes, so they hide nothing.
    final overlays = <void Function()>[];
    // No drawing order: the depth buffer settles who is in front.
    // Standing inside, only what the view can see is built: anything wholly
    // behind the eye or past a screen edge is left out before its parts
    // are made (a packed store has hundreds of things, most of them off
    // screen at any moment).
    final objects = <RoomObject, List<SceneBox>>{
      for (final o in room.objects)
        if (!const {'door', 'window'}.contains(o.kind) && _inView(o, size)) o: boxesOf(room, o, open: _isOpen(o)),
    };
    // Gear mounted in open-frame racks, and its rack screws, as solids of
    // their own; a tap on them is a tap on the rack.
    final hosts = <RoomObject, RoomObject>{};
    for (final rack in [for (final o in room.objects) if (o.kind == 'rack') o]) {
      for (final g in rackGear(room, rack)) {
        objects[g] = boxesOf(room, g);
        hosts[g] = rack;
      }
    }
    final lights = thumb ? const <SceneLight>[] : _lights();
    if (shell && !thumb) _shell(canvas, surfaces, overlays, lit: lights.isNotEmpty);
    final owners = objects.keys.toList();
    for (final (owner, MapEntry(key: object, value: parts)) in objects.entries.indexed) {
      final shape = room.library.forObject(object.shape, object.kind);
      final profiles = PixelProfiles.of(shape);
      final fineDetail = !profiles.isEmpty || shape.tags.contains('fine detail');
      // A modelled part (mesh, rod, outline) far enough away to be under a
      // few art pixels is drawn as its box: at that size the two cover
      // the same pixels, and it saves hundreds of triangles a knob.
      final faces = [for (final part in parts) _tiny(part, size) ? part.visibleFaces(cam) : profiles.faces(part, cam)];
      final hasLiveArtwork = parts.any((part) => part.decor.values.any((d) =>
          d != 'wood' && d != 'glass' && (!d.startsWith('panel:') || faceArt.containsKey(d.substring(6)))));
      final perforated = shape.tags.contains('perforated');
      if (fineDetail && !hasLiveArtwork) {
        for (final (i, part) in parts.indexed) {
          for (final face in faces[i]) {
            final d = part.decorOn(face.side);
            surfaces.add(d == 'light'
                ? SceneSurface((geometry: face, colour: px('amber', 4), artwork: null, hairline: false, grain: false, glass: null), owner, glow: true)
                : SceneSurface(_solidFace(part, face), owner, clear: d == 'clear', shine: shineOf(part.color, d),
                    cutout: perforated && part.prim == 'panel' && d != null && d.startsWith('panel:')));
          }
        }
        continue;
      }
      for (final (i, part) in parts.indexed) {
        _box(canvas, part, faces[i], owner, surfaces, overlays);
      }
    }
    if (!editing && !thumb) _signs(objects, owners, hosts, surfaces);
    if (editing && !thumb) overlays.add(() => _rackUnits(canvas));
    final scale = _pixel > 0 ? 1 / _pixel : 1.0;
    if (!thumb) _priceTags(owners, surfaces);
    _cables(surfaces, owners.length, scale);
    final edges = [
      for (final o in [for (final o in owners) hosts[o] ?? o])
        if (editing && selected == o.id)
          px('cyan', 3).toARGB32()
        else
          switch (o.ids.isEmpty ? null : live.levelOfAll(o.ids)) {
            Level.warn => px('amber', 3).toARGB32(),
            Level.fault => px('red', 3).toARGB32(),
            _ => 0xff17131f,
          },
    ];
    if (sceneTiming) sceneTimes['build'] = clock.elapsedMicroseconds / 1000;
    if (sceneTiming) sceneTimes['surfaces'] = surfaces.length.toDouble();
    final hits = paintScene(canvas, size, cam, surfaces,
        scale: scale,
        lighting: lights.isEmpty ? null : _lighting(lights),
        edge: (owner) => // Cables (owners past the objects) get no outline: a thin jacket
        // would be all ink.
        owner < 0 || owner >= edges.length ? null : edges[owner],
        between: (c, region) {
          if (!shell || thumb) return;
          // Contact shadows fall on the floor only, under whatever stands.
          c.save();
          c.clipPath(region((s) => s.owner == -1 && s.look.geometry.side == 'floor'), doAntiAlias: false);
          _contactShadows(c);
          c.restore();
          // The corner edge, only where the walls show.
          if (_corner case (final a, final b)) {
            c.save();
            c.clipPath(region((s) => s.owner == -1 && s.look.geometry.side.endsWith('wall')), doAntiAlias: false);
            c.drawLine(a, b, stroke(px('grey', 4), onePx * 3));
            c.restore();
          }
        });
    this.hits?.update(hits, [for (final o in owners) hosts[o] ?? o], cam);
    for (final draw in overlays) {
      draw();
    }
    canvas.restore();
  }

  /// Whether any of [o] can be on a [size] screen: always, except standing
  /// inside (perspective), where a ball around it is tested against the
  /// near plane and the four screen edges.
  bool _inView(RoomObject o, Size size) {
    if (!cam.perspective || thumb) return true;
    final base = room.baseOf(o);
    final r = math.sqrt(o.w * o.w + o.d * o.d + o.h * o.h) / 2 + 60;
    final (x, y, depth) = cam.view((o.a, o.b, base + o.h / 2));
    if (depth < RoomCamera.near - r) return false;
    final f = cam.zoom, hw = size.width / 2, hh = size.height / 2;
    final nw = math.sqrt(f * f + hw * hw), nh = math.sqrt(f * f + hh * hh);
    if ((x * f - hw * depth) / nw > r || (-x * f - hw * depth) / nw > r) return false;
    if ((y * f - hh * depth) / nh > r || (-y * f - hh * depth) / nh > r) return false;
    return true;
  }

  /// A part under about three art pixels across from here.
  bool _tiny(SceneBox part, Size size) {
    if (!cam.perspective || thumb) return false;
    final (_, _, depth) = cam.view((part.a, part.b, part.z + part.h / 2));
    if (depth <= RoomCamera.near) return false;
    final across = math.max(part.w, math.max(part.d, part.h)) * cam.zoom / depth;
    final artPx = pixel > 0 ? pixel : 1.0;
    return across < 3 * artPx;
  }

  /// Every lamp in the room as a light: each part with a `light` face
  /// shines from that face's middle the way it faces. A shape tagged
  /// `spotlight` throws a narrow cone, `led strip` a wide soft wash, any
  /// other lamp a wide cone.
  /// How the scene is lit: the store's fixtures and the room's own sources
  /// ([roomLights]), with soft shadows and darker corners from
  /// [RoomLighting], banded. A closed store is dim between its fixtures;
  /// a room keeps its daylight look (the palette's own shading) and gains
  /// pools of lamp and screen light, shadows and corners.
  SceneLighting _lighting(List<SceneLight> lights) {
    // Shadows and corner darkening on the CPU are too slow for a phone
    // frame (a packed store: seconds per frame). Off until the scene draws
    // on the GPU, where they become a shadow map and screen-space AO.
    if (!cpuShadows) return SceneLighting(lights, ambient: room.closed ? .7 : 1.0);
    final lit = _roomLighting(lights);
    final index = Map<SceneLight, int>.identity();
    for (final (i, l) in lights.indexed) {
      index[l] = i;
    }
    return SceneLighting(
      lights,
      ambient: room.closed ? .7 : 1.0,
      visibility: (p, n, l) => lit.visibility(index[l]!, p, n),
      // Occlusion in a few hard bands: a corner or the floor under a desk
      // steps darker in rings that stay put on the surface.
      ambientAt: (p, n) => .62 + .38 * ((lit.ambient(p, n) * 5).round() / 5),
    );
  }

  /// Soft shadows and ambient occlusion from [RoomLighting] (CPU).
  static bool cpuShadows = false;

  static final _litCache = <String, RoomLighting>{};

  // One RoomLighting per arrangement of the room and its lights: its
  // world-grid caches are reused frame after frame, rebuilt only when
  // something moves or a light changes.
  RoomLighting _roomLighting(List<SceneLight> lights) {
    final key = StringBuffer('${room.id}|${room.left}|${room.right}|${room.layout}');
    for (final o in room.objects) {
      key.write('|${o.id},${o.shape},${o.a.round()},${o.b.round()},${o.z.round()},${o.rot.round()},${o.w.round()},${o.d.round()},${o.h.round()},${o.on}');
    }
    for (final l in lights) {
      key.write('|L${l.at.$1.round()},${l.at.$2.round()},${l.at.$3.round()},${l.power}');
    }
    final k = key.toString();
    final hit = _litCache[k];
    if (hit != null) return hit;
    if (_litCache.length > 4) _litCache.clear();
    return _litCache[k] = RoomLighting(room, lights);
  }

  /// Lamps light the room from off screen too, so every lamp in the
  /// room counts, seen or not (only lamps are built for this, not the
  /// whole room).
  List<SceneLight> _lights() {
    final out = <SceneLight>[];
    // Every lamp in the room, in view or not (a lamp behind you still
    // lights what is in front), and gear mounted in racks.
    final lamps = {
      for (final o in [
        ...room.objects,
        for (final rack in room.objects)
          if (rack.kind == 'rack') ...rackGear(room, rack),
      ])
        if (room.library.forObject(o.shape, o.kind).parts.any((p) => p.faces.values.contains('light'))) o: boxesOf(room, o, open: _isOpen(o)),
    };
    // The room's own sources: lamps without a modelled bulb, screens that
    // are on, daylight through windows.
    final bulbs = {
      for (final MapEntry(key: o, value: parts) in lamps.entries)
        if (parts.any((b) => b.decor.values.contains('light'))) o.id,
    };
    out.addAll(roomLights(room, isOn: (o) {
      if (bulbs.contains(o.id)) return false;
      if (o.kind == 'lamp') return true;
      final ids = o.ids;
      if (ids.isEmpty) return false;
      final level = live.levelOfAll(ids);
      return level != Level.inactive;
    }));
    for (final MapEntry(key: o, value: parts) in lamps.entries) {
      final tags = room.library.forObject(o.shape, o.kind).tags;
      for (final b in parts) {
        for (final f in b.faces()) {
          if (b.decorOn(f.side) != 'light') continue;
          final c = f.corners;
          final mid = (
            c.map((p) => p.$1).reduce((x, y) => x + y) / c.length,
            c.map((p) => p.$2).reduce((x, y) => x + y) / c.length,
            c.map((p) => p.$3).reduce((x, y) => x + y) / c.length,
          );
          final n = f.normal;
          final at = (mid.$1 + n.$1 * 20, mid.$2 + n.$2 * 20, mid.$3 + n.$3 * 20);
          if (tags.contains('spotlight')) {
            out.add(SceneLight(at, dir: n, cone: math.cos(24 * math.pi / 180), power: 2.4, range: 7000));
          } else if (tags.contains('led strip')) {
            out.add(SceneLight(at, dir: n, cone: math.cos(80 * math.pi / 180), power: .32, range: 1400, tint: (.92, .97, 1.0)));
          } else {
            out.add(SceneLight(at, dir: n, cone: math.cos(65 * math.pi / 180), power: 1.6, range: 8000));
          }
        }
      }
    }
    return out;
  }

  /// A paper price tag on everything that could be bought, a real thing in
  /// the room: it hangs on a thread from big things (a guitar's lower
  /// bout, a rack unit's ear) and stands as a shelf label in front of
  /// small ones (pedals). Up close its price reads; far away it is a white
  /// speck, like a real tag.
  void _priceTags(List<RoomObject> owners, List<SceneSurface> surfaces) {
    for (final (owner, o) in owners.indexed) {
      final tag = priceTags[o.id];
      if (tag == null || o.ownership != 'buy') continue;
      final base = room.baseOf(o);
      final (fa, fb) = o.front;
      final (xa, xb) = o.across;
      P3 at(double x, double y, double z) => (o.a + xa * x + fa * y, o.b + xb * x + fb * y, base + z);
      final small = o.h < 150;
      const tw = 64.0, th = 40.0;
      // Where the tag's top edge is, in the object's own frame.
      final x = small ? 0.0 : o.w * .22;
      final y = small ? o.d / 2 + 24 : o.d / 2 + 4;
      final top = small ? th : math.min(o.h * .14, 160.0);
      final tagTop = small ? th : top - 22;
      final origin = at(x - tw / 2, y, tagTop);
      final right = (xa * tw, xb * tw, 0.0);
      const down = (0.0, 0.0, -th);
      final front = Face('front', origin, right, down);
      final back = Face('back', at(x + tw / 2, y - .5, tagTop), (-xa * tw, -xb * tw, 0.0), down);
      final paper = px('grey', 13), edge = px('grey', 11);
      surfaces.add(SceneSurface((geometry: front, colour: paper, artwork: null, hairline: false, grain: false, glass: null), owner, draw: (c) => _face(c, front, (c, w, h) {
            c.drawRect(Rect.fromLTWH(0, 0, w, 5), fill(px('red', 2)));
            c.drawRect(Rect.fromLTWH(w / 2 - 2.5, 7, 5, 5), fill(edge));
            final (price, note) = tag;
            final dot = math.min(3.0, (w - 8) / math.max(1, pixelTextWidth(price, 1)));
            pixelText(c, price, (w - pixelTextWidth(price, dot)) / 2, 14, dot, px('grey', 1));
            final d2 = math.min(1.6, (w - 6) / math.max(1, pixelTextWidth(note, 1, font: font3x5)));
            pixelText(c, note, (w - pixelTextWidth(note, d2, font: font3x5)) / 2, h - 5 * d2 - 3, d2, px('grey', 6), font: font3x5);
          })));
      surfaces.add(SceneSurface((geometry: back, colour: edge, artwork: null, hairline: false, grain: false, glass: null), owner));
      if (!small) {
        // The thread up to where it is tied on.
        final thread = Face('strand', at(x - .6, y, top), (xa * 1.2, xb * 1.2, 0.0), (0.0, 0.0, -(top - tagTop)));
        surfaces.add(SceneSurface((geometry: thread, colour: px('grey', 10), artwork: null, hairline: true, grain: false, glass: null), owner));
      }
    }
  }

  void _contactShadows(Canvas canvas) {
    const steps = 20;
    final ink = fill(px('grey', 0).withValues(alpha: .29));
    for (final o in room.objects) {
      if (o.on != null || o.z > 1 || const {'door', 'window'}.contains(o.kind)) continue;
      final angle = o.rot * math.pi / 180;
      final sin = math.sin(angle), cos = math.cos(angle);
      final points = <Offset>[];
      for (var i = 0; i < steps; i++) {
        final phase = 2 * math.pi * i / steps;
        final x = o.w * .53 * math.cos(phase), y = o.d * .56 * math.sin(phase);
        final (sx, sy, _) = cam.project((o.a - cos * x + sin * y, o.b + sin * x + cos * y, 0));
        points.add(Offset(sx, sy));
      }
      canvas.drawPath(Path()..addPolygon(points, true), ink);
    }
  }

  /// The floor and walls as surfaces of the depth pass ([owner] -1), their
  /// finishes drawn with the canvas where they show.
  void _shell(Canvas c, List<SceneSurface> surfaces, List<void Function()> overlays, {bool lit = false}) {
    if (cam.perspective) return _shellInside(surfaces);
    final (floor, lw, rw) = roomShell(room);
    final fl = Textures.floor(room.floor);
    // Lit, the floor and wallpaper are drawn per pixel in the depth pass
    // (TiledPixels) so light, shadow and corners fall on them; only trim
    // (baseboards, doors, the plan grid) stays canvas detail.
    SceneSurface tiled(Face f, String key, (int, int, double, Color Function(int, int)) p, Color base, void Function(Canvas c) draw) =>
        SceneSurface((geometry: f, colour: base, artwork: TiledPixels(key, p, f.width, f.height), hairline: false, grain: false, glass: null), -1, draw: draw);
    void floorDraw(Canvas c) => _face(c, floor, (c, w, h) {
      if (!lit) c.drawRect(Rect.fromLTWH(0, 0, w, h), fl == null ? fill(px('warm', 2)) : Textures.tiled(fl, Textures.floorMm(room.floor)));
      if (editing) {
        // A 500 mm grid on the plan, for placing things.
        final g = stroke(px('warm', 1), onePx * 3 / _scaleOf(floor));
        for (var x = 500.0; x < w; x += 500) {
          c.drawLine(Offset(x, 0), Offset(x, h), g);
        }
        for (var y = 500.0; y < h; y += 500) {
          c.drawLine(Offset(0, y), Offset(w, y), g);
        }
      }
    });
    surfaces.add(lit
        ? tiled(floor, 'floor:${room.floor}', floorPattern(room.floor), px('warm', 1), floorDraw)
        : _flat(floor, fl == null ? px('warm', 2) : px('warm', 1), -1, floorDraw));
    for (final wall in [lw, rw]) {
      if (!room.walled) break;
      if (cam.pitch > 80) {
        // Seen from above: the wall is a thick line on the plan.
        final a = cam.project(wall.origin), b = cam.project(_plus(wall.origin, wall.right));
        overlays.add(() => c.drawLine(Offset(a.$1, a.$2), Offset(b.$1, b.$2), stroke(px('grey', 7), math.max(3, 120 * cam.zoom))));
        continue;
      }
      if (!wall.visibleFor(cam)) continue;
      final finish = wall.side == 'left-wall' ? room.wallLeft : room.wallRight;
      final wi = Textures.wall(finish);
      void wallDraw(Canvas c) => _face(c, wall, (c, w, h) {
        final wallpaper = wi == null ? fill(px('grey', 6)) : Textures.tiled(wi, Textures.wallMm(finish));
        if (wall.side == 'right-wall' && finish == 'paint-grey') {
          wallpaper.colorFilter = ColorFilter.mode(px('grey', 5), BlendMode.darken);
        }
        if (!lit) c.drawRect(Rect.fromLTWH(0, 0, w, h), wallpaper);
        // Baseboard and a top edge.
        c.drawRect(Rect.fromLTWH(0, h - 90, w, 90), fill(px('warm', 1)));
        c.drawRect(Rect.fromLTWH(0, h - 90, w, 12), fill(px('warm', 2)));
        c.drawRect(Rect.fromLTWH(0, 0, w, 20), fill(px('grey', 8)));
        // Doors and windows on this wall.
        for (final o in room.objects.where(isOpening)) {
          final on = openingWall(o);
          final along = wall.side == 'left-wall' ? (on == 'left' ? w - o.a : null) : (on == 'right' ? o.b : null);
          if (along == null) continue;
          final top = h - o.z - o.h;
          final r = Rect.fromLTWH(along - o.w / 2, top, o.w, o.h);
          if (o.kind == 'door') {
            c.drawRect(r, fill(px('warm', 3)));
            c.drawRect(r.deflate(40), fill(px('warm', 4)));
            c.drawRect(Rect.fromLTWH(r.right - 120, r.center.dy, 50, 20), fill(px('grey', 9)));
          } else {
            c.drawRect(r, fill(px('grey', 9)));
            // The sky outside follows the real time of day.
            final (sky, glow) = skyAt(DateTime.now());
            c.drawRect(r.deflate(40), fill(sky));
            c.drawRect(Rect.fromLTWH(r.left + 40, r.bottom - 40 - (r.height - 80) * 0.25, r.width - 80, (r.height - 80) * 0.25), fill(glow));
            c.drawRect(Rect.fromLTWH(r.left + 40, r.center.dy - 10, r.width - 80, 20), fill(px('grey', 9)));
            c.drawRect(Rect.fromLTWH(r.center.dx - 10, r.top + 40, 20, r.height - 80), fill(px('grey', 9)));
          }
          // Picked while arranging: outlined like any other thing.
          if (editing && (o.id == selected || o.id == hover)) c.drawRect(r.deflate(10), stroke(px('cyan', o.id == selected ? 6 : 4), 20));
        }
      });
      surfaces.add(lit ? tiled(wall, 'wall:$finish:${skyAt(DateTime.now()).$1.toARGB32()}', wallPattern(finish), px('grey', 6), wallDraw) : _flat(wall, px('grey', 6), -1, wallDraw));
    }
    // A closed room's other walls and ceiling: only those facing the
    // camera, so from above they never block the view in.
    for (final f in roomEnclosure(room)) {
      if (!f.visibleFor(cam) || (f.side != 'ceiling' && cam.pitch > 80)) continue;
      final ceiling = f.side == 'ceiling';
      final finish = room.extra['ceiling'] is String ? room.extra['ceiling'] as String : 'open-black';
      final wi = ceiling ? null : Textures.wall(room.wallLeft);
      surfaces.add(_flat(f, ceiling ? (finish == 'open-black' ? px('grey', 0) : px('grey', 9)) : px('grey', 6), -1, (c) => _face(c, f, (c, w, h) {
        if (ceiling) return;
        c.drawRect(Rect.fromLTWH(0, 0, w, h), wi == null ? fill(px('grey', 6)) : Textures.tiled(wi, Textures.wallMm(room.wallLeft)));
        c.drawRect(Rect.fromLTWH(0, h - 90, w, 90), fill(px('warm', 1)));
        c.drawRect(Rect.fromLTWH(0, h - 90, w, 12), fill(px('warm', 2)));
      })));
    }
    // The corner edge.
    final a = cam.project((0, 0, 0)), b = cam.project((0, 0, room.height));
    if (cam.pitch <= 80 && room.walled && !cam.perspective) _corner = (Offset(a.$1, a.$2), Offset(b.$1, b.$2));
  }

  /// Standing inside (first person): floor, walls and ceiling textured
  /// per pixel in the depth pass, so they foreshorten exactly and fade to
  /// their average colour far away instead of crawling.
  void _shellInside(List<SceneSurface> surfaces) {
    final (floor, lw, rw) = roomShell(room);
    SceneSurface tiled(Face f, String key, (int, int, double, Color Function(int, int)) p, Color base) => SceneSurface(
          (geometry: f, colour: base, artwork: TiledPixels(key, p, f.width, f.height), hairline: false, grain: false, glass: null),
          -1,
        );
    surfaces.add(tiled(floor, 'floor:${room.floor}', floorPattern(room.floor), px('warm', 1)));
    if (!room.walled) return;
    for (final f in [lw, rw, ...roomEnclosure(room)]) {
      if (!f.visibleFor(cam)) continue;
      if (f.side == 'ceiling') {
        surfaces.add(_flat(f, px('grey', 0), -1));
        continue;
      }
      final finish = f.side == 'right-wall' ? room.wallRight : room.wallLeft;
      surfaces.add(tiled(f, 'wall:$finish', wallPattern(finish), px('grey', 6)));
    }
  }

  /// Screen px per mm along a face, roughly (for line widths in face space).
  double _scaleOf(Face f) {
    final o = cam.project(f.origin), r = cam.project(_plus(f.origin, f.right));
    final d = cam.project(_plus(f.origin, f.down));
    final sx = math.sqrt(math.pow(r.$1 - o.$1, 2) + math.pow(r.$2 - o.$2, 2)) / f.width;
    final sy = math.sqrt(math.pow(d.$1 - o.$1, 2) + math.pow(d.$2 - o.$2, 2)) / f.height;
    return math.max(1e-6, math.min(sx, sy));
  }

  /// Draws [draw] in [f]'s own millimetres.
  void _face(Canvas c, Face f, void Function(Canvas c, double w, double h) draw) {
    final m = faceMatrix(f, cam);
    // Skip faces seen edge-on.
    if ((m[0] * m[5] - m[1] * m[4]).abs() < 1e-9) return;
    c.save();
    if (f.poly != null) c.clipPath(_facePath(f), doAntiAlias: false);
    c.transform(m);
    c.clipRect(Rect.fromLTWH(0, 0, f.width, f.height));
    draw(c, f.width, f.height);
    c.restore();
  }

  /// The units of each rack while arranging: free ones faintly outlined,
  /// the ones gear is headed for in cyan.
  void _rackUnits(Canvas c) {
    for (final rack in room.objects) {
      final n = rack.units;
      if (rack.kind != 'rack' || n == null) continue;
      Path quad(int lo, int hi) {
        final q = slotQuad(room, rack, RackSlot(u: (lo, hi)))!;
        final pts = [for (final p in q) cam.project(p)];
        return Path()..addPolygon([for (final (x, y, _) in pts) Offset(x, y)], true);
      }
      final target = rackTarget != null && rackTarget!.$1 == rack.id ? rackTarget : null;
      for (var u = 1; u <= n; u++) {
        if (!rackFree(rack, u, u)) continue;
        c.drawPath(quad(u, u), stroke(px('grey', 8).withValues(alpha: 0.55), 1.5));
      }
      if (target != null) {
        c.drawPath(quad(target.$2, target.$3), fill(px('cyan', 3).withValues(alpha: 0.25)));
        c.drawPath(quad(target.$2, target.$3), stroke(px('cyan', 4), 2));
      }
    }
  }

  // ---- status, as solids on the things themselves (Wilson 2026-12-07:
  // no floating icons; temporary ones "physical objects with size and
  // width") ----

  void _signs(Map<RoomObject, List<SceneBox>> objects, List<RoomObject> owners, Map<RoomObject, RoomObject> hosts, List<SceneSurface> surfaces) {
    for (final (o, host, f, colour, glow) in statusFaces(room, live, focus: focus, spin: spin, hosts: hosts, turnedLeft: _turnedLeft)) {
      final owner = owners.indexOf(o);
      surfaces.add(_flat(f, colour, owner < 0 ? owners.indexOf(host) : owner, null, 0, glow));
    }
  }

  // ---- cables ----

  /// Colour of a cable by what it carries (power black, USB grey, ...).
  static (String, int) cableInk(String via) => switch (via) {
        'power' => ('grey', 0),
        'usb' => ('grey', 8),
        'audio' => ('violet', 3),
        'network' => ('blue', 3),
        'thunderbolt' => ('cyan', 3),
        _ => ('grey', 6),
      };

  /// Cables as solid jackets in the depth pass, so they pass behind and in
  /// front of things like anything else: owners from [first] on, outlined
  /// dark. Physical wiring only, and only while arranging the room: status
  /// is shown on the things themselves, never through cables (Wilson
  /// 2026-12-01). Unplugged ones (an end says `connected: false`) are drawn
  /// darker, and one too short for its route in red.
  void _cables(List<SceneSurface> surfaces, int first, double scale) {
    if (!editing) return;
    for (final (i, f, colour) in cableFaces(cables, radius: math.max(3.0, 1.1 / (cam.zoom * scale)), focus: focus, turnedLeft: _turnedLeft)) {
      surfaces.add(_flat(f, colour, first + i));
    }
  }

  /// Arranging over the GPU room (which draws the room, the cables and
  /// the floor grid): the picked thing and the one under the pointer
  /// outlined in cyan, and the rack units.
  void _editOverGpu(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    final line = math.max(1.0, _pixel > 0 ? _pixel : 1.0);
    for (final id in {selected, hover}.whereType<String>()) {
      final o = room.object(id);
      if (o == null) continue;
      final pts = <Offset>[];
      for (final part in boxesOf(room, o)) {
        for (final f in part.faces()) {
          for (final p in f.corners) {
            if (cam.project(p) case (final x, final y, _)) pts.add(Offset(x, y));
          }
        }
      }
      final hull = _hull(pts);
      if (hull.length < 3) continue;
      canvas.drawPath(Path()..addPolygon(hull, true), stroke(px('cyan', id == selected ? 6 : 4), line * (id == selected ? 2 : 1)));
    }
    _rackUnits(canvas);
    canvas.restore();
  }

  /// The convex hull of [pts] (monotone chain).
  static List<Offset> _hull(List<Offset> pts) {
    if (pts.length < 3) return pts;
    final p = [...pts]..sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
    double cross(Offset o, Offset a, Offset b) => (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);
    final lower = <Offset>[], upper = <Offset>[];
    for (final q in p) {
      while (lower.length >= 2 && cross(lower[lower.length - 2], lower.last, q) <= 0) {
        lower.removeLast();
      }
      lower.add(q);
    }
    for (final q in p.reversed) {
      while (upper.length >= 2 && cross(upper[upper.length - 2], upper.last, q) <= 0) {
        upper.removeLast();
      }
      upper.add(q);
    }
    return [...lower.sublist(0, lower.length - 1), ...upper.sublist(0, upper.length - 1)];
  }


  // ---- objects ----

  Path _facePath(Face f) => Path()
    ..addPolygon([for (final p in f.corners) if (cam.project(p) case (final x, final y, _)) Offset(x, y)], true);

  SolidFace _solidFace(SceneBox part, Face face) {
    final (ramp, step) = part.ink;
    final decoration = part.decorOn(face.side);
    final artwork = decoration != null && decoration.startsWith('panel:')
        ? Textures.shapePixels(decoration.substring(6))
        : null;
    final nz = face.normal.$3;
    final light = nz > .55 ? 2 : (nz < -.55 ? -1 : (_turnedLeft(face) ? 1 : 0));
    final dim = focus != null && focus != part.object.id && !_onFocus(part.object);
    final tone = step - (dim ? 1 : 0);
    final colour = face.side == 'edge' && part.decor.containsKey('front')
        ? _rimColour(face, ramp, tone)
        : px(ramp, tone + light);
    final level = decoration == 'glass' ? live.levelOfAll(part.object.ids) : null;
    return (
      geometry: face,
      colour: colour,
      artwork: artwork,
      hairline: face.side == 'strand' || math.min(part.w, math.min(part.d, part.h)) < 3.2,
      grain: decoration == 'wood',
      glass: decoration == 'glass' ? (
        level != null && level != Level.inactive ? px('grey', 2) : px('grey', 0),
        level == null || level == Level.inactive ? px('grey', 5) : ledFor(level).$2,
      ) : null,
    );
  }

  Color _rimColour(Face face, String ramp, int tone) {
    final normal = face.normal;
    final across = cam.perspective
        ? -(normal.$1 * .45 + normal.$2 * .89)
        : (cam.project(_plus(face.origin, normal)).$1 - cam.project(face.origin).$1) / cam.zoom;
    final diffuse = ((normal.$3 * .55 - across * .45) * 8).round() / 8;
    return Color.lerp(px(ramp, tone), px(ramp, tone + diffuse.sign.toInt()), diffuse.abs() * .45)!;
  }

  /// A flat-coloured surface of the depth pass, with optional canvas detail.
  SceneSurface _flat(Face f, Color colour, int owner, [void Function(Canvas c)? draw, double shine = 0, bool glow = false]) => SceneSurface(
        (geometry: f, colour: colour, artwork: null, hairline: false, grain: false, glass: null),
        owner,
        draw: draw,
        shine: shine,
        glow: glow,
      );

  void _box(Canvas c, SceneBox b, List<Face> faces, int owner, List<SceneSurface> surfaces, List<void Function()> overlays) {
    final o = b.object;
    if (o.kind == 'rack' && b.decor.containsValue('rack') &&
        room.library.forObject(o.shape, o.kind).tags.contains('open-frame')) {
      for (final face in faces) {
        if (face.side == 'front' || face.side == 'back') {
          overlays.add(() => _face(c, face, (c, w, h) => _rackFront(c, o, w, h, face.side == 'front' ? 'front' : 'rear', drawFrame: false)));
        }
      }
      return;
    }
    final (ramp, step) = b.ink;
    final dim = focus != null && focus != o.id && !_onFocus(o);
    final lvl = o.ids.isEmpty ? null : live.levelOfAll(o.ids);
    for (final f in faces) {
      // Light from the top left: tops lightest, faces turned left lighter.
      final shade = b.inner.contains(f.side)
          // Inside a hollow part: in its own shadow, deeper at the bottom.
          ? (f.side == 'top' ? -2 : -3)
          : switch (f.side) {
              'top' => 2,
              'bottom' => -2,
              _ => _turnedLeft(f) ? 1 : -1,
            };
      // A lamp's shade glows: lit from inside, never shaded.
      final lit = o.kind == 'lamp' && const ['shade', 'bulb', 'head'].any(b.part.contains);
      final base = lit ? px('warm', f.side == 'bottom' ? 5 : 4 + (shade > 0 ? 1 : 0)) : px(ramp, step + shade - (dim ? 1 : 0));
      final decor = b.decorOn(f.side);
      final cutout = b.prim == 'panel' && decor != null && decor.startsWith('panel:') &&
          Textures.shapeFace(decor.substring(6)) != null &&
          room.library.forObject(o.shape, o.kind).tags.contains('perforated');
      if (cutout) {
        overlays.add(() => _face(c, f, (c, w, h) => _decor(c, decor, b, w, h, lvl, ramp, step + shade)));
        continue;
      }
      if (decor == 'light') {
        surfaces.add(SceneSurface((geometry: f, colour: px('amber', 4), artwork: null, hairline: false, grain: false, glass: null), owner, glow: true));
        continue;
      }
      if (decor == 'clear') {
        surfaces.add(SceneSurface((geometry: f, colour: px('cyan', 4), artwork: null, hairline: false, grain: false, glass: null), owner, clear: true));
        continue;
      }
      final hatch = editing && o.guess && f.side == 'top';
      final wood = decor == 'wood' && Textures.wood != null;
      final detail = wood || hatch || (decor != null && decor != 'wood');
      surfaces.add(_flat(f, base, owner, !detail ? null : (c) {
        if (wood) _face(c, f, (c, w, h) => c.drawRect(Rect.fromLTWH(0, 0, w, h), Textures.tiled(Textures.wood!, 12)));
        if (decor != null && decor != 'wood') _face(c, f, (c, w, h) => _decor(c, decor, b, w, h, lvl, ramp, step + shade));
        if (hatch) {
          // Guessed positions are hatched on the plan until someone checks them.
          _face(c, f, (c, w, h) {
            final p = stroke(px('amber', 2), math.max(4, w / 60));
            for (var x = -h; x < w; x += math.max(40, w / 8)) {
              c.drawLine(Offset(x, h), Offset(x + h, 0), p);
            }
          });
        }
      }, shineOf(b.color, decor), lit));
    }
  }

  /// Draws decoration [d] (a shape file's `faces` value) on a [w] x [h] mm
  /// face of [b], in its own colour [ramp] at [step].
  void _decor(Canvas c, String d, SceneBox b, double w, double h, Level? lvl, String ramp, int step) {
    final o = b.object;
    final dark = px(ramp, step - 2), light = px(ramp, step + 1);
    final up = lvl != null && lvl != Level.inactive;
    switch (d) {
      case 'rack':
        _rackFront(c, o, w, h, 'front');
      case 'rack-rear':
        _rackFront(c, o, w, h, 'rear');
      case 'screen':
        _screen(c, o, w, h);
      case 'tower':
        _towerFront(c, o, w, h, lvl);
      case 'poster':
        _poster(c, o, w, h);
      case 'drawers':
        _drawers(c, o, w, h, lvl);
      case 'drawer':
        _drawer(c, w, h, lvl);
      case 'files':
        _files(c, w, h);
      case 'led':
        final s = math.max(6.0, math.min(w, h) * 0.06);
        _led(c, w - 3 * s, h / 2 - s / 2, 2 * s, s, lvl);
      case 'glass':
        final m = math.max(3.0, math.min(w, h) * 0.05);
        c.drawRect(Rect.fromLTWH(m, m * 1.6, w - 2 * m, h - 3.2 * m), fill(up ? px('grey', 2) : px('grey', 0)));
        _led(c, w / 2 - m, m * 0.4, 2 * m, m * 0.8, lvl);
      case 'keys':
        // Rows of keys: ~19 mm pitch, the way real ones are.
        final rows = math.max(1, (h * 0.8 / 19).floor()), cols = math.max(1, (w * 0.9 / 19).floor());
        final kw = w * 0.9 / cols, kh = h * 0.8 / rows;
        for (var r = 0; r < rows; r++) {
          for (var k = 0; k < cols; k++) {
            c.drawRect(Rect.fromLTWH(w * 0.05 + k * kw + 1.5, h * 0.1 + r * kh + 1.5, kw - 3, kh - 3), fill(dark));
          }
        }
      case 'grille' || 'mesh':
        final pitch = d == 'mesh' ? 4.0 : 8.0;
        final m = math.min(w, h) * 0.08;
        for (var y = m; y < h - m; y += pitch) {
          for (var x = m + ((y / pitch).round().isOdd ? pitch / 2 : 0); x < w - m; x += pitch) {
            c.drawRect(Rect.fromLTWH(x, y, pitch / 2, pitch / 2), fill(dark));
          }
        }
      case 'vent':
        final m = math.min(w, h) * 0.15;
        final slot = math.max(3.0, math.min(w, h) * 0.04);
        for (var y = m; y < h - m; y += slot * 2) {
          c.drawRect(Rect.fromLTWH(m, y, w - 2 * m, slot), fill(dark));
        }
      case 'cone':
        // A woofer low and a tweeter high, on a baffle.
        final r = math.min(w * 0.4, h * 0.28);
        _disc(c, Offset(w / 2, h - r * 1.25), r, px('grey', 0), px('grey', 3));
        _disc(c, Offset(w / 2, h - r * 1.25), r * 0.35, px('grey', 2), null);
        _disc(c, Offset(w / 2, math.max(r * 0.45, h - r * 3)), r * 0.32, px('grey', 0), px('grey', 3));
        _led(c, w / 2 - 4, h - 12, 8, 4, lvl);
      case 'ports':
        final n = math.max(1, math.min(24, (w * 0.8 / 16).floor()));
        final pitch = math.min(16.0, w * 0.85 / n);
        final pw = pitch * 0.8, ph = math.min(11.0, h * 0.5);
        final x0 = (w - (n - 1) * pitch - pw) / 2, y0 = (h - ph) / 2;
        for (var i = 0; i < n; i++) {
          final port = Rect.fromLTWH(x0 + i * pitch, y0, pw, ph);
          c.drawRect(port, fill(px('grey', 6)));
          final opening = port.deflate(math.min(pw, ph) * 0.12);
          c.drawRect(opening, fill(px('grey', 0)));
          c.drawRect(Rect.fromLTWH(opening.left + opening.width * 0.25, opening.bottom - opening.height * 0.28, opening.width * 0.5, opening.height * 0.28), fill(px('grey', 2)));
        }
      case 'bays':
        final n = math.max(1, (w / 50).floor());
        final m = w * 0.05, bw = (w - 2 * m) / n;
        for (var i = 0; i < n; i++) {
          final r = Rect.fromLTWH(m + i * bw + 2, h * 0.08, bw - 4, h * 0.84);
          c.drawRect(r, fill(dark));
          c.drawRect(Rect.fromLTWH(r.left + 3, r.top + 3, r.width - 6, 4), fill(light));
          _led(c, r.center.dx - 3, r.bottom - 10, 6, 4, lvl);
        }
      case 'knobs':
        final k = math.min(h * 0.22, w * 0.08);
        for (var i = 0; i < 3; i++) {
          _disc(c, Offset(w * 0.15 + i * k * 3, h / 2), k, px('grey', 1), px('grey', 5));
        }
        final screen = Rect.fromLTWH(w * 0.62, h * 0.3, w * 0.28, h * 0.4);
        c.drawRect(screen, fill(up ? px('cyan', 0) : px('grey', 0)));
        _led(c, w * 0.62, h * 0.78, 8, 4, lvl);
      case 'rug':
        _rug(c, w, h, ramp, step);
      case 'books':
        _books(c, w, h, o.id);
      case 'picture':
        _picture(c, w, h);
      case 'face':
        _faceDecor(c, w, h);
      case 'clock':
        _clock(c, w, h);
      case 'stripes':
        final band = math.max(4.0, math.min(w, h) / 8);
        for (var y = 0.0; y < h; y += band * 2) {
          c.drawRect(Rect.fromLTWH(0, y, w, band), fill(px(ramp, step + 1)));
        }
      case 'label':
        final dot = math.max(1.0, math.min(h / 12, w / (pixelTextWidth(o.name.toUpperCase(), 1) + 4)));
        pixelText(c, o.name.toUpperCase(), (w - pixelTextWidth(o.name.toUpperCase(), dot)) / 2, (h - 7 * dot) / 2, dot, light);
      default:
        if (d.startsWith('panel:')) {
          final name = d.substring(6);
          final art = faceArt[name];
          final bounds = Rect.fromLTWH(0, 0, w, h);
          if (art != null) {
            final id = live.running(o.ids);
            art.paint(c, bounds, level: lvl, read: id == null ? null : (key) => live.value(id, key));
          } else if (Textures.shapeFace(name) case final image?) {
            c.drawImageRect(image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()), bounds, fill(Colors.white)..filterQuality = FilterQuality.none);
          }
        }
    }
  }

  void _disc(Canvas c, Offset at, double r, Color body, Color? rim) {
    final p = fill(body);
    c.drawOval(Rect.fromCircle(center: at, radius: r), p);
    if (rim != null) c.drawOval(Rect.fromCircle(center: at, radius: r), stroke(rim, math.max(1.5, r * 0.12)));
  }

  bool _onFocus(RoomObject o) {
    if (focus == null) return true;
    String? cur = o.on;
    var n = 0;
    while (cur != null && n++ < 8) {
      if (cur == focus) return true;
      cur = room.object(cur)?.on;
    }
    // The thing the focused object stands on stays lit too.
    return room.object(focus!)?.on == o.id;
  }

  /// True when the face's normal points to the left of the screen.
  bool _turnedLeft(Face f) {
    final n = f.normal;
    // Standing inside, the light is fixed in the room (from the entrance
    // side, high up), so a face's shade never changes as you walk around
    // it.
    if (cam.perspective) return n.$1 * .45 + n.$2 * .89 > 0;
    final o = cam.project(f.origin), p = cam.project(_plus(f.origin, (n.$1 * 100, n.$2 * 100, n.$3 * 100)));
    return p.$1 < o.$1;
  }

  void _led(Canvas c, double x, double y, double w, double h, Level? lvl) {
    if (lvl == null) return;
    final (on, off) = ledFor(lvl);
    c.drawRect(Rect.fromLTWH(x, y, w, h), fill(lvl == Level.inactive ? off : on));
  }

  void _towerFront(Canvas c, RoomObject o, double w, double h, Level? lvl) {
    // Bezel, a vent and the power LED.
    c.drawRect(Rect.fromLTWH(10, 10, w - 20, h - 20), fill(px('grey', 2)));
    for (var y = 60.0; y < h - 60; y += 16) {
      c.drawRect(Rect.fromLTWH(30, y, w - 60, 6), fill(px('grey', 1)));
    }
    _led(c, w / 2 - 8, 24, 16, 8, lvl);
    final id = live.running(o.ids);
    if (id != null && lvl != null && lvl != Level.inactive) _serviceLeds(c, live.services(id), Rect.fromLTWH(30, 40, w - 60, 40), 8);
  }

  /// One small light per service (container) of a device, in rows inside
  /// [area]: green running, amber or red when it needs attention, dark when
  /// stopped.
  void _serviceLeds(Canvas c, List<String> ids, Rect area, double size) {
    if (ids.isEmpty) return;
    final step = size * 1.75;
    final perRow = math.max(1, (area.width / step).floor());
    for (final (i, sid) in ids.indexed) {
      final y = area.top + (i ~/ perRow) * step;
      if (y + size > area.bottom) break;
      _led(c, area.left + (i % perRow) * step, y, size, size * 0.6, live.level(sid) ?? Level.inactive);
    }
  }

  // ---- cozy things ----

  void _rug(Canvas c, double w, double h, String ramp, int step) {
    final m = math.min(w, h) * 0.07;
    c.drawRect(Rect.fromLTWH(m, m, w - 2 * m, h - 2 * m), fill(px('amber', 4)));
    c.drawRect(Rect.fromLTWH(m * 1.6, m * 1.6, w - 3.2 * m, h - 3.2 * m), fill(px(ramp, step)));
    // A row of diamonds down the middle, and fringe at the ends.
    final dh = (h - 4 * m) * 0.5, n = math.max(1, ((w - 4 * m) / dh).floor());
    final dw = (w - 4 * m) / n;
    for (var i = 0; i < n; i++) {
      final cx = 2 * m + dw * (i + 0.5), cy = h / 2;
      c.drawPath(
          Path()
            ..moveTo(cx, cy - dh / 2)
            ..lineTo(cx + dw * 0.4, cy)
            ..lineTo(cx, cy + dh / 2)
            ..lineTo(cx - dw * 0.4, cy)
            ..close(),
          fill(px('amber', 4)));
      c.drawRect(Rect.fromCenter(center: Offset(cx, cy), width: dw * 0.16, height: dh * 0.2), fill(px(ramp, 0)));
    }
    for (var y = m; y < h - m; y += m * 0.6) {
      c.drawRect(Rect.fromLTWH(0, y, m * 0.8, m * 0.25), fill(px('warm', 5)));
      c.drawRect(Rect.fromLTWH(w - m * 0.8, y, m * 0.8, m * 0.25), fill(px('warm', 5)));
    }
  }

  static const _spines = [('red', 3), ('blue', 4), ('amber', 4), ('green', 3), ('violet', 3), ('cyan', 3), ('orange', 3), ('pink', 3), ('lime', 3), ('warm', 4)];

  void _books(Canvas c, double w, double h, String seed) {
    var x = 0.0, i = seed.hashCode.abs();
    while (x < w) {
      final bw = 28.0 + (i * 7) % 22, bh = h * (0.72 + ((i * 13) % 28) / 100);
      if (x + bw > w) break;
      final (ramp, step) = _spines[i % _spines.length];
      // Now and then a book leans, drawn as a shorter one with a gap.
      c.drawRect(Rect.fromLTWH(x, h - bh, bw - 3, bh), fill(px(ramp, step)));
      c.drawRect(Rect.fromLTWH(x, h - bh + bh * 0.15, bw - 3, bh * 0.06), fill(px(ramp, step + 1)));
      c.drawRect(Rect.fromLTWH(x, h - bh + bh * 0.75, bw - 3, bh * 0.04), fill(px(ramp, step - 1)));
      x += bw + (i % 5 == 0 ? 18 : 0);
      i = i * 31 + 7;
    }
  }

  void _picture(Canvas c, double w, double h) {
    final m = math.min(w, h) * 0.09;
    final r = Rect.fromLTWH(m, m, w - 2 * m, h - 2 * m);
    c.drawRect(r, fill(px('cyan', 4)));
    c.drawCircle(Offset(r.left + r.width * 0.75, r.top + r.height * 0.3), r.height * 0.12, fill(px('amber', 4)));
    c.drawPath(Path()..moveTo(r.left, r.bottom)..lineTo(r.left + r.width * 0.35, r.top + r.height * 0.45)..lineTo(r.left + r.width * 0.7, r.bottom)..close(), fill(px('green', 2)));
    c.drawPath(Path()..moveTo(r.left + r.width * 0.4, r.bottom)..lineTo(r.left + r.width * 0.7, r.top + r.height * 0.55)..lineTo(r.right, r.bottom)..close(), fill(px('green', 3)));
  }

  void _faceDecor(Canvas c, double w, double h) {
    final e = math.min(w, h) * 0.12;
    for (final x in [w * 0.35, w * 0.65]) {
      c.drawRect(Rect.fromCenter(center: Offset(x, h * 0.42), width: e, height: e * 1.4), fill(px('grey', 0)));
      c.drawRect(Rect.fromCenter(center: Offset(x + e * 0.2, h * 0.42 - e * 0.3), width: e * 0.35, height: e * 0.35), fill(px('grey', 13)));
    }
    final mouth = Path()
      ..moveTo(w * 0.42, h * 0.62)
      ..lineTo(w * 0.5, h * 0.68)
      ..lineTo(w * 0.58, h * 0.62);
    c.drawPath(mouth, stroke(px('grey', 0), e * 0.35));
    for (final x in [w * 0.25, w * 0.75]) {
      c.drawRect(Rect.fromCenter(center: Offset(x, h * 0.6), width: e, height: e * 0.5), fill(px('pink', 3)));
    }
  }

  /// A clock face with the real time (it moves when the room repaints).
  void _clock(Canvas c, double w, double h) {
    final centre = Offset(w / 2, h / 2), rad = math.min(w, h) * 0.42;
    c.drawCircle(centre, rad, fill(px('grey', 13)));
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      c.drawRect(Rect.fromCenter(center: centre + Offset(math.sin(a), -math.cos(a)) * rad * 0.82, width: rad * 0.08, height: rad * 0.08), fill(px('grey', 3)));
    }
    final now = DateTime.now();
    void hand(double turns, double len, double width, Color colour) {
      final a = turns * 2 * math.pi;
      c.drawLine(centre, centre + Offset(math.sin(a), -math.cos(a)) * rad * len, stroke(colour, width)..strokeCap = StrokeCap.square);
    }

    hand((now.hour % 12 + now.minute / 60) / 12, 0.5, rad * 0.1, px('grey', 1));
    hand(now.minute / 60, 0.75, rad * 0.06, px('grey', 1));
    c.drawCircle(centre, rad * 0.06, fill(px('red', 3)));
  }

  // ---- things that stand for software ----

  /// A poster of a computer's containers: a manifest of crates, one row
  /// per container. Each crate is coloured by its state (its own colour
  /// while running, amber while its health check starts, red when
  /// unhealthy, dark when stopped, faded grey when its computer has gone
  /// quiet) with a lamp at its door, and beside it the container's name,
  /// a CPU bar with its %, memory, how long it has been up (or stopped),
  /// starts this week when it keeps restarting, and NO PAGE when its page
  /// stopped answering. The header says the computer and the count, or how
  /// long ago it was last heard from (stale is not down).
  void _poster(Canvas c, RoomObject o, double w, double h) {
    final m = math.max(10.0, w * 0.04);
    final paper = Rect.fromLTWH(m, m, w - 2 * m, h - 2 * m);
    final host = o.observes == null ? null : live.running([o.observes!]);
    final ids = host == null ? const <String>[] : live.services(host);
    final crates = [for (final id in ids) (id, live.crate(id))];
    final quiet = host == null ? null : live.staleFor(host) ?? crates.map((x) => x.$2.staleFor).nonNulls.firstOrNull;
    c.drawRect(paper, fill(px('grey', 2)));
    // The header band: the computer, and how its containers are doing.
    final hh = paper.height * 0.145;
    final head = Rect.fromLTWH(paper.left, paper.top, paper.width, hh);
    c.drawRect(head, fill(quiet != null ? px('grey', 4) : px('blue', 2)));
    final hd = math.min(hh / 12, paper.width / 70);
    final title = (host == null ? o.name : live.name(host) ?? o.name).toUpperCase();
    final maxTitle = ((paper.width - 6 * hd) / (6 * hd)).floor().clamp(1, 20);
    pixelText(c, title.length > maxTitle ? title.substring(0, maxTitle) : title, head.left + 3 * hd, head.top + 1.5 * hd, hd, px('grey', 13));
    var sd = hd * 0.75;
    final up = crates.where((x) => x.$2.state == CrateState.running || x.$2.state == CrateState.starting).length;
    final down = crates.where((x) => x.$2.state == CrateState.stopped).length;
    final bad = crates.where((x) => x.$2.state == CrateState.unhealthy).length;
    final summary = quiet != null
        ? 'LAST HEARD ${shortAge(quiet)} AGO'
        : crates.isEmpty
            ? 'NO CONTAINERS'
            : [if (up > 0) '$up UP', if (bad > 0) '$bad UNHEALTHY', if (down > 0) '$down STOPPED'].join(' ');
    // Small enough to fit on one line.
    final fits = (head.width - 6 * hd) / math.max(1, pixelTextWidth(summary, 1, font: font3x5));
    if (sd > fits) sd = fits;
    pixelText(c, summary, head.left + 3 * hd, head.top + 1.5 * hd + 9 * hd, sd, quiet != null ? px('amber', 4) : px('grey', 13), font: font3x5);
    if (crates.isEmpty) return;

    // The rows.
    final (:top, :rh, :rows, :more) = posterRows(w, h, crates.length);
    final cw = paper.width * 0.3;
    final tx = paper.left + paper.width * 0.04 + cw + paper.width * 0.04;
    final tw = paper.right - paper.width * 0.03 - tx;
    // A fourth line (image and port) when only a few rows share the paper.
    final roomy = rows <= 4;
    // Three lines of words (four when roomy), centred in the row.
    final lines = roomy ? 26 : 19;
    final dot = math.min(rh / (lines + 4), tw / 52);
    // Running crates in calm colours only: amber and red mean trouble.
    const colours = [('blue', 5), ('cyan', 2), ('violet', 3), ('green', 3), ('pink', 3)];
    for (var i = 0; i < rows; i++) {
      final (id, k) = crates[i];
      final y = top + i * rh;
      if (id == crate) {
        // A two-pixel cyan frame round the picked row.
        final f = math.max(2.0, w * 0.006);
        final row = Rect.fromLTWH(paper.left + f, y + f, paper.width - 2 * f, rh - 2 * f);
        c.drawRect(row, Paint()..style = PaintingStyle.stroke..strokeWidth = f..color = px('cyan', 4)..isAntiAlias = false);
      }
      final stale = k.state == CrateState.stale;
      final (ramp, step) = switch (k.state) {
        CrateState.unhealthy => ('red', 3),
        CrateState.starting => ('amber', 3),
        CrateState.stopped => ('grey', 4),
        CrateState.stale => ('grey', 6),
        _ => colours[id.hashCode.abs() % colours.length],
      };
      // The crate: corrugated sides, doors at the right end with the lamp.
      final box = Rect.fromLTWH(paper.left + paper.width * 0.04, y + rh * 0.12, cw, rh * 0.76);
      c.drawRect(box, fill(px(ramp, step)));
      for (var x = box.left + cw * 0.07; x < box.right - cw * 0.26; x += cw * 0.09) {
        c.drawRect(Rect.fromLTWH(x, box.top + box.height * 0.1, math.max(1, cw * 0.025), box.height * 0.8), fill(px(ramp, step - 1)));
      }
      final door = Rect.fromLTWH(box.right - cw * 0.24, box.top + box.height * 0.1, cw * 0.2, box.height * 0.8);
      c.drawRect(door, fill(px(ramp, step - 1)));
      final lampLevel = switch (k.state) {
        CrateState.running => k.pageDown ? Level.warn : Level.ok,
        CrateState.starting => Level.warn,
        CrateState.unhealthy => Level.fault,
        CrateState.stopped => Level.fault,
        CrateState.stale => Level.inactive,
      };
      final (lampOn, lampOff) = ledFor(lampLevel);
      final lamp = Rect.fromCenter(center: door.center, width: door.width * 0.5, height: door.width * 0.5);
      c.drawRect(lamp.inflate(dot * 0.6), fill(px('grey', 1)));
      c.drawRect(lamp, fill(stale ? lampOff : lampOn));
      if (stale) {
        // Faded: dust stripes across a crate nobody has checked lately.
        for (var x = box.left; x < box.right; x += cw * 0.18) {
          c.drawRect(Rect.fromLTWH(x, box.top, cw * 0.06, box.height), fill(px('grey', 5).withValues(alpha: 0.6)));
        }
      }

      // The words beside it.
      final ink = stale ? px('grey', 8) : px('grey', 13);
      final ny = y + (rh - lines * dot) / 2;
      final dim = stale ? px('grey', 7) : px('grey', 10);
      final maxChars = (tw / (4 * dot)).floor().clamp(1, 40);
      final name = k.name.toUpperCase();
      pixelText(c, name.length > maxChars ? name.substring(0, maxChars) : name, tx, ny, dot, ink, font: font3x5);
      // CPU: a bar out of 100 % and the number; memory after it.
      final ly = ny + 7 * dot;
      final barW = tw * 0.36;
      c.drawRect(Rect.fromLTWH(tx, ly, barW, 5 * dot), fill(px('grey', 1)));
      if (k.cpu != null) {
        final f = (k.cpu! / 100).clamp(0.0, 1.0);
        final barColour = stale ? px('grey', 6) : k.cpu! >= 80 ? px('red', 3) : k.cpu! >= 40 ? px('amber', 3) : px('green', 3);
        c.drawRect(Rect.fromLTWH(tx, ly, math.max(dot, barW * f), 5 * dot), fill(barColour));
      }
      final cpuText = k.state == CrateState.stopped ? '' : k.cpu == null ? 'CPU ?' : '${k.cpu! < 10 ? k.cpu!.toStringAsFixed(1) : k.cpu!.round()}%';
      final mem = k.memMb == null ? '' : k.memMb! >= 1024 ? ' ${(k.memMb! / 1024).toStringAsFixed(1)}G' : ' ${k.memMb!.round()}M';
      pixelText(c, '$cpuText$mem', tx + barW + 2 * dot, ly, dot, dim, font: font3x5);
      // How long: up, stopped, or last seen; then what needs a look.
      final ty = ly + 7 * dot;
      final when = switch (k.state) {
        CrateState.stale => 'SEEN ${shortAge(k.staleFor!)} AGO',
        CrateState.stopped => k.uptime == null ? 'STOPPED' : 'STOPPED ${k.uptime}',
        CrateState.unhealthy => 'UNHEALTHY',
        CrateState.starting => 'STARTING',
        _ => k.uptime == null ? 'UP' : 'UP ${k.uptime}',
      };
      var x = tx + pixelText(c, when, tx, ty, dot, k.state == CrateState.stopped || k.state == CrateState.unhealthy ? px('red', 4) : dim, font: font3x5);
      if ((k.restarts ?? 0) >= 2) x += pixelText(c, ' ${k.restarts}X START', x, ty, dot, px('amber', 4), font: font3x5);
      if (k.pageDown && !stale) pixelText(c, ' NO PAGE', x, ty, dot, px('amber', 4), font: font3x5);
      // With room to spare (a few containers): what it runs, and its port.
      if (roomy && (k.image != null || k.port != null)) {
        final what = [if (k.port != null) ':${k.port}', if (k.image != null) k.image!.toUpperCase()].join(' ');
        pixelText(c, what.length > maxChars ? what.substring(0, maxChars) : what, tx, ty + 7 * dot, dot, px('grey', stale ? 6 : 8), font: font3x5);
      }
    }
    if (more > 0) {
      pixelText(c, '+$more MORE', tx, top + rows * rh + rh * 0.3, dot, px('grey', 10), font: font3x5);
    }
  }

  /// A filing cabinet standing for a file service (the FileBrowser Quantum
  /// container, "the quantum files"): label cards lit while it runs, red
  /// when it fails, dark when stopped; the top drawer stands out while it
  /// is busy (its measured CPU at 5 % or more).
  void _drawers(Canvas c, RoomObject o, double w, double h, Level? lvl) {
    const n = 4;
    final m = w * 0.06, gap = h * 0.015;
    final dh = (h - 2 * m - (n - 1) * gap) / n;
    final id = o.observes;
    final cpu = id == null ? null : live.value(id, 'ct.cpu');
    final busy = lvl == Level.ok && cpu is num && cpu >= 5;
    final label = switch (lvl) {
      Level.ok => px('amber', 4),
      Level.warn => px('amber', 3),
      Level.fault => px('red', 3),
      _ => px('grey', 5),
    };
    for (var i = 0; i < n; i++) {
      var r = Rect.fromLTWH(m, m + i * (dh + gap), w - 2 * m, dh);
      if (i == 0 && busy) {
        // Pulled out: a dark gap above, papers sticking up, the front lower.
        c.drawRect(r, fill(px('grey', 1)));
        for (var k = 0; k < 5; k++) {
          c.drawRect(Rect.fromLTWH(r.left + r.width * (0.15 + k * 0.15), r.top + 4, r.width * 0.1, r.height * 0.35), fill(px('grey', 12 - k % 2)));
        }
        r = r.translate(0, r.height * 0.25);
      }
      c.drawRect(r, fill(px('grey', 8)));
      c.drawRect(Rect.fromLTWH(r.left, r.top, r.width, 3), fill(px('grey', 10)));
      c.drawRect(Rect.fromLTWH(r.left, r.bottom - 3, r.width, 3), fill(px('grey', 5)));
      final card = Rect.fromCenter(center: Offset(r.center.dx, r.top + r.height * 0.28), width: r.width * 0.28, height: r.height * 0.16);
      c.drawRect(card, fill(label));
      c.drawRect(Rect.fromCenter(center: Offset(r.center.dx, r.top + r.height * 0.55), width: r.width * 0.36, height: r.height * 0.07), fill(px('grey', 11)));
    }
  }

  /// One drawer's front: a pull and a label card, lit while the linked
  /// file service runs.
  void _drawer(Canvas c, double w, double h, Level? lvl) {
    final label = switch (lvl) {
      Level.ok => px('amber', 4),
      Level.warn => px('amber', 3),
      Level.fault => px('red', 3),
      _ => px('grey', 5),
    };
    c.drawRect(Rect.fromLTWH(0, 0, w, h * 0.06), fill(px('grey', 10)));
    c.drawRect(Rect.fromLTWH(0, h * 0.94, w, h * 0.06), fill(px('grey', 4)));
    final card = Rect.fromCenter(center: Offset(w / 2, h * 0.3), width: w * 0.3, height: h * 0.18);
    c.drawRect(card.inflate(w * 0.015), fill(px('grey', 3)));
    c.drawRect(card, fill(label));
    final pull = Rect.fromCenter(center: Offset(w / 2, h * 0.58), width: w * 0.4, height: h * 0.1);
    c.drawRect(pull.inflate(w * 0.012), fill(px('grey', 2)));
    c.drawRect(pull, fill(px('grey', 12)));
  }

  /// Hanging folders seen from above: a row of coloured tabs.
  void _files(Canvas c, double w, double h) {
    const inks = [('amber', 3), ('blue', 3), ('green', 3), ('red', 2), ('grey', 12), ('violet', 3)];
    final n = math.max(4, (h / 45).floor());
    for (var i = 0; i < n; i++) {
      final y = h * (i + 0.3) / n;
      final (r, st) = inks[(i * 7 + 3) % inks.length];
      c.drawRect(Rect.fromLTWH(0, y, w, h / n * 0.45), fill(px('grey', 11 - i % 2)));
      c.drawRect(Rect.fromLTWH(w * (0.1 + (i * 0.23) % 0.6), y - h / n * 0.25, w * 0.18, h / n * 0.3), fill(px(r, st)));
    }
  }

  // ---- racks ----

  void _rackFront(Canvas c, RoomObject rack, double w, double h, String face, {bool drawFrame = true}) {
    final (foot, cap) = rackMargins(h, rack.units);
    final pw = math.min(482.6, w - 20), x0 = (w - pw) / 2;
    if (drawFrame) {
      // The generic cabinet includes a backing surface and painted posts.
      c.drawRect(Rect.fromLTWH(0, 0, w, h), fill(px('grey', 1)));
      c.drawRect(Rect.fromLTWH(0, 0, w, cap), fill(px('grey', 4)));
      c.drawRect(Rect.fromLTWH(0, h - foot, w, foot), fill(px('grey', 3)));
      final units = rack.units ?? ((h - foot - cap) / rackUnitMm).floor();
      final post = stroke(px('grey', 0), 1);
      for (final px0 in [x0, x0 + pw - 16]) {
        c.drawRect(Rect.fromLTWH(px0, cap, 16, h - foot - cap), fill(px('grey', 5)));
        for (var u = 0; u < units; u++) {
          final yb = h - foot - u * rackUnitMm;
          for (final k in const [6.35, 22.225, 38.1]) {
            c.drawRect(Rect.fromLTWH(px0 + 5, yb - k - 2, 6, 4), fill(px('grey', 1)));
          }
        }
        c.drawLine(Offset(px0, cap), Offset(px0, h - foot), post);
      }
    }
    for (final s in rack.slots.where((s) => s.face == face)) {
      final (top, bottom) = slotSpan(rack, s, h);
      final r = Rect.fromLTRB(x0, top, x0 + pw, bottom);
      final art = panels[slotKey(rack, s)];
      if (art != null) {
        final id = s.observes;
        art.paint(c, r, level: id == null ? null : live.level(id), read: id == null ? null : (key) => live.value(id, key));
      } else if (!_shapePanel(c, r, s, face)) {
        _plainPanel(c, r, s);
      }
    }
  }

  /// A slot whose gear is in the shape library: its painted front, at its
  /// real width, centred between the rails, with the status LED on the
  /// ear. False when there is no such shape or its art is not loaded.
  bool _shapePanel(Canvas c, Rect r, RackSlot s, String face) {
    final d = room.library.forRackSlot(product: s.product, name: s.name, face: face);
    final name = d == null ? null : ShapeLibrary.panelOf(d, face);
    final img = name == null ? null : Textures.shapeFace(name);
    if (d == null || img == null) return false;
    final w = math.min(r.width, d.size.$1);
    // A body narrower than the rails hangs on plain ears.
    if (w < r.width - 1) {
      c.drawRect(r, fill(px('grey', 1)));
      for (final ex in [r.left, r.right - (r.width - w) / 2]) {
        final ear = Rect.fromLTWH(ex, r.top, (r.width - w) / 2, r.height);
        c.drawRect(ear, fill(px('grey', 5)));
        for (var u = 0; u < s.units; u++) {
          c.drawRect(Rect.fromLTWH(ear.center.dx - 4, r.bottom - u * rackUnitMm - 24, 8, 5), fill(px('grey', 1)));
        }
      }
    }
    final h = math.min(r.height, d.size.$3);
    final dst = Rect.fromCenter(center: r.center, width: w, height: h);
    c.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), dst, Paint()..filterQuality = FilterQuality.none);
    // Live readings on the panel's own display (the art leaves it blank).
    final sx = dst.width / img.width, sy = dst.height / img.height;
    for (final ro in (d.extra['x-readouts'] as List?) ?? const []) {
      if (ro is! Map || ro['face'] != face || ro['at'] is! List || s.observes == null) continue;
      final v = live.value(s.observes!, ro['key'] as String);
      if (v == null) continue;
      final at = [for (final n in ro['at'] as List) (n as num).toDouble()];
      final text = '${v is num ? v.round() : v}${ro['unit'] ?? ''}'.toUpperCase();
      final dot = math.min(at[3] * sy * .6 / 7, at[2] * sx * .9 / (6 * text.length));
      pixelText(c, text, dst.left + at[0] * sx + 2 * sx, dst.top + at[1] * sy + (at[3] * sy - 7 * dot) / 2, dot, px('blue', 0));
    }
    if (s.observes case final id?) {
      _led(c, r.left + 3, r.top + 6, math.max(6, (r.width - w) / 2 - 6).toDouble().clamp(6, 10), 5, live.level(id) ?? Level.inactive);
    }
    return true;
  }

  /// A slot with no panel art yet: a plain faceplate with ears, its name,
  /// a status LED and one live number.
  void _plainPanel(Canvas c, Rect r, RackSlot s) {
    final id = s.observes;
    final lvl = id == null ? null : live.level(id);
    final off = lvl == Level.inactive || (id != null && lvl == null);
    c.drawRect(r, fill(px('grey', off ? 4 : 6)));
    c.drawRect(Rect.fromLTWH(r.left, r.top, r.width, 2), fill(px('grey', 8)));
    c.drawRect(Rect.fromLTWH(r.left, r.bottom - 2, r.width, 2), fill(px('grey', 3)));
    // Ears and their holes.
    for (final ex in [r.left, r.right - 16]) {
      c.drawRect(Rect.fromLTWH(ex, r.top, 16, r.height), fill(px('grey', off ? 3 : 5)));
      for (var u = 0; u < s.units; u++) {
        c.drawRect(Rect.fromLTWH(ex + 4, r.bottom - u * rackUnitMm - 24, 8, 5), fill(px('grey', 1)));
      }
    }
    final name = (s.name ?? (id == null ? 'Empty' : live.name(id) ?? id)).toUpperCase();
    final dot = math.min(2.4, (r.height - 8) / 9);
    final maxChars = ((r.width - 160) / (6 * dot)).floor();
    pixelText(c, name.length > maxChars ? name.substring(0, maxChars) : name, r.left + 30, r.top + (math.min(r.height, rackUnitMm) - 7 * dot) / 2, dot,
        px('grey', off ? 7 : 1));
    if (id != null) {
      _led(c, r.right - 40, r.top + 10, 10, 6, lvl ?? Level.inactive);
      if (!off) _serviceLeds(c, live.services(id), Rect.fromLTWH(r.left + 30, r.top + 26, math.max(0, r.width - 200), r.height - 30), 6);
      final v = _headline(id);
      if (v != null) {
        final sd = math.min(1.6, (rackUnitMm - 18) / 9);
        final tw = pixelTextWidth(v, sd);
        final screen = Rect.fromLTWH(r.right - 60 - tw - 4 * sd, r.top + 8, tw + 4 * sd, 9 * sd);
        c.drawRect(screen, fill(px('cyan', 0)));
        pixelText(c, v, screen.left + 2 * sd, screen.top + sd, sd, px('cyan', off ? 2 : 3));
      }
    }
  }

  /// The one number worth showing on a plain faceplate.
  String? _headline(String id) {
    final charge = live.value(id, 'ups.charge');
    if (charge is num) return '${charge.round()}%';
    final cpu = live.value(id, 'cpu.pct');
    if (cpu is num) return 'CPU ${cpu.round()}%';
    return null;
  }

  // ---- monitors ----

  /// On the GPU, which draws the room but not what changes on it: each
  /// linked monitor's glass with its computer's live summary (name, CPU,
  /// memory and disk bars), where nothing stands in front of it.
  void _liveScreens(Canvas c, Size size) {
    for (final o in room.objects) {
      if (o.kind != 'monitor' || o.shows == null || !_inView(o, size)) continue;
      for (final b in boxesOf(room, o)) {
        for (final f in b.visibleFaces(cam)) {
          if (b.decorOn(f.side) != 'screen') continue;
          final pts = [for (final p in f.corners) cam.project(p)];
          final mid = (pts.fold(0.0, (s, p) => s + p.$1) / pts.length, pts.fold(0.0, (s, p) => s + p.$2) / pts.length);
          if (pick(room, cam, mid.$1, mid.$2)?.id != o.id) continue;
          _face(c, f, (c, w, h) => _screen(c, o, w, h));
        }
      }
    }
  }

  void _screen(Canvas c, RoomObject o, double w, double h) {
    const bezel = 14.0;
    c.drawRect(Rect.fromLTWH(0, 0, w, h), fill(px('grey', 1)));
    final glass = Rect.fromLTWH(bezel, bezel, w - 2 * bezel, h - 2 * bezel - 10);
    final id = o.shows == null ? null : live.running([o.shows!, ...?room.objectFor(o.shows!)?.ids]);
    final lvl = id == null ? null : live.level(id);
    if (id == null || lvl == null || lvl == Level.inactive) {
      c.drawRect(glass, fill(px('grey', 0)));
      _led(c, w - 40, h - 14, 10, 5, lvl ?? Level.inactive);
      return;
    }
    c.drawRect(glass, fill(px('blue', 0)));
    final dot = glass.width / 110;
    var y = glass.top + 3 * dot;
    void line(String t, Color col) {
      pixelText(c, t.toUpperCase(), glass.left + 3 * dot, y, dot, col);
      y += 10 * dot;
    }

    line(live.name(id) ?? id, px('blue', 5));
    for (final (key, label) in const [('cpu.pct', 'CPU'), ('mem.pct', 'MEM'), ('disk.pct', 'DISK')]) {
      final v = live.value(id, key);
      if (v is! num) continue;
      if (y + 7 * dot > glass.bottom) break;
      pixelText(c, label, glass.left + 3 * dot, y, dot, px('blue', 4));
      // A bar out of 40 dots.
      final bx = glass.left + 28 * dot, bw = math.min(60.0, glass.width / dot - 34) * dot;
      c.drawRect(Rect.fromLTWH(bx, y, bw, 7 * dot), fill(px('blue', 1)));
      final pct = v.clamp(0, 100) / 100;
      c.drawRect(Rect.fromLTWH(bx, y, (bw * pct / dot).roundToDouble() * dot, 7 * dot), fill(pct > 0.9 ? px('amber', 3) : px('cyan', 3)));
      y += 10 * dot;
    }
    // Its first alert, in amber, cut to the glass.
    final notes = live.notes(id);
    if (notes.isNotEmpty && y + 7 * dot <= glass.bottom) {
      final fit = math.max(4, ((glass.width / dot - 6) / 6).floor());
      final t = '! ${notes.first}';
      line(t.length > fit ? '${t.substring(0, fit - 1)}~' : t, px('amber', 4));
    }
    _led(c, w - 40, h - 14, 10, 5, lvl);
  }

  // ---- name tags in the room view ----

  void _tags(Canvas c, Size size) {
    const dot = 1.0;
    final placed = <Rect>[];
    final items = <(double, double, String, Level?)>[];
    for (final o in room.objects) {
      final isRack = o.kind == 'rack';
      // Only the selected thing and the one under the pointer are named;
      // status lives on the things themselves (lights, screens, posters,
      // the floating "!").
      if (o.id != selected && o.id != hover) continue;
      final lvl = isRack ? _worst([for (final s in o.slots) if (s.observes != null) live.level(s.observes!)]) : live.levelOfAll(o.ids);
      final top = cam.project((o.a, o.b, room.baseOf(o) + o.h + 40));
      // How many of its services run, e.g. "RIGHT RACK 5/6".
      final hosts = isRack ? [for (final s in o.slots) if (s.observes != null) s.observes!] : [?live.running(o.ids)];
      final svc = [for (final h in hosts) ...live.services(h)];
      // Containers not heard from lately are not counted as down: "1/1
      // 2 D OLD" instead of "0/1".
      final quiet = [for (final id in svc) ?live.staleFor(id)];
      final up = svc.where((id) => live.staleFor(id) == null ? live.level(id) == Level.ok : live.crate(id).was == CrateState.running).length;
      final old = quiet.isEmpty ? '' : ' ${shortAge(quiet.reduce((a, b) => a > b ? a : b))} OLD';
      items.add((top.$1, top.$2, '${o.name.toUpperCase()}${svc.isEmpty ? '' : ' $up/${svc.length}$old'}', lvl));
    }
    items.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (x, y, text, lvl) in items) {
      final tw = pixelTextWidth(text, dot);
      var r = Rect.fromLTWH((x - tw / 2 - 5).roundToDouble(), (y - 7 * dot - 8).roundToDouble(), tw + 12, 7 * dot + 6);
      // Lift a tag above any it would cover.
      for (var i = 0; i < 8; i++) {
        final hit = placed.where((p) => p.overlaps(r)).firstOrNull;
        if (hit == null) break;
        r = r.shift(Offset(0, hit.top - r.bottom - 2));
      }
      placed.add(r);
      c.drawRect(r, fill(px('grey', 1)));
      c.drawRect(r, stroke(lvl == Level.warn ? px('amber', 3) : lvl == Level.fault ? px('red', 3) : px('grey', 4), 1));
      final (on, off) = ledFor(lvl ?? Level.inactive);
      c.drawRect(Rect.fromLTWH(r.left + 2, r.top + 2, 3, r.height - 4), fill(lvl == null || lvl == Level.inactive ? off : on));
      pixelText(c, text, r.left + 8, r.top + 3, dot, px('grey', 11));
    }
  }

  Level? _worst(List<Level?> ls) {
    Level? w;
    for (final l in ls) {
      if (l == null) continue;
      if (w == null || l.index > w.index) w = l;
    }
    return w;
  }

  @override
  bool shouldRepaint(RoomPainter old) => true;
}

P3 _plus(P3 a, P3 b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);

/// The sky through a window at [now] (local time): its colour and the
/// colour low down near the horizon. Night navy, dawn and dusk warm,
/// daytime blue.
(Color, Color) skyAt(DateTime now) {
  final h = now.toLocal().hour + now.toLocal().minute / 60;
  if (h < 5.5 || h >= 21) return (px('blue', 1), px('blue', 2));
  if (h < 7.5) return (px('blue', 3), px('amber', 3));
  if (h < 17.5) return (px('blue', 4), px('blue', 5));
  return (px('violet', 2), px('amber', 3));
}

/// Where a poster's crate rows sit on its [w] x [h] mm face, for
/// [count] containers: the first row's top and the row height (mm), how
/// many crates get a row of their own, and how many more there are (a
/// last row says "+N MORE"). The poster drawing and tapping a crate both
/// use this, so a tap lands on the crate that is drawn there.
({double top, double rh, int rows, int more}) posterRows(double w, double h, int count) {
  final m = math.max(10.0, w * 0.04);
  final paper = Rect.fromLTWH(m, m, w - 2 * m, h - 2 * m);
  final top = paper.top + paper.height * 0.145 + paper.height * 0.02;
  final space = paper.bottom - top - paper.height * 0.02;
  final shown = math.min(count, math.max(1, (space / (paper.width * 0.12)).floor()));
  final more = count - shown;
  final rows = more > 0 ? shown - 1 : shown;
  final rh = math.min(space / math.max(rows + (more > 0 ? 1 : 0), 3), paper.width * 0.24);
  return (top: top, rh: rh, rows: rows, more: more);
}

/// The container whose crate row is at ([u], [v]) mm on [poster]'s face
/// ([w] x [h]), or null.
String? crateAt(RoomLive live, RoomObject poster, double w, double h, double u, double v) {
  final host = poster.observes == null ? null : live.running([poster.observes!]);
  if (host == null) return null;
  final ids = live.services(host);
  final (:top, :rh, :rows, more: _) = posterRows(w, h, ids.length);
  if (u < 0 || u > w || v < top) return null;
  final i = ((v - top) / rh).floor();
  return i >= 0 && i < rows ? ids[i] : null;
}

/// Things in [room] with a problem worth a floating "!": a device or thing
/// whose status is warn or fault, a rack with one in a slot, a computer or
/// poster with a failing container.
bool _seenNow(RoomLive live, String id) {
  final l = live.level(id);
  return l != null && live.seen(id, l);
}

List<(RoomObject, Level)> alertsIn(Room room, RoomLive live) {
  Level? worst(Iterable<Level?> ls) {
    Level? w;
    for (final l in ls) {
      if (l == Level.fault) return Level.fault;
      if (l == Level.warn) w = Level.warn;
    }
    return w;
  }

  final out = <(RoomObject, Level)>[];
  for (final o in room.objects) {
    final hosts = o.kind == 'rack' ? [for (final s in o.slots) if (s.observes != null) s.observes!] : [?live.running(o.ids)];
    // What you have already seen to says nothing more.
    Level? fresh(String id, Level? l) => l == null || live.seen(id, l) ? null : l;
    final own = o.kind == 'rack'
        ? [for (final h in hosts) fresh(h, live.level(h))]
        : [if (hosts.isEmpty || !hosts.every((h) => _seenNow(live, h))) live.levelOfAll(o.ids)];
    // A poster speaks for its computer's containers; the computer itself
    // has its own "!" on its own object.
    final services = [for (final h in hosts) for (final c in live.services(h)) fresh(c, live.level(c))];
    final l = worst([if (o.kind != 'poster') ...own, ...services]);
    if (l != null) out.add((o, l));
  }
  return out;
}


/// What the last paint drew under each pixel, for picking the thing a
/// finger is on with exactly the geometry on screen (a bass string, the
/// front of a rack), not its bounding box.
class RoomHits {
  SceneHits? _hits;
  List<RoomObject> _owners = const [];

  RoomCamera? _cam;

  void update(SceneHits hits, List<RoomObject> owners, RoomCamera cam) {
    _hits = hits;
    _owners = owners;
    _cam = cam;
  }

  /// Forgets the last picture (the GPU drew this one; pick by the boxes).
  void clear() => _hits = null;

  /// Whether the last picture was taken with [cam] (else what is on screen
  /// is not known here, and the caller picks by the shapes' boxes).
  bool sees(RoomCamera cam) => _hits != null && _cam != null &&
      _cam!.target == cam.target && _cam!.yaw == cam.yaw && _cam!.pitch == cam.pitch && _cam!.zoom == cam.zoom;

  /// The object under [x], [y] (logical px from the centre of the view),
  /// or null; within a few pixels of a thin thing counts.
  RoomObject? objectAt(double x, double y) {
    final h = _hits;
    if (h == null) return null;
    final o = h.near(x, y);
    return o >= 0 && o < _owners.length ? _owners[o] : null;
  }
}


/// The status solids on the things themselves (Wilson 2026-12-07: no
/// floating icons; temporary ones are physical objects with size and
/// depth): each face as (the thing it is on, the room-level thing a tap on
/// it means, the face, its colour, whether it glows). [hosts] maps gear in
/// open-frame racks to its rack (worked out here when not given).
/// [turnedLeft] says which side faces are a step lighter.
List<(RoomObject, RoomObject, Face, Color, bool)> statusFaces(Room room, RoomLive live,
    {String? focus, double spin = 0, Map<RoomObject, RoomObject>? hosts, required bool Function(Face f) turnedLeft}) {
  hosts ??= {
    for (final rack in room.objects)
      if (rack.kind == 'rack')
        for (final g in rackGear(room, rack)) g: rack,
  };
  bool onFocus(RoomObject o) {
    if (focus == null) return true;
    String? cur = o.on;
    var n = 0;
    while (cur != null && n++ < 8) {
      if (cur == focus) return true;
      cur = room.object(cur)?.on;
    }
    // The thing the focused object stands on stays lit too.
    return room.object(focus)?.on == o.id;
  }

  // A device in a rack: the unit itself, when the rack draws one.
  final units = <(String, String), RoomObject>{
    for (final g in hosts.keys)
      if (g.observes != null && g.extra['in-rack'] is String) (g.extra['in-rack'] as String, g.observes!): g,
  };
  // A unit the rack draws on its own front: a stand-in for it, as wide
  // as its panel and as tall as its units, its face on the rack's.
  final standIns = <RoomObject, RoomObject>{};
  RoomObject onto(Sign s) {
    if (units[(s.object.id, s.device)] case final g?) return g;
    final rack = s.object;
    final slot = rack.kind == 'rack' ? rack.slots.where((x) => x.observes == s.device).firstOrNull : null;
    final q = slot == null ? null : slotQuad(room, rack, slot);
    if (q == null) return rack;
    final (bl, br, tl) = (q[3], q[2], q[0]);
    final (fa, fb) = rack.front;
    const d = 30.0;
    final o = RoomObject(
        id: '${rack.id}/stand-in/${s.device}', kind: 'unit', name: '', a: (bl.$1 + br.$1) / 2 - fa * d / 2, b: (bl.$2 + br.$2) / 2 - fb * d / 2,
        z: bl.$3, w: math.sqrt(math.pow(br.$1 - bl.$1, 2) + math.pow(br.$2 - bl.$2, 2)), d: d, h: tl.$3 - bl.$3, rot: rack.rot);
    standIns[o] = rack;
    return o;
  }

  final solids = [
    ...signSolids(room, [
      for (final s in signsIn(room, live))
        if (focus == null || focus == s.object.id || onFocus(s.object))
          // A unit the rack draws already shows its charge on its own
          // display.
          if (!(s.kind == SignKind.ups && s.object.kind == 'rack' && units[(s.object.id, s.device)] == null)) s,
    ], spin, onto: onto),
    for (final (o, lvl) in alertsIn(room, live))
      if (focus == null || focus == o.id || onFocus(o))
        for (final x in alertSolids(room, o, lvl, spin)) (o, x),
  ];
  return [
    for (final (o, x) in solids)
      for (final f in x.box.faces())
        (
          o,
          standIns[o] ?? hosts[o] ?? o,
          f,
          px(x.ramp, x.step + (x.glow ? 0 : switch (f.side) { 'top' => 1, 'bottom' => -2, _ => turnedLeft(f) ? 0 : -1 })),
          x.glow,
        ),
  ];
}


/// Cables as solid jackets (and their plugs), each face with its cable's
/// index and colour: [radius] mm thick (about two art pixels). Drawn by
/// the CPU room's depth pass and, while arranging, by the GPU room.
List<(int, Face, Color)> cableFaces(List<RoomCable> cables, {required double radius, String? focus, required bool Function(Face f) turnedLeft}) {
  double dist(P3 p, P3 q) => math.sqrt(math.pow(p.$1 - q.$1, 2) + math.pow(p.$2 - q.$2, 2) + math.pow(p.$3 - q.$3, 2));
  bool ends(RoomCable k, String? id) => id != null && (k.from.id == id || k.to.id == id);
  final out = <(int, Face, Color)>[];
  for (final (i, k) in cables.indexed) {
    final (ramp, step) = k.route?.tooShort == true ? ('red', 3) : RoomPainter.cableInk(k.via);
    final dim = (focus != null && !ends(k, focus)) || !k.live;
    for (final f in tubeFaces(k.path, radius)) {
      final nz = f.normal.$3;
      final light = nz > .55 ? 2 : (nz < -.55 ? -1 : (turnedLeft(f) ? 1 : 0));
      out.add((i, f, px(ramp, step + light - (dim ? 2 : 0))));
    }
    // The plugs: a rigid body square out of each socket, then a tapered
    // boot where the cable leaves it, in dark rubber.
    final path = k.path;
    for (final (end, (from, to, r)) in (k.route?.plugs ?? const <(P3, P3, double)>[]).indexed) {
      final body = math.max(r, radius * 1.6);
      final boot = <P3>[to];
      var along = 0.0;
      final pts = end == 0 ? path : path.reversed.toList();
      final reach = dist(from, to);
      for (var j = 1; j < pts.length && along < reach + 30; j++) {
        along += dist(pts[j - 1], pts[j]);
        if (along > reach) boot.add(pts[j]);
      }
      for (final (part, rr) in [([from, to], body), (boot, math.max(radius * 1.3, body * .6))]) {
        if (part.length < 2) continue;
        for (final f in tubeFaces(part, rr, sides: 8)) {
          final nz = f.normal.$3;
          final light = nz > .55 ? 2 : (nz < -.55 ? 0 : (turnedLeft(f) ? 1 : 0));
          out.add((i, f, px('grey', 1 + light - (dim ? 1 : 0))));
        }
      }
    }
  }
  return out;
}

/// The arranging grid on the floor (every 500 mm), as thin strips just
/// above it, [width] mm wide (about one art pixel), for the GPU room.
List<Face> floorGridFaces(Room room, {required double width}) {
  final out = <Face>[];
  for (var a = 500.0; a < room.left; a += 500) {
    out.add(Face('grid', (a - width / 2, 0, 1), (0, room.right, 0), (width, 0, 0)));
  }
  for (var b = 500.0; b < room.right; b += 500) {
    out.add(Face('grid', (0, b - width / 2, 1), (0, width, 0), (room.left, 0, 0)));
  }
  return out;
}
