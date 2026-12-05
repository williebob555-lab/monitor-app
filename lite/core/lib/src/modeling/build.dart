import 'dart:math' as math;

import 'package:image/image.dart' as img;

import '../panelart/palette.dart' show ramps;
import '../panelart/panelart.dart' show Panel, PanelSpec, renderPanel, encodeCanvas;
import '../solids.dart' show maxPixelMeshes, maxMeshPoints, maxMeshTriangles, maxShapeTriangles;
import 'kit.dart';
import 'spec.dart';

/// A model built from a [ProductSpec]: the shape file, the painted faces it
/// names (`panel:<name>` -> PNG bytes, 2 px per mm), and plain notes on
/// every estimate and simplification, so a review knows what to doubt.
class BuiltModel {
  BuiltModel(this.shape, this.faces, this.panels, this.notes);
  final Map<String, Object?> shape;
  final Map<String, List<int>> faces;

  /// Each face as panel art (`panel.json`), so it can go straight into a
  /// Monitor folder's `panels/<name>/` (FORMAT.md "Panel art") as well as
  /// the app's bundled `shape_faces/<name>.png`.
  final Map<String, Map<String, Object?>> panels;
  final List<String> notes;
}

/// Sheet steel for sleeves and lids (mm).
const _sheet = 1.2;

/// Inside bend radius of folded sheet: about the sheet thickness.
const _bend = 1.2;

