import 'dart:math' as math;

import 'kit.dart';

/// A product spec: the facts a model is built from (docs/COLLABORATION.md
/// section 1, `lite/shapes/specs/<id>.json`). ChatGPT writes them from
/// maker pages, and a local model can fill one from a manual's text
/// (modeling/llm.dart). Either way it is checked here before anything is
/// built, and every problem is one sentence that names the field, so a
/// person or a small model can fix it.
///
/// Frame: millimetres. A face item's `at` is its centre, measured from the
/// top-left of that face as you look at it from outside. Front and back:
/// across x, down z. Left and right: across the depth, down z. Top: seen
/// from above with the front toward you. On rack gear the back face is the
/// chassis back (its own width, `build.chassisW`), not the panel with ears.
class ProductSpec {
  ProductSpec._(this.json);

  /// The spec as written.
  final Map<String, Object?> json;

  String get id => json['id'] as String;
  String get name => json['name'] as String;
  String? get maker => json['maker'] as String?;
  String? get model => json['model'] as String?;

  /// Outer size [w, d, h] in mm (ears in w on rack gear; knobs not in d).
  (double, double, double) get size {
    final s = json['size'] as Map;
    return ((s['w'] as num).toDouble(), (s['d'] as num).toDouble(), (s['h'] as num).toDouble());
  }

  List<Map<String, Object?>> get sources => [for (final s in json['sources'] as List) (s as Map).cast<String, Object?>()];

  /// Items on [face], as written.
  List<Map<String, Object?>> items(String face) {
    final faces = json['faces'];
    if (faces is! Map) return const [];
    final f = faces[face];
    if (f is! Map || f['items'] is! List) return const [];
    return [for (final i in f['items'] as List) (i as Map).cast<String, Object?>()];
  }

  Map<String, Object?> get build => (json['build'] as Map?)?.cast<String, Object?>() ?? const {};

  /// How it's built: `rack` (19 in gear), `desktop` (a box on feet), or
  /// what `build.form` says.
  String get form {
    final f = build['form'];
    if (f is String) return f;
    final (w, _, h) = size;
    final units = (h + rackPanelGap) / rackUnit;
    if ((w - rackPanelWidth).abs() <= 3 && (units - units.round()).abs() < 0.08) return 'rack';
    return 'desktop';
  }

  int get units => ((size.$3 + rackPanelGap) / rackUnit).round().clamp(1, 60);

  /// Width of the chassis behind a rack panel.
  double get chassisW => (build['chassisW'] as num?)?.toDouble() ?? 430;

  /// The width and height of [face], as you look at it.
  (double, double) faceSize(String face) {
    final (w, d, h) = size;
    return switch (face) {
      'front' => (w, h),
      'back' => (form == 'rack' ? chassisW : w, h),
      'left' || 'right' => (d, h),
      'top' || 'bottom' => (form == 'rack' ? chassisW : w, d),
      _ => (0, 0),
    };
  }

  /// Reads and checks [j]. The spec is null when anything is wrong.
  static (ProductSpec?, List<String>) parse(Object? j) {
    final p = checkSpec(j);
    if (p.isNotEmpty) return (null, p);
    return (ProductSpec._((j as Map).cast<String, Object?>()), const []);
  }
}

const specFaces = ['front', 'back', 'left', 'right', 'top', 'bottom'];
const specBases = {'spec', 'measured', 'photo', 'estimated'};
const _topKeys = {'id', 'name', 'maker', 'model', 'revision', 'size', 'colors', 'faces', 'parts', 'photos', 'sources', 'notes', 'build', 'kind'};
const _itemKeys = {'kind', 'label', 'at', 'dia', 'size', 'src', 'basis', 'shows', 'text', 'color', 'row', 'note', 'id', 'upright', 'gender', 'reading'};
const _buildKeys = {'form', 'chassisW', 'faceplate', 'sleeve', 'feet', 'earHoles', 'handles', 'src', 'basis', 'note'};

