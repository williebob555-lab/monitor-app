import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'model.dart';
import 'panelart/palette.dart';
import 'cables.dart';
import 'solids.dart';

/// Shapes (FORMAT.md "Shapes", docs/SHAPES.md): what a thing in the room
/// view looks like, as data. A shape is a short list of primitives (box,
/// rounded box, cylinder, wedge, thin panel) sized in millimetres, coloured
/// from the pixel palette, with named decorations on their faces (a rack's
/// rails, a screen, a speaker cone, panel art from the panel pipeline) and
/// snap points (surfaces things stand on). No code per object: Claude,
/// Wilson or a small local model writes the file, [validateShape] checks it
/// strictly, and the room view draws it.
///
/// Files: `model/shapes/<id>/shape.json`, versioned like items. Built-in
/// shapes ([builtinShapes], mirrored in lite/shapes/builtin.json) cover the
/// furniture; equipment sets (lite/app/assets/shapes/*.json) cover popular
/// gear from published spec sheets; anything dropped in `shapes/inbox/` is
/// checked and taken in, or set aside with the reasons.
///
/// Every shape says how it knows its sizes ([ShapeDef.basis]) and where
/// they came from ([ShapeDef.sources]), so measured, published and guessed
/// sizes never look alike.
///
/// The shape's own frame: x across its front (left to right as you face
/// it), y from its back toward its front, z up from its bottom. A part's
/// `at` is the centre of the part's bottom; the shape's `size` [w, d, h] is
/// the box everything fits in, centred on x and y, from z 0.
const shapePrims = {'box', 'rbox', 'cylinder', 'wedge', 'panel'};

/// How a shape knows its sizes, best first.
const shapeBases = ['measured', 'spec', 'estimated', 'guess'];

/// Face names a part's `faces` may use. `side` is a cylinder's round side;
/// `all` every face.
const shapeSides = {'front', 'back', 'left', 'right', 'top', 'bottom', 'side', 'all', 'edge'};

/// What can be drawn on a face. `panel:<name>` draws panel art from
/// `panels/<name>/` (the panel pipeline); the rest are drawn by the room
/// view in the style kit.
const shapeDecor = {
  'rack': 'rack rails and slots (front)',
  'rack-rear': 'rack rails and slots (rear)',
  'screen': 'monitor screen, shows the linked computer live',
  'glass': 'phone/tablet/laptop screen, lit when its device is up',
  'tower': 'computer front: bezel, vent, power light',
  'led': 'one status light for the linked device',
  'keys': 'keyboard keys',
  'grille': 'speaker or fan grille',
  'cone': 'speaker cone',
  'vent': 'vent slots',
  'mesh': 'fine mesh',
  'ports': 'a row of network ports',
  'bays': 'drive bays',
  'knobs': 'knobs and a small display',
  'wood': 'wood grain',
  'label': 'the shape name in pixel letters',
  'poster': 'a wall poster picturing the linked computer\'s containers as stacked shipping containers: lit running, dark stopped, red failing',
  'drawer': 'one drawer front: a handle and a label card lit while the linked file service runs',
  'files': 'folders standing in a drawer, seen from above: coloured tabs',
  'drawers': 'filing cabinet drawers: labels lit while the linked file service runs, the top drawer out while it is busy',
  'light': 'a lamp\'s lit face (a bulb, a spotlight lens, an LED strip): glows, and in a lit space shines the way it faces',
  'clear': 'clear glass (a display case pane): see-through, a faint tint and a highlight, hides nothing behind it',
  'rug': 'a woven rug: a border and a diamond pattern in the part\'s colour and its lighter steps',
  'books': 'a row of book spines in mixed bright colours and heights',
  'picture': 'a framed picture: a little pixel landscape (hills, sun, sky)',
  'face': 'a friendly face: two eyes and a smile (plushies, mascots)',
  'clock': 'a round clock face whose hands show the real time',
  'stripes': 'stripes across the face in the part\'s colour and a lighter step (blankets, cushions)',
};

/// Snap kinds: `surface` (things stand here: at = centre, size = [w, d]),
/// `rack` (19-inch rails: at = bottom of U1), `wall` (hangs on a wall at
/// its back), `stack` (another of the same can stand on top).
const snapKinds = {'surface', 'rack', 'wall', 'stack', 'mount'};

typedef V3 = (double, double, double);

/// A colour as a palette ramp and step.
typedef Ink3 = (String, int);

class ShapePart {
  ShapePart({required this.id, required this.shape, required this.at, required this.size, this.rot = 0, this.color = 'body', Map<String, String>? faces, this.r = 0, this.sides = 12, this.low = 0, this.taper = 1, this.lean = 0, this.radial = 1, this.open, this.wall = 0, this.slide = 0, this.parent, this.joint, this.pitch = 0}) : faces = faces ?? {};

  /// The part it hangs from (`parent`): when a joint on that part or
  /// further up turns, this part turns with it.
  final String? parent;

  /// A joint at this part ([PartJoint]): it and every part hanging from it
  /// turn about [PartJoint.at] (a boom tilting, a stand head swivelling).
  final PartJoint? joint;

  /// Degrees the part is tipped forward about its own x axis, as posed by
  /// its joints (never written in a shape file: [ShapeDef.posed] sets it).
  final double pitch;
  final String id;

  /// One of [shapePrims].
  final String shape;
  final V3 at, size;

  /// Turned about z, degrees (0 = the shape's own front).
  final double rot;

  /// A key of the shape's palette, `ramp.step` or `#rrggbb` (snapped to the
  /// nearest palette colour when drawn).
  final String color;

  /// Face name -> decoration ([shapeSides] -> [shapeDecor] or `panel:<name>`).
  final Map<String, String> faces;

  /// rbox: corner radius (mm). cylinder: number of sides (6-24). wedge:
  /// height of its front as a fraction of its back (0 = a ramp to nothing).
  final double r;
  final int sides;
  final double low;

  /// Box, rbox or cylinder: the top's size as a fraction of the bottom's
  /// (0.1 to 3; 1 is straight). A lamp shade, a pot, a monitor foot, a
  /// chair's tapered leg.
  final double taper;

  /// Degrees the part leans, its top tipped toward its own front (negative:
  /// toward its back): a tripod's leg, a chair's back, an easel. -60 to 60.
  final double lean;

  /// Copies around the shape's centre (its z axis), evenly turned: 5 for a
  /// chair's star base, 3 for a tripod's legs, 4 for a table's legs. 1 is
  /// just this part.
  final int radial;

  /// The side left open, making the part a hollow shell with [wall] thick
  /// sides: `front` for a cabinet's body or a shelf, `top` for a drawer, a
  /// box, a mug, a bin. Its inside is drawn in shadow.
  final String? open;

  /// The shell's thickness when [open] (mm); 0 picks one from its size.
  final double wall;

  /// How far the part pulls out toward its own front (mm) when the thing
  /// is open: a drawer, a keyboard tray. Closed in the room unless what the
  /// thing stands for is busy (a file cabinet's service at work); open in
  /// previews, so the inside can be seen.
  final double slide;

  static const _keys = {'id', 'shape', 'at', 'size', 'rot', 'color', 'faces', 'r', 'sides', 'low', 'taper', 'lean', 'radial', 'open', 'wall', 'slide', 'parent', 'joint'};

  /// This part moved to [at], turned to [rot] and tipped by [pitch].
  ShapePart posedAs(V3 at, double rot, double pitch) => ShapePart(
      id: id, shape: shape, at: at, size: size, rot: rot, color: color, faces: faces, r: r, sides: sides, low: low, taper: taper, lean: lean,
      radial: radial, open: open, wall: wall, slide: slide, parent: parent, joint: joint, pitch: pitch);

  /// The wall thickness used when [open].
  double get shell => wall > 0 ? wall : math.max(2.0, math.min(25.0, math.min(size.$1, math.min(size.$2, size.$3)) * 0.08));

  /// This part and its [radial] copies, each turned about the shape's
  /// centre, pulled out by [slide] when [open].
  List<ShapePart> copies({bool open = false}) {
    final slide = open ? this.slide : 0.0;
    final n = math.max(1, radial);
    return [
      for (var i = 0; i < n; i++)
        if ((360.0 * i / n) case final turn)
          if (turn * math.pi / 180 case final a)
            // A part's front in the shape's frame is (-sin rot, cos rot).
            if ((at.$1 - slide * math.sin(rot * math.pi / 180), at.$2 + slide * math.cos(rot * math.pi / 180)) case (final x, final y))
              ShapePart(
                  id: id,
                  shape: shape,
                  at: (x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a), at.$3),
                  size: size,
                  rot: n == 1 ? rot : ((rot + turn) % 360),
                  color: color,
                  faces: faces,
                  r: r,
                  sides: sides,
                  low: low,
                  taper: taper,
                  lean: lean,
                  open: this.open,
                  wall: wall,
                  parent: parent,
                  joint: joint,
                  pitch: pitch)
    ];
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'shape': shape,
        'at': [_n(at.$1), _n(at.$2), _n(at.$3)],
        'size': [_n(size.$1), _n(size.$2), _n(size.$3)],
        if (rot != 0) 'rot': _n(rot),
        'color': color,
        if (faces.isNotEmpty) 'faces': faces,
        if (shape == 'rbox') 'r': _n(r),
        if (shape == 'cylinder' && sides != 12) 'sides': sides,
        if (shape == 'wedge') 'low': low,
        if (taper != 1) 'taper': _n(taper),
        if (lean != 0) 'lean': _n(lean),
        if (radial != 1) 'radial': radial,
        if (open != null) 'open': open,
        if (wall != 0) 'wall': _n(wall),
        if (slide != 0) 'slide': _n(slide),
        if (parent != null) 'parent': parent,
        if (joint != null) 'joint': joint!.toJson(),
      };

  /// This part in an instance [k] = (x, y, z) times the shape's size.
  ShapePart scaled(V3 k) {
    final q = ((rot % 180) - 90).abs() < 45; // turned a quarter: w runs along y
    final (kw, kd) = (rot % 90).abs() < 1e-6 || ((rot % 90) - 90).abs() < 1e-6 ? (q ? (k.$2, k.$1) : (k.$1, k.$2)) : ((k.$1 + k.$2) / 2, (k.$1 + k.$2) / 2);
    return ShapePart(
        id: id,
        shape: shape,
        at: (at.$1 * k.$1, at.$2 * k.$2, at.$3 * k.$3),
        size: (size.$1 * kw, size.$2 * kd, size.$3 * k.$3),
        rot: rot,
        color: color,
        faces: faces,
        r: r * math.min(kw, kd),
        sides: sides,
        low: low,
        taper: taper,
        lean: lean,
        radial: radial,
        open: open,
        wall: wall * math.min(k.$1, math.min(k.$2, k.$3)),
        slide: slide * k.$2,
        parent: parent,
        joint: joint?.scaled(k),
        pitch: pitch);
  }
}