/// Builds the model. Nothing about a particular product is in here: the
/// spec says what is where, the kit says how each part is made, and the
/// construction below is how this kind of box is really put together.
///
/// Rack gear: a faceplate with its ears (the ears are part of the plate,
/// screws go through slots on the EIA-310 hole centres), a chassis behind
/// it made of a folded tray (bottom and two sides) under a folded lid (top
/// and two short skirts that lap outside the tray, so the seam shows on
/// each side), and a rear panel set into the end of the sleeve.
///
/// Desktop gear: the same tray and lid, with the front and rear panels set
/// into the sleeve's ends, standing on rubber feet.
BuiltModel buildModel(ProductSpec spec) {
  final notes = <String>[];
  final (w, d, h) = spec.size;
  final rack = spec.form == 'rack';
  final b = spec.build;

  // ---- palette ----
  final colors = (spec.json['colors'] as Map?)?.cast<String, Object?>() ?? const {};
  final caseC = colourOf(colors['case'] as String?, fallback: 'grey.2');
  final panelC = colourOf((colors['panel'] ?? colors['faceplate'] ?? colors['case']) as String?, fallback: caseC.color);
  final knobC = colourOf((colors['knobs'] ?? colors['knob']) as String?, fallback: 'grey.1');
  final capC = colourOf((colors['buttons'] ?? colors['button']) as String?, fallback: 'grey.3');
  if (colors.isEmpty) notes.add('No colours in the spec: dark grey case and black knobs assumed.');
  final palette = <String, String>{
    'case': caseC.color,
    'panel': panelC.color,
    'knob': knobC.color,
    'cap': capC.color,
    'metal': 'grey.10',
    'dark': 'grey.0',
    'glass': 'grey.0',
    'backlight': 'blue.1',
    'nut': 'grey.2',
    'rubber': 'grey.1',
  };

  // ---- items, placed ----
  final faceItems = <String, List<_Item>>{};
  for (final face in specFaces) {
    final raw = spec.items(face);
    if (raw.isEmpty) continue;
    faceItems[face] = _place(spec, face, raw, notes);
  }

  // ---- how far things stand out ----
  double faceProud(String face) => (faceItems[face] ?? const []).fold(0.0, (m, i) => math.max(m, proudOf(i.std, i.raw)));
  final pf = faceProud('front'), pb = faceProud('back');
  final depth = d + pf + pb;
  final yF = depth / 2 - pf; // front surface
  final yB = -depth / 2 + pb; // back surface
  if (pf > 0) notes.add('Controls stand ${_n(pf)} mm proud of the front; the model is that much deeper than the published ${_n(d)} mm.');

  final parts = <Map<String, Object?>>[];
  final profiles = <Map<String, Object?>>[];
  final ports = <Map<String, Object?>>[];
  final readouts = <Map<String, Object?>>[];
  final faces = <String, List<int>>{};
  final panels = <String, Map<String, Object?>>{};
  final extra = <String, Object?>{};

  // ---- construction ----
  final feet = rack ? 0.0 : ((b['feet'] as num?)?.toDouble() ?? 4.0);
  if (!rack && b['feet'] == null) notes.add('Feet height not given: 4 mm rubber feet assumed (estimated).');
  final plate = (b['faceplate'] as num?)?.toDouble() ?? (rack ? 3.0 : 2.0);
  if (b['faceplate'] == null) notes.add('Faceplate thickness not given: ${_n(plate)} mm assumed (estimated).');
  final cw = rack ? spec.chassisW : w;
  if (rack && b['chassisW'] == null) notes.add('Chassis width behind the ears not given: 430 mm assumed (the usual 17 in chassis; estimated).');
  // The sleeve: in a rack, as tall as the panel less a millimetre, so it
  // clears neighbours; on a desk, the whole height above the feet.
  final sh = rack ? h - 1.0 : h - feet;
  final sz = rack ? 0.5 : feet;
  final sleeveFront = rack ? yF - plate : yF;
  final sleeveLen = sleeveFront - yB;
  _sleeve(parts, profiles, cw, sleeveLen, sh, (sleeveFront + yB) / 2, sz);

  String face(String side) => 'panel:${spec.id}-$side';

  // Front: a faceplate across the whole front (rack, ears included), or a
  // panel set into the sleeve's front (desk).
  final double frontW, frontH, frontX0, frontZ0;
  if (rack) {
    (frontW, frontH, frontX0, frontZ0) = (w, h, -w / 2, 0);
    parts.add(_part('faceplate', 'box', [0, sleeveFront + plate / 2 - plate / 2, 0], [w, plate, h], 'panel', faces: {'front': face('front')}));
    // `at` is the centre of the bottom: y is the plate's middle.
    parts.last['at'] = [0, _r(yF - plate / 2), 0];
  } else {
    final inset = 0.8;
    (frontW, frontH, frontX0, frontZ0) = (w - 2 * _sheet, sh - 2 * _sheet, -w / 2 + _sheet, feet + _sheet);
    parts.add(_part('front-panel', 'box', [0, _r(yF - inset - plate / 2), _r(frontZ0)], [frontW, plate, frontH], 'panel', faces: {'front': face('front')}));
    notes.add('Front panel set ${_n(inset)} mm into the sleeve, so the seam shows round it.');
  }
  // Back: a panel set into the sleeve's end.
  const backInset = 1.5;
  final backW = cw - 2 * _sheet, backH = sh - 2 * _sheet, backZ0 = sz + _sheet;
  parts.add(_part('rear-panel', 'box', [0, _r(yB + backInset + 0.75), _r(backZ0)], [backW, 1.5, backH], 'case', faces: {'back': face('back')}));

  if (!rack) {
    // Rubber feet 30 mm in from each corner, under the tray.
    if (feet > 0) {
      for (final (i, (fx, fy)) in [(-1, -1), (1, -1), (-1, 1), (1, 1)].indexed) {
        final fd = math.min(16.0, math.min(w, d) / 6);
        parts.add(_part('foot-${i + 1}', 'cylinder', [_r(fx * (w / 2 - 30)), _r((yF + yB) / 2 + fy * (sleeveLen / 2 - 30)), 0], [fd, fd, feet], 'rubber', sides: 12));
      }
    }
  }

  // ---- rack ears: slots on the EIA-310 hole centres ----
  final earHoles = <List<double>>[];
  if (rack) {
    final heights = [for (final v in (b['earHoles'] as List?) ?? rackEarHoles(spec.units)) (v as num).toDouble()];
    if (b['earHoles'] == null) {
      notes.add('Ear slots not given: put on the ${spec.units == 1 ? 'outer two holes of the unit' : 'outer holes of the top and bottom units'} (${heights.map(_n).join(' and ')} mm up), the usual punching (estimated).');
    }
    for (final side in [-1, 1]) {
      for (final z in heights) {
        earHoles.add([_r(side * rackHoleSpan / 2), _r(z)]);
      }
    }
    extra['x-rack'] = {
      'units': spec.units,
      'screws': earHoles,
      // The back of the ears: what sits against the rails.
      'mountY': _r(yF - plate),
      'chassisW': cw,
      'behindPlate': _r(sleeveLen),
    };
  }

  // ---- faces: painted sprites, solids and sockets ----
  final meshes = _Meshes();
  var caps = 0;
  for (final side in specFaces) {
    final items = faceItems[side];
    final isFront = side == 'front', isBack = side == 'back';
    if (!isFront && !isBack) {
      if (items != null && items.isNotEmpty) notes.add('${items.length} item(s) on the $side face are not built yet (only front and back are).');
      continue;
    }
    // The painted area: the faceplate/front panel, or the rear panel.
    final (pw, ph) = isFront ? (frontW, frontH) : (backW, backH);
    // Item coordinates are on the whole face; the panel may start inside it.
    final (offX, offY) = isFront ? (rack ? (0.0, 0.0) : (_sheet, _sheet)) : ((cw - backW) / 2, (h - (backZ0 + backH)));
    final features = <Map<String, Object?>>[];
    if (isFront && rack) {
      for (final [x, z] in earHoles) {
        features.add({'kind': 'hole', 'keepSize': true, 'mm': [x + w / 2 - rackEarSlot.w / 2, h - z - rackEarSlot.h / 2, rackEarSlot.w, rackEarSlot.h]});
      }
    }
    for (final it in items ?? const <_Item>[]) {
      final std = it.std;
      final (fw, fh) = it.size;
      final px = it.x - offX, py = it.y - offY;
      final box = [px - fw / 2, py - fh / 2, fw, fh];
      // What is painted under or instead of the solid.
      final paint = switch (std.solid) {
        Solid.button || Solid.fader => {'kind': 'recess', 'mm': [px - fw / 2 - 0.6, py - fh / 2 - 0.6, fw + 1.2, fh + 1.2], 'keepSize': true},
        _ when std.sprite == 'screen' => {'kind': 'screen', 'mm': box, 'text': '', 'color': palette['backlight'], 'keepSize': true},
        _ when std.sprite != null => {
            'kind': std.sprite,
            'mm': box,
            if (it.raw['label'] is String && std.sprite != 'label') 'label': it.raw['label'],
            if (it.raw['text'] is String) 'text': it.raw['text'],
            if (std.sprite == 'logo') 'font': true,
            if (it.raw['color'] is String) 'color': it.raw['color'] else if (std.solid == Solid.hexNut) 'color': palette['nut'],
            if (std.sprite == 'xlr' && it.raw['kind'] == 'xlr-male') 'gender': 'male',
            if (it.raw['upright'] == true) 'upright': true,
            if (const {'led', 'vent', 'label', 'logo', 'screen'}.contains(std.sprite)) 'keepSize': true,
          },
        _ => null,
      };
      if (paint != null) features.add(paint);

      // Where it is in the model, and which way is out.
      final zz = isFront ? frontZ0 + frontH - py : backZ0 + backH - py;
      final xx = isFront ? frontX0 + px : backW / 2 - px;
      final surfY = isFront ? (rack ? yF : yF - 0.8) : yB + backInset;
      final n = isFront ? 1.0 : -1.0;
      final at = (xx, surfY, zz);
      it.knobColour = palette['knob']!;
      // A rectangular button with printed text gets its own painted cap,
      // so the lettering rides on the cap the way it does on the real one.
      if (std.solid == Solid.button && !std.round && it.raw['dia'] is! num && it.raw['text'] is String) {
        final name = '${spec.id}-cap-${++caps}';
        // Three pixels a millimetre: cap lettering is small.
        final art = _paint(spec, name, fw, fh, palette['cap']!, scale: 3, [
          {'kind': 'button', 'mm': [0, 0, fw, fh], 'keepSize': true, 'text': it.raw['text'], 'color': palette['cap'], if (it.raw['color'] is String) 'ink': it.raw['color']},
        ]);
        faces[name] = encodeCanvas(art.canvas);
        panels[name] = art.toJson();
        it.capFace = name;
      }
      _solid(meshes, std, it, at, n);
      if (it.raw['reading'] is String) {
        readouts.add({'face': side, 'key': it.raw['reading'], 'at': [for (final v in box) _r(v + 0.0)], 'unit': ''});
      }
      if (std.connector != null) {
        ports.add({
          'id': it.id,
          'kind': std.connector,
          'at': [_r(xx), _r(surfY), _r(zz)],
          if (it.raw['label'] is String) 'label': (it.raw['label'] as String).length > 40 ? (it.raw['label'] as String).substring(0, 40) : it.raw['label'],
          'on': isFront ? (rack ? 'faceplate' : 'front-panel') : 'rear-panel',
        });
      }
    }
    final art = _paint(spec, '${spec.id}-$side', pw, ph, isFront ? palette['panel']! : palette['case']!, features, ears: isFront && rack);
    faces['${spec.id}-$side'] = encodeCanvas(art.canvas);
    panels['${spec.id}-$side'] = art.toJson();
  }

  // ---- meshes into parts (at most four, 256 points each) ----
  final meshJson = meshes.emit(parts, notes, extra, (w, depth, h));
  if (meshJson.isNotEmpty) extra['x-pixel-meshes'] = meshJson;
  if (profiles.isNotEmpty) extra['x-pixel-profiles'] = profiles;

  final sources = [
    for (final s in spec.sources) {'url': s['url'], 'what': s['what'], 'seen': s['seen']},
  ];
  final basis = (spec.json['size'] as Map)['basis'] as String? ?? 'spec';
  final shape = <String, Object?>{
    'v': 1,
    'id': spec.id,
    'name': spec.name,
    'kind': spec.json['kind'] as String? ?? (rack ? 'rack-unit' : 'device'),
    'size': [_r(w), _r(depth), _r(h)],
    'basis': basis == 'spec' || basis == 'measured' ? basis : 'estimated',
    'sources': sources,
    if (spec.maker != null) 'maker': spec.maker,
    if (spec.model != null) 'model': spec.model,
    'tags': [if (rack) ...['rack unit', '${spec.units}u'], 'fine detail', 'built from spec'],
    'palette': palette,
    'parts': parts,
    if (rack)
      'snaps': [
        {'id': 'rack-ears', 'kind': 'rack', 'at': [0, _r(yF - plate), 0]},
      ]
    else
      'snaps': [
        {'id': 'top', 'kind': 'surface', 'at': [0, _r((sleeveFront + yB) / 2), _r(h)], 'size': [_r(w - 10), _r(sleeveLen - 10)]},
      ],
    if (ports.isNotEmpty) 'ports': ports,
    if (readouts.isNotEmpty) 'x-readouts': readouts,
    ...extra,
    'x-built': {'from': 'lite/shapes/specs/${spec.id}.json', 'notes': notes},
  };
  return BuiltModel(shape, faces, panels, notes);
}

