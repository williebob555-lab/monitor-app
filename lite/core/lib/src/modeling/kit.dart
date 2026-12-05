import 'dart:math' as math;

/// The standard parts a model is built from (Wilson 2026-12-05: "standard
/// consistent shapes/sizes per part type"). Every XLR, jack, knob and
/// button of the same kind is the same size and the same build on every
/// model, so a spec only says *which* part sits *where*; the part itself
/// is built here, once, from real dimensions.
///
/// Sizes are millimetres on the face, `w` across and `h` up as you look at
/// the face. [StdPart.sprite] is the panel-art sprite painted on the face
/// (the opening, the printed ring); [StdPart.solid] says what stands proud
/// of the face as real geometry; [StdPart.connector] is the cable library's
/// connector id, so the part becomes a socket cables plug into.
class StdPart {
  const StdPart(
    this.kind, {
    required this.w,
    required this.h,
    this.round = false,
    this.sprite,
    this.solid = Solid.none,
    this.proud = 0,
    this.connector,
    this.needsSize = false,
    this.note = '',
  });

  /// The spec's `kind`.
  final String kind;

  /// Footprint on the face (outer size of flange, nut or cap).
  final double w, h;
  final bool round;

  /// panelart sprite kind painted on the face, or null for none.
  final String? sprite;

  /// The 3D part in front of the face.
  final Solid solid;

  /// How far the 3D part stands out of the face (mm).
  final double proud;

  /// Cable library connector id when it's a socket.
  final String? connector;

  /// The spec must give its size (`size` [w, h], or `dia`).
  final bool needsSize;

  /// Where the standard size comes from.
  final String note;
}

/// What stands out of the face.
enum Solid {
  none,

  /// A metal ring round an opening (jack nut, XLR flange): a real hole.
  ring,

  /// A hex nut round a threaded bush (1/4 in and 3.5 mm jacks).
  hexNut,

  /// A knob: shaft collar, tapered body, flat cap, pointer.
  knob,

  /// A push button in its clearance hole, at rest (top of its stroke).
  button,

  /// A footswitch: hex nut, plunger and cap.
  footswitch,

  /// A bat-handle toggle on a nut.
  toggle,

  /// A rocker in its bezel.
  rocker,

  /// A fader cap riding in its slot.
  fader,

  /// A screw head (pan head, slotted).
  screw,

  /// An RCA socket: insulated collar and a metal shell.
  rca,

  /// A glass window sitting in a bezel (LCD).
  window,
}