/// A joint on a part (`joint` in a shape file): the part and everything
/// hanging from it turn about [at] (mm, in the shape's frame), by [angle]
/// degrees between [min] and [max]. A `swivel` turns about the vertical, a
/// `tilt` tips the part's top toward its front (about its own x axis).
/// Things in the room can be posed: a boom stand's arm raised, its head
/// swung round (Wilson 2026-12-07: "microphone stands being able to
/// articulate").
class PartJoint {
  PartJoint({required this.at, required this.axis, required this.min, required this.max, double angle = 0}) : angle = angle.clamp(min, max).toDouble();
  final V3 at;

  /// `swivel` or `tilt`.
  final String axis;
  final double min, max;

  /// Where it rests unless the thing in the room is posed otherwise.
  final double angle;

  static const axes = {'swivel', 'tilt'};
  static const _keys = {'at', 'axis', 'min', 'max', 'angle'};

  static PartJoint? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = _v3(j['at']);
    final min = j['min'], max = j['max'];
    if (at == null || !axes.contains(j['axis']) || min is! num || max is! num || min > max) return null;
    return PartJoint(at: at, axis: j['axis'] as String, min: min.toDouble(), max: max.toDouble(), angle: ((j['angle'] as num?) ?? 0).toDouble());
  }

  PartJoint scaled(V3 k) => PartJoint(at: (at.$1 * k.$1, at.$2 * k.$2, at.$3 * k.$3), axis: axis, min: min, max: max, angle: angle);

  Map<String, Object?> toJson() => {
        'at': [_n(at.$1), _n(at.$2), _n(at.$3)],
        'axis': axis,
        'min': _n(min),
        'max': _n(max),
        if (angle != 0) 'angle': _n(angle),
      };
}

class ShapeSnap {
  ShapeSnap({required this.id, required this.kind, required this.at, this.size, this.dir, this.up, List<String>? accepts, this.fits, this.part, this.port}) : accepts = accepts ?? const [];
  final String id, kind;
  final V3 at;
  final (double, double)? size;

  /// A `mount` (an attachment point): which way it faces out ([dir]) and
  /// which way is up on it ([up]), so what is attached can't land turned.
  final V3? dir, up;

  /// A mount that takes things: the fittings it takes ('mic-thread-5/8',
  /// 'vesa-100', 'inset-geeekpi-dp-0100' ...).
  final List<String> accepts;

  /// A mount on a thing that attaches: the fitting it has.
  final String? fits;

  /// The part it is on, so it moves with that part's joints.
  final String? part;

  /// The port (`ports`) this mount is, for a connector: cables keep
  /// reading ports, and a plug fits the port's kind.
  final String? port;

  static const _keys = {'id', 'kind', 'at', 'size', 'dir', 'up', 'accepts', 'fits', 'part', 'port'};
  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind,
        'at': [_n(at.$1), _n(at.$2), _n(at.$3)],
        if (size != null) 'size': [_n(size!.$1), _n(size!.$2)],
        if (dir != null) 'dir': [_n(dir!.$1), _n(dir!.$2), _n(dir!.$3)],
        if (up != null) 'up': [_n(up!.$1), _n(up!.$2), _n(up!.$3)],
        if (accepts.isNotEmpty) 'accepts': accepts,
        if (fits != null) 'fits': fits,
        if (part != null) 'part': part,
        if (port != null) 'port': port,
      };
}

/// Where a size or a look came from: a spec sheet, a photo, a measurement.
class ShapeSource {
  ShapeSource({this.url, this.what, this.note, this.seen});
  final String? url, what, note;

  /// When the source was read (yyyy-mm-dd).
  final String? seen;
  static const _keys = {'url', 'what', 'note', 'seen'};
  Map<String, Object?> toJson() => {
        if (url != null) 'url': url,
        if (what != null) 'what': what,
        if (note != null) 'note': note,
        if (seen != null) 'seen': seen,
      };
}

class ShapeDef implements Versioned {
  ShapeDef({
    required this.id,
    required this.name,
    required this.kind,
    required this.size,
    required this.parts,
    this.basis = 'guess',
    List<ShapeSource>? sources,
    this.maker,
    this.model,
    this.product,
    Map<String, String>? palette,
    List<ShapeSnap>? snaps,
    List<String>? tags,
    this.state = 'active',
    this.rev = 0,
    this.by,
    this.time,
    Map<String, Object?>? extra,
  })  : sources = sources ?? [],
        palette = palette ?? {},
        snaps = snaps ?? [],
        tags = tags ?? [],
        extra = extra ?? {};

  @override
  final String id;
  final String name;

  /// What it is: a room kind (rack, desk, monitor, tower, speaker ...) or
  /// any other word (nas, switch, mini-pc). Racks get slots, monitors a
  /// screen to walk up to, whatever the shape.
  final String kind;
  final V3 size;
  final List<ShapePart> parts;

  /// One of [shapeBases].
  final String basis;
  final List<ShapeSource> sources;
  final String? maker, model;

  /// The product record (model/products/) it is the shape of.
  final String? product;

  /// Colour names used by parts -> `ramp.step` or `#rrggbb`.
  final Map<String, String> palette;
  final List<ShapeSnap> snaps;
  final List<String> tags;

  @override
  String state;
  @override
  int rev;
  @override
  String? by;
  @override
  DateTime? time;

  /// `x-` keys, and `ports` (read by [shapePorts]), kept as written.
  final Map<String, Object?> extra;

  static const _keys = {'v', 'id', 'name', 'kind', 'size', 'parts', 'basis', 'sources', 'maker', 'model', 'product', 'palette', 'snaps', 'ports', 'tags', 'state', 'rev', 'by', 't'};

  /// Parses a shape, or null with the reasons in [problems]. Strict: any
  /// key it doesn't know (except `x-` ones), a number out of range, an
  /// unknown colour or decoration, a part outside the shape's size all
  /// refuse it, so a bad file never reaches the room view.
  static ShapeDef? parse(Object? j, [List<String>? problems]) {
    final p = problems ?? <String>[];
    p.addAll(validateShape(j));
    if (p.isNotEmpty) return null;
    return ShapeDef._build(j as Map);
  }

  static ShapeDef _build(Map m) {
    final t = m['t'];
    return ShapeDef(
      id: m['id'] as String,
      name: m['name'] as String,
      kind: m['kind'] as String,
      size: _v3(m['size'])!,
      basis: (m['basis'] as String?) ?? 'guess',
      sources: [
        for (final s in (m['sources'] as List?) ?? const [])
          ShapeSource(url: (s as Map)['url'] as String?, what: s['what'] as String?, note: s['note'] as String?, seen: s['seen'] as String?)
      ],
      maker: m['maker'] as String?,
      model: m['model'] as String?,
      product: m['product'] as String?,
      palette: {for (final e in ((m['palette'] as Map?) ?? const {}).entries) e.key as String: e.value as String},
      parts: [
        for (final q in m['parts'] as List)
          ShapePart(
            id: (q as Map)['id'] as String,
            shape: q['shape'] as String,
            at: _v3(q['at'])!,
            size: _v3(q['size'])!,
            rot: ((q['rot'] as num?) ?? 0).toDouble(),
            color: (q['color'] as String?) ?? 'body',
            faces: {for (final e in ((q['faces'] as Map?) ?? const {}).entries) e.key as String: e.value as String},
            r: ((q['r'] as num?) ?? 0).toDouble(),
            sides: ((q['sides'] as num?) ?? 12).toInt(),
            low: ((q['low'] as num?) ?? 0).toDouble(),
            taper: ((q['taper'] as num?) ?? 1).toDouble(),
            lean: ((q['lean'] as num?) ?? 0).toDouble(),
            radial: ((q['radial'] as num?) ?? 1).toInt(),
            open: q['open'] as String?,
            wall: ((q['wall'] as num?) ?? 0).toDouble(),
            slide: ((q['slide'] as num?) ?? 0).toDouble(),
            parent: q['parent'] as String?,
            joint: PartJoint.fromJson(q['joint']),
          )
      ],
      snaps: [
        for (final s in (m['snaps'] as List?) ?? const [])
          ShapeSnap(
              id: (s as Map)['id'] as String,
              kind: s['kind'] as String,
              at: _v3(s['at'])!,
              size: s['size'] is List ? (((s['size'] as List)[0] as num).toDouble(), ((s['size'] as List)[1] as num).toDouble()) : null,
              dir: _v3(s['dir']),
              up: _v3(s['up']),
              accepts: [for (final x in (s['accepts'] as List?) ?? const []) x as String],
              fits: s['fits'] as String?,
              part: s['part'] as String?,
              port: s['port'] as String?)
      ],
      tags: [for (final x in (m['tags'] as List?) ?? const []) x as String],
      state: (m['state'] as String?) ?? 'active',
      rev: (m['rev'] as num?)?.toInt() ?? 0,
      by: m['by'] as String?,
      time: t is num ? DateTime.fromMillisecondsSinceEpoch((t * 1000).round(), isUtc: true) : null,
      extra: {for (final e in m.entries) if ((e.key as String).startsWith('x-') || e.key == 'ports') e.key as String: e.value},
    );
  }