// ---------------------------------------------------------------- sleeve

/// The folded chassis: a tray (bottom, two sides) and a lid (top, two
/// skirts lapping outside the tray's sides), both sheet steel with real
/// bends, as two extruded profiles running front to back.
void _sleeve(List<Map<String, Object?>> parts, List<Map<String, Object?>> profiles, double cw, double len, double sh, double yMid, double z0) {
  final skirt = math.min(15.0, sh * 0.4);
  // Tray: inside the lid's skirts.
  final tw = cw - 2 * _sheet;
  parts.add(_part('tray', 'box', [0, _r(yMid), _r(z0)], [_r(tw), _r(len), _r(sh - _sheet)], 'case'));
  profiles.add({'part': 'tray', 'bevel': 0, 'outline': _uChannel(tw, sh - _sheet, up: true)});
  parts.add(_part('lid', 'box', [0, _r(yMid), _r(z0 + sh - skirt)], [_r(cw), _r(len), _r(skirt)], 'case'));
  profiles.add({'part': 'lid', 'bevel': 0, 'outline': _uChannel(cw, skirt, up: false)});
}

/// A folded U channel as a closed outline, fractions of its box: [up]
/// opens upward (a tray), else downward (a lid). Sheet [_sheet] thick,
/// bends of inside radius [_bend].
List<List<double>> _uChannel(double w, double h, {required bool up}) {
  final t = _sheet, ri = _bend, ro = _bend + _sheet;
  final pts = <(double, double)>[];
  // Built as a tray (opening up) in mm, from the top of the left wall,
  // outside down, round the outer bends, up the right wall, then back
  // along the inside.
  pts.add((0, h));
  for (var k = 0; k <= 3; k++) {
    final a = math.pi + (math.pi / 2) * k / 3; // 180..270 deg
    pts.add((ro + ro * math.cos(a), ro + ro * math.sin(a)));
  }
  for (var k = 0; k <= 3; k++) {
    final a = 1.5 * math.pi + (math.pi / 2) * k / 3; // 270..360
    pts.add((w - ro + ro * math.cos(a), ro + ro * math.sin(a)));
  }
  pts.add((w, h));
  pts.add((w - t, h));
  for (var k = 3; k >= 0; k--) {
    final a = 1.5 * math.pi + (math.pi / 2) * k / 3;
    pts.add((w - ro + ri * math.cos(a), ro + ri * math.sin(a)));
  }
  for (var k = 3; k >= 0; k--) {
    final a = math.pi + (math.pi / 2) * k / 3;
    pts.add((ro + ri * math.cos(a), ro + ri * math.sin(a)));
  }
  pts.add((t, h));
  // Drop repeats from the bend ends meeting.
  final clean = <(double, double)>[];
  for (final p in pts) {
    final q = (double.parse((p.$1 / w).clamp(0, 1).toStringAsFixed(5)), double.parse(((up ? p.$2 : h - p.$2) / h).clamp(0, 1).toStringAsFixed(5)));
    if (!clean.contains(q)) clean.add(q);
  }
  return [for (final (x, z) in clean) [x, z]];
}