/// Every part kind a spec may name (docs/COLLABORATION.md section 1).
/// Sizes: Neutrik NCJ6FA-H (combo, 26 x 31 mm D-flange), NC3FD-L (XLR
/// D-size 26 x 31), Switchcraft/Neutrik 1/4 in jack nuts (12.7 mm A/F),
/// IEC 60320 C14 inlet (snap-in 27 x 19.8 mm cutout), USB-IF and HDMI
/// receptacle outlines, EIA-310 rack holes. A spec's own `size`/`dia`
/// wins when the part allows it (knobs, LEDs, screens, vents).
const stdParts = <String, StdPart>{
  'xlr-combo': StdPart('xlr-combo', w: 26, h: 31, sprite: 'combo', solid: Solid.ring, proud: 1.6, connector: 'xlr3', note: 'Neutrik NCJ6FA-H D-size flange'),
  'xlr-female': StdPart('xlr-female', w: 26, h: 31, sprite: 'xlr', solid: Solid.ring, proud: 1.6, connector: 'xlr3', note: 'Neutrik NC3FD-L D-size flange'),
  'xlr-male': StdPart('xlr-male', w: 26, h: 31, sprite: 'xlr', solid: Solid.ring, proud: 1.6, connector: 'xlr3', note: 'Neutrik NC3MD-L D-size flange'),
  'jack-6.35': StdPart('jack-6.35', w: 14.6, h: 14.6, round: true, sprite: 'trs', solid: Solid.hexNut, proud: 2.5, connector: 'trs-635', note: '3/8-32 bush, 12.7 mm A/F nut'),
  'jack-3.5': StdPart('jack-3.5', w: 8, h: 8, round: true, sprite: 'trs', solid: Solid.hexNut, proud: 1.5, connector: 'trs-35', note: 'M6 bush, 7 mm A/F nut'),
  'rca': StdPart('rca', w: 10, h: 10, round: true, sprite: 'rca', solid: Solid.rca, proud: 8, connector: 'rca', note: 'panel RCA, 8 mm shell'),
  'bnc': StdPart('bnc', w: 12, h: 12, round: true, sprite: 'bnc', solid: Solid.ring, proud: 9, connector: 'bnc-wordclock', note: '75 ohm panel BNC, 9.5 mm bayonet'),
  'optical': StdPart('optical', w: 10, h: 9, sprite: 'toslink', connector: 'toslink', note: 'TOSLINK receptacle'),
  'din-midi': StdPart('din-midi', w: 20, h: 20, round: true, sprite: 'din5', solid: Solid.ring, proud: 1, connector: 'din5-midi', note: '5-pin DIN, 15.5 mm shell'),
  'usb-a': StdPart('usb-a', w: 14.5, h: 7, sprite: 'usb-a', connector: 'usb-a', note: 'USB-A receptacle 13.1 x 5.6 mm'),
  'usb-b': StdPart('usb-b', w: 12.5, h: 11.5, sprite: 'opening', connector: 'usb-b', note: 'USB-B receptacle 12 x 10.9 mm'),
  'usb-c': StdPart('usb-c', w: 9.5, h: 3.8, sprite: 'usb-c', connector: 'usb-c', note: 'USB-C receptacle 8.9 x 3.3 mm'),
  'rj45': StdPart('rj45', w: 16, h: 14, sprite: 'rj45', connector: 'rj45', note: '8P8C jack 11.7 x 13.6 mm opening'),
  'rj11': StdPart('rj11', w: 12, h: 11, sprite: 'opening', connector: 'rj11', note: '6P jack 9.6 x 9.8 mm opening'),
  'db9': StdPart('db9', w: 31, h: 12.5, sprite: 'serial', note: 'DE-9 shell with 4-40 standoffs'),
  'hdmi': StdPart('hdmi', w: 15.5, h: 6, sprite: 'hdmi', connector: 'hdmi-a', note: 'HDMI type A 14 x 4.5 mm'),
  'displayport': StdPart('displayport', w: 17, h: 6, sprite: 'hdmi', connector: 'displayport', note: 'DP 16.1 x 4.8 mm'),
  'vga': StdPart('vga', w: 31, h: 12.5, sprite: 'vga', connector: 'vga', note: 'DE-15 shell with 4-40 standoffs'),
  'iec-c14': StdPart('iec-c14', w: 31, h: 24, sprite: 'iec', solid: Solid.ring, proud: 2.5, connector: 'iec-c14', note: 'IEC 60320 C14 inlet, 27 x 19.8 cutout'),
  'iec-c13': StdPart('iec-c13', w: 31, h: 24, sprite: 'iec', solid: Solid.ring, proud: 2.5, connector: 'iec-c13', note: 'IEC 60320 C13 outlet'),
  'nema-5-15r': StdPart('nema-5-15r', w: 34, h: 39, sprite: 'opening', solid: Solid.ring, proud: 1.5, connector: 'nema-5-15', note: 'NEMA 5-15R single receptacle face'),
  'dc-barrel': StdPart('dc-barrel', w: 10, h: 11, round: true, sprite: 'dc', solid: Solid.hexNut, proud: 2, connector: 'dc-5521', note: '5.5/2.1 mm panel socket'),
  'knob': StdPart('knob', w: 11, h: 11, round: true, solid: Solid.knob, proud: 14, note: 'default 11 mm; give dia'),
  'encoder': StdPart('encoder', w: 14, h: 14, round: true, solid: Solid.knob, proud: 15, note: 'default 14 mm; give dia'),
  'fader': StdPart('fader', w: 10, h: 60, solid: Solid.fader, proud: 12, needsSize: true, note: 'give size [w, travel]'),
  'button': StdPart('button', w: 7, h: 7, solid: Solid.button, proud: 2, note: 'default 7 mm square cap; give size'),
  'footswitch': StdPart('footswitch', w: 14, h: 14, round: true, solid: Solid.footswitch, proud: 18, note: '12 mm bush, 3PDT'),
  'toggle': StdPart('toggle', w: 9, h: 9, round: true, solid: Solid.toggle, proud: 14, note: '1/4-40 bush, 3 mm bat'),
  'rocker': StdPart('rocker', w: 21, h: 15, solid: Solid.rocker, proud: 5, note: '19 x 13 mm snap-in rocker'),
  'breaker': StdPart('breaker', w: 12, h: 12, round: true, solid: Solid.button, proud: 6, note: 'push-to-reset thermal breaker'),
  'lcd': StdPart('lcd', w: 40, h: 20, sprite: 'screen', solid: Solid.window, proud: 0.6, needsSize: true, note: 'give size [w, h]'),
  'led': StdPart('led', w: 3, h: 3, round: true, sprite: 'led', note: 'default 3 mm; give dia'),
  'vent': StdPart('vent', w: 40, h: 20, sprite: 'vent', needsSize: true, note: 'give size [w, h]'),
  'screw': StdPart('screw', w: 6, h: 6, round: true, solid: Solid.screw, proud: 1.6, note: 'M3 pan head 5.5 mm'),
  'label': StdPart('label', w: 20, h: 4, sprite: 'label', note: 'printed text; give text and size'),
  'logo': StdPart('logo', w: 30, h: 8, sprite: 'logo', note: 'printed maker name; give text and size'),
};