/// Everything wrong with spec [j] (empty when it can be built from).
List<String> checkSpec(Object? j) {
  final out = <String>[];
  if (j is! Map) return ['The spec must be one JSON object.'];
  for (final k in j.keys) {
    if (!_topKeys.contains(k) && !(k is String && k.startsWith('x-'))) out.add('Unknown field "$k" (allowed: ${_topKeys.join(', ')}).');
  }
  final id = j['id'];
  if (id is! String || !RegExp(r'^[a-z0-9][a-z0-9-]{1,63}$').hasMatch(id)) out.add('id must be lower-case words with dashes, like "motu-828-2024".');
  if (j['name'] is! String || (j['name'] as String).trim().isEmpty) out.add('name is missing: the product\'s full name, like "MOTU 828 (2024)".');
  for (final k in ['maker', 'model']) {
    if (j[k] is! String || (j[k] as String).trim().isEmpty) out.add('$k is missing: a model of real gear names its $k.');
  }

  // Sources first: every number points at one.
  final sources = j['sources'];
  var nSources = 0;
  if (sources is! List || sources.isEmpty) {
    out.add('sources must list at least one page the facts came from: {"url", "what", "seen"}.');
  } else {
    nSources = sources.length;
    for (final (i, s) in sources.indexed) {
      if (s is! Map) {
        out.add('sources[$i] must be an object {"url", "what", "seen"}.');
        continue;
      }
      final url = s['url'];
      if (url is! String || !RegExp(r'^https?://\S+$').hasMatch(url)) out.add('sources[$i].url must be a web address starting with https://.');
      if (s['what'] is! String) out.add('sources[$i].what must say what was read there, like "dimensions".');
      if (s['seen'] is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s['seen'] as String)) out.add('sources[$i].seen must be the date it was read, like "2026-12-05".');
    }
  }
  void src(Object? v, String where, {bool required = true}) {
    if (v == null) {
      if (required) out.add('$where: src is missing; it is the index of the source this came from (0 to ${math.max(0, nSources - 1)}).');
      return;
    }
    if (v is! int || v < 0 || v >= nSources) out.add('$where: src must be an index into sources, 0 to ${math.max(0, nSources - 1)}.');
  }

  void basis(Object? v, String where) {
    if (v != null && !specBases.contains(v)) out.add('$where: basis must be one of ${specBases.join(', ')}.');
  }

  // Size.
  final size = j['size'];
  double? w, d, h;
  if (size is! Map) {
    out.add('size must be {"w", "d", "h", "src"} in mm: width across the front, depth front to back, height.');
  } else {
    for (final k in ['w', 'd', 'h']) {
      final v = size[k];
      if (v is! num || v <= 0 || v > 5000) out.add('size.$k must be a length in mm, above 0 and at most 5000.');
    }
    if (size['w'] is num) w = (size['w'] as num).toDouble();
    if (size['d'] is num) d = (size['d'] as num).toDouble();
    if (size['h'] is num) h = (size['h'] as num).toDouble();
    src(size['src'], 'size');
    basis(size['basis'], 'size');
  }

  // Build hints (Claude's additions; all optional).
  final build = j['build'];
  if (build != null) {
    if (build is! Map) {
      out.add('build must be an object (form, chassisW, ...).');
    } else {
      for (final k in build.keys) {
        if (!_buildKeys.contains(k)) out.add('build: unknown field "$k" (allowed: ${_buildKeys.join(', ')}).');
      }
      if (build['form'] != null && !const {'rack', 'desktop'}.contains(build['form'])) out.add('build.form must be rack or desktop.');
      final cw = build['chassisW'];
      if (cw != null && (cw is! num || cw < 100 || (w != null && cw > w))) out.add('build.chassisW is the chassis width behind the panel, in mm, at most size.w.');
      final feet = build['feet'];
      if (feet != null && (feet is! num || feet < 0 || feet > 40)) out.add('build.feet is the height of the feet in mm, 0 to 40.');
      final holes = build['earHoles'];
      if (holes != null && (holes is! List || holes.isEmpty || holes.any((v) => v is! num || v <= 0 || (h != null && v >= h)))) {
        out.add('build.earHoles lists each ear hole\'s height from the bottom of the panel, in mm.');
      }
      src(build['src'], 'build', required: false);
    }
  }

  // Rack gear has to be rack sized.
  final isRack = build is Map && build['form'] != null ? build['form'] == 'rack' : (w != null && (w - rackPanelWidth).abs() <= 3);
  if (isRack && h != null) {
    final units = (h + rackPanelGap) / rackUnit;
    if ((units - units.round()).abs() > 0.08 || units.round() < 1) {
      out.add('size.h ${_n(h)} mm is not a whole number of rack units: 1U is ${_n(rackUnit - rackPanelGap)} mm, 2U ${_n(2 * rackUnit - rackPanelGap)} mm.');
    }
    if (w != null && (w - rackPanelWidth).abs() > 3) out.add('size.w on rack gear is the panel with its ears: ${_n(rackPanelWidth)} mm (19 in).');
  }

  // Faces.
  final faces = j['faces'];
  if (faces != null && faces is! Map) out.add('faces must be an object: {"front": {"items": [...]}, "back": ...}.');
  if (faces is Map && w != null && d != null && h != null) {
    final chassisW = build is Map && build['chassisW'] is num ? (build['chassisW'] as num).toDouble() : 430.0;
    for (final face in faces.keys) {
      if (!specFaces.contains(face)) {
        out.add('faces: "$face" is not a face (${specFaces.join(', ')}).');
        continue;
      }
      final f = faces[face];
      if (f is! Map || f['items'] is! List) {
        out.add('faces.$face must be {"items": [...]}.');
        continue;
      }
      final (fw, fh) = switch (face) {
        'front' => (w, h),
        'back' => (isRack ? chassisW : w, h),
        'left' || 'right' => (d, h),
        _ => (isRack ? chassisW : w, d),
      };
      final placed = <(String, double, double, double, double, bool, bool)>[];
      for (final (i, item) in (f['items'] as List).indexed) {
        final where = 'faces.$face.items[$i]';
        if (item is! Map) {
          out.add('$where must be an object {"kind", "at", "src", "basis"}.');
          continue;
        }
        for (final k in item.keys) {
          if (!_itemKeys.contains(k)) out.add('$where: unknown field "$k" (allowed: ${_itemKeys.join(', ')}).');
        }
        final kind = item['kind'];
        final std = partFor(kind is String ? kind : null, item);
        if (std == null) {
          out.add('$where: kind "$kind" is not a part kind; use one of ${stdParts.keys.join(', ')}, or give a new kind its size [w, h] and describe it in notes.');
          continue;
        }
        final label = item['label'] is String ? ' (${item['label']})' : '';
        if (std.needsSize && item['size'] is! List) out.add('$where$label: a $kind needs its size [w, h] in mm.');
        final sz = item['size'];
        if (sz != null && (sz is! List || sz.length != 2 || sz.any((v) => v is! num || v <= 0))) out.add('$where$label: size must be [w, h] in mm.');
        final dia = item['dia'];
        if (dia != null && (dia is! num || dia <= 0 || dia > 200)) out.add('$where$label: dia must be a diameter in mm.');
        if (item['reading'] != null && (kind != 'lcd' || item['reading'] is! String || !RegExp(r'^[a-z0-9_.-]{1,64}$').hasMatch(item['reading'] as String))) {
          out.add('$where: reading is the live value a display shows (a reading key like "audio.meters"), only on an lcd.');
        }
        if ((kind == 'label' || kind == 'logo') && item['text'] is! String) out.add('$where: a $kind needs its text, exactly as printed.');
        src(item['src'], '$where$label');
        basis(item['basis'], '$where$label');
        final at = item['at'];
        if (at == null) {
          // Unplaced items are laid out in rows by the builder.
          if (item['row'] != null && (item['row'] is! int || (item['row'] as int) < 1 || (item['row'] as int) > 9)) out.add('$where$label: row is 1 (top) to 9.');
          continue;
        }
        if (at is! List || at.length != 2 || at.any((v) => v is! num)) {
          out.add('$where$label: at must be [x, y] in mm, the centre measured from the top-left of the $face face.');
          continue;
        }
        final x = (at[0] as num).toDouble(), y = (at[1] as num).toDouble();
        final (pw, ph) = footprint(std, item);
        final upright = item['upright'] == true;
        final (ew, eh) = upright ? (ph, pw) : (pw, ph);
        if (x - ew / 2 < -0.5 || x + ew / 2 > fw + 0.5 || y - eh / 2 < -0.5 || y + eh / 2 > fh + 0.5) {
          out.add('$where$label: a ${_n(ew)} x ${_n(eh)} mm $kind centred at [${_n(x)}, ${_n(y)}] runs off the $face face, which is ${_n(fw)} x ${_n(fh)} mm.');
        }
        final solid = std.solid != Solid.none || std.sprite != 'label' && std.sprite != 'logo' && kind != 'vent';
        final round = (std.round || item['dia'] is num) && item['size'] == null;
        placed.add(('$kind$label', x, y, ew, eh, solid, round));
      }
      // Two hardware parts can't share space (printing may sit anywhere).
      for (var a = 0; a < placed.length; a++) {
        for (var b = a + 1; b < placed.length; b++) {
          final p = placed[a], q = placed[b];
          if (!p.$6 || !q.$6) continue;
          final ox = math.min(p.$2 + p.$4 / 2, q.$2 + q.$4 / 2) - math.max(p.$2 - p.$4 / 2, q.$2 - q.$4 / 2);
          final oy = math.min(p.$3 + p.$5 / 2, q.$3 + q.$5 / 2) - math.max(p.$3 - p.$5 / 2, q.$3 - q.$5 / 2);
          // Two round parts clear when their circles do.
          if (p.$7 && q.$7) {
            final gap = math.sqrt(math.pow(p.$2 - q.$2, 2) + math.pow(p.$3 - q.$3, 2)) - (p.$4 + q.$4) / 2;
            if (gap < -0.5) out.add('faces.$face: ${p.$1} at [${_n(p.$2)}, ${_n(p.$3)}] and ${q.$1} at [${_n(q.$2)}, ${_n(q.$3)}] overlap by ${_n(-gap)} mm; real parts need their own space.');
            continue;
          }
          if (ox > 0.5 && oy > 0.5) {
            out.add('faces.$face: ${p.$1} at [${_n(p.$2)}, ${_n(p.$3)}] and ${q.$1} at [${_n(q.$2)}, ${_n(q.$3)}] overlap by ${_n(ox)} x ${_n(oy)} mm; real parts need their own space.');
          }
        }
      }
    }
  }

  // Parts (instruments, stands, furniture).
  final parts = j['parts'];
  if (parts != null) {
    if (parts is! List) {
      out.add('parts must be a list of {"name", "size", "at", "src", "basis"}.');
    } else {
      for (final (i, p) in parts.indexed) {
        if (p is! Map || p['name'] is! String) {
          out.add('parts[$i] must be an object with a name.');
          continue;
        }
        src(p['src'], 'parts[$i] (${p['name']})');
        basis(p['basis'], 'parts[$i] (${p['name']})');
      }
    }
  }
  if (j['photos'] != null && j['photos'] is! List) out.add('photos must be a list of {"url", "view", "src"}.');
  return out;
}