// ---------------------------------------------------------------- items

bool _isDark(String colour) {
  final step = int.tryParse(colour.split('.').last) ?? 0;
  return colour.startsWith('grey') ? step <= 4 : step <= 1;
}

class _Item {
  _Item(this.id, this.std, this.raw, this.x, this.y, this.size);

  /// The knob colour of the model, for its pointer.
  String knobColour = 'grey.1';

  /// The painted face of a labelled button cap (`<model>-cap-<n>`).
  String? capFace;
  final String id;
  final StdPart std;
  final Map<String, Object?> raw;

  /// Centre on the face, from its top-left (mm).
  final double x, y;
  final (double, double) size;
}

/// Gives every item a place: its own `at`, or for unplaced items, rows
/// across the usable width (`row` 1 at the top), evenly spaced, marked
/// estimated in the notes.
List<_Item> _place(ProductSpec spec, String face, List<Map<String, Object?>> raw, List<String> notes) {
  final (fw, fh) = spec.faceSize(face);
  final out = <_Item>[];
  final ids = <String>{};
  String idFor(Map<String, Object?> r, int i) {
    // A spec's own id is kept as written (cables and rooms name sockets by it).
    if (r['id'] is String && ids.add(r['id'] as String)) return r['id'] as String;
    final base = '${r['id'] ?? r['label'] ?? '${r['kind']}-${i + 1}'}'.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    var id = base.isEmpty ? 'part-${i + 1}' : (base.length > 28 ? base.substring(0, 28) : base);
    if (!RegExp(r'^[a-z0-9]').hasMatch(id)) id = 'p$id';
    var n = 2;
    final stem = id;
    while (!ids.add(id)) {
      id = '$stem-${n++}';
    }
    return '$face-$id'.length > 32 ? id : '$face-$id';
  }

  final unplaced = <int, List<(int, Map<String, Object?>)>>{};
  for (final (i, r) in raw.indexed) {
    final std = partFor(r['kind'] as String?, r)!;
    var (pw, ph) = footprint(std, r);
    if (r['upright'] == true) (pw, ph) = (ph, pw);
    if (r['at'] is List) {
      final at = r['at'] as List;
      out.add(_Item(idFor(r, i), std, r, (at[0] as num).toDouble(), (at[1] as num).toDouble(), (pw, ph)));
    } else {
      (unplaced[(r['row'] as int?) ?? 1] ??= []).add((i, r));
    }
  }
  if (unplaced.isNotEmpty) {
    final rack = spec.form == 'rack' && face == 'front';
    final x0 = rack ? 30.0 : 10.0, x1 = fw - x0;
    final rows = unplaced.keys.toList()..sort();
    final maxRow = rows.last;
    for (final row in rows) {
      final list = unplaced[row]!;
      final y = fh * row / (maxRow + 1);
      for (final (k, (i, r)) in list.indexed) {
        final std = partFor(r['kind'] as String?, r)!;
        var (pw, ph) = footprint(std, r);
        if (r['upright'] == true) (pw, ph) = (ph, pw);
        final x = x0 + (x1 - x0) * (k + 0.5) / list.length;
        out.add(_Item(idFor(r, i), std, r, x, y, (pw, ph)));
      }
      notes.add('$face row $row: ${list.length} part(s) had no position and were spread evenly across it (estimated; a photo would place them).');
    }
  }
  return out;
}