/// How far item [item] of [std] stands out of its face: a big knob is
/// taller than a small one.
double proudOf(StdPart std, Map<Object?, Object?> item) {
  if (std.solid != Solid.knob) return std.proud;
  final (w, _) = footprint(std, item);
  return math.max(std.proud, w * 0.6);
}

/// The standard part for [kind]; a kind the kit doesn't know yet is built
/// as a plain opening of the spec's own size (the spec format allows new
/// words; COLLABORATION.md section 1).
StdPart? partFor(String? kind, Map<Object?, Object?> item) {
  if (kind == null) return null;
  final std = stdParts[kind];
  if (std != null) return std;
  final size = item['size'];
  if (size is! List || size.length != 2) return null;
  return StdPart(kind, w: 10, h: 10, sprite: 'opening', needsSize: true, note: 'not in the kit: drawn as an opening');
}

/// A part's footprint on its face: [w, h], from the spec's `size` or `dia`
/// where the part takes one, else the standard size.
(double, double) footprint(StdPart p, Map<Object?, Object?> item) {
  final size = item['size'];
  final dia = item['dia'];
  if (size is List && size.length == 2 && size.every((v) => v is num && v > 0)) {
    return ((size[0] as num).toDouble(), (size[1] as num).toDouble());
  }
  if (dia is num && dia > 0) return (dia.toDouble(), dia.toDouble());
  return (p.w, p.h);
}

// ---- EIA-310 rack geometry ----

/// One rack unit (EIA-310): 1.75 in.
const rackUnit = 44.45;

/// A front panel is 1/32 in short of its units so neighbours clear.
const rackPanelGap = 0.79;

/// Full 19 in panel width with ears.
const rackPanelWidth = 482.6;

/// Centre-to-centre of the left and right hole columns.
const rackHoleSpan = 465.1;

/// Hole centres in each unit, from the bottom of the unit (EIA-310: the
/// 1/2-5/8-5/8 in pattern).
const rackHolesInUnit = [6.35, 22.225, 38.1];

/// The usual opening in a rack ear: a 6.5 x 10 mm slot, long side across.
const rackEarSlot = (w: 10.0, h: 6.5);