  @override
  Map<String, Object?> toJson() => {
        ...extra,
        'v': 1,
        'id': id,
        'name': name,
        'kind': kind,
        'size': [_n(size.$1), _n(size.$2), _n(size.$3)],
        'basis': basis,
        if (sources.isNotEmpty) 'sources': [for (final s in sources) s.toJson()],
        if (maker != null) 'maker': maker,
        if (model != null) 'model': model,
        if (product != null) 'product': product,
        if (palette.isNotEmpty) 'palette': palette,
        'parts': [for (final q in parts) q.toJson()],
        if (snaps.isNotEmpty) 'snaps': [for (final s in snaps) s.toJson()],
        if (tags.isNotEmpty) 'tags': tags,
        if (state != 'active') 'state': state,
        if (rev != 0) 'rev': rev,
        if (by != null) 'by': by,
        if (time != null) 't': time!.millisecondsSinceEpoch / 1000,
      };

  /// The palette colour of [part] as (ramp, step).
  Ink3 inkOf(ShapePart part) => resolveInk(palette[part.color] ?? part.color);

  /// Its parts with joints, in order.
  List<ShapePart> get jointParts => [for (final p in parts) if (p.joint != null) p];

  /// The parts posed with [angles] (joint part id -> degrees; missing
  /// ones at rest, every angle kept within its joint's range): each part
  /// moved and turned by every joint at it or above it.
  List<ShapePart> posed([Map<String, double> angles = const {}]) {
    if (!parts.any((p) => p.joint != null)) return parts;
    return [
      for (final p in parts)
        if (_pose(angles, p.id) case (final m, final swivel, final tilt))
          p.posedAs(m.apply(p.at), p.rot + swivel, p.pitch + tilt)
    ];
  }

  /// Point [v] of part [partId]'s frame (in the shape's frame at rest)
  /// where it is when posed with [angles].
  V3 posedPoint(Map<String, double> angles, String? partId, V3 v) => partId == null ? v : _pose(angles, partId).$1.apply(v);

  /// Direction [v] on part [partId], posed.
  V3 posedDir(Map<String, double> angles, String? partId, V3 v) => partId == null ? v : _pose(angles, partId).$1.turn(v);

  /// The rigid move of part [id] by its joints and its parents' (root
  /// first), with the total swivel and tilt.
  (_Move, double, double) _pose(Map<String, double> angles, String id) {
    final byId = {for (final p in parts) p.id: p};
    final chain = <ShapePart>[];
    final seen = <String>{};
    for (var p = byId[id]; p != null && seen.add(p.id); p = p.parent == null ? null : byId[p.parent]) {
      if (p.joint != null) chain.insert(0, p);
    }
    var m = _Move.none;
    var swivel = 0.0, tilt = 0.0;
    for (final j in chain) {
      final jt = j.joint!;
      final deg = (angles[j.id] ?? jt.angle).clamp(jt.min, jt.max).toDouble();
      if (deg == 0) continue;
      final pivot = m.apply(jt.at);
      // A tilt tips the part's top toward its front: about z × front, the
      // front at rest turned by the joints above ([m] holds their swivel).
      final r = j.rot * math.pi / 180;
      final axis = jt.axis == 'swivel' ? m.turn((0, 0, 1)) : m.turn((-math.cos(r), -math.sin(r), 0));
      m = _Move.about(pivot, axis, deg * math.pi / 180).then(m);
      if (jt.axis == 'swivel') {
        swivel += deg;
      } else {
        tilt += deg;
      }
    }
    return (m, swivel, tilt);
  }

  /// The heights (mm above its bottom) things can stand at, highest first.
  List<double> get surfaces {
    final s = [for (final x in snaps) if (x.kind == 'surface') x.at.$3]..sort((a, b) => b.compareTo(a));
    return s;
  }

  /// A copy at another size (a bulk import from a spec sheet resizes a
  /// template), with new identity and sources.
  ShapeDef resized({required String id, required String name, required V3 size, String? kind, String? basis, List<ShapeSource>? sources, String? maker, String? model, Map<String, String>? palette, List<String>? tags}) {
    final k = (size.$1 / this.size.$1, size.$2 / this.size.$2, size.$3 / this.size.$3);
    return ShapeDef(
      id: id,
      name: name,
      kind: kind ?? this.kind,
      size: size,
      parts: [for (final q in parts) q.scaled(k)],
      basis: basis ?? this.basis,
      sources: sources ?? this.sources,
      maker: maker ?? this.maker,
      model: model ?? this.model,
      palette: {...this.palette, ...?palette},
      snaps: [
        for (final s in snaps)
          ShapeSnap(
              id: s.id, kind: s.kind, at: (s.at.$1 * k.$1, s.at.$2 * k.$2, s.at.$3 * k.$3), size: s.size == null ? null : (s.size!.$1 * k.$1, s.size!.$2 * k.$2),
              dir: s.dir, up: s.up, accepts: s.accepts, fits: s.fits, part: s.part, port: s.port)
      ],
      tags: tags ?? this.tags,
      // Solids are in fractions of their parts, so they stay as they are;
      // ports are in mm and move with the size.
      extra: {
        ...extra,
        if (extra['ports'] != null)
          'ports': [
            for (final p in shapePorts(this))
              (ShapePort(id: p.id, kind: p.kind, at: (p.at.$1 * k.$1, p.at.$2 * k.$2, p.at.$3 * k.$3), dir: p.dir, label: p.label)).toJson(),
          ],
      },
    );
  }
}

/// `ramp.step`, a bare ramp, or `#rrggbb` (snapped to the nearest palette
/// colour) as (ramp, step); unknown colours are mid grey.
Ink3 resolveInk(String c) {
  final s = c.trim().toLowerCase();
  final m = RegExp(r'^([a-z]+)\.(\d+)$').firstMatch(s);
  if (m != null && ramps.containsKey(m.group(1))) {
    final r = ramps[m.group(1)]!;
    return (m.group(1)!, int.parse(m.group(2)!).clamp(0, r.length - 1));
  }
  final v = parseColour(s);
  if (v == null) return ('grey', 6);
  final name = colourName(nearest(v));
  final n = RegExp(r'^([a-z]+)\.(\d+)$').firstMatch(name);
  return n == null ? ('grey', 6) : (n.group(1)!, int.parse(n.group(2)!));
}

bool _isColour(String s) {
  final t = s.trim().toLowerCase();
  if (RegExp(r'^#[0-9a-f]{6}$').hasMatch(t)) return true;
  final m = RegExp(r'^([a-z]+)\.(\d+)$').firstMatch(t);
  return m != null && ramps.containsKey(m.group(1)) && int.parse(m.group(2)!) < ramps[m.group(1)]!.length;
}

V3? _v3(Object? l) => l is List && l.length == 3 && l.every((x) => x is num && x.isFinite)
    ? ((l[0] as num).toDouble(), (l[1] as num).toDouble(), (l[2] as num).toDouble())
    : null;

num _n(double v) {
  final x = (v * 10).roundToDouble() / 10;
  return x == x.roundToDouble() ? x.round() : x;
}

/// Largest shape side, mm (a 4 m wardrobe is fine, a 40 m one a typo).
const shapeMaxMm = 6000.0;
const shapeMaxParts = 64;