// ---------------------------------------------------------------- solids

/// The renderer's solid budget for one shape (solids.dart): [maxPixelMeshes]
/// meshes of [maxMeshPoints] points and [maxMeshTriangles] triangles,
/// [maxShapeTriangles] triangles in all, 24 rods, and 64 parts.
const _maxMeshes = maxPixelMeshes, _maxRods = 24, _maxParts = 64;

/// One raised piece, before it is given a slot in the budget.
class _Bit {
  _Bit.mesh(this.prio, this.colour, this.what, MeshBuilder this.mesh)
      : rod = null,
        box = null,
        panel = null;
  _Bit.box(this.prio, this.colour, this.what, (V3, V3) this.box, {this.panel})
      : mesh = null,
        rod = null;

  /// Lower goes first when the budget runs out: the front before the back,
  /// controls before fasteners.
  final int prio;
  final String colour, what;
  final MeshBuilder? mesh;
  final ({V3 a, V3 b, double dia})? rod;
  final (V3, V3)? box;

  /// A part's painted front (`panel:<name>` without the prefix).
  final String? panel;
}

class _Meshes {
  final List<_Bit> bits = [];

  void add(String colour, MeshBuilder m, int prio, String what) => bits.add(_Bit.mesh(prio, colour, what, m));
  /// A round piece: a 12-sided mesh cylinder (a rod if meshes run out).
  void rod(String colour, V3 a, V3 b, double dia, int prio, String what) =>
      bits.add(_Bit.mesh(prio, colour, what, MeshBuilder()..cylinder(a, b, dia / 2, sides: dia > 8 ? 16 : 12)));

  /// A block: a mesh box.
  void box(String colour, V3 lo, V3 hi, int prio, String what) => bits.add(_Bit.mesh(prio, colour, what, MeshBuilder()..box(lo, hi)));

  /// A block with its own painted front (a labelled button cap): a part.
  void face(String colour, V3 lo, V3 hi, int prio, String what, String panel) => bits.add(_Bit.box(prio, colour, what, (lo, hi), panel: panel));