/// Where the ear screws go on [units]-high gear, as heights from the bottom
/// of the panel (the panel sits 0.4 mm above its lowest unit boundary):
/// the outer two holes of a 1U panel, and the outer holes of the top and
/// bottom units on taller gear, the way most makers punch them.
List<double> rackEarHoles(int units) {
  const lift = rackPanelGap / 2;
  if (units <= 1) return [rackHolesInUnit[0] - lift, rackHolesInUnit[2] - lift];
  return [rackHolesInUnit[0] - lift, (units - 1) * rackUnit + rackHolesInUnit[2] - lift];
}

// ---- colours from words ----

/// A spec's colour words ("black anodized aluminium") as a palette colour
/// (`ramp.step`) and a material for lighting (`metal`, `paint`, `plastic`,
/// `rubber`, `glass`).
({String color, String material}) colourOf(String? words, {String fallback = 'grey.2'}) {
  final s = (words ?? '').toLowerCase();
  String material = 'paint';
  if (RegExp(r'alumin|steel|metal|chrome|nickel|brushed|anodi').hasMatch(s)) material = 'metal';
  if (RegExp(r'plastic|abs|polycarb').hasMatch(s)) material = 'plastic';
  if (RegExp(r'rubber|silicone').hasMatch(s)) material = 'rubber';
  if (RegExp(r'glass|lcd|display').hasMatch(s)) material = 'glass';
  final dark = RegExp(r'dark|charcoal|gunmetal').hasMatch(s), light = RegExp(r'light|pale').hasMatch(s);
  int step(int base) => (base + (dark ? -1 : 0) + (light ? 2 : 0)).clamp(0, 13);
  const words2 = <String, (String, int)>{
    'black': ('grey', 1),
    'white': ('grey', 12),
    'silver': ('grey', 10),
    'aluminium': ('grey', 10),
    'aluminum': ('grey', 10),
    'chrome': ('grey', 11),
    'nickel': ('grey', 10),
    'grey': ('grey', 6),
    'gray': ('grey', 6),
    'red': ('red', 3),
    'blue': ('blue', 3),
    'green': ('green', 3),
    'yellow': ('amber', 4),
    'amber': ('amber', 3),
    'orange': ('orange', 3),
    'purple': ('violet', 3),
    'violet': ('violet', 3),
    'pink': ('pink', 3),
    'cream': ('warm', 4),
    'beige': ('warm', 4),
    'tan': ('warm', 3),
    'brown': ('warm', 1),
    'gold': ('amber', 3),
    'brass': ('amber', 3),
    'wood': ('warm', 2),
  };
  // The first colour word named wins ("black, white pointer" is black).
  var best = -1;
  (String, int)? hit;
  for (final e in words2.entries) {
    final i = s.indexOf(e.key);
    if (i >= 0 && (best < 0 || i < best)) {
      best = i;
      hit = e.value;
    }
  }
  if (hit == null) return (color: fallback, material: material);
  return (color: '${hit.$1}.${step(hit.$2)}', material: material);
}

// ---- solids ----

typedef V3 = (double, double, double);

/// Closed solids in millimetres, merged into one mesh: each solid is its
/// own closed, consistently wound (outward) surface, so the result reads
/// as an `x-pixel-meshes` entry (solids.dart refuses anything else).
class MeshBuilder {
  final List<V3> v = [];
  final List<(int, int, int)> t = [];

  int get vertices => v.length;
  int get triangles => t.length;

  void _add(List<V3> pts, List<(int, int, int)> tris) {
    final base = v.length;
    v.addAll(pts);
    t.addAll([for (final (a, b, c) in tris) (a + base, b + base, c + base)]);
  }

  /// Merges another builder's solids in.
  void addAll(MeshBuilder o) => _add(o.v, o.t);