/// Every reason [j] is not a valid shape, as short sentences; empty when it
/// is. Meant to be shown to whoever wrote it (a person or a model), so each
/// sentence names the field and what is allowed.
List<String> validateShape(Object? j) {
  final out = <String>[];
  if (j is! Map) return ['A shape is a JSON object.'];
  void unknown(Map m, Set<String> keys, String where) {
    for (final k in m.keys) {
      if (k is! String || (!keys.contains(k) && !k.startsWith('x-'))) out.add('$where: unknown field "$k" (allowed: ${keys.join(', ')}).');
    }
  }

  unknown(j, ShapeDef._keys, 'shape');
  if (j['v'] != null && j['v'] != 1) out.add('v must be 1.');
  final id = j['id'];
  if (id is! String || !validModelId(id)) out.add('id must be lowercase letters, digits, "-", "_" or ".", at most 64 (e.g. "yamaha-hs5").');
  if (j['name'] is! String || (j['name'] as String).trim().isEmpty || (j['name'] as String).length > 80) out.add('name must be 1-80 characters.');
  if (j['kind'] is! String || !RegExp(r'^[a-z][a-z0-9-]{0,31}$').hasMatch(j['kind'] as String)) out.add('kind must be one lowercase word like "speaker" or "nas".');
  final size = _v3(j['size']);
  if (size == null || [size.$1, size.$2, size.$3].any((x) => x <= 0 || x > shapeMaxMm)) out.add('size must be [w, d, h] in mm, each above 0 and at most ${shapeMaxMm.round()}.');
  if (j['basis'] != null && !shapeBases.contains(j['basis'])) out.add('basis must be one of ${shapeBases.join(', ')}.');
  if (j['state'] != null && !const {'active', 'retired'}.contains(j['state'])) out.add('state must be active or retired.');
  for (final k in ['maker', 'model', 'product', 'by']) {
    if (j[k] != null && (j[k] is! String || (j[k] as String).length > 120)) out.add('$k must be text (at most 120).');
  }
  if (j['product'] is String && !validModelId(j['product'] as String)) out.add('product must be a product id.');
  if (j['rev'] != null && j['rev'] is! int) out.add('rev must be a whole number.');
  if (j['t'] != null && j['t'] is! num) out.add('t must be seconds since 1970.');
  if (j['tags'] != null && (j['tags'] is! List || (j['tags'] as List).any((t) => t is! String || t.length > 32) || (j['tags'] as List).length > 16)) {
    out.add('tags must be at most 16 short words.');
  }

  final sources = j['sources'];
  if (sources != null) {
    if (sources is! List || sources.length > 12) {
      out.add('sources must be a list (at most 12).');
    } else {
      for (final (i, s) in sources.indexed) {
        if (s is! Map) {
          out.add('sources[$i] must be an object.');
          continue;
        }
        unknown(s, ShapeSource._keys, 'sources[$i]');
        final url = s['url'];
        if (url != null && (url is! String || !RegExp(r'^https?://[^\s]+$').hasMatch(url) || url.length > 500)) out.add('sources[$i].url must be an http(s) link.');
        if (url == null && s['note'] is! String) out.add('sources[$i] needs a url or a note.');
        for (final k in ['what', 'note']) {
          if (s[k] != null && (s[k] is! String || (s[k] as String).length > 300)) out.add('sources[$i].$k must be text (at most 300).');
        }
        if (s['seen'] != null && (s['seen'] is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s['seen'] as String))) out.add('sources[$i].seen must be yyyy-mm-dd.');
      }
    }
  }
  if (j['basis'] == 'spec' && (sources is! List || !sources.any((s) => s is Map && s['url'] is String))) {
    out.add('basis "spec" needs at least one source with a url (the spec sheet).');
  }

  final palette = j['palette'];
  final names = <String>{};
  if (palette != null) {
    if (palette is! Map || palette.length > 16) {
      out.add('palette must map up to 16 names to colours.');
    } else {
      for (final e in palette.entries) {
        if (e.key is! String || !RegExp(r'^[a-z][a-z0-9-]{0,23}$').hasMatch(e.key as String)) out.add('palette name "${e.key}" must be one lowercase word.');
        if (e.value is! String || !_isColour(e.value as String)) out.add('palette "${e.key}" must be "ramp.step" (ramps: ${ramps.keys.join(', ')}) or "#rrggbb".');
        if (e.key is String) names.add(e.key as String);
      }
    }
  }

  out.addAll(ShapeSolids.check(j));
  out.addAll(checkPorts(j));

  final parts = j['parts'];
  if (parts is! List || parts.isEmpty || parts.length > shapeMaxParts) {
    out.add('parts must list 1 to $shapeMaxParts parts.');
  } else {
    final ids = <String>{};
    for (final (i, q) in parts.indexed) {
      if (q is! Map) {
        out.add('parts[$i] must be an object.');
        continue;
      }
      final where = 'part ${q['id'] is String ? '"${q['id']}"' : i}';
      unknown(q, ShapePart._keys, where);
      if (q['id'] is! String || !RegExp(r'^[a-z][a-z0-9-]{0,31}$').hasMatch(q['id'] as String)) {
        out.add('$where: id must be one lowercase word like "body" or "screen".');
      } else if (!ids.add(q['id'] as String)) {
        out.add('$where: id is used twice.');
      }
      final prim = q['shape'];
      if (!shapePrims.contains(prim)) out.add('$where: shape must be one of ${shapePrims.join(', ')}.');
      final at = _v3(q['at']), ps = _v3(q['size']);
      if (at == null) out.add('$where: at must be [x, y, z] in mm (centre of its bottom).');
      if (ps == null || [ps.$1, ps.$2, ps.$3].any((x) => x <= 0 || x > shapeMaxMm)) out.add('$where: size must be [w, d, h] in mm, each above 0.');
      if (q['rot'] != null && (q['rot'] is! num || (q['rot'] as num).abs() > 360)) out.add('$where: rot must be degrees (-360 to 360).');
      final col = q['color'];
      if (col != null && (col is! String || (!names.contains(col) && !_isColour(col)))) {
        out.add('$where: color "$col" must be a palette name (${names.isEmpty ? 'none defined' : names.join(', ')}), "ramp.step" or "#rrggbb".');
      }
      if (col == null && !names.contains('body')) out.add('$where: color is missing (or define "body" in palette).');
      final faces = q['faces'];
      if (faces != null) {
        if (faces is! Map) {
          out.add('$where: faces must map face names to decorations.');
        } else {
          for (final e in faces.entries) {
            if (!shapeSides.contains(e.key)) out.add('$where: face "${e.key}" must be one of ${shapeSides.join(', ')}.');
            final d = e.value;
            final ok = d is String && (shapeDecor.containsKey(d) || RegExp(r'^panel:[a-z0-9_-][a-z0-9._-]{0,63}$').hasMatch(d));
            if (!ok) out.add('$where: decoration "$d" must be one of ${shapeDecor.keys.join(', ')}, or panel:<name>.');
            if (e.key == 'side' && prim != 'cylinder') out.add('$where: only a cylinder has a "side" face.');
          }
        }
      }
      if (q['r'] != null && (prim != 'rbox' || q['r'] is! num || (q['r'] as num) < 0)) out.add('$where: r is the corner radius of an rbox (mm, 0 or more).');
      if (ps != null && prim == 'rbox' && q['r'] is num && (q['r'] as num) * 2 > math.min(ps.$1, ps.$2)) out.add('$where: r must be at most half its width and depth.');
      if (q['sides'] != null && (prim != 'cylinder' || q['sides'] is! int || (q['sides'] as int) < 6 || (q['sides'] as int) > 24)) out.add('$where: sides is for a cylinder, 6 to 24.');
      if (q['low'] != null && (prim != 'wedge' || q['low'] is! num || (q['low'] as num) < 0 || (q['low'] as num) > 1)) out.add('$where: low is for a wedge, 0 to 1.');
      if (q['taper'] != null && (!const {'box', 'rbox', 'cylinder'}.contains(prim) || q['taper'] is! num || (q['taper'] as num) < 0.1 || (q['taper'] as num) > 3)) {
        out.add('$where: taper is for a box, rbox or cylinder: the top\'s size as a fraction of the bottom\'s, 0.1 to 3.');
      }
      if (q['lean'] != null && (q['lean'] is! num || (q['lean'] as num).abs() > 60)) out.add('$where: lean is degrees the top tips toward the part\'s front, -60 to 60.');
      if (q['radial'] != null && (q['radial'] is! int || (q['radial'] as int) < 1 || (q['radial'] as int) > 16)) out.add('$where: radial is how many copies go round the shape\'s centre, 1 to 16.');
      if (q['open'] != null && (prim != 'box' || !const {'front', 'back', 'left', 'right', 'top', 'bottom'}.contains(q['open']))) {
        out.add('$where: open is for a box: the side left open (front, back, left, right, top or bottom).');
      }
      if (q['wall'] != null && (q['open'] == null || q['wall'] is! num || (q['wall'] as num) <= 0 || (ps != null && (q['wall'] as num) * 2 >= math.min(ps.$1, math.min(ps.$2, ps.$3))))) {
        out.add('$where: wall is an open box\'s thickness (mm), under half its smallest side.');
      }
      if (q['parent'] != null && (q['parent'] is! String || !parts.any((x) => x is Map && x['id'] == q['parent']) || q['parent'] == q['id'])) {
        out.add('$where: parent must be the id of another part.');
      }
      if (q['joint'] != null) {
        final jt = q['joint'];
        if (jt is! Map) {
          out.add('$where: joint must be an object {at, axis, min, max, angle}.');
        } else {
          unknown(jt, PartJoint._keys, '$where joint');
          if (PartJoint.fromJson(jt) == null) out.add('$where: joint needs at [x, y, z], axis (swivel or tilt) and min <= max in degrees.');
          if (jt['axis'] == 'tilt' && ((jt['min'] is num && (jt['min'] as num) < -170) || (jt['max'] is num && (jt['max'] as num) > 170))) out.add('$where: a tilt joint turns -170 to 170 degrees.');
        }
      }
      if (q['slide'] != null && (q['slide'] is! num || (q['slide'] as num) < 0 || (ps != null && (q['slide'] as num) > ps.$2 * 0.9))) out.add('$where: slide is how far it is pulled out toward its front, 0 to its depth (mm).');
      // Inside the shape's own size (1 mm slack for rounding), every copy,
      // its leaning top too.
      if (size != null && at != null && ps != null && q['radial'] is! String) {
        final n = q['radial'] is int ? (q['radial'] as int).clamp(1, 16) : 1;
        final lean = q['lean'] is num ? (q['lean'] as num).toDouble().clamp(-60.0, 60.0) : 0.0;
        const slide = 0.0; // An open drawer may reach past the size, like a door.
        final rot0 = q['rot'] is num ? (q['rot'] as num).toDouble() : 0.0;
        var outside = false;
        for (var i = 0; i < n && !outside; i++) {
          final turn = 360.0 * i / n * math.pi / 180;
          final rot = (rot0 * math.pi / 180) + turn;
          final f = (-math.sin(rot0 * math.pi / 180), math.cos(rot0 * math.pi / 180));
          final (x0, y0) = (at.$1 + slide * f.$1, at.$2 + slide * f.$2);
          final (cx, cy) = (x0 * math.cos(turn) - y0 * math.sin(turn), x0 * math.sin(turn) + y0 * math.cos(turn));
          final c = math.cos(rot).abs(), s = math.sin(rot).abs();
          final hx = (ps.$1 * c + ps.$2 * s) / 2, hy = (ps.$1 * s + ps.$2 * c) / 2;
          final shift = ps.$3 * math.tan(lean * math.pi / 180);
          for (final (dx, dy) in [(0.0, 0.0), (-shift * math.sin(rot), shift * math.cos(rot))]) {
            final (x, y) = (cx + dx, cy + dy);
            if (x - hx < -size.$1 / 2 - 1 || x + hx > size.$1 / 2 + 1 || y - hy < -size.$2 / 2 - 1 || y + hy > size.$2 / 2 + 1) outside = true;
          }
        }
        if (outside || at.$3 < -1 || at.$3 + ps.$3 > size.$3 + 1) {
          out.add('$where: reaches outside the shape\'s size (x ±${_n(size.$1 / 2)}, y ±${_n(size.$2 / 2)}, z 0..${_n(size.$3)}).');
        }
      }
    }
  }

  if (parts is List) {
    final parentOf = {for (final q in parts) if (q is Map && q['id'] is String && q['parent'] is String) q['id'] as String: q['parent'] as String};
    for (final start in parentOf.keys) {
      final seen = {start};
      for (var at = parentOf[start]; at != null; at = parentOf[at]) {
        if (!seen.add(at)) {
          out.add('part "$start": its parents go round in a circle.');
          break;
        }
      }
    }
  }
  final snaps = j['snaps'];
  if (snaps != null) {
    if (snaps is! List || snaps.length > 16) {
      out.add('snaps must be a list (at most 16).');
    } else {
      for (final (i, s) in snaps.indexed) {
        if (s is! Map) {
          out.add('snaps[$i] must be an object.');
          continue;
        }
        unknown(s, ShapeSnap._keys, 'snaps[$i]');
        if (s['id'] is! String || (s['id'] as String).isEmpty) out.add('snaps[$i]: id is missing.');
        if (!snapKinds.contains(s['kind'])) out.add('snaps[$i]: kind must be one of ${snapKinds.join(', ')}.');
        final at = _v3(s['at']);
        if (at == null) out.add('snaps[$i]: at must be [x, y, z] in mm.');
        if (size != null && at != null && (at.$1.abs() > size.$1 / 2 + 1 || at.$2.abs() > size.$2 / 2 + 1 || at.$3 < -1 || at.$3 > size.$3 + 1)) {
          out.add('snaps[$i]: is outside the shape\'s size.');
        }
        final ss = s['size'];
        if (ss != null && (ss is! List || ss.length != 2 || ss.any((x) => x is! num || x <= 0))) out.add('snaps[$i]: size must be [w, d] in mm.');
        for (final k in ['dir', 'up']) {
          if (s[k] != null) {
            final v = _v3(s[k]);
            if (v == null || (v.$1 * v.$1 + v.$2 * v.$2 + v.$3 * v.$3) < 1e-6) out.add('snaps[$i]: $k must be a direction [x, y, z].');
          }
        }
        if (s['kind'] == 'mount') {
          final acc = s['accepts'], fits = s['fits'];
          final word = RegExp(r'^[a-z0-9][a-z0-9./_-]{0,47}$');
          if (acc != null && (acc is! List || acc.isEmpty || acc.any((x) => x is! String || !word.hasMatch(x)))) out.add('snaps[$i]: accepts must list fittings like "mic-thread-5/8".');
          if (fits != null && (fits is! String || !word.hasMatch(fits))) out.add('snaps[$i]: fits must be one fitting like "mic-thread-5/8".');
          if ((acc == null) == (fits == null)) out.add('snaps[$i]: a mount either accepts fittings or fits one.');
          if (s['dir'] == null || s['up'] == null) out.add('snaps[$i]: a mount needs dir and up, so what attaches can\'t land turned.');
        } else if (s['accepts'] != null || s['fits'] != null || s['dir'] != null || s['up'] != null) {
          out.add('snaps[$i]: accepts, fits, dir and up are for a mount.');
        }
        if (s['part'] != null && (parts is! List || !parts.any((x) => x is Map && x['id'] == s['part']))) out.add('snaps[$i]: part must be the id of one of its parts.');
        if (s['port'] != null && (s['port'] is! String || !((j['ports'] as List?) ?? const []).any((x) => x is Map && x['id'] == s['port']))) out.add('snaps[$i]: port must be the id of one of its ports.');
      }
    }
  }
  // Where the sockets sit needs the parts, so only once the rest reads.
  if (out.isEmpty && j['ports'] != null) out.addAll(checkPortSurfaces(ShapeDef._build(j)));
  return out;
}