/// The numbers in [spec] marked `spec` or `measured` that appear nowhere
/// in [sourceText]: a model that read a manual must not make numbers up.
/// (Positions are exempt: manuals rarely print them; they must be marked
/// `photo` or `estimated` instead.)
List<String> ungroundedNumbers(Map<String, Object?> spec, String sourceText) {
  final out = <String>[];
  final text = sourceText.replaceAll(',', '');
  bool appears(num v) {
    // The number as printed, in mm, cm or inches, to the decimals printed.
    for (final x in [v.toDouble(), v / 10, v / 25.4]) {
      for (final places in [0, 1, 2]) {
        final s = x.toStringAsFixed(places);
        if ((double.parse(s) - x).abs() > 0.006) continue;
        if (RegExp('(?<![0-9.])${RegExp.escape(s)}(?![0-9])').hasMatch(text)) return true;
      }
    }
    return false;
  }

  final size = spec['size'];
  if (size is Map && (size['basis'] ?? 'spec') == 'spec') {
    for (final k in ['w', 'd', 'h']) {
      final v = size[k];
      if (v is num && !appears(v)) out.add('size.$k ${_n(v.toDouble())} mm is marked spec but the source text never says ${_n(v.toDouble())}; copy it from the text or mark size basis estimated.');
    }
  }
  final faces = spec['faces'];
  if (faces is Map) {
    for (final face in faces.keys) {
      final items = faces[face] is Map ? (faces[face] as Map)['items'] : null;
      if (items is! List) continue;
      for (final (i, item) in items.indexed) {
        if (item is! Map) continue;
        final b = item['basis'] ?? 'spec';
        if ((b == 'spec' || b == 'measured') && item['at'] != null) {
          out.add('faces.$face.items[$i]: a position read from text is not a measurement; mark its basis photo or estimated.');
        }
      }
    }
  }
  return out;
}

String _n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