  /// Gives each piece a place in the budget, best first: plain blocks
  /// become parts, round controls rods, rings and big knobs mesh solids.
  /// What doesn't fit stays painted on the face, and the notes name it.
  List<Map<String, Object?>> emit(List<Map<String, Object?>> parts, List<String> notes, Map<String, Object?> extra, (double, double, double) bounds) {
    final order = [...bits]..sort((a, b) => a.prio.compareTo(b.prio));
    final left = <String>[];
    // Blocks: one part each.
    var nBox = 0;
    for (final bit in order.where((b) => b.box != null)) {
      if (parts.length >= _maxParts - _maxMeshes) {
        left.add(bit.what);
        continue;
      }
      final (lo, hi) = bit.box!;
      final front = lo.$2 >= 0;
      parts.add(_part('cap-${++nBox}', 'box', [_r((lo.$1 + hi.$1) / 2), _r((lo.$2 + hi.$2) / 2), _r(lo.$3)], [_r(hi.$1 - lo.$1), _r(hi.$2 - lo.$2), _r(hi.$3 - lo.$3)], bit.colour,
          faces: bit.panel == null ? null : {front ? 'front' : 'back': 'panel:${bit.panel}'}));
    }
    // Rods: each in its own envelope part, sized so its diameter is under
    // half the envelope's smallest side.
    final rods = <Map<String, Object?>>[];
    for (final bit in order.where((b) => b.rod != null)) {
      if (rods.length >= _maxRods || parts.length >= _maxParts - _maxMeshes) {
        // A rod that doesn't fit can still be a mesh.
        final m = MeshBuilder()..cylinder(bit.rod!.a, bit.rod!.b, bit.rod!.dia / 2, sides: 10);
        bits.add(_Bit.mesh(bit.prio, bit.colour, bit.what, m));
        continue;
      }
      final (a, b, dia) = (bit.rod!.a, bit.rod!.b, bit.rod!.dia);
      // An envelope at least 2.05 diameters each way, kept inside the shape
      // (it reaches back into the body, where nothing shows).
      final side = dia * 2.05;
      double span(double p, double q, double min, double max) => math.max(side, (p - q).abs());
      List<double> fit(double p, double q, double min, double max) {
        final len = math.min(span(p, q, min, max), max - min);
        var l = (p + q) / 2 - len / 2;
        l = l.clamp(min, max - len);
        return [l, l + len];
      }

      final (sw, sd, sh) = bounds;
      final xs = fit(a.$1, b.$1, -sw / 2, sw / 2), zs = fit(a.$3, b.$3, 0, sh);
      // Depth: from the outer end of the rod back into the body.
      final outY = (a.$2 - b.$2).abs() > 0.01 ? (a.$2.abs() > b.$2.abs() ? a.$2 : b.$2) : a.$2;
      final inY = outY == a.$2 ? b.$2 : a.$2;
      final dirIn = inY >= outY ? 1.0 : -1.0;
      final deep = math.max(side, (outY - inY).abs());
      final ys = [math.min(outY, outY + dirIn * deep), math.max(outY, outY + dirIn * deep)];
      final lo = (xs[0], ys[0].clamp(-sd / 2, sd / 2), zs[0]);
      final hi = (xs[1], ys[1].clamp(-sd / 2, sd / 2), zs[1]);
      final size = [_r(hi.$1 - lo.$1), _r(hi.$2 - lo.$2), _r(hi.$3 - lo.$3)];
      final at = [_r((lo.$1 + hi.$1) / 2), _r((lo.$2 + hi.$2) / 2), _r(lo.$3)];
      final id = 'rod-${rods.length + 1}';
      parts.add(_part(id, 'box', at, size, bit.colour));
      List<double> f(V3 p) => [
            double.parse(((p.$1 - at[0] + size[0] / 2) / size[0]).clamp(0.0, 1.0).toStringAsFixed(5)),
            double.parse(((p.$2 - at[1] + size[1] / 2) / size[1]).clamp(0.0, 1.0).toStringAsFixed(5)),
            double.parse(((p.$3 - at[2]) / size[2]).clamp(0.0, 1.0).toStringAsFixed(5)),
          ];
      final smallest = size.reduce(math.min);
      rods.add({'part': id, 'diameter': double.parse((dia / smallest).clamp(0.01, 0.5).toStringAsFixed(5)), 'path': [f(a), f(b)]});
    }
    if (rods.isNotEmpty) extra['x-pixel-rods'] = rods;

    // Meshes: pack the pieces of each colour, best first, into at most four.
    final meshBits = bits.where((b) => b.mesh != null).toList()..sort((a, b) => a.prio.compareTo(b.prio));
    final packs = <(String, MeshBuilder)>[];
    var tris = 0;
    for (final bit in meshBits) {
      final m = bit.mesh!;
      if (tris + m.triangles > maxShapeTriangles) {
        left.add(bit.what);
        continue;
      }
      tris += m.triangles;
      final open = packs.where((p) => p.$1 == bit.colour && p.$2.vertices + m.vertices <= maxMeshPoints && p.$2.triangles + m.triangles <= maxMeshTriangles).firstOrNull;
      if (open != null) {
        open.$2.addAll(m);
      } else if (packs.length < _maxMeshes && m.vertices <= maxMeshPoints && m.triangles <= maxMeshTriangles) {
        packs.add((bit.colour, MeshBuilder()..addAll(m)));
      } else {
        left.add(bit.what);
      }
    }
    if (left.isNotEmpty) {
      final counts = <String, int>{};
      for (final w in left) {
        counts[w] = (counts[w] ?? 0) + 1;
      }
      notes.add('Simplified to paint (over the renderer\'s solid budget): ${counts.entries.map((e) => e.value > 1 ? '${e.value} ${e.key}' : e.key).join(', ')}.');
    }
    final out = <Map<String, Object?>>[];
    for (final (i, (c, m)) in packs.indexed) {
      final id = 'solid-${i + 1}-${c.replaceAll('.', '')}';
      final (lo, hi) = m.bounds();
      final size = [math.max(hi.$1 - lo.$1, 0.5), math.max(hi.$2 - lo.$2, 0.5), math.max(hi.$3 - lo.$3, 0.5)];
      final at = [(lo.$1 + hi.$1) / 2, (lo.$2 + hi.$2) / 2, lo.$3];
      parts.add(_part(id, 'box', [_r(at[0]), _r(at[1]), _r(at[2])], [_r(size[0]), _r(size[1]), _r(size[2])], c));
      final p = parts.last;
      final pa = [for (final v in p['at'] as List) (v as num).toDouble()];
      final ps = [for (final v in p['size'] as List) (v as num).toDouble()];
      final seen = <String>{};
      final verts = <List<double>>[];
      for (final v in m.v) {
        var q = [
          ((v.$1 - pa[0] + ps[0] / 2) / ps[0]).clamp(0.0, 1.0),
          ((v.$2 - pa[1] + ps[1] / 2) / ps[1]).clamp(0.0, 1.0),
          ((v.$3 - pa[2]) / ps[2]).clamp(0.0, 1.0),
        ];
        q = [for (final x in q) double.parse(x.toStringAsFixed(5))];
        while (!seen.add(q.join(','))) {
          q = [double.parse((q[0] + (q[0] < 0.5 ? 1e-5 : -1e-5)).toStringAsFixed(5)), q[1], q[2]];
        }
        verts.add(q);
      }
      out.add({
        'part': id,
        'vertices': verts,
        'triangles': [for (final (a, b, c) in m.t) [a, b, c]],
      });
    }
    return out;
  }
}