// ---- built-in shapes: the furniture and everyday things ----

Map<String, Object?> _part(String id, String shape, List<num> at, List<num> size, {String color = 'body', Map<String, String>? faces, num? r, num? rot, num? low, int? sides, num? taper, num? lean, int? radial, String? open, num? wall, num? slide}) => {
      'id': id,
      'shape': shape,
      'at': at,
      'size': size,
      if (rot != null) 'rot': rot,
      'color': color,
      if (faces != null) 'faces': faces,
      if (r != null) 'r': r,
      if (low != null) 'low': low,
      if (taper != null) 'taper': taper,
      if (sides != null) 'sides': sides,
      if (lean != null) 'lean': lean,
      if (radial != null) 'radial': radial,
      if (open != null) 'open': open,
      if (wall != null) 'wall': wall,
      if (slide != null) 'slide': slide,
    };

Map<String, Object?> _surface(String id, List<num> at, List<num> size) => {'id': id, 'kind': 'surface', 'at': at, 'size': size};

/// The built-in shapes as JSON (lite/shapes/builtin.json holds the same, a
/// test keeps them equal). These are also the templates a bulk import
/// resizes: a spec sheet's "nas, 166 x 223 x 199 mm" becomes the `nas`
/// shape at that size.
final List<Map<String, Object?>> builtinShapeJson = [
  {
    'v': 1, 'id': 'rack', 'name': 'Rack', 'kind': 'rack', 'size': [600, 600, 640], 'basis': 'estimated',
    'palette': {'body': 'grey.3', 'frame': 'grey.2'},
    'parts': [
      // The rails sit back between the side panels, under a top cap, on a
      // plinth: the front reads as a recess, not a flat face.
      _part('body', 'box', [0, -20, 50], [540, 560, 560], faces: {'front': 'rack', 'back': 'rack-rear'}),
      _part('side', 'box', [-285, 0, 0], [30, 600, 640], color: 'frame', radial: 2),
      _part('cap', 'box', [0, 0, 610], [540, 600, 30], color: 'frame', faces: {'top': 'vent'}),
      _part('plinth', 'box', [0, 0, 0], [540, 600, 50], color: 'frame'),
    ],
    'snaps': [
      {'id': 'rails', 'kind': 'rack', 'at': [0, 300, 60]},
      _surface('top', [0, 0, 640], [600, 600]),
    ],
  },
  {
    'v': 1, 'id': 'desk', 'name': 'Desk', 'kind': 'desk', 'size': [1400, 700, 740], 'basis': 'estimated',
    'palette': {'top': 'warm.3', 'legs': 'grey.4'},
    'parts': [
      // Four legs, side rails, a modesty panel at the back and a shallow
      // drawer under the top.
      for (final (x, y) in [(-665, -310), (665, -310), (-665, 310), (665, 310)]) _part('leg-${x < 0 ? 'l' : 'r'}${y < 0 ? 'b' : 'f'}', 'box', [x, y, 0], [50, 50, 710], color: 'legs'),
      _part('rail-left', 'box', [-665, 0, 120], [40, 570, 40], color: 'legs'),
      _part('rail-right', 'box', [665, 0, 120], [40, 570, 40], color: 'legs'),
      _part('modesty', 'box', [0, -315, 330], [1280, 18, 380], color: 'legs'),
      _part('drawer', 'box', [250, 40, 620], [520, 560, 90], color: 'top', open: 'top', wall: 12, faces: {'front': 'drawer'}),
      _part('top', 'box', [0, 0, 710], [1400, 700, 30], color: 'top', faces: {'top': 'wood', 'front': 'wood'}),
    ],
    'snaps': [_surface('top', [0, 0, 740], [1400, 700])],
  },
  {
    'v': 1, 'id': 'table', 'name': 'Table', 'kind': 'table', 'size': [1200, 600, 740], 'basis': 'estimated',
    'palette': {'top': 'warm.3', 'legs': 'grey.4'},
    'parts': [
      _part('leg-left', 'box', [-580, 0, 0], [40, 580, 710], color: 'legs'),
      _part('leg-right', 'box', [580, 0, 0], [40, 580, 710], color: 'legs'),
      _part('top', 'box', [0, 0, 710], [1200, 600, 30], color: 'top', faces: {'top': 'wood'}),
    ],
    'snaps': [_surface('top', [0, 0, 740], [1200, 600])],
  },
  {
    // An L along its back and its right side as you face it: set in the
    // corner with rot 0, that is along both walls.
    'v': 1, 'id': 'corner-desk', 'name': 'Corner desk', 'kind': 'corner-desk', 'size': [1600, 1600, 740], 'basis': 'estimated',
    'palette': {'top': 'warm.3', 'legs': 'grey.4'},
    'parts': [
      _part('leg-left', 'box', [-770, -450, 0], [40, 680, 710], color: 'legs'),
      _part('leg-front', 'box', [450, 770, 0], [680, 40, 710], color: 'legs'),
      _part('leg-corner', 'box', [770, -770, 0], [40, 40, 710], color: 'legs'),
      // Modesty panels along both walls, and a drawer pedestal under the
      // corner with its drawers' depth showing.
      _part('modesty-back', 'box', [-30, -785, 300], [1440, 18, 410], color: 'legs'),
      _part('modesty-side', 'box', [785, 0, 300], [18, 1440, 410], color: 'legs'),
      _part('pedestal', 'box', [550, -300, 0], [420, 560, 690], color: 'top', open: 'front', wall: 18),
      for (var i = 0; i < 3; i++)
        _part('drawer-${i + 1}', 'box', [550, -290, 22 + i * 220], [384, 530, 208], color: 'top', open: 'top', wall: 12, faces: {'front': 'drawer'}, slide: i == 2 ? 180 : null),
      _part('top', 'box', [0, -450, 710], [1600, 700, 30], color: 'top', faces: {'top': 'wood', 'front': 'wood'}),
      _part('arm', 'box', [450, 350, 710], [700, 900, 30], color: 'top', faces: {'top': 'wood', 'left': 'wood'}),
    ],
    'snaps': [_surface('top', [0, -450, 740], [1600, 700]), _surface('arm', [450, 350, 740], [700, 900])],
  },
  {
    'v': 1, 'id': 'shelf', 'name': 'Shelf', 'kind': 'shelf', 'size': [800, 300, 1800], 'basis': 'estimated',
    'palette': {'body': 'warm.3'},
    'parts': [
      _part('back', 'box', [0, -141, 0], [760, 18, 1800], color: 'warm.2'),
      _part('side-left', 'box', [-390, 0, 0], [20, 300, 1800]),
      _part('side-right', 'box', [390, 0, 0], [20, 300, 1800]),
      for (var i = 0; i < 5; i++) _part('board-${i + 1}', 'box', [0, 9, i * 445], [760, 282, 20]),
    ],
    'snaps': [for (var i = 0; i < 5; i++) _surface('board-${i + 1}', [0, 0, i * 445 + 20], [760, 300])],
  },
  {
    'v': 1, 'id': 'monitor', 'name': 'Monitor', 'kind': 'monitor', 'size': [610, 180, 420], 'basis': 'estimated',
    'palette': {'body': 'grey.3', 'screen': 'grey.2'},
    'parts': [
      _part('foot', 'rbox', [0, -15, 0], [214, 150, 12], r: 30),
      _part('neck', 'box', [0, -10, 12], [50, 25, 200]),
      _part('back', 'rbox', [0, 30, 150], [360, 60, 220], r: 20, taper: 0.85),
      _part('screen', 'box', [0, 75, 120], [610, 30, 300], color: 'screen', faces: {'front': 'screen'}),
    ],
  },
  {
    'v': 1, 'id': 'tower', 'name': 'Computer', 'kind': 'tower', 'size': [210, 450, 460], 'basis': 'estimated',
    'palette': {'body': 'grey.3'},
    'parts': [
      _part('body', 'box', [0, 0, 0], [210, 450, 460], faces: {'front': 'tower', 'back': 'panel:tower-rear'}),
    ],
    'snaps': [_surface('top', [0, 0, 460], [210, 450])],
    // A usual ATX back: the board's I/O high up, a graphics card below it,
    // the power supply's inlet at the bottom.
    'ports': [
      {'id': 'power-in', 'kind': 'iec-c14', 'at': [40, -225, 60], 'label': 'Power in'},
      {'id': 'usb-1', 'kind': 'usb-a', 'at': [55, -225, 400], 'label': 'USB'},
      {'id': 'usb-2', 'kind': 'usb-a', 'at': [55, -225, 385], 'label': 'USB'},
      {'id': 'usb-3', 'kind': 'usb-a', 'at': [75, -225, 400], 'label': 'USB'},
      {'id': 'usb-4', 'kind': 'usb-a', 'at': [75, -225, 385], 'label': 'USB'},
      {'id': 'usb-c', 'kind': 'usb-c', 'at': [65, -225, 368], 'label': 'USB-C'},
      {'id': 'lan', 'kind': 'rj45', 'at': [65, -225, 348], 'label': 'Ethernet'},
      {'id': 'audio-out', 'kind': 'jack-35', 'at': [65, -225, 322], 'label': 'Line out'},
      {'id': 'display-1', 'kind': 'displayport', 'at': [20, -225, 255], 'label': 'DisplayPort'},
      {'id': 'display-2', 'kind': 'hdmi-a', 'at': [45, -225, 255], 'label': 'HDMI'},
    ],
  },
  {
    'v': 1, 'id': 'laptop', 'name': 'Laptop', 'kind': 'laptop', 'size': [330, 300, 208], 'basis': 'estimated',
    'palette': {'body': 'grey.7', 'lid': 'grey.6'},
    'parts': [
      // Lid open about 110°, as a real one stands.
      _part('base', 'box', [0, 35, 0], [330, 230, 14], faces: {'top': 'keys', 'front': 'led'}),
      _part('screen', 'box', [0, -75, 14], [330, 8, 194], color: 'lid', faces: {'front': 'glass'}, lean: -20),
    ],
  },
  {
    'v': 1, 'id': 'phone', 'name': 'Phone', 'kind': 'phone', 'size': [80, 165, 10], 'basis': 'estimated',
    'palette': {'body': 'grey.2'},
    'parts': [
      _part('body', 'rbox', [0, 0, 0], [80, 165, 10], r: 8, faces: {'top': 'glass'}),
    ],
  },
  {
    'v': 1, 'id': 'tablet', 'name': 'Tablet', 'kind': 'tablet', 'size': [250, 165, 8], 'basis': 'estimated',
    'palette': {'body': 'grey.2'},
    'parts': [
      _part('body', 'rbox', [0, 0, 0], [250, 165, 8], r: 10, faces: {'top': 'glass'}),
    ],
  },
  {
    'v': 1, 'id': 'speaker', 'name': 'Speaker', 'kind': 'speaker', 'size': [180, 250, 300], 'basis': 'estimated',
    'palette': {'body': 'grey.2'},
    'parts': [
      _part('body', 'box', [0, 0, 0], [180, 250, 300], faces: {'front': 'cone'}),
    ],
    'snaps': [_surface('top', [0, 0, 300], [180, 250])],
  },
  {
    'v': 1, 'id': 'box', 'name': 'Box', 'kind': 'box', 'size': [300, 300, 300], 'basis': 'guess',
    'palette': {'body': 'grey.6'},
    'parts': [_part('body', 'box', [0, 0, 0], [300, 300, 300])],
    'snaps': [_surface('top', [0, 0, 300], [300, 300]), {'id': 'stack', 'kind': 'stack', 'at': [0, 0, 300]}],
  },
  // Templates for equipment (bulk import resizes these to spec sheets).
  {
    'v': 1, 'id': 'nas', 'name': 'NAS', 'kind': 'nas', 'size': [170, 230, 200], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.1', 'front': 'grey.2'},
    'parts': [
      _part('body', 'rbox', [0, -5, 0], [170, 220, 200], r: 6),
      _part('front', 'panel', [0, 110, 0], [170, 10, 200], color: 'front', faces: {'front': 'bays'}),
    ],
    'snaps': [_surface('top', [0, -5, 200], [170, 220])],
  },
  {
    'v': 1, 'id': 'mini-pc', 'name': 'Mini PC', 'kind': 'mini-pc', 'size': [180, 180, 40], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.2'},
    'parts': [_part('body', 'rbox', [0, 0, 0], [180, 180, 40], r: 10, faces: {'front': 'led', 'top': 'vent'})],
    'snaps': [_surface('top', [0, 0, 40], [180, 180])],
  },
  {
    'v': 1, 'id': 'switch', 'name': 'Network switch', 'kind': 'switch', 'size': [250, 120, 30], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.4'},
    'parts': [_part('body', 'box', [0, 0, 0], [250, 120, 30], faces: {'front': 'ports'})],
    'snaps': [_surface('top', [0, 0, 30], [250, 120])],
  },
  {
    'v': 1, 'id': 'router', 'name': 'Router', 'kind': 'router', 'size': [220, 150, 40], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.11'},
    'parts': [_part('body', 'rbox', [0, 0, 0], [220, 150, 40], r: 12, faces: {'front': 'led', 'top': 'vent'})],
  },
  {
    'v': 1, 'id': 'ups', 'name': 'UPS', 'kind': 'ups', 'size': [100, 280, 160], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.1'},
    'parts': [_part('body', 'box', [0, 0, 0], [100, 280, 160], faces: {'front': 'knobs'})],
  },
  {
    'v': 1, 'id': 'audio-interface', 'name': 'Audio interface', 'kind': 'audio-interface', 'size': [190, 110, 50], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.2'},
    'parts': [_part('body', 'box', [0, 0, 0], [190, 110, 50], faces: {'front': 'knobs'})],
  },
  {
    'v': 1, 'id': 'keyboard', 'name': 'Keyboard', 'kind': 'keyboard', 'size': [440, 140, 30], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.2'},
    'parts': [_part('body', 'wedge', [0, 0, 0], [440, 140, 30], low: 0.6, faces: {'top': 'keys'})],
  },
  {
    'v': 1, 'id': 'studio-monitor', 'name': 'Studio monitor', 'kind': 'speaker', 'size': [170, 230, 285], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.1', 'baffle': 'grey.2'},
    'parts': [
      _part('body', 'box', [0, -5, 0], [170, 220, 285]),
      _part('baffle', 'panel', [0, 110, 0], [170, 10, 285], color: 'baffle', faces: {'front': 'cone'}),
    ],
  },
  {
    'v': 1, 'id': 'single-board', 'name': 'Single-board computer', 'kind': 'sbc', 'size': [95, 65, 30], 'basis': 'guess', 'tags': ['template'],
    'palette': {'body': 'grey.2'},
    'parts': [_part('body', 'rbox', [0, 0, 0], [95, 65, 30], r: 4, faces: {'front': 'ports', 'top': 'vent'})],
  },
  {
    'v': 1, 'id': 'lamp', 'name': 'Lamp', 'kind': 'lamp', 'size': [200, 200, 450], 'basis': 'guess',
    'palette': {'body': 'grey.3', 'shade': 'warm.4'},
    'parts': [
      _part('base', 'cylinder', [0, 0, 0], [160, 160, 20]),
      _part('pole', 'cylinder', [0, 0, 20], [16, 16, 330], sides: 6),
      _part('shade', 'cylinder', [0, 0, 300], [200, 200, 150], color: 'shade'),
    ],
  },
  // Software and data as things in the room (Wilson 2026-12-01: "posters
  // that show containers running or a literal file cabinet", "imaginative
  // and not just text on a screen").
  {
    'v': 1, 'id': 'poster', 'name': 'Container poster', 'kind': 'poster', 'size': [600, 20, 850], 'basis': 'guess',
    'palette': {'body': 'warm.2'},
    'parts': [
      _part('frame', 'panel', [0, 0, 0], [600, 20, 850], faces: {'front': 'poster'}),
    ],
    'snaps': [
      {'id': 'wall', 'kind': 'wall', 'at': [0, -10, 0]},
    ],
  },
  {
    'v': 1, 'id': 'file-cabinet', 'name': 'Filing cabinet', 'kind': 'file-cabinet', 'size': [460, 620, 1330], 'basis': 'guess',
    'palette': {'body': 'grey.7', 'drawer': 'grey.8', 'files': 'grey.11'},
    'parts': [
      // A real cabinet: a shell open at the front, four drawers that are
      // boxes themselves, the top one pulled out with its folders showing.
      _part('body', 'box', [0, 0, 0], [460, 620, 1330], open: 'front', wall: 20),
      for (var i = 0; i < 4; i++) ...[
        _part('drawer-${i + 1}', 'box', [0, 10, 26 + (3 - i) * 322], [416, 590, 308], color: 'drawer', open: 'top', wall: 14, faces: {'front': 'drawer'}, slide: i == 0 ? 300 : null),
      ],
      _part('files', 'box', [0, 10, 40 + 3 * 322], [388, 540, 240], color: 'files', faces: {'top': 'files'}, slide: 300),
    ],
    'snaps': [
      {'id': 'top', 'kind': 'surface', 'at': [0, 0, 1330], 'size': [460, 620]},
    ],
  },
];