  /// A frustum from centre [c0] (radius [r0]) to centre [c1] (radius
  /// [r1]) with [sides] sides, starting at angle [phase] (radians).
  void frustum(V3 c0, V3 c1, double r0, double r1, {int sides = 12, double phase = 0}) {
    final (u, w) = _basis(_sub(c1, c0));
    List<V3> ring(V3 c, double r) => [
          for (var k = 0; k < sides; k++)
            _addv(c, _addv(_mul(u, r * math.cos(phase + 2 * math.pi * k / sides)), _mul(w, r * math.sin(phase + 2 * math.pi * k / sides)))),
        ];
    final pts = [...ring(c0, r0), ...ring(c1, r1), c0, c1];
    final n = sides;
    final tris = <(int, int, int)>[];
    for (var k = 0; k < n; k++) {
      final k2 = (k + 1) % n;
      tris.add((k, k2, n + k2));
      tris.add((k, n + k2, n + k));
      tris.add((2 * n, k2, k));
      tris.add((2 * n + 1, n + k, n + k2));
    }
    _add(pts, _outward(pts, tris));
  }

  void cylinder(V3 c0, V3 c1, double r, {int sides = 12, double phase = 0}) => frustum(c0, c1, r, r, sides: sides, phase: phase);

  /// A ring (an annulus with depth) round axis [c0]->[c1]: outer radius
  /// [ro], hole radius [ri]. The hole is open, so a socket behind it shows.
  void ring(V3 c0, V3 c1, double ro, double ri, {int sides = 12, double phase = 0}) {
    final (u, w) = _basis(_sub(c1, c0));
    List<V3> circle(V3 c, double r) => [
          for (var k = 0; k < sides; k++)
            _addv(c, _addv(_mul(u, r * math.cos(phase + 2 * math.pi * k / sides)), _mul(w, r * math.sin(phase + 2 * math.pi * k / sides)))),
        ];
    final n = sides;
    // 0: outer back, 1: outer front, 2: inner back, 3: inner front.
    final pts = [...circle(c0, ro), ...circle(c1, ro), ...circle(c0, ri), ...circle(c1, ri)];
    final tris = <(int, int, int)>[];
    for (var k = 0; k < n; k++) {
      final k2 = (k + 1) % n;
      // outer wall
      tris.add((k, k2, n + k2));
      tris.add((k, n + k2, n + k));
      // inner wall (faces the axis)
      tris.add((2 * n + k, 3 * n + k2, 2 * n + k2));
      tris.add((2 * n + k, 3 * n + k, 3 * n + k2));
      // front annulus
      tris.add((n + k, n + k2, 3 * n + k2));
      tris.add((n + k, 3 * n + k2, 3 * n + k));
      // back annulus
      tris.add((k, 2 * n + k2, k2));
      tris.add((k, 2 * n + k, 2 * n + k2));
    }
    _add(pts, _ringOutward(pts, tris, c0, c1, n));
  }