/// Builds what stands out of the face for item [it], centred at [at] on
/// the surface, facing +y ([n] 1) or -y ([n] -1).
void _solid(_Meshes meshes, StdPart std, _Item it, V3 at, double n) {
  final side = n > 0 ? 0 : 10;
  final what = '${n > 0 ? 'front' : 'back'} ${std.kind}${std.kind == 'knob' || std.kind == 'button' ? 's' : ''}';
  final (x, y, z) = at;
  V3 out(double k) => (x, y + n * k, z);
  final (fw, fh) = it.size;
  double lo(double a, double b) => math.min(a, b);
  double hi(double a, double b) => math.max(a, b);
  switch (std.solid) {
    case Solid.none:
      return;
    case Solid.ring:
      // A flange round an opening: a rectangle (XLR D-flange, IEC) or round
      // (DIN, round-flange XLR) frame, its hole showing the painted socket.
      final m = MeshBuilder();
      if (std.round || it.raw['dia'] is num) {
        m.ring(out(0), out(std.proud), fw / 2, fw / 2 * 0.8, sides: 12);
      } else {
        final xlr = std.kind.startsWith('xlr');
        _rectRing(m, at, n, fw, fh, xlr ? 22 : fw - 6, xlr ? 22 : fh - 6, std.proud);
      }
      meshes.add(std.kind == 'bnc' ? 'metal' : 'dark', m, side + 1, what);
    case Solid.hexNut:
      // A round jack ring (most panel jacks show a round bezel, not the
      // hex nut behind it), dark unless the spec says otherwise.
      final m = MeshBuilder();
      m.ring(out(0), out(std.proud), fw / 2, fw / 2 * 0.62, sides: 12);
      final c = it.raw['color'] is String && RegExp(r'^[a-z]+\.\d+$').hasMatch(it.raw['color'] as String) ? it.raw['color'] as String : 'nut';
      meshes.add(c, m, side + 2, what);
    case Solid.knob:
      final r = fw / 2, hgt = proudOf(std, it.raw);
      // A skirt on the panel, then a body narrowing a little to its cap.
      final sides = fw > 16 ? 24 : 16;
      final skirt = math.min(2.5, hgt * 0.2);
      final m = MeshBuilder()
        ..frustum(out(0), out(skirt), r + math.min(1.5, r * 0.15), r + math.min(1.2, r * 0.12), sides: sides)
        ..frustum(out(skirt), out(hgt), r, r * 0.92, sides: sides);
      meshes.add('knob', m, side, what);
      // A dark knob shows a white pointer line, at 12 o'clock.
      if (it.raw['pointer'] != false && _isDark(it.knobColour)) {
        meshes.box('metal', (x - 0.5, lo(y + n * hgt, y + n * (hgt + 0.3)), z + r * 0.2), (x + 0.5, hi(y + n * hgt, y + n * (hgt + 0.3)), z + r * 0.85), side, what);
      }
    case Solid.button:
      // The cap sits in a clearance hole 0.6 mm larger all round (painted),
      // 1 mm into it, with travel behind: at rest it stands [proud] out.
      final y0 = y - n * 1.0, y1 = y + n * std.proud;
      if (std.round || it.raw['dia'] is num) {
        // A round cap takes its own colour when the spec gives one (lit
        // pad and phantom-power buttons).
        final c = it.raw['color'] is String && RegExp(r'^[a-z]+\.\d+$').hasMatch(it.raw['color'] as String) ? it.raw['color'] as String : 'cap';
        meshes.rod(c, (x, y0, z), (x, y1, z), fw, side + 3, what);
      } else if (it.capFace != null) {
        meshes.face('cap', (x - fw / 2, lo(y0, y1), z - fh / 2), (x + fw / 2, hi(y0, y1), z + fh / 2), side + 3, what, it.capFace!);
      } else {
        final m = MeshBuilder()..roundedSlab(x, z, fw, fh, lo(y0, y1), hi(y0, y1), 0.8, corner: 2);
        meshes.add('cap', m, side + 3, what);
      }
    case Solid.footswitch:
      final m = MeshBuilder()..ring(out(0), out(3), 8, 6, sides: 6, phase: math.pi / 6);
      meshes.add('metal', m, side + 2, what);
      meshes.rod('metal', out(3), out(std.proud), 12, side + 1, what);
    case Solid.toggle:
      final m = MeshBuilder()..ring(out(0), out(2.5), 5.2, 3.2, sides: 6, phase: math.pi / 6);
      meshes.add('metal', m, side + 2, what);
      // The bat leans up 12 degrees: thrown to its upper position.
      meshes.rod('metal', out(2.5), (x, y + n * std.proud * math.cos(0.21), z + std.proud * math.sin(0.21)), 3, side + 1, what);
    case Solid.rocker:
      final m = MeshBuilder();
      _rectRing(m, at, n, fw, fh, fw - 4, fh - 4, 2);
      meshes.add('dark', m, side + 2, what);
      meshes.box('cap', (x - fw / 2 + 2.2, lo(y, y + n * std.proud), z - fh / 2 + 2.2), (x + fw / 2 - 2.2, hi(y, y + n * std.proud), z + fh / 2 - 2.2), side + 1, what);
    case Solid.fader:
      // The cap at the middle of its travel, on a stem through the slot.
      meshes.box('cap', (x - math.max(fw, 9) / 2, lo(y, y + n * std.proud), z - 7), (x + math.max(fw, 9) / 2, hi(y, y + n * std.proud), z + 7), side + 1, what);
    case Solid.screw:
      meshes.rod('metal', out(0), out(std.proud), fw, side + 6, what);
    case Solid.rca:
      meshes.rod('metal', out(0), out(std.proud), 8, side + 2, what);
    case Solid.window:
      // Glass in the opening, a hair proud of the panel.
      meshes.box('glass', (x - fw / 2, lo(y, y + n * std.proud), z - fh / 2), (x + fw / 2, hi(y, y + n * std.proud), z + fh / 2), side, what);
  }
}