final Map<String, ShapeDef> builtinShapes = {
  for (final j in builtinShapeJson) (j['id'] as String): ShapeDef.parse(j)!,
};

/// Every shape the room view can use: built-ins, then bundled equipment
/// sets, then the shared folder's own (each later one wins by id).
class ShapeLibrary {
  ShapeLibrary([Map<String, ShapeDef>? shapes]) : shapes = {...builtinShapes, ...?shapes};
  final Map<String, ShapeDef> shapes;

  ShapeDef? operator [](String id) => shapes[id];

  /// The shape an object is drawn with: its own, else its kind's, else a
  /// plain box.
  ShapeDef forObject(String? shape, String kind) => (shape == null ? null : shapes[shape]) ?? shapes[kind] ?? builtinShapes['box']!;

  void addAll(Iterable<ShapeDef> defs) {
    for (final d in defs) {
      if (d.state == 'active') shapes[d.id] = d;
    }
  }

  /// The rack gear a slot holds, for its front panel: the slot's
  /// [product] id, else the one shape whose name has every model number in
  /// [name] ("MOTU 828" -> MOTU 828 (2024), "CPS UPS OR500" -> CyberPower
  /// OR500LCDRM1U). Only rack-width shapes with a painted face count, and
  /// two matches are no match: a wrong panel is worse than a plain one. A
  /// product that is not rack gear (a tower UPS) is not squeezed in.
  ShapeDef? forRackSlot({String? product, String? name, String face = 'front'}) {
    bool fits(ShapeDef d) => d.size.$1 >= 400 && d.size.$1 <= 483 && panelOf(d, face) != null;
    final own = product == null ? null : shapes[product];
    if (own != null) return fits(own) ? own : null;
    if (name == null) return null;
    String flat(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final models = [for (final m in RegExp(r'[A-Za-z0-9-]+').allMatches(name)) if (RegExp(r'\d').hasMatch(m[0]!) && m[0]!.length >= 3) flat(m[0]!)];
    if (models.isEmpty) return null;
    final hits = [
      for (final d in shapes.values)
        if (fits(d) && models.every(flat('${d.name} ${d.model ?? ''}').contains)) d
    ];
    return hits.length == 1 ? hits.single : null;
  }

  /// The painted panel (`panel:<name>`) on [d]'s [face], if it has one.
  static String? panelOf(ShapeDef d, String face) {
    for (final p in d.parts) {
      final f = p.faces[face];
      if (f != null && f.startsWith('panel:')) return f.substring(6);
    }
    return null;
  }

  static final ShapeLibrary builtin = ShapeLibrary();

  /// The library rooms use when they were given none: the app replaces it
  /// with built-ins + equipment sets + the shared folder's shapes.
  static ShapeLibrary active = builtin;
}

/// Shapes in the shared folder: `model/shapes/<id>/shape.json`.
class ShapeStore extends VersionedStore<ShapeDef> {
  ShapeStore(String root, String deviceId)
      : super(root, deviceId, collection: 'shapes', fileBase: 'shape', parse: (j) => ShapeDef.parse(j), validate: (s) {
          final p = validateShape(s.toJson());
          if (p.isNotEmpty) throw ArgumentError(p.join(' '));
        });
}

/// A file of many shapes (an equipment set): `{"set": id, "name",
/// "shapes": [...]}` or a bare list. Returns the good ones, and the
/// problems of the rest by index and id.
(List<ShapeDef>, List<String>) parseShapeSet(Object? j) {
  final list = j is Map && j['shapes'] is List ? j['shapes'] as List : (j is List ? j : null);
  if (list == null) {
    final p = <String>[];
    final one = ShapeDef.parse(j, p);
    return one == null ? (<ShapeDef>[], p) : ([one], <String>[]);
  }
  final good = <ShapeDef>[], bad = <String>[];
  final seen = <String>{};
  for (final (i, s) in list.indexed) {
    final p = <String>[];
    final d = ShapeDef.parse(s, p);
    final label = s is Map && s['id'] is String ? '"${s['id']}"' : '#${i + 1}';
    if (d == null) {
      bad.addAll(p.map((x) => '$label: $x'));
    } else if (!seen.add(d.id)) {
      bad.add('$label: the id is used twice in this set.');
    } else {
      good.add(d);
    }
  }
  return (good, bad);
}

/// One line of a spec list for a bulk import: what a spec sheet says.
class ShapeSpec {
  ShapeSpec({required this.id, required this.name, required this.template, required this.size, this.maker, this.model, this.kind, this.color, this.url, this.seen, this.basis = 'spec', this.note});
  final String id, name, template;
  final V3 size;
  final String? maker, model, kind, color, url, seen, note;
  final String basis;