  /// An axis-aligned box from [lo] to [hi].
  void box(V3 lo, V3 hi) {
    final (x0, y0, z0) = lo;
    final (x1, y1, z1) = hi;
    final pts = <V3>[(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)];
    const tris = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)];
    _add(pts, tris);
  }

  /// A box with its corners rounded in the face plane (a button cap, a
  /// rocker): x across, z up, from y [y0] to [y1]; [r] corner radius.
  void roundedSlab(double cx, double cz, double w, double h, double y0, double y1, double r, {int corner = 3}) {
    r = math.min(r, math.min(w, h) / 2 - 0.01);
    final outline = <(double, double)>[];
    for (final (qx, qz, a0) in [(1, 1, 0.0), (-1, 1, math.pi / 2), (-1, -1, math.pi), (1, -1, 1.5 * math.pi)]) {
      final ox = cx + qx * (w / 2 - r), oz = cz + qz * (h / 2 - r);
      for (var k = 0; k <= corner; k++) {
        final a = a0 + (math.pi / 2) * k / corner;
        outline.add((ox + r * math.cos(a), oz + r * math.sin(a)));
      }
    }
    prism(outline, y0, y1);
  }

  /// A convex outline in x/z (counter-clockwise seen from +y) pushed from
  /// y [y0] to [y1].
  void prism(List<(double, double)> outline, double y0, double y1) {
    final n = outline.length;
    final pts = [for (final (x, z) in outline) (x, y0, z), for (final (x, z) in outline) (x, y1, z), _centre(outline, y0), _centre(outline, y1)];
    final tris = <(int, int, int)>[];
    for (var k = 0; k < n; k++) {
      final k2 = (k + 1) % n;
      tris.add((k, k2, n + k2));
      tris.add((k, n + k2, n + k));
      tris.add((2 * n, k2, k));
      tris.add((2 * n + 1, n + k, n + k2));
    }
    _add(pts, _outward(pts, tris));
  }

  static V3 _centre(List<(double, double)> o, double y) {
    var x = 0.0, z = 0.0;
    for (final (a, b) in o) {
      x += a;
      z += b;
    }
    return (x / o.length, y, z / o.length);
  }

  /// Flips every triangle of a convex solid to face away from its centre.
  static List<(int, int, int)> _outward(List<V3> pts, List<(int, int, int)> tris) {
    var c = (0.0, 0.0, 0.0);
    for (final p in pts) {
      c = _addv(c, p);
    }
    c = _mul(c, 1 / pts.length);
    return [
      for (final (a, b, d) in tris)
        if (_dot(_cross(_sub(pts[b], pts[a]), _sub(pts[d], pts[a])), _sub(pts[a], c)) >= 0) (a, b, d) else (a, d, b),
    ];
  }

  /// Winding for a ring: walls face away from (outer) or toward (inner)
  /// the axis, annuli face along it.
  static List<(int, int, int)> _ringOutward(List<V3> pts, List<(int, int, int)> tris, V3 c0, V3 c1, int n) {
    final axis = _sub(c1, c0);
    V3 radial(V3 p) {
      final d = _sub(p, c0);
      return _sub(d, _mul(axis, _dot(d, axis) / _dot(axis, axis)));
    }

    final mid = _mul(_addv(c0, c1), 0.5);
    final out = <(int, int, int)>[];
    for (final (i, (a, b, d)) in tris.indexed) {
      final normal = _cross(_sub(pts[b], pts[a]), _sub(pts[d], pts[a]));
      final centre = _mul(_addv(_addv(pts[a], pts[b]), pts[d]), 1 / 3);
      final kind = i % 8; // order of adds above
      final V3 want = switch (kind) {
        0 || 1 => radial(centre),
        2 || 3 => _mul(radial(centre), -1),
        4 || 5 => _sub(centre, mid),
        _ => _sub(centre, mid),
      };
      final dir = kind >= 4 ? _mul(axis, _dot(want, axis) >= 0 ? 1 : -1) : want;
      out.add(_dot(normal, dir) >= 0 ? (a, b, d) : (a, d, b));
    }
    return out;
  }

  /// Bounds of everything added.
  (V3, V3) bounds() {
    var lo = (double.infinity, double.infinity, double.infinity), hi = (-double.infinity, -double.infinity, -double.infinity);
    for (final p in v) {
      lo = (math.min(lo.$1, p.$1), math.min(lo.$2, p.$2), math.min(lo.$3, p.$3));
      hi = (math.max(hi.$1, p.$1), math.max(hi.$2, p.$2), math.max(hi.$3, p.$3));
    }
    return (lo, hi);
  }
}

V3 _sub(V3 a, V3 b) => (a.$1 - b.$1, a.$2 - b.$2, a.$3 - b.$3);
V3 _addv(V3 a, V3 b) => (a.$1 + b.$1, a.$2 + b.$2, a.$3 + b.$3);
V3 _mul(V3 a, double k) => (a.$1 * k, a.$2 * k, a.$3 * k);
double _dot(V3 a, V3 b) => a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3;
V3 _cross(V3 a, V3 b) => (a.$2 * b.$3 - a.$3 * b.$2, a.$3 * b.$1 - a.$1 * b.$3, a.$1 * b.$2 - a.$2 * b.$1);
V3 _unit(V3 a) => _mul(a, 1 / math.sqrt(_dot(a, a)));

(V3, V3) _basis(V3 axis) {
  final a = _unit(axis);
  final tmp = a.$3.abs() < 0.9 ? (0.0, 0.0, 1.0) : (1.0, 0.0, 0.0);
  final u = _unit(_cross(a, tmp));
  return (u, _cross(a, u));
}