/// A rectangular frame on the face: outer [ow] x [oh], hole [iw] x [ih],
/// [depth] out of the surface, as four bars (each its own closed solid).
void _rectRing(MeshBuilder m, V3 at, double n, double ow, double oh, double iw, double ih, double depth) {
  final (x, y, z) = at;
  final y0 = math.min(y, y + n * depth), y1 = math.max(y, y + n * depth);
  final bx = (ow - iw) / 2, bz = (oh - ih) / 2;
  m.box((x - ow / 2, y0, z + ih / 2), (x + ow / 2, y1, z + oh / 2)); // top bar
  m.box((x - ow / 2, y0, z - oh / 2), (x + ow / 2, y1, z - ih / 2)); // bottom bar
  m.box((x - ow / 2, y0, z - ih / 2 + 0.001), (x - ow / 2 + bx, y1, z + ih / 2 - 0.001)); // left
  m.box((x + ow / 2 - bx, y0, z - ih / 2 + 0.001), (x + ow / 2, y1, z + ih / 2 - 0.001)); // right
  if (bz <= 0) return;
}

// ---------------------------------------------------------------- paint

/// A face painted with the panel-art sprites: a flat plate in [colour]
/// with every declared part at its place and standard size.
Panel _paint(ProductSpec spec, String name, double wMm, double hMm, String colour, List<Map<String, Object?>> features, {bool ears = false, double scale = 2}) {
  final rgb = _rgb(colour);
  // A plain plate to paint on: no photo, nothing to detect.
  final wp = (wMm * scale).round(), hp = (hMm * scale).round();
  final plate = img.Image(width: math.max(1, wp), height: math.max(1, hp));
  img.fill(plate, color: img.ColorRgb8(rgb.$1, rgb.$2, rgb.$3));
  final ps = PanelSpec(
    id: name,
    name: spec.name,
    wMm: wMm,
    hMm: hMm,
    scale: scale,
    detect: false,
    ears: ears,
    colours: 4,
    features: features,
  );
  return renderPanel(img.encodePng(plate), ps);
}

(int, int, int) _rgb(String colour) {
  final [ramp, step] = colour.split('.');
  final list = ramps[ramp] ?? ramps['grey']!;
  final c = list[int.parse(step).clamp(0, list.length - 1)];
  return ((c >> 16) & 255, (c >> 8) & 255, c & 255);
}

// ---------------------------------------------------------------- json

Map<String, Object?> _part(String id, String shape, List<num> at, List<num> size, String color, {Map<String, String>? faces, int? sides}) => {
      'id': id,
      'shape': shape,
      'at': at,
      'size': size,
      'color': color,
      if (faces != null) 'faces': faces,
      if (sides != null) 'sides': sides,
    };

double _r(double v) => double.parse(v.toStringAsFixed(2));
String _n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