  static const header = ['id', 'name', 'template', 'w', 'd', 'h', 'maker', 'model', 'kind', 'color', 'url', 'seen', 'basis', 'note'];
}

/// Shapes from a spec list ([ShapeSpec.header] columns, comma separated,
/// quotes allowed): each line resizes its template to the published size,
/// colours it, and records the spec sheet as its source. Lines that don't
/// make a valid shape come back as problems, never half made.
(List<ShapeDef>, List<String>) shapesFromSpecs(String csv, {ShapeLibrary? library}) {
  final lib = library ?? ShapeLibrary.builtin;
  final rows = _csv(csv);
  if (rows.isEmpty) return (<ShapeDef>[], ['The spec list is empty.']);
  final head = [for (final h in rows.first) h.trim().toLowerCase()];
  for (final need in ['id', 'name', 'template', 'w', 'd', 'h']) {
    if (!head.contains(need)) return (<ShapeDef>[], ['The spec list needs a "$need" column (columns: ${ShapeSpec.header.join(', ')}).']);
  }
  final good = <ShapeDef>[], bad = <String>[];
  for (final (i, row) in rows.skip(1).indexed) {
    if (row.every((c) => c.trim().isEmpty)) continue;
    String? col(String k) {
      final at = head.indexOf(k);
      if (at < 0 || at >= row.length) return null;
      final v = row[at].trim();
      return v.isEmpty ? null : v;
    }

    final line = 'line ${i + 2}${col('id') == null ? '' : ' "${col('id')}"'}';
    final tpl = lib[col('template') ?? ''];
    if (tpl == null) {
      bad.add('$line: template "${col('template')}" is not a shape (try ${lib.shapes.values.where((s) => s.tags.contains('template')).map((s) => s.id).join(', ')}).');
      continue;
    }
    final w = double.tryParse(col('w') ?? ''), d = double.tryParse(col('d') ?? ''), h = double.tryParse(col('h') ?? '');
    if (w == null || d == null || h == null) {
      bad.add('$line: w, d and h must be numbers in mm.');
      continue;
    }
    final url = col('url');
    final draft = tpl.resized(
      id: col('id') ?? '',
      name: col('name') ?? '',
      size: (w, d, h),
      kind: col('kind'),
      basis: col('basis') ?? (url == null ? 'estimated' : 'spec'),
      sources: [
        if (url != null || col('note') != null) ShapeSource(url: url, what: 'dimensions', seen: col('seen'), note: col('note')),
      ],
      maker: col('maker'),
      model: col('model'),
      palette: col('color') == null ? null : {'body': col('color')!},
      tags: [...tpl.tags.where((t) => t != 'template'), if (col('maker') != null) col('maker')!.toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]+'), '-')],
    );
    final p = <String>[];
    final s = ShapeDef.parse(draft.toJson(), p);
    if (s == null) {
      bad.addAll(p.map((x) => '$line: $x'));
    } else {
      good.add(s);
    }
  }
  return (good, bad);
}

List<List<String>> _csv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      if (!(row.length == 1 && row.first.isEmpty) && !row.first.trimLeft().startsWith('#')) rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    if (!row.first.trimLeft().startsWith('#')) rows.add(row);
  }
  return rows;
}

/// Takes in every file in `<root>/shapes/inbox/`: a shape, a set, or a
/// spec list (.csv). Good shapes go to the [ShapeStore]; a file with any
/// bad shape keeps its good ones and is moved to `shapes/inbox/rejected/`
/// with `<name>.problems.txt` beside it, one reason per line. Returns
/// log lines.
List<String> takeInShapes(String root, String deviceId, {DateTime? now}) {
  final log = <String>[];
  final inbox = Directory('$root/shapes/inbox');
  if (!inbox.existsSync()) return log;
  final store = ShapeStore(root, deviceId);
  for (final f in inbox.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (name.startsWith('.') || name.contains('.syncthing.') || name.endsWith('.tmp')) continue;
    final csv = name.endsWith('.csv');
    if (!csv && !name.endsWith('.json')) continue;
    // Still being written (Syncthing or a person saving): next time.
    try {
      if (DateTime.now().difference(f.lastModifiedSync()).inSeconds < 5 && now == null) continue;
    } catch (_) {
      continue;
    }
    List<ShapeDef> good;
    List<String> bad;
    try {
      final text = f.readAsStringSync();
      (good, bad) = csv ? shapesFromSpecs(text) : parseShapeSet(jsonDecode(text));
    } catch (e) {
      (good, bad) = (<ShapeDef>[], ['Not readable as ${csv ? 'a spec list' : 'JSON'}: $e']);
    }
    for (final s in good) {
      try {
        store.put(s, now: now);
      } catch (e) {
        bad.add('"${s.id}": $e');
      }
    }
    if (bad.isEmpty) {
      f.deleteSync();
      log.add('shapes: took in ${good.length} from $name');
    } else {
      final out = Directory('${inbox.path}/rejected')..createSync(recursive: true);
      f.renameSync('${out.path}/$name');
      File('${out.path}/$name.problems.txt').writeAsStringSync('${good.isEmpty ? 'Nothing taken in.' : 'Took in ${good.length}: ${good.map((s) => s.id).join(', ')}.'}\n${bad.join('\n')}\n');
      log.add('shapes: $name had ${bad.length} problem(s), took in ${good.length}');
    }
  }
  return log;
}

/// The prompt that asks a language model for one shape from a written
/// description (a spec sheet, a measurement, what a photo shows).
String shapePrompt(String description, {List<String> problems = const []}) {
  final ex = jsonEncode(builtinShapeJson.firstWhere((j) => j['id'] == 'studio-monitor'));
  return '''You write one JSON object describing how a real thing looks, for a pixel-art room. Answer with the JSON only.

Frame: millimetres. x across the front (left to right as you face it), y from the back toward the front, z up from the bottom. "size" [w, d, h] is the box it fits in, centred on x and y, from z 0. Each part's "at" is the centre of the part's bottom.
Fields: id (lowercase-with-dashes), name, kind (one word: speaker, nas, monitor, tower, switch ...), size, basis ("spec" if from a spec sheet with a url, "measured", "estimated" or "guess"), sources [{url, what, seen}], maker, model, palette {name: "ramp.step"}, parts, snaps.
Part: id, shape (box | rbox | cylinder | wedge | panel), at [x, y, z], size [w, d, h], color (a palette name), optional rot (degrees about z), faces {front|back|left|right|top|bottom|side|all: decoration}, r (rbox corner radius), sides (cylinder, 6-24), low (wedge front height 0-1), taper (box/rbox/cylinder: top size as a fraction of the bottom, 0.1-3; lamp shades, pots, stands, legs), lean (degrees the top tips toward the part's front, -60 to 60: tripod legs, chair backs), radial (copies evenly round the shape's centre, 1-16: a chair's 5-spoke base and casters, 3 tripod legs, 4 table legs), open (box: the side left open, making a hollow shell: front for a cabinet or shelf, top for a drawer, bin, box), wall (open box's thickness, mm), slide (mm pulled out toward its front: an open drawer). Build things from their real parts (legs, spokes, rails, handles, pillows), never one simplified volume.
Decorations: ${shapeDecor.keys.join(', ')}.
Ramps: ${ramps.entries.map((e) => '${e.key} 0-${e.value.length - 1}').join(', ')} (0 darkest).
Keep it to the few parts that make it recognisable (1-12). Every part must fit inside size. Use only sizes the description gives or you are sure of; say "estimated" otherwise.

Example:
$ex

Description:
$description
${problems.isEmpty ? '' : '\nYour last answer was refused for these reasons; fix them:\n${problems.join('\n')}\n'}''';
}

/// Pulls the first JSON object out of a model's answer (models like to
/// wrap it in prose or code fences).
Object? jsonInAnswer(String text) {
  final start = text.indexOf('{'), end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    return jsonDecode(text.substring(start, end + 1));
  } catch (_) {
    return null;
  }
}

/// Shape JSON for people to read: indented, with number lists on one line.
String prettyShapeJson(Object? j) => const JsonEncoder.withIndent('  ')
    .convert(j)
    .replaceAllMapped(RegExp(r'\[\s*(-?[\d.]+(?:,\s*-?[\d.]+)*)\s*\]'), (m) => '[${m.group(1)!.split(RegExp(r',\s*')).join(', ')}]');

/// Where a joint swings a part into another part of the same thing at
/// either end of its range (a boom tilted down through the stand's tube):
/// each joint posed at its min and its max, the parts it moves tested
/// against every part it doesn't move, apart from the one it hangs on.
/// Parts that already overlap at rest are built that way and skipped.
/// Empty when every joint swings clear.
List<String> checkJoints(ShapeDef d, {double slack = 3}) {
  final joints = d.jointParts;
  if (joints.isEmpty) return const [];
  final byId = {for (final p in d.parts) p.id: p};
  bool under(ShapePart p, String top) {
    final seen = <String>{};
    for (ShapePart? q = p; q != null && seen.add(q.id); q = q.parent == null ? null : byId[q.parent]) {
      if (q.id == top) return true;
    }
    return false;
  }

  List<_Block> blocks(List<ShapePart> parts) => [for (final p in parts) for (final c in p.copies()) _Block(c)];
  final restBlocks = blocks(d.posed());
  final out = <String>[];
  for (final j in joints) {
    final jt = j.joint!;
    final moved = {for (final p in d.parts) if (under(p, j.id)) p.id};
    final skip = <(String, String)>{};
    for (final a in restBlocks) {
      for (final b in restBlocks) {
        if (moved.contains(a.part.id) && !moved.contains(b.part.id) && a.hits(b, slack)) skip.add((a.part.id, b.part.id));
      }
    }
    for (final end in [jt.min, jt.max]) {
      final posed = blocks(d.posed({j.id: end}));
      final hit = <String>{};
      for (final a in posed) {
        if (!moved.contains(a.part.id)) continue;
        for (final b in posed) {
          if (moved.contains(b.part.id) || b.part.id == j.parent || skip.contains((a.part.id, b.part.id))) continue;
          if (a.hits(b, slack) && hit.add('${a.part.id}/${b.part.id}')) {
            out.add('${d.id}: joint ${j.id} at ${end.round()} degrees puts ${a.part.id} into ${b.part.id}.');
          }
        }
      }
    }
  }
  return out;
}

/// A part as a solid block for [checkJoints]: its box, leaned and tipped,
/// in the shape's frame.
class _Block {
  _Block(this.part)
      : _f = (-math.sin(part.rot * math.pi / 180), math.cos(part.rot * math.pi / 180)),
        _x = (math.cos(part.rot * math.pi / 180), math.sin(part.rot * math.pi / 180));
  final ShapePart part;
  final (double, double) _f, _x;

  V3 _world(double x, double y, double up) {
    if (part.lean != 0) y += up * math.tan(part.lean * math.pi / 180);
    if (part.pitch != 0) {
      final p = part.pitch * math.pi / 180, c = math.cos(p), s = math.sin(p);
      (y, up) = (y * c + up * s, -y * s + up * c);
    }
    return (part.at.$1 + _x.$1 * x + _f.$1 * y, part.at.$2 + _x.$2 * x + _f.$2 * y, part.at.$3 + up);
  }

  /// Whether [v] is inside this block, [slack] mm in from every side.
  bool holds(V3 v, double slack) {
    final dx = v.$1 - part.at.$1, dy = v.$2 - part.at.$2;
    final x = dx * _x.$1 + dy * _x.$2;
    var y = dx * _f.$1 + dy * _f.$2;
    var up = v.$3 - part.at.$3;
    if (part.pitch != 0) {
      final p = part.pitch * math.pi / 180, c = math.cos(p), s = math.sin(p);
      (y, up) = (y * c - up * s, y * s + up * c);
    }
    if (part.lean != 0) y -= up * math.tan(part.lean * math.pi / 180);
    final (w, dp, h) = part.size;
    return x.abs() <= w / 2 - slack && y.abs() <= dp / 2 - slack && up >= slack && up <= h - slack;
  }

  /// Points through the block: a 5 x 5 x 5 grid, faces and inside.
  late final List<V3> samples = [
    for (var i = 0; i <= 4; i++)
      for (var k = 0; k <= 4; k++)
        for (var m = 0; m <= 4; m++) _world(part.size.$1 * (i / 4 - .5), part.size.$2 * (k / 4 - .5), part.size.$3 * m / 4)
  ];

  bool hits(_Block o, double slack) => samples.any((v) => o.holds(v, slack)) || o.samples.any((v) => holds(v, slack));
}

/// A rigid move: a turn [r] (3x3, rows) then a shift [t].
class _Move {
  const _Move(this.r, this.t);
  final List<double> r;
  final V3 t;
  static const none = _Move([1, 0, 0, 0, 1, 0, 0, 0, 1], (0, 0, 0));

  /// Turning by [a] radians about [axis] through [pivot].
  factory _Move.about(V3 pivot, V3 axis, double a) {
    final n = math.sqrt(axis.$1 * axis.$1 + axis.$2 * axis.$2 + axis.$3 * axis.$3);
    final (x, y, z) = (axis.$1 / n, axis.$2 / n, axis.$3 / n);
    final c = math.cos(a), s = math.sin(a), k = 1 - c;
    final r = [
      c + x * x * k, x * y * k - z * s, x * z * k + y * s,
      y * x * k + z * s, c + y * y * k, y * z * k - x * s,
      z * x * k - y * s, z * y * k + x * s, c + z * z * k,
    ];
    final turned = _Move(r, (0, 0, 0)).turn(pivot);
    return _Move(r, (pivot.$1 - turned.$1, pivot.$2 - turned.$2, pivot.$3 - turned.$3));
  }

  V3 turn(V3 v) => (r[0] * v.$1 + r[1] * v.$2 + r[2] * v.$3, r[3] * v.$1 + r[4] * v.$2 + r[5] * v.$3, r[6] * v.$1 + r[7] * v.$2 + r[8] * v.$3);
  V3 apply(V3 v) {
    final q = turn(v);
    return (q.$1 + t.$1, q.$2 + t.$2, q.$3 + t.$3);
  }

  /// This move after [first].
  _Move then(_Move first) {
    final a = r, b = first.r;
    final m = [
      for (var i = 0; i < 3; i++)
        for (var j = 0; j < 3; j++) a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j],
    ];
    return _Move(m, apply(first.t));
  }
}
