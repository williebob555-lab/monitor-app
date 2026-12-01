import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'palette.dart';
import 'parts.dart';

export 'palette.dart' show ramps, ledColours, parseColour, colourName, hex;
export 'parts.dart' show Canvas, Part, partKinds, drawPart;

/// Rack panel pixel art (Wilson, 2026-12-01): turns a photo, product image
/// or schematic of a device's front into one shared pixel-art style.
///
/// Everything is at one scale (`scale` pixels per millimetre, 1 by
/// default, so a 19 in 1U panel is 483 x 44 px) and in one palette
/// (palette.dart). The chassis comes from the image, flattened to a few
/// palette colours; the parts that matter (ports, LEDs, screens, buttons,
/// bays, labels) are redrawn as standard sprites at their real positions,
/// so a port looks the same on every panel whatever the photo was like.
///
/// Input: a spec (`*.panel.json`, see `PanelSpec`), or just an image and a
/// size, in which case the parts are found automatically (`detect`).
/// Output: `panel.png` (1x), `preview.png` (4x, nearest neighbour) and
/// `panel.json` listing every part's box, colours and src. Format in
/// lite/FORMAT.md "Panel art".

const rackWidthMm = 482.6;
const unitMm = 44.45;

class PanelSpec {
  final String id;
  final String? name, kind, image, license;
  final double wMm, hMm, scale;
  final int colours;
  final bool detect, bevel;

  /// `rebuild` (default): the chassis is redrawn from parts (body, ears,
  /// plates, recesses) in colours sampled from the image; `trace`: the
  /// flattened photo is the chassis.
  final String mode;

  /// Rack ears with mounting holes: null finds them (19 in panels only).
  final bool? ears;

  /// Width of each rack ear in mm (16 by default; some gear has narrow
  /// ears with its logo beside the holes).
  final double earMm;

  /// Source pixels of the panel's four corners (top-left, top-right,
  /// bottom-right, bottom-left), for a photo taken at an angle; or null for
  /// the whole image (or [crop]).
  final List<List<double>>? corners;
  final List<double>? crop;
  final List<Map<String, Object?>> features;
  final String? body;

  PanelSpec({
    required this.id,
    this.name,
    this.kind,
    this.image,
    this.license,
    required this.wMm,
    required this.hMm,
    this.scale = 2,
    this.colours = 10,
    this.detect = true,
    this.bevel = true,
    this.mode = 'rebuild',
    this.ears,
    this.earMm = 16,
    this.corners,
    this.crop,
    this.features = const [],
    this.body,
  });

  int get wPx => (wMm * scale).round();
  int get hPx => (hMm * scale).round();

  /// Reads a spec. Size is `sizeMm: [w, h]`, or `u` (rack units) with the
  /// width 482.6 mm unless `widthMm` says otherwise.
  factory PanelSpec.fromJson(Map<String, Object?> j) {
    double? d(Object? v) => v is num ? v.toDouble() : null;
    final size = j['sizeMm'] is List ? (j['sizeMm'] as List).map((e) => (e as num).toDouble()).toList() : null;
    final u = d(j['u']);
    final w = size?[0] ?? d(j['widthMm']) ?? rackWidthMm;
    final h = size?[1] ?? (u == null ? null : u * unitMm);
    if (h == null) throw const FormatException('panel spec needs sizeMm [w, h] or u');
    List<List<double>>? corners;
    if (j['corners'] is List) {
      corners = [
        for (final p in j['corners'] as List) [(p as List)[0] as num, p[1] as num].map((e) => e.toDouble()).toList()
      ];
      if (corners.length != 4) throw const FormatException('corners needs 4 points: top-left, top-right, bottom-right, bottom-left');
    }
    return PanelSpec(
      id: '${j['id'] ?? 'panel'}',
      name: j['name'] as String?,
      kind: j['kind'] as String?,
      image: j['image'] as String?,
      license: j['license'] as String?,
      wMm: w,
      hMm: h,
      scale: d(j['scale']) ?? 2,
      colours: (j['colours'] as num?)?.toInt() ?? 10,
      detect: j['detect'] != false,
      bevel: j['bevel'] != false,
      mode: j['mode'] == 'trace' ? 'trace' : 'rebuild',
      ears: j['ears'] is bool ? j['ears'] as bool : null,
      earMm: d(j['earMm']) ?? 16,
      corners: corners,
      crop: j['crop'] is List ? [for (final v in j['crop'] as List) (v as num).toDouble()] : null,
      features: [for (final f in (j['features'] as List? ?? const [])) Map<String, Object?>.from(f as Map)],
      body: j['body'] as String?,
    );
  }
}

/// One part on the finished panel (`panel.json` `features[]`).
class Feature {
  final String id, kind, src;
  final List<double> mm; // x, y, w, h in millimetres from the top-left
  final Map<String, Object?> props;
  Feature(this.id, this.kind, this.mm, this.src, [Map<String, Object?>? props]) : props = {...?props};

  List<int> px(double scale) {
    final x = (mm[0] * scale).round(), y = (mm[1] * scale).round();
    return [x, y, math.max(1, (mm[2] * scale).round()), math.max(1, (mm[3] * scale).round())];
  }

  Map<String, Object?> toJson(double scale) {
    final out = <String, Object?>{
      'id': id,
      'kind': kind,
      'px': px(scale),
      'mm': [for (final v in mm) double.parse(v.toStringAsFixed(1))],
      'src': src
    };
    for (final e in props.entries) {
      if (!const {'id', 'kind', 'mm', 'src', 'px'}.contains(e.key)) out[e.key] = e.value;
    }
    if (kind == 'led') {
      final set = ledColours['${props['color'] ?? 'green'}'] ?? ledColours['green']!;
      out['off'] = hex(set[0]);
      out['on'] = hex(set[1]);
    }
    return out;
  }
}

/// The source image as floating RGBA, sampled into panel space.
class _Source {
  final int w, h;
  final Float32List rgba;
  _Source(this.w, this.h, this.rgba);

  static _Source decode(List<int> bytes) {
    final im = img.decodeImage(Uint8List.fromList(bytes));
    if (im == null) throw const FormatException('not an image this build can read (PNG, JPEG, GIF, BMP, WebP, TIFF)');
    final c = im.convert(numChannels: 4);
    final b = c.getBytes(order: img.ChannelOrder.rgba);
    final f = Float32List(b.length);
    for (var i = 0; i < b.length; i++) {
      f[i] = b[i].toDouble();
    }
    return _Source(c.width, c.height, f);
  }

  List<double> bilinear(double x, double y) {
    x = x.clamp(0, w - 1.001);
    y = y.clamp(0, h - 1.001);
    final x0 = x.floor(), y0 = y.floor();
    final fx = x - x0, fy = y - y0;
    final out = List<double>.filled(4, 0);
    for (var k = 0; k < 4; k++) {
      final a = rgba[(y0 * w + x0) * 4 + k], b = rgba[(y0 * w + x0 + 1) * 4 + k];
      final c = rgba[((y0 + 1) * w + x0) * 4 + k], d = rgba[((y0 + 1) * w + x0 + 1) * 4 + k];
      out[k] = (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy;
    }
    return out;
  }
}

/// Projective map from the unit square (panel u, v in 0..1) to source
/// pixels, and back.
class _Homography {
  final List<double> m; // 3x3 row-major
  _Homography(this.m);

  factory _Homography.fromCorners(List<List<double>> c) {
    // Solve for h such that (u,v) in {(0,0),(1,0),(1,1),(0,1)} -> c[i].
    const uv = [
      [0.0, 0.0],
      [1.0, 0.0],
      [1.0, 1.0],
      [0.0, 1.0]
    ];
    final a = List.generate(8, (_) => List<double>.filled(9, 0));
    for (var i = 0; i < 4; i++) {
      final u = uv[i][0], v = uv[i][1], x = c[i][0], y = c[i][1];
      a[2 * i] = [u, v, 1, 0, 0, 0, -u * x, -v * x, x];
      a[2 * i + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y];
    }
    for (var col = 0; col < 8; col++) {
      var piv = col;
      for (var r = col + 1; r < 8; r++) {
        if (a[r][col].abs() > a[piv][col].abs()) piv = r;
      }
      final t = a[col];
      a[col] = a[piv];
      a[piv] = t;
      final p = a[col][col];
      if (p.abs() < 1e-12) throw const FormatException('corners do not form a quadrilateral');
      for (var k = col; k < 9; k++) {
        a[col][k] /= p;
      }
      for (var r = 0; r < 8; r++) {
        if (r == col) continue;
        final f = a[r][col];
        for (var k = col; k < 9; k++) {
          a[r][k] -= f * a[col][k];
        }
      }
    }
    return _Homography([for (var i = 0; i < 8; i++) a[i][8], 1]);
  }

  (double, double) apply(double u, double v) {
    final z = m[6] * u + m[7] * v + m[8];
    return ((m[0] * u + m[1] * v + m[2]) / z, (m[3] * u + m[4] * v + m[5]) / z);
  }

  _Homography inverse() {
    final a = m;
    final det = a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6]);
    return _Homography([
      (a[4] * a[8] - a[5] * a[7]) / det, (a[2] * a[7] - a[1] * a[8]) / det, (a[1] * a[5] - a[2] * a[4]) / det, //
      (a[5] * a[6] - a[3] * a[8]) / det, (a[0] * a[8] - a[2] * a[6]) / det, (a[2] * a[3] - a[0] * a[5]) / det,
      (a[3] * a[7] - a[4] * a[6]) / det, (a[1] * a[6] - a[0] * a[7]) / det, (a[0] * a[4] - a[1] * a[3]) / det,
    ]);
  }
}

/// A panel image sampled at [k] pixels per panel pixel ("work" grid).
class _Work {
  final int w, h, k;
  final Float32List r, g, b, a;
  _Work(this.w, this.h, this.k)
      : r = Float32List(w * h),
        g = Float32List(w * h),
        b = Float32List(w * h),
        a = Float32List(w * h);
}

_Work _sample(_Source s, _Homography hm, int wPx, int hPx, int k) {
  final out = _Work(wPx * k, hPx * k, k);
  // Supersample so a big photo is averaged, not aliased.
  final a = hm.apply(0, 0), b = hm.apply(1, 0), c = hm.apply(0, 1);
  final ratio = math.max((b.$1 - a.$1).abs() / out.w, (c.$2 - a.$2).abs() / out.h);
  final n = ratio.ceil().clamp(1, 6);
  for (var y = 0; y < out.h; y++) {
    for (var x = 0; x < out.w; x++) {
      var r = 0.0, g = 0.0, b = 0.0, a = 0.0;
      for (var j = 0; j < n; j++) {
        for (var i = 0; i < n; i++) {
          final (sx, sy) = hm.apply((x + (i + 0.5) / n) / out.w, (y + (j + 0.5) / n) / out.h);
          final p = s.bilinear(sx - 0.5, sy - 0.5);
          r += p[0] * p[3];
          g += p[1] * p[3];
          b += p[2] * p[3];
          a += p[3];
        }
      }
      final o = y * out.w + x;
      out.a[o] = a / (n * n);
      if (a > 0) {
        out.r[o] = r / a;
        out.g[o] = g / a;
        out.b[o] = b / a;
      }
    }
  }
  return out;
}

/// Median of each channel over 3x3: removes texture, JPEG noise and print
/// while keeping edges.
void _median(_Work w) {
  for (final ch in [w.r, w.g, w.b]) {
    final src = Float32List.fromList(ch);
    final win = Float32List(9);
    for (var y = 1; y < w.h - 1; y++) {
      for (var x = 1; x < w.w - 1; x++) {
        var n = 0;
        for (var j = -1; j <= 1; j++) {
          for (var i = -1; i <= 1; i++) {
            win[n++] = src[(y + j) * w.w + x + i];
          }
        }
        win.sort();
        ch[y * w.w + x] = win[4];
      }
    }
  }
}

int _rgb(double r, double g, double b) => (r.round().clamp(0, 255) << 16) | (g.round().clamp(0, 255) << 8) | b.round().clamp(0, 255);

/// Flattens the photo to the panel grid: a few colours (k-means in Lab),
/// each snapped to the shared palette, stray pixels removed, lit on top.
(Canvas, Int32List) _stylize(_Work wk, PanelSpec spec) {
  final k = wk.k, wPx = wk.w ~/ k, hPx = wk.h ~/ k;
  final n = wPx * hPx;
  final labs = List<List<double>>.filled(n, const [0, 0, 0]);
  final opaque = List<bool>.filled(n, false);
  for (var y = 0; y < hPx; y++) {
    for (var x = 0; x < wPx; x++) {
      var r = 0.0, g = 0.0, b = 0.0, a = 0.0;
      for (var j = 0; j < k; j++) {
        for (var i = 0; i < k; i++) {
          final o = (y * k + j) * wk.w + x * k + i;
          r += wk.r[o];
          g += wk.g[o];
          b += wk.b[o];
          a += wk.a[o];
        }
      }
      final q = (k * k).toDouble();
      labs[y * wPx + x] = lab(_rgb(r / q, g / q, b / q));
      opaque[y * wPx + x] = a / q >= 128;
    }
  }
  // k-means, seeded at lightness quantiles so a render is repeatable.
  final pts = [
    for (var i = 0; i < n; i++)
      if (opaque[i]) labs[i]
  ];
  final kk = math.min(spec.colours, math.max(1, pts.length));
  final sorted = [...pts]..sort((p, q) => p[0].compareTo(q[0]));
  var centres = [for (var c = 0; c < kk; c++) List<double>.from(sorted[((c + 0.5) * sorted.length / kk).floor()])];
  final assign = List<int>.filled(n, 0);
  for (var it = 0; it < 12; it++) {
    final sum = List.generate(kk, (_) => [0.0, 0.0, 0.0]);
    final cnt = List<int>.filled(kk, 0);
    for (var i = 0; i < n; i++) {
      if (!opaque[i]) continue;
      final p = labs[i];
      var best = 0;
      var bd = double.infinity;
      for (var c = 0; c < kk; c++) {
        final q = centres[c];
        final d = (p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1]) + (p[2] - q[2]) * (p[2] - q[2]);
        if (d < bd) {
          bd = d;
          best = c;
        }
      }
      assign[i] = best;
      cnt[best]++;
      for (var t = 0; t < 3; t++) {
        sum[best][t] += p[t];
      }
    }
    centres = [
      for (var c = 0; c < kk; c++) cnt[c] == 0 ? centres[c] : [for (var t = 0; t < 3; t++) sum[c][t] / cnt[c]]
    ];
  }
  final snapped = [for (final c in centres) nearestLab(c)];
  final cv = Canvas(wPx, hPx);
  final bodyOverride = parseColour(spec.body);
  for (var i = 0; i < n; i++) {
    if (opaque[i]) cv.px[i] = snapped[assign[i]];
  }
  if (bodyOverride != null) {
    // Recolour the most common colour (the chassis) as asked.
    final main = cv.dominant(0, 0, wPx, hPx);
    for (var i = 0; i < n; i++) {
      if (cv.px[i] == main) cv.px[i] = bodyOverride;
    }
  }
  final raw = Int32List.fromList(cv.px);
  // Specks (small print, texture, noise): any patch of one colour smaller
  // than [speck] pixels takes the colour most of its border has. Clean
  // flat areas are what make it read as drawn rather than shrunk.
  final speck = math.max(3, (6 * spec.scale * spec.scale).round());
  for (var pass = 0; pass < 3; pass++) {
    final seen = List<bool>.filled(n, false);
    final stack = <int>[];
    final patch = <int>[];
    for (var s0 = 0; s0 < n; s0++) {
      if (seen[s0] || cv.px[s0] < 0) continue;
      final c = cv.px[s0];
      patch.clear();
      stack.add(s0);
      seen[s0] = true;
      final border = <int, int>{};
      while (stack.isNotEmpty) {
        final i = stack.removeLast();
        patch.add(i);
        final x = i % wPx, y = i ~/ wPx;
        for (final j in [if (x > 0) i - 1, if (x < wPx - 1) i + 1, if (y > 0) i - wPx, if (y < hPx - 1) i + wPx]) {
          final v = cv.px[j];
          if (v == c) {
            if (!seen[j]) {
              seen[j] = true;
              stack.add(j);
            }
          } else if (v >= 0) {
            border[v] = (border[v] ?? 0) + 1;
          }
        }
      }
      if (patch.length < speck && border.isNotEmpty) {
        final to = border.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
        for (final i in patch) {
          cv.px[i] = to;
        }
      }
    }
  }
  if (spec.bevel) {
    for (var x = 0; x < wPx; x++) {
      cv.shade(x, 0, 1);
      cv.shade(x, hPx - 1, -1);
    }
  }
  return (cv, raw);
}

/// Grilles and vents: areas where the flattened photo changes colour at
/// almost every pixel. They become a standard `vent` (slots when the
/// stripes run sideways, vslots when upright, dots otherwise), instead of
/// noise. [taken] boxes (ports, LEDs, declared parts) are left alone.
List<Feature> _findVents(Int32List raw, int wPx, int hPx, PanelSpec spec, List<List<double>> taken) {
  final n = wPx * hPx;
  final busy = Float32List(n), hor = Float32List(n), ver = Float32List(n);
  final skip = List<bool>.filled(n, false);
  for (final t in taken) {
    final x0 = ((t[0] - 1) * spec.scale).floor(), y0 = ((t[1] - 1) * spec.scale).floor();
    final x1 = ((t[0] + t[2] + 1) * spec.scale).ceil(), y1 = ((t[1] + t[3] + 1) * spec.scale).ceil();
    for (var y = math.max(0, y0); y < math.min(hPx, y1); y++) {
      for (var x = math.max(0, x0); x < math.min(wPx, x1); x++) {
        skip[y * wPx + x] = true;
      }
    }
  }
  for (var y = 1; y < hPx - 1; y++) {
    for (var x = 1; x < wPx - 1; x++) {
      final i = y * wPx + x;
      if (skip[i] || raw[i] < 0) continue;
      final v = raw[i - wPx] != raw[i] || raw[i + wPx] != raw[i];
      final h = raw[i - 1] != raw[i] || raw[i + 1] != raw[i];
      if (v) ver[i] = 1; // colour changes going down: sideways stripes
      if (h) hor[i] = 1;
      if (v || h) busy[i] = 1;
    }
  }
  // Density over about 6 x 6 mm.
  final r = math.max(2, (3 * spec.scale).round());
  Float32List box(Float32List a) {
    final o = Float32List(n);
    for (var y = 0; y < hPx; y++) {
      for (var x = 0; x < wPx; x++) {
        var s = 0.0, c = 0;
        for (var j = math.max(0, y - r); j <= math.min(hPx - 1, y + r); j++) {
          for (var i = math.max(0, x - r); i <= math.min(wPx - 1, x + r); i++) {
            s += a[j * wPx + i];
            c++;
          }
        }
        o[y * wPx + x] = s / c;
      }
    }
    return o;
  }

  final d = box(busy);
  final mask = List<bool>.generate(n, (i) => d[i] > 0.5 && !skip[i]);
  final out = <Feature>[];
  for (final c in _components(mask, wPx, hPx)) {
    final wMm = c.w / spec.scale, hMm = c.h / spec.scale;
    // A grille is a part of the face, not the face: big areas, the ears
    // and half-empty shapes are left to the traced chassis.
    final rack = (spec.wMm - rackWidthMm).abs() < 1;
    final xMm = c.x / spec.scale;
    if (wMm < 12 || hMm < 6 || c.count < 0.6 * c.w * c.h) continue;
    if (c.count > 0.25 * n || wMm > 0.6 * spec.wMm) continue;
    if (rack && (xMm < 17 || xMm + wMm > spec.wMm - 17)) continue;
    var hs = 0.0, vs = 0.0;
    for (final i in c.pixels) {
      hs += hor[i];
      vs += ver[i];
    }
    final pattern = vs > hs * 1.6
        ? 'slots'
        : hs > vs * 1.6
            ? 'vslots'
            : 'dots';
    // Body colour: the lighter of the two commonest colours inside.
    final m = <int, int>{};
    for (final i in c.pixels) {
      if (raw[i] >= 0) m[raw[i]] = (m[raw[i]] ?? 0) + 1;
    }
    final top = (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(2).map((e) => e.key).toList();
    final body = top.length < 2 ? top.first : (luma(top[0]) >= luma(top[1]) ? top[0] : top[1]);
    out.add(Feature('vent${out.length + 1}', 'vent', [c.x / spec.scale, c.y / spec.scale, wMm, hMm], 'detected', {'pattern': pattern, 'color': colourName(body)}));
  }
  return out;
}

/// Finds parts in the panel image: lit LEDs (small, bright, saturated)
/// and dark openings sized like RJ45, SFP and USB-A ports. Everything it
/// returns is `src: detected`, a first guess to check and correct in the
/// spec.
List<Feature> _detectParts(_Work wk, PanelSpec spec) {
  final k = wk.k;
  final perMm = spec.scale * k; // work pixels per millimetre
  final n = wk.w * wk.h;
  final hue = Float32List(n), sat = Float32List(n), val = Float32List(n), lum = Float32List(n);
  final lums = <double>[];
  for (var i = 0; i < n; i++) {
    final r = wk.r[i] / 255, g = wk.g[i] / 255, b = wk.b[i] / 255;
    final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
    val[i] = mx;
    sat[i] = mx == 0 ? 0 : (mx - mn) / mx;
    var hh = 0.0;
    if (mx != mn) {
      if (mx == r) {
        hh = 60 * (((g - b) / (mx - mn)) % 6);
      } else if (mx == g) {
        hh = 60 * ((b - r) / (mx - mn) + 2);
      } else {
        hh = 60 * ((r - g) / (mx - mn) + 4);
      }
    }
    hue[i] = (hh + 360) % 360;
    lum[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (wk.a[i] >= 128 && i % 7 == 0) lums.add(lum[i]);
  }
  lums.sort();
  final bodyLum = lums.isEmpty ? 0.0 : lums[lums.length ~/ 2];
  final out = <Feature>[];
  final rack = (spec.wMm - rackWidthMm).abs() < 1;
  bool inEar(double xMm, double wMm) => rack && (xMm < 17 || xMm + wMm > spec.wMm - 17);

  // Lit LEDs.
  final ledMask = List<bool>.generate(n, (i) => wk.a[i] >= 128 && sat[i] > 0.45 && val[i] > 0.55);
  var nLed = 0;
  for (final c in _components(ledMask, wk.w, wk.h)) {
    final wMm = c.w / perMm, hMm = c.h / perMm;
    if (wMm < 0.7 || hMm < 0.7 || wMm > 6 || hMm > 6 || c.count < 0.35 * c.w * c.h) continue;
    var hs = 0.0, hc = 0.0, ss = 0.0;
    for (final i in c.pixels) {
      hs += math.sin(hue[i] * math.pi / 180);
      hc += math.cos(hue[i] * math.pi / 180);
      ss += sat[i];
    }
    final hDeg = (math.atan2(hs, hc) * 180 / math.pi + 360) % 360;
    final colour = ss / c.count < 0.2
        ? 'white'
        : hDeg < 15 || hDeg >= 340
            ? 'red'
            : hDeg < 35
                ? 'orange'
                : hDeg < 70
                    ? 'amber'
                    : hDeg < 170
                        ? 'green'
                        : hDeg < 195
                            ? 'cyan'
                            : hDeg < 255
                                ? 'blue'
                                : 'violet';
    final size = math.max(wMm, hMm).roundToDouble().clamp(2.0, 4.0);
    final cx = (c.x + c.w / 2) / perMm, cy = (c.y + c.h / 2) / perMm;
    out.add(Feature('led${++nLed}', 'led', [cx - size / 2, cy - size / 2, size, size], 'detected', {'color': colour, 'state': 'on'}));
  }

  // Dark openings, only on a chassis light enough to tell them apart.
  if (bodyLum > 0.3) {
    final dark = List<bool>.generate(n, (i) => wk.a[i] >= 128 && lum[i] < math.min(0.2, bodyLum * 0.35));
    final counts = <String, int>{};
    for (final c in _components(dark, wk.w, wk.h)) {
      final xMm = c.x / perMm, yMm = c.y / perMm, wMm = c.w / perMm, hMm = c.h / perMm;
      if (inEar(xMm, wMm)) continue;
      final fill = c.count / (c.w * c.h);
      String? kind;
      final aspect = wMm / hMm;
      if (wMm >= 9 && wMm <= 17 && hMm >= 6.5 && hMm <= 13.5 && fill > 0.55) {
        kind = aspect > 1.45 ? 'sfp' : 'rj45';
      } else if (wMm >= 10 && wMm <= 16 && hMm >= 3.5 && hMm < 6.5 && fill > 0.6) {
        kind = 'usb-a';
      } else if (wMm * hMm >= 30 && wMm < 80 && hMm < spec.hMm * 0.8 && fill > 0.8) {
        kind = 'opening';
      }
      if (kind == null) continue;
      final props = <String, Object?>{};
      if (kind == 'rj45') {
        // The latch notch is the narrower end.
        int rowFill(int row) {
          var f = 0;
          for (final i in c.pixels) {
            if (i ~/ wk.w == row) f++;
          }
          return f;
        }

        final top = rowFill(c.y + (c.h * 0.1).floor()), bottom = rowFill(c.y + c.h - 1 - (c.h * 0.1).floor());
        if (top < bottom * 0.8) props['flip'] = true;
      }
      final id = '${kind == 'rj45' ? 'port' : kind}${counts[kind] = (counts[kind] ?? 0) + 1}';
      out.add(Feature(id, kind, [xMm, yMm, wMm, hMm], 'detected', props));
    }
    // Number ports left to right, top row first within each column pair,
    // the way switches label them.
    final ports = out.where((f) => f.kind == 'rj45').toList()..sort((a, b) => a.mm[0] == b.mm[0] ? a.mm[1].compareTo(b.mm[1]) : a.mm[0].compareTo(b.mm[0]));
    final cols = <List<Feature>>[];
    for (final p in ports) {
      if (cols.isNotEmpty && (cols.last.first.mm[0] - p.mm[0]).abs() < p.mm[2] * 0.5) {
        cols.last.add(p);
      } else {
        cols.add([p]);
      }
    }
    var no = 0;
    final renamed = <Feature>[];
    for (final col in cols) {
      col.sort((a, b) => a.mm[1].compareTo(b.mm[1]));
      for (final p in col) {
        no++;
        renamed.add(Feature('port$no', 'rj45', p.mm, 'detected', {...p.props, 'label': '$no'}));
      }
    }
    // Ports in one row face the same way: the row's majority wins.
    final rows = <int, List<Feature>>{};
    for (final p in renamed) {
      rows.putIfAbsent((p.mm[1] / 4).round(), () => []).add(p);
    }
    for (final row in rows.values) {
      final flipped = row.where((p) => p.props['flip'] == true).length * 2 > row.length;
      for (final p in row) {
        if (flipped) {
          p.props['flip'] = true;
        } else {
          p.props.remove('flip');
        }
      }
    }
    out.removeWhere((f) => f.kind == 'rj45');
    out.addAll(renamed);
  }
  return out;
}

class _Comp {
  int x = 1 << 30, y = 1 << 30, x1 = -1, y1 = -1, count = 0;
  final pixels = <int>[];
  int get w => x1 - x + 1;
  int get h => y1 - y + 1;
}

List<_Comp> _components(List<bool> mask, int w, int h) {
  final seen = List<bool>.filled(mask.length, false);
  final out = <_Comp>[];
  final stack = <int>[];
  for (var s = 0; s < mask.length; s++) {
    if (!mask[s] || seen[s]) continue;
    final c = _Comp();
    stack.add(s);
    seen[s] = true;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      final x = i % w, y = i ~/ w;
      c.pixels.add(i);
      c.count++;
      c.x = math.min(c.x, x);
      c.y = math.min(c.y, y);
      c.x1 = math.max(c.x1, x);
      c.y1 = math.max(c.y1, y);
      for (final j in [if (x > 0) i - 1, if (x < w - 1) i + 1, if (y > 0) i - w, if (y < h - 1) i + w]) {
        if (mask[j] && !seen[j]) {
          seen[j] = true;
          stack.add(j);
        }
      }
    }
    if (c.count < 1500000) out.add(c);
  }
  return out;
}

const _backgrounds = {'plate', 'recess'};

double _overlap(List<double> a, List<double> b) {
  final x = math.max(0.0, math.min(a[0] + a[2], b[0] + b[2]) - math.max(a[0], b[0]));
  final y = math.max(0.0, math.min(a[1] + a[3], b[1] + b[3]) - math.max(a[1], b[1]));
  final small = math.min(a[2] * a[3], b[2] * b[3]);
  return small <= 0 ? 0 : x * y / small;
}

/// A rendered panel.
class Panel {
  final PanelSpec spec;
  final Canvas canvas;
  final List<Feature> features;
  Panel(this.spec, this.canvas, this.features);

  Map<String, Object?> toJson() => {
        'v': 1,
        'id': spec.id,
        if (spec.name != null) 'name': spec.name,
        if (spec.kind != null) 'kind': spec.kind,
        'scale': spec.scale,
        'sizeMm': [spec.wMm, double.parse(spec.hMm.toStringAsFixed(2))],
        'sizePx': [canvas.w, canvas.h],
        'images': {'panel': 'panel.png', 'preview': 'preview.png', 'previewScale': 4},
        if (spec.image != null) 'source': {'image': spec.image, if (spec.license != null) 'license': spec.license},
        'palette': 'monitor-panel-1',
        'features': [for (final f in features) f.toJson(spec.scale)],
      };
}

/// Renders a panel from image bytes and a spec.
Panel renderPanel(List<int> imageBytes, PanelSpec spec) {
  final src = _Source.decode(imageBytes);
  final corners = spec.corners ??
      (spec.crop != null
          ? [
              [spec.crop![0], spec.crop![1]],
              [spec.crop![0] + spec.crop![2], spec.crop![1]],
              [spec.crop![0] + spec.crop![2], spec.crop![1] + spec.crop![3]],
              [spec.crop![0], spec.crop![1] + spec.crop![3]],
            ]
          : [
              [0.0, 0.0],
              [src.w.toDouble(), 0.0],
              [src.w.toDouble(), src.h.toDouble()],
              [0.0, src.h.toDouble()],
            ]);
  final hm = _Homography.fromCorners(corners);
  final inv = hm.inverse();
  const k = 3;
  final wk = _sample(src, hm, spec.wPx, spec.hPx, k);
  final found = spec.detect ? _detectParts(wk, spec) : <Feature>[];
  final photo = _Work(wk.w, wk.h, k);
  photo.r.setAll(0, wk.r);
  photo.g.setAll(0, wk.g);
  photo.b.setAll(0, wk.b);
  photo.a.setAll(0, wk.a);
  _median(wk);
  _median(wk);
  final (cv, raw) = _stylize(wk, spec);

  // Declared parts: `mm: [x, y, w, h]`, or `src: [x, y, w, h]` in source
  // image pixels. `repeat: {n, dx, dy}` places a row of the same part.
  final declared = <Feature>[];
  for (final f in spec.features) {
    List<double>? mm;
    if (f['mm'] is List) mm = [for (final v in f['mm'] as List) (v as num).toDouble()];
    if (f['src'] is List) {
      final s = [for (final v in f['src'] as List) (v as num).toDouble()];
      final pts = [inv.apply(s[0], s[1]), inv.apply(s[0] + s[2], s[1]), inv.apply(s[0], s[1] + s[3]), inv.apply(s[0] + s[2], s[1] + s[3])];
      final us = pts.map((p) => p.$1 * spec.wMm), vs = pts.map((p) => p.$2 * spec.hMm);
      mm = [us.reduce(math.min), vs.reduce(math.min), us.reduce(math.max) - us.reduce(math.min), vs.reduce(math.max) - vs.reduce(math.min)];
    }
    if (mm == null) continue;
    final rep = f['repeat'] is Map ? f['repeat'] as Map : null;
    final count = (rep?['n'] as num?)?.toInt() ?? 1;
    final scaleBy = f['src'] is List ? spec.wMm / (corners[1][0] - corners[0][0]) : 1.0;
    for (var i = 0; i < count; i++) {
      final dx = ((rep?['dx'] as num?) ?? 0) * scaleBy * i, dy = ((rep?['dy'] as num?) ?? 0) * scaleBy * i;
      final id = count == 1 ? '${f['id'] ?? '${f['kind']}${declared.length + 1}'}' : '${f['id'] ?? f['kind']}${i + ((rep?['from'] as num?)?.toInt() ?? 1)}';
      final props = {...f}..remove('repeat');
      if (count > 1 && f['label'] is String && (f['label'] as String).contains('#')) {
        props['label'] = (f['label'] as String).replaceAll('#', '${i + ((rep?['from'] as num?)?.toInt() ?? 1)}');
      }
      declared.add(Feature(id, '${f['kind'] ?? 'opening'}', [mm[0] + dx, mm[1] + dy, mm[2], mm[3]], 'declared', props));
    }
  }
  final features = [
    ...declared,
    for (final d in found)
      // A declared part replaces what was found in its place; plates and
      // recesses are backgrounds and keep what sits on them.
      if (!declared.any((f) => !_backgrounds.contains(f.kind) && _overlap(f.mm, d.mm) > 0.3)) d,
  ];
  if (spec.detect) {
    final more = _findComponents(wk, spec, features);
    // Coloured lettering on a button or screen is not a row of LEDs.
    features.removeWhere((f) => f.src == 'detected' && f.kind == 'led' && more.any((m) => m.kind != 'logo' && _overlap(m.mm, f.mm) > 0.6));
    features.addAll(more);
    // Grilles first: traced lettering and blobs found in a busy grille are
    // the grille, not parts of their own.
    final vents = _findVents(raw, cv.w, cv.h, spec, [
      for (final f in features)
        if (f.src != 'detected' || !const {'logo', 'plate', 'recess'}.contains(f.kind)) f.mm
    ]);
    bool vgaLike(Feature g) {
      final big = math.max(g.mm[2], g.mm[3]), small = math.min(g.mm[2], g.mm[3]);
      final cells = g.props['cells'] is int ? g.props['cells'] as int : 0;
      return cells >= 10 && cells <= 20 && big >= 10 && big <= 18 && small >= 4 && small <= 9;
    }

    final grilles = [
      for (final g in _findGrilles(photo, spec))
        if (vgaLike(g) || !features.any((f) => !_backgrounds.contains(f.kind) && f.kind != 'logo' && f.kind != 'led' && _overlap(f.mm, g.mm) > 0.5)) g
    ];
    // A D-sub's thumbscrews are not jacks.
    features.removeWhere((f) => f.src == 'detected' && const {'trs', 'bnc', 'rca', 'knob'}.contains(f.kind) && grilles.any((g) => vgaLike(g) && (f.mm[1] + f.mm[3] / 2 - g.mm[1] - g.mm[3] / 2).abs() < 16 && (f.mm[0] + f.mm[2] / 2 - g.mm[0] - g.mm[2] / 2).abs() < 16));
    // A D-sub's pins look like a little grille: three rows in a VGA-sized box.
    for (var i = 0; i < grilles.length; i++) {
      final g = grilles[i];
      if (vgaLike(g)) {
        features.add(Feature('vga${i + 1}', 'vga', g.mm, 'detected', {if (g.mm[3] > g.mm[2]) 'upright': true}));
        grilles.removeAt(i--);
      }
    }
    final newVents = [
      for (final v in [...vents, for (final g in grilles) if (!vents.any((v) => _overlap(v.mm, g.mm) > 0.3)) g])
        if (!declared.any((f) => f.kind == 'vent' && _overlap(f.mm, v.mm) > 0.3)) v
    ];
    features.removeWhere((f) => f.src == 'detected' && const {'logo', 'button'}.contains(f.kind) && newVents.any((v) => _overlap(v.mm, f.mm) > 0.5));
    features.addAll(newVents);
    // A row of equal grilles at a steady pitch is a row of drive bays.
    final bays = _baysFromGrilles(photo, spec, features);
    if (bays.isNotEmpty) {
      features.removeWhere((f) => f.src == 'detected' && !const {'ear', 'hole'}.contains(f.kind) && bays.any((b) => _overlap(b.mm, f.mm) > 0.6));
      features.addAll(bays);
    }
  }
  var base = cv;
  if (spec.mode == 'rebuild') {
    // The chassis from parts: body colour, then the big flat areas the
    // photo shows (bezels, port blocks, module blanks) as plates and
    // recesses, then ears with their holes.
    final body = cv.dominant(0, 0, cv.w, cv.h);
    base = Canvas(cv.w, cv.h);
    for (var i = 0; i < cv.px.length; i++) {
      if (cv.px[i] >= 0) base.px[i] = body;
    }
    if (spec.bevel) {
      for (var x = 0; x < base.w; x++) {
        base.shade(x, 0, 1);
        base.shade(x, base.h - 1, -1);
      }
    }
    final structure = _structure(cv, body, spec);
    // An area that is really a part (a port's opening, a grille, a screen)
    // is that part, not a plate.
    features.addAll([
      for (final f in structure)
        if (!features.any((d) => (_backgrounds.contains(d.kind) ? _overlap(d.mm, f.mm) > 0.6 : _overlap(d.mm, f.mm) > 0.25))) f
    ]);
  }
  if (spec.ears ?? (spec.detect && (spec.wMm - rackWidthMm).abs() < 1)) {
    features.addAll([
      for (final e in _ears(cv, spec, forced: spec.ears == true))
        if (!declared.any((d) => !_backgrounds.contains(d.kind) && _overlap(d.mm, e.mm) > 0.2)) e
    ]);
  }
  // Every port, hole and connector of a kind is the same sprite at the
  // same size: what was found or declared gives its centre and its kind.
  for (var i = 0; i < features.length; i++) {
    features[i] = _standardise(features[i], spec.scale);
  }
  // Logos are taken from the image itself (their real lettering), in two
  // colours; `font: true` letters them in the pixel font instead.
  for (final f in features) {
    if (f.kind == 'logo' && f.props['font'] != true) f.props['mask'] = _logoMask(photo, f, spec);
    if (f.kind == 'screen' && f.props['trace'] == true) f.props['mask'] = _traceColour(photo, f, spec);
  }
  // Big things first so small ones (LEDs on a bay) draw on top.
  final cvOut = base;
  // Backgrounds (ears, plates, recesses) under everything else.
  int layer(Feature f) => const {'ear', 'plate', 'recess'}.contains(f.kind) ? 0 : 1;
  final order = [...features]..sort((a, b) => layer(a) != layer(b) ? layer(a) - layer(b) : (b.mm[2] * b.mm[3]).compareTo(a.mm[2] * a.mm[3]));
  for (final f in order) {
    final p = f.px(spec.scale);
    drawPart(cvOut, Part(f.kind, p[0], p[1], p[2], p[3], f.props));
  }
  for (final f in features) {
    f.props.remove('mask');
  }
  return Panel(spec, cvOut, features);
}

/// PNG of a canvas, transparent where nothing was drawn.
List<int> encodeCanvas(Canvas cv) {
  final im = img.Image(width: cv.w, height: cv.h, numChannels: 4);
  for (var y = 0; y < cv.h; y++) {
    for (var x = 0; x < cv.w; x++) {
      final c = cv.px[y * cv.w + x];
      if (c < 0) {
        im.setPixelRgba(x, y, 0, 0, 0, 0);
      } else {
        im.setPixelRgba(x, y, (c >> 16) & 255, (c >> 8) & 255, c & 255, 255);
      }
    }
  }
  return img.encodePng(im);
}

/// Writes `panel.png`, `preview.png` and `panel.json` into [dir]
/// (atomically: temp file, then rename).
void writePanel(Panel p, String dir) {
  Directory(dir).createSync(recursive: true);
  void put(String name, List<int> bytes) {
    final t = File('$dir/$name.tmp')..writeAsBytesSync(bytes, flush: true);
    t.renameSync('$dir/$name');
  }

  put('panel.png', encodeCanvas(p.canvas));
  put('preview.png', encodeCanvas(p.canvas.scaled(4)));
  put('panel.json', utf8.encode(const JsonEncoder.withIndent('  ').convert(p.toJson())));
}

/// Reads a spec file and renders it into [outDir]; the image path in the
/// spec is relative to the spec's folder.
Panel renderSpecFile(String specPath, String outDir) {
  final f = File(specPath);
  final spec = PanelSpec.fromJson(Map<String, Object?>.from(jsonDecode(f.readAsStringSync()) as Map));
  if (spec.image == null) throw FormatException('$specPath names no image');
  final imgFile = File(spec.image!.startsWith('/') ? spec.image! : '${f.parent.path}/${spec.image}');
  final p = renderPanel(imgFile.readAsBytesSync(), spec);
  writePanel(p, outDir);
  return p;
}

/// Standard sizes in millimetres (landscape), so every RJ45 or VGA port is
/// the same sprite on every panel. Parts not listed keep their box.
const standardMm = <String, (double, double)>{
  'rj45': (12, 10),
  'sfp': (14, 9),
  'usb-a': (13, 5),
  'usb-c': (9, 3),
  'vga': (17, 8),
  'serial': (17, 8),
  'hdmi': (15, 5),
  'hole': (9, 5),
  'screw': (5, 5),
  'trs': (9, 9),
  'xlr': (22, 22),
  'combo': (24, 24),
  'bnc': (10, 10),
  'rca': (9, 9),
  'din5': (16, 16),
  'toslink': (9, 9),
  'dc': (10, 11),
  'iec': (25, 18),
};

Feature _standardise(Feature f, double scale) {
  final size = standardMm[f.kind];
  if (size == null || f.props['keepSize'] == true) return f;
  final upright = f.props['upright'] == true || f.mm[3] > f.mm[2] * 1.3;
  var (w, h) = size;
  if (upright) (w, h) = (h, w);
  // Snap the centre to the pixel grid so equal parts are pixel-identical.
  final cx = ((f.mm[0] + f.mm[2] / 2) * scale - w * scale / 2).roundToDouble() / scale;
  final cy = ((f.mm[1] + f.mm[3] / 2) * scale - h * scale / 2).roundToDouble() / scale;
  return Feature(f.id, f.kind, [cx, cy, w, h], f.src, {...f.props, if (upright) 'upright': true, if (f.src == 'detected') 'seenMm': [double.parse(f.mm[2].toStringAsFixed(1)), double.parse(f.mm[3].toStringAsFixed(1))]});
}

/// Big flat areas of one colour that are roughly rectangular become
/// plates (lighter than the body) or recesses (darker). Small detail is
/// left to the parts.
List<Feature> _structure(Canvas cv, int body, PanelSpec spec) {
  final n = cv.w * cv.h;
  final seen = List<bool>.filled(n, false);
  final out = <Feature>[];
  final minArea = 50 * spec.scale * spec.scale;
  for (var s0 = 0; s0 < n; s0++) {
    final c = cv.px[s0];
    if (seen[s0] || c < 0) continue;
    final stack = [s0];
    seen[s0] = true;
    var x0 = cv.w, y0 = cv.h, x1 = -1, y1 = -1, count = 0;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      final x = i % cv.w, y = i ~/ cv.w;
      count++;
      x0 = math.min(x0, x);
      y0 = math.min(y0, y);
      x1 = math.max(x1, x);
      y1 = math.max(y1, y);
      for (final j in [if (x > 0) i - 1, if (x < cv.w - 1) i + 1, if (y > 0) i - cv.w, if (y < cv.h - 1) i + cv.w]) {
        if (!seen[j] && cv.px[j] == c) {
          seen[j] = true;
          stack.add(j);
        }
      }
    }
    if (c == body) continue;
    final bw = x1 - x0 + 1, bh = y1 - y0 + 1;
    if (count < minArea || bw < 4 || bh < 3 || bw * bh > 0.9 * n) continue;
    if (count < 0.55 * bw * bh) continue;
    final kind = luma(c) < luma(body) ? 'recess' : 'plate';
    out.add(Feature('area${out.length + 1}', kind, [x0 / spec.scale, y0 / spec.scale, bw / spec.scale, bh / spec.scale], 'detected', {'color': colourName(c)}));
  }
  return out;
}

/// Rack ears: a plate at each end and the mounting holes seen in them,
/// each drawn as the standard hole.
List<Feature> _ears(Canvas cv, PanelSpec spec, {bool forced = false}) {
  final earPx = (spec.earMm * spec.scale).round();
  final out = <Feature>[];
  for (final left in [true, false]) {
    final x0 = left ? 0 : cv.w - earPx;
    final ear = cv.dominant(x0, 0, earPx, cv.h);
    final mask = List<bool>.generate(earPx * cv.h, (i) {
      final c = cv.px[(i ~/ earPx) * cv.w + x0 + i % earPx];
      return c < 0 || (luma(c) - luma(ear)).abs() > 0.12;
    });
    final holes = <Feature>[];
    for (final c in _components(mask, earPx, cv.h)) {
      final wMm = c.w / spec.scale, hMm = c.h / spec.scale;
      if (wMm < 3 || hMm < 2 || wMm > 14 || hMm > 10) continue;
      final cx = (x0 + c.x + c.w / 2) / spec.scale, cy = (c.y + c.h / 2) / spec.scale;
      // Rack holes sit 6.35 mm from each unit's edge: never in the middle
      // third of a unit, where a logo on a narrow ear would be.
      final inUnit = (cy % unitMm) / unitMm;
      if (inUnit > 0.33 && inUnit < 0.67) continue;
      const kind = 'hole'; // one standard mounting hole everywhere
      holes.add(Feature('${left ? 'left' : 'right'}-hole${holes.length + 1}', kind, [cx - wMm / 2, cy - hMm / 2, wMm, hMm], 'detected'));
    }
    if (holes.isEmpty && !forced) continue;
    out.add(Feature('${left ? 'left' : 'right'}-ear', 'ear', [x0 / spec.scale, 0, earPx / spec.scale, spec.hMm], 'detected', {'color': colourName(ear), 'side': left ? 'left' : 'right'}));
    out.addAll(holes);
  }
  return out;
}

/// The logo's own shape from the photo, in two colours: each pixel of the
/// box is ink or not (whichever of two lightness groups is further from
/// what surrounds the box). Returns a flat list, -1 where not ink.
List<int> _logoMask(_Work photo, Feature f, PanelSpec spec) {
  final p = f.px(spec.scale);
  final k = photo.k;
  final lums = <double>[];
  final cols = <List<double>>[];
  for (var y = p[1]; y < p[1] + p[3]; y++) {
    for (var x = p[0]; x < p[0] + p[2]; x++) {
      var r = 0.0, g = 0.0, b = 0.0, a = 0.0;
      for (var j = 0; j < k; j++) {
        for (var i = 0; i < k; i++) {
          final xx = (x * k + i).clamp(0, photo.w - 1), yy = (y * k + j).clamp(0, photo.h - 1);
          final o = yy * photo.w + xx;
          r += photo.r[o];
          g += photo.g[o];
          b += photo.b[o];
          a += photo.a[o];
        }
      }
      final q = (k * k).toDouble();
      cols.add([r / q, g / q, b / q, a / q]);
      lums.add(0.2126 * r / q + 0.7152 * g / q + 0.0722 * b / q);
    }
  }
  // Surroundings: the ring just outside the box.
  var ring = 0.0, rn = 0;
  for (var x = p[0] - 1; x <= p[0] + p[2]; x++) {
    for (final y in [p[1] - 1, p[1] + p[3]]) {
      final xx = (x * k).clamp(0, photo.w - 1), yy = (y * k).clamp(0, photo.h - 1);
      final o = yy * photo.w + xx;
      ring += 0.2126 * photo.r[o] + 0.7152 * photo.g[o] + 0.0722 * photo.b[o];
      rn++;
    }
  }
  ring /= math.max(1, rn);
  // Two lightness groups (1-D k-means).
  var lo = lums.reduce(math.min), hi = lums.reduce(math.max);
  for (var it = 0; it < 10; it++) {
    final mid = (lo + hi) / 2;
    final a = lums.where((v) => v < mid), b = lums.where((v) => v >= mid);
    if (a.isEmpty || b.isEmpty) break;
    lo = a.reduce((x, y) => x + y) / a.length;
    hi = b.reduce((x, y) => x + y) / b.length;
  }
  final mid = (lo + hi) / 2;
  final inkIsLight = (hi - ring).abs() > (lo - ring).abs();
  bool ink(int i) => cols[i][3] >= 128 && (inkIsLight ? lums[i] >= mid : lums[i] < mid);
  var r = 0.0, g = 0.0, b = 0.0, nInk = 0;
  for (var i = 0; i < lums.length; i++) {
    if (ink(i)) {
      r += cols[i][0];
      g += cols[i][1];
      b += cols[i][2];
      nInk++;
    }
  }
  final colour = parseColour(f.props['color']) ?? (nInk == 0 ? 0xc3c9cf : nearest(_rgb(r / nInk, g / nInk, b / nInk)));
  final out = [for (var i = 0; i < lums.length; i++) ink(i) ? colour : -1];
  // Lone pixels are noise, not lettering.
  final w = p[2], h = p[3];
  final copy = [...out];
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (copy[y * w + x] < 0) continue;
      var nb = 0;
      for (final (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)]) {
        final xx = x + dx, yy = y + dy;
        if (xx >= 0 && yy >= 0 && xx < w && yy < h && copy[yy * w + xx] >= 0) nb++;
      }
      if (nb == 0) out[y * w + x] = -1;
    }
  }
  return out;
}

/// A screen's picture taken from the image: each pixel the nearest palette
/// colour of the photo's average there.
List<int> _traceColour(_Work photo, Feature f, PanelSpec spec) {
  final p = f.px(spec.scale);
  final k = photo.k;
  final out = <int>[];
  for (var y = p[1]; y < p[1] + p[3]; y++) {
    for (var x = p[0]; x < p[0] + p[2]; x++) {
      var r = 0.0, g = 0.0, b = 0.0;
      for (var j = 0; j < k; j++) {
        for (var i = 0; i < k; i++) {
          final o = (y * k + j).clamp(0, photo.h - 1) * photo.w + (x * k + i).clamp(0, photo.w - 1);
          r += photo.r[o];
          g += photo.g[o];
          b += photo.b[o];
        }
      }
      final q = (k * k).toDouble();
      out.add(nearest(_rgb(r / q, g / q, b / q)));
    }
  }
  return out;
}

/// Finds components on any chassis, light or dark, by what they look like
/// against the body: round metal caps are knobs, round dark sockets are
/// 1/4 in or combo jacks, small raised rectangles are buttons, big colourful
/// rectangles are screens, and the printed lettering left over is traced as
/// it is. Nothing here needs a spec; a spec only corrects it.
List<Feature> _findComponents(_Work wk, PanelSpec spec, List<Feature> taken) {
  final perMm = spec.scale * wk.k;
  final w = wk.w, h = wk.h, n = w * h;
  final lum = Float32List(n), sat = Float32List(n), val = Float32List(n);
  final lums = <double>[], sats = <double>[];
  for (var i = 0; i < n; i++) {
    final r = wk.r[i] / 255, g = wk.g[i] / 255, b = wk.b[i] / 255;
    final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
    val[i] = mx;
    sat[i] = mx < 0.05 ? 0 : (mx - mn) / mx;
    lum[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (wk.a[i] >= 128 && i % 5 == 0) {
      lums.add(lum[i]);
      sats.add(sat[i]);
    }
  }
  if (lums.isEmpty) return const [];
  lums.sort();
  sats.sort();
  final bodyLum = lums[lums.length ~/ 2], bodySat = sats[sats.length ~/ 2];
  final rack = (spec.wMm - rackWidthMm).abs() < 1;
  final fg = List<bool>.generate(n, (i) {
    if (wk.a[i] < 128) return false;
    return (lum[i] - bodyLum).abs() > 0.09 || (sat[i] - bodySat > 0.3 && val[i] > 0.2);
  });
  // Morphology on summed-area tables: a box filter says how much of a
  // window is set.
  Int32List table(List<bool> m) {
    final t = Int32List((w + 1) * (h + 1));
    for (var y = 0; y < h; y++) {
      var row = 0;
      for (var x = 0; x < w; x++) {
        if (m[y * w + x]) row++;
        t[(y + 1) * (w + 1) + x + 1] = t[y * (w + 1) + x + 1] + row;
      }
    }
    return t;
  }

  int count(Int32List t, int x, int y, int r) {
    final x0 = math.max(0, x - r), y0 = math.max(0, y - r), x1 = math.min(w, x + r + 1), y1 = math.min(h, y + r + 1);
    return t[y1 * (w + 1) + x1] - t[y0 * (w + 1) + x1] - t[y1 * (w + 1) + x0] + t[y0 * (w + 1) + x0];
  }

  List<bool> dilate(List<bool> m, int r) {
    final t = table(m);
    return List<bool>.generate(n, (i) => count(t, i % w, i ~/ w, r) > 0);
  }

  List<bool> erode(List<bool> m, int r) {
    final t = table(m);
    return List<bool>.generate(n, (i) {
      final x = i % w, y = i ~/ w;
      if (x < r || y < r || x >= w - r || y >= h - r) return false;
      return count(t, x, y, r) == (2 * r + 1) * (2 * r + 1);
    });
  }

  // Outlines: a raised part's lit top edge can match the body's lightness,
  // but its edge still shows as a change in lightness.
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      if ((lum[i + 1] - lum[i - 1]).abs() + (lum[i + w] - lum[i - w]).abs() > 0.1) fg[i] = true;
    }
  }
  // Closing: nicks in a rim and seams inside a part (the lines of an XLR
  // insert) are bridged.
  final rc = math.max(1, (0.35 * perMm).round());
  final solid = erode(dilate(fg, rc), rc);
  for (var i = 0; i < n; i++) {
    if (fg[i]) solid[i] = true;
  }
  // Closed outlines are solid parts: a button's rim, a socket's ring, a
  // screen's bezel. Holes up to a part's size are filled in.
  // Only a hole inside a part: every outline around it belongs to a
  // part-sized shape, not to the chassis edge or a frame round everything.
  final label = Int32List(n)..fillRange(0, n, -1);
  final shapes = _components(solid, w, h);
  for (var k = 0; k < shapes.length; k++) {
    for (final i in shapes[k].pixels) {
      label[i] = k;
    }
  }
  bool partSized(_Comp c) => c.w <= 0.3 * w && c.h <= 0.95 * h;
  final holes = _components(List<bool>.generate(n, (i) => !solid[i] && wk.a[i] >= 128), w, h);
  for (final c in holes) {
    if (c.x == 0 || c.y == 0 || c.x1 == w - 1 || c.y1 == h - 1) continue;
    if (c.w > 0.3 * w || c.h > 0.85 * h) continue;
    var ok = true;
    for (final i in c.pixels) {
      final x = i % w;
      for (final j in [if (x > 0) i - 1, if (x < w - 1) i + 1, if (i >= w) i - w, if (i + w < n) i + w]) {
        final l = label[j];
        if (l >= 0 && !partSized(shapes[l])) {
          ok = false;
          break;
        }
      }
      if (!ok) break;
    }
    if (!ok) continue;
    for (final i in c.pixels) {
      solid[i] = true;
    }
  }
  // Opening: strokes thinner than about 1.6 mm (print, edges) go, solid
  // shapes stay; each survivor is grown back by the same amount.
  final re = math.max(1, (0.8 * perMm).round());
  final core = erode(solid, re);
  // Distance to the nearest non-part pixel (chamfer 3-4), for the biggest
  // circle that fits in a part.
  final dist = Int32List(n);
  for (var i = 0; i < n; i++) {
    dist[i] = solid[i] ? 1 << 20 : 0;
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (dist[i] == 0) continue;
      var d = dist[i];
      d = math.min(d, x > 0 ? dist[i - 1] + 3 : 3);
      d = math.min(d, y > 0 ? dist[i - w] + 3 : 3);
      d = math.min(d, x > 0 && y > 0 ? dist[i - w - 1] + 4 : 4);
      d = math.min(d, x < w - 1 && y > 0 ? dist[i - w + 1] + 4 : 4);
      dist[i] = d;
    }
  }
  for (var y = h - 1; y >= 0; y--) {
    for (var x = w - 1; x >= 0; x--) {
      final i = y * w + x;
      if (dist[i] == 0) continue;
      var d = dist[i];
      d = math.min(d, x < w - 1 ? dist[i + 1] + 3 : 3);
      d = math.min(d, y < h - 1 ? dist[i + w] + 3 : 3);
      d = math.min(d, x < w - 1 && y < h - 1 ? dist[i + w + 1] + 4 : 4);
      d = math.min(d, x > 0 && y < h - 1 ? dist[i + w - 1] + 4 : 4);
      dist[i] = d;
    }
  }
  final out = <Feature>[];
  final counts = <String, int>{};
  String id(String kind) => '$kind${counts[kind] = (counts[kind] ?? 0) + 1}';
  int rgbAt(Iterable<int> idx) {
    var r = 0.0, g = 0.0, b = 0.0, c = 0;
    for (final i in idx) {
      r += wk.r[i];
      g += wk.g[i];
      b += wk.b[i];
      c++;
    }
    return c == 0 ? 0 : _rgb(r / c, g / c, b / c);
  }

  // A round part, by what its middle, centre and rim look like.
  Feature? roundPart(int bx, int by, double rad) {
    final d = 2 * rad / perMm;
    if (d < 5.5) return null; // LEDs and screws are found elsewhere
    final box = [(bx + 0.5 - rad) / perMm, (by + 0.5 - rad) / perMm, d, d];
    // What the middle of the circle looks like: metal cap or socket.
    final mid = <int>[
      for (var y = (by - rad * 0.6).round(); y <= (by + rad * 0.6).round(); y++)
        for (var x = (bx - rad * 0.6).round(); x <= (bx + rad * 0.6).round(); x++)
          if (x >= 0 && y >= 0 && x < w && y < h && (x - bx) * (x - bx) + (y - by) * (y - by) <= 0.36 * rad * rad) y * w + x
    ];
    final midLum = mid.isEmpty ? bodyLum : mid.map((i) => lum[i]).reduce((a, b) => a + b) / mid.length;
    // The very centre: a socket's hole is dark even inside a metal ring.
    final pin = [
      for (final i in mid)
        if (((i % w) - bx) * ((i % w) - bx) + ((i ~/ w) - by) * ((i ~/ w) - by) <= 0.06 * rad * rad) i
    ];
    final pinLum = pin.isEmpty ? midLum : pin.map((i) => lum[i]).reduce((a, b) => a + b) / pin.length;
    // The ring between centre and rim: gold for RCA.
    final rim = [
      for (var y = (by - rad).round(); y <= (by + rad).round(); y++)
        for (var x = (bx - rad).round(); x <= (bx + rad).round(); x++)
          if (x >= 0 && y >= 0 && x < w && y < h)
            if (((x - bx) * (x - bx) + (y - by) * (y - by)) case final d2 when d2 >= 0.5 * rad * rad && d2 <= 0.85 * rad * rad) y * w + x
    ];
    final rimRgb = rgbAt(rim);
    final rimSat = rim.isEmpty ? 0.0 : rim.map((i) => sat[i]).reduce((a, b) => a + b) / rim.length;
    final rimLum = rim.isEmpty ? 0.0 : rim.map((i) => lum[i]).reduce((a, b) => a + b) / rim.length;
    final rimHue = colourName(nearest(rimRgb));
    final light = midLum > bodyLum + 0.2;
    final socket = pinLum < bodyLum * 0.6 && pinLum < midLum - 0.15;
    final darkBits = mid.where((i) => lum[i] < bodyLum).length / math.max(1, mid.length);
    // How busy the middle is: a knob's cap is one tone, a BNC is shell,
    // dark insulator and pin.
    final midSd = mid.isEmpty ? 0.0 : math.sqrt(mid.map((i) => (lum[i] - midLum) * (lum[i] - midLum)).reduce((a, b) => a + b) / mid.length);
    // Marks on the insert: the pin holes (dark) or pins (bright) of an
    // XLR or MIDI socket, counted: 5 is MIDI, 3 bright is a male XLR.
    var darkMarks = 0, brightMarks = 0;
    {
      final r8 = rad * 0.8;
      final x0 = (bx - r8).floor(), y0 = (by - r8).floor(), side = (2 * r8).ceil() + 1;
      final ins = [
        for (final i in mid) lum[i]
      ]..sort();
      final insert = ins.isEmpty ? midLum : ins[ins.length ~/ 2];
      for (final darkSide in [true, false]) {
        final m = List<bool>.filled(side * side, false);
        for (var j = 0; j < side; j++) {
          for (var i = 0; i < side; i++) {
            final x = x0 + i, y = y0 + j;
            if (x < 0 || y < 0 || x >= w || y >= h) continue;
            if ((x - bx) * (x - bx) + (y - by) * (y - by) > r8 * r8) continue;
            final v = lum[y * w + x];
            m[j * side + i] = darkSide ? v < insert - 0.1 : v > insert + 0.2;
          }
        }
        for (final c in _components(m, side, side)) {
          final cx = x0 + c.x + c.w / 2, cy = y0 + c.y + c.h / 2;
          final dc = math.sqrt((cx - bx) * (cx - bx) + (cy - by) * (cy - by));
          if (c.count < math.pow(0.05 * rad, 2) || c.count > math.pow(0.35 * rad, 2)) continue;
          if (dc < 0.15 * rad || dc > 0.75 * rad) continue;
          if (darkSide) {
            darkMarks++;
          } else {
            brightMarks++;
          }
        }
      }
    }
    final gold = rimSat > 0.15 && (rimHue.startsWith('amber') || rimHue.startsWith('orange') || rimHue.startsWith('warm'));
    final kind = gold && d <= 14
        ? 'rca'
        : (socket || (midLum > bodyLum + 0.1 && midLum < bodyLum + 0.4 && midSd > 0.1 && rimLum > midLum + 0.1)) && d >= 9 && d <= 16
            ? 'bnc'
            // A dark cap with a sheen is a knob too.
            : light || d > 34 || (darkBits < 0.25 && midLum > bodyLum + 0.1)
                ? 'knob'
                // Told apart by their make-up, not their size, so a
                // jack is a jack at any scale: a 1/4 in socket is all
                // hole; MIDI is all hole with pins standing in it (its
                // middle lighter); a combo has a hole in a lighter
                // insert; a male XLR is an insert with pins and no hole.
                : brightMarks == 3 && d >= 12
                    ? 'xlr'
                : darkMarks >= 4 && darkMarks <= 6 && d >= 12
                    ? 'din5'
                : darkBits > 0.75
                    ? (pinLum > midLum + 0.03 ? 'din5' : 'trs')
                    : pinLum < midLum - 0.1 || (pinLum < midLum - 0.04 && pinLum < bodyLum * 0.4)
                        ? 'combo'
                        : 'xlr';
    // An XLR or combo socket is never this small: a ring around a mark.
    if ((kind == 'xlr' || kind == 'combo' || kind == 'din5') && d < 12) return null;
    final props = <String, Object?>{};
    if (kind == 'knob') props['color'] = colourName(nearest(rgbAt(mid)));
    final s = kind == 'knob' ? d : 0.0;
    if (kind == 'xlr') props['gender'] = 'male';
    return Feature(id(kind), kind, kind == 'knob' ? [box[0] + (box[2] - s) / 2, box[1] + (box[3] - s) / 2, s, s] : box, 'detected', props);
  }

  // Screens: a near-black window with lit content in it (meters, text),
  // found as a whole even when it runs into the bezel.
  {
    final black = List<bool>.generate(n, (i) => wk.a[i] >= 128 && val[i] < 0.09);
    // Closed over the lit content, then opened so the thin dark seams
    // and bevels around the window do not join it to everything else.
    final r2 = (2 * perMm).round();
    final win = dilate(erode(erode(dilate(black, re), re), r2), r2);
    for (final c in _components(win, w, h)) {
      final wMm = c.w / perMm, hMm = c.h / perMm;
      if (wMm < 25 || hMm < 12) continue;
      if (hMm > spec.hMm * 0.95 || wMm > spec.wMm * 0.6) continue;
      var lit = 0, blk = 0;
      for (var y = c.y; y <= c.y1; y++) {
        for (var x = c.x; x <= c.x1; x++) {
          final i = y * w + x;
          if (val[i] > 0.45) lit++;
          if (val[i] < 0.09) blk++;
        }
      }
      final area = c.w * c.h;
      if (blk < 0.35 * area || lit < 0.06 * area || c.count < 0.45 * area) continue;
      final box = [c.x / perMm, c.y / perMm, wMm, hMm];
      if (taken.any((t) => !_backgrounds.contains(t.kind) && t.kind != 'led' && _overlap(t.mm, box) > 0.3)) continue;
      // One screen seen in pieces (a reflection across it) is one screen.
      final prev = out.where((f) => f.kind == 'screen').where((f) {
        final ox = math.min(f.mm[0] + f.mm[2], box[0] + box[2]) - math.max(f.mm[0], box[0]);
        final gap = math.max(f.mm[1], box[1]) - math.min(f.mm[1] + f.mm[3], box[1] + box[3]);
        return ox > 0.7 * math.min(f.mm[2], box[2]) && gap < 4;
      }).firstOrNull;
      if (prev != null) {
        final x0 = math.min(prev.mm[0], box[0]), y0 = math.min(prev.mm[1], box[1]);
        final x1 = math.max(prev.mm[0] + prev.mm[2], box[0] + box[2]), y1 = math.max(prev.mm[1] + prev.mm[3], box[1] + box[3]);
        prev.mm
          ..[0] = x0
          ..[1] = y0
          ..[2] = x1 - x0
          ..[3] = y1 - y0;
        continue;
      }
      out.add(Feature(id('screen'), 'screen', box, 'detected', {'trace': true}));
    }
  }
  for (final c in _components(core, w, h)) {
    final x0 = math.max(0, c.x - re), y0 = math.max(0, c.y - re);
    final x1 = math.min(w, c.x1 + re + 1), y1 = math.min(h, c.y1 + re + 1);
    final bw = x1 - x0, bh = y1 - y0;
    final wMm = bw / perMm, hMm = bh / perMm;
    if (wMm < 3 || hMm < 3 || hMm > spec.hMm * 0.9) continue;
    final box = [x0 / perMm, y0 / perMm, wMm, hMm];
    if (taken.any((t) => !_backgrounds.contains(t.kind) && t.kind != 'led' && _overlap(t.mm, box) > 0.3)) continue;
    // How much of the box is part, how much is colourful, and the middle.
    var all = 0, colourful = 0;
    final inside = <int>[];
    final cx = x0 + bw / 2, cy = y0 + bh / 2;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final i = y * w + x;
        final dx = (x + 0.5 - cx) / (bw / 2), dy = (y + 0.5 - cy) / (bh / 2);
        if (solid[i]) all++;
        if (sat[i] > 0.35 && val[i] > 0.35) colourful++;
        if (dx * dx + dy * dy <= 0.36) inside.add(i);
      }
    }
    final xMm = box[0];
    if (rack && (xMm < spec.earMm || xMm + wMm > spec.wMm - spec.earMm) && wMm < 14 && hMm < 10) continue; // a mounting hole
    final fill = all / (bw * bh);
    final meanLum = inside.isEmpty ? 0.0 : inside.map((i) => lum[i]).reduce((a, b) => a + b) / inside.length;
    // Round: one circle is most of the part (a socket keeps its latch tab
    // and number badge outside the circle).
    var best = c.pixels.first;
    for (final i in c.pixels) {
      if (dist[i] > dist[best]) best = i;
    }
    final rad = dist[best] / 3;
    final ratio = math.pi * rad * rad / math.max(1, all);
    // A square's corners stick out past its inscribed circle; a socket's
    // ring does not.
    var ring = 0, ringN = 0;
    {
      final bx = best % w, by = best ~/ w, r2 = rad * 1.3;
      for (var y = (by - r2).floor(); y <= (by + r2).ceil(); y++) {
        for (var x = (bx - r2).floor(); x <= (bx + r2).ceil(); x++) {
          final d2 = ((x - bx) * (x - bx) + (y - by) * (y - by)).toDouble();
          if (d2 < rad * rad * 1.1 * 1.1 || d2 > r2 * r2) continue;
          ringN++;
          if (x >= 0 && y >= 0 && x < w && y < h && solid[y * w + x]) ring++;
        }
      }
    }
    final round = ratio > 0.6 && rad >= 2 && ring < 0.3 * ringN;
    if (round) {
      final bx = best % w, by = best ~/ w;
      box
        ..[0] = (bx + 0.5 - rad) / perMm
        ..[1] = (by + 0.5 - rad) / perMm
        ..[2] = 2 * rad / perMm
        ..[3] = 2 * rad / perMm;
    }
    if (round) {
      final f = roundPart(best % w, best ~/ w, rad);
      if (f != null) out.add(f);
      continue;
    }
    // Data connectors by their standard sizes (either way up): a metal
    // shell around a dark opening, grey and unsaturated.
    {
      final big = math.max(wMm, hMm), small = math.min(wMm, hMm);
      var bright = 0, dark = 0, satSum = 0.0, cnt = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final i = y * w + x;
          if (!solid[i]) continue;
          cnt++;
          satSum += sat[i];
          if (lum[i] > 0.5) bright++;
          if (lum[i] < 0.15) dark++;
        }
      }
      // A shell is a closed outline (a word in grey print is not).
      var edge = 0, edgeN = 0;
      final ix0 = x0 + re ~/ 2, iy0 = y0 + re ~/ 2, ix1 = x1 - 1 - re ~/ 2, iy1 = y1 - 1 - re ~/ 2;
      for (var x = ix0; x <= ix1; x++) {
        for (final y in [iy0, iy1]) {
          edgeN++;
          if (solid[y * w + x]) edge++;
        }
      }
      for (var y = iy0; y <= iy1; y++) {
        for (final x in [ix0, ix1]) {
          edgeN++;
          if (solid[y * w + x]) edge++;
        }
      }
      final metal = cnt > 0 && satSum / cnt < 0.18 && bright > 0.08 * cnt && dark > 0.08 * cnt && edge >= 0.9 * edgeN;
      final kind = !metal || fill < 0.6
          ? null
          : (small >= 4 && small <= 7.5 && big >= 11 && big <= 16)
              ? 'usb-a'
              : (small >= 2.5 && small < 4 && big >= 7.5 && big <= 11)
                  ? 'usb-c'
                  : (small >= 7.5 && small <= 11 && big >= 15 && big <= 21 && big / small < 2.6)
                      ? 'vga'
                      : null;
      if (kind != null) {
        out.add(Feature(id(kind), kind, box, 'detected', {if (hMm > wMm) 'upright': true}));
        continue;
      }
    }
    // A mains inlet: a dark recess about 25 x 18 mm (either way up).
    final big = math.max(wMm, hMm), small = math.min(wMm, hMm);
    if (big >= 20 && big <= 36 && small >= 14 && small <= 30 && meanLum < bodyLum - 0.04 && !round && fill > 0.4) {
      out.add(Feature(id('iec'), 'iec', box, 'detected', {if (hMm > wMm) 'upright': true}));
      continue;
    }
    if (fill < 0.8) continue;
    if (wMm >= 35 && hMm >= 12) {
      if (colourful > 0.08 * bw * bh) out.add(Feature(id('screen'), 'screen', box, 'detected', {'trace': true}));
      continue;
    }
    if (wMm >= 6 && wMm <= 26 && hMm >= 4.5 && hMm <= 15) {
      // The face is the commonest colour inside; the lettering on it is
      // traced from the photo on top.
      final m = <int, int>{};
      for (var y = y0 + re; y < y1 - re; y++) {
        for (var x = x0 + re; x < x1 - re; x++) {
          final c = nearest(_rgb(wk.r[y * w + x], wk.g[y * w + x], wk.b[y * w + x]));
          m[c] = (m[c] ?? 0) + 1;
        }
      }
      if (m.isEmpty) continue;
      // A button has a whole outline; a word closed into a blob does not.
      var edge = 0, edgeN = 0;
      final ix0 = x0 + re ~/ 2, iy0 = y0 + re ~/ 2, ix1 = x1 - 1 - re ~/ 2, iy1 = y1 - 1 - re ~/ 2;
      for (var x = ix0; x <= ix1; x++) {
        for (final y in [iy0, iy1]) {
          edgeN++;
          if (solid[y * w + x]) edge++;
        }
      }
      for (var y = iy0; y <= iy1; y++) {
        for (final x in [ix0, ix1]) {
          edgeN++;
          if (solid[y * w + x]) edge++;
        }
      }
      if (edge < 0.9 * edgeN) continue;
      final face = m.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
      final b = Feature(id('button'), 'button', box, 'detected', {'color': colourName(face)});
      out.add(b);
      final pad = 1.0;
      out.add(Feature('${b.id}-text', 'logo', [box[0] + pad, box[1] + pad, wMm - 2 * pad, hMm - 2 * pad], 'detected', {'on': b.id}));
    }
  }

  // Round parts whose outline the shapes above lost (a ring broken by a
  // shadow, a latch or a label): circles found from edges alone. Each edge
  // votes for centres along its gradient; a circle most of whose rim voted
  // is real.
  {
    const ds = 2; // vote on a half-resolution grid
    final gw = w ~/ ds, gh = h ~/ ds;
    final rMin = math.max(3, (3.5 * perMm / ds).round()), rMax = math.min(gh ~/ 2, (17 * perMm / ds).round());
    if (rMax > rMin) {
      final nr = rMax - rMin + 1;
      final acc = Uint16List(gw * gh * nr);
      for (var y = 1; y < h - 1; y += ds) {
        for (var x = 1; x < w - 1; x += ds) {
          final i = y * w + x;
          final gx = (lum[i - w + 1] + 2 * lum[i + 1] + lum[i + w + 1]) - (lum[i - w - 1] + 2 * lum[i - 1] + lum[i + w - 1]);
          final gy = (lum[i + w - 1] + 2 * lum[i + w] + lum[i + w + 1]) - (lum[i - w - 1] + 2 * lum[i - w] + lum[i - w + 1]);
          final mag = math.sqrt(gx * gx + gy * gy);
          if (mag < 0.25) continue;
          final ux = gx / mag, uy = gy / mag;
          final cx0 = x / ds, cy0 = y / ds;
          for (var r = rMin; r <= rMax; r++) {
            for (final sgn in const [1, -1]) {
              final cx = (cx0 + sgn * ux * r).round(), cy = (cy0 + sgn * uy * r).round();
              if (cx < 0 || cy < 0 || cx >= gw || cy >= gh) continue;
              final o = (cy * gw + cx) * nr + r - rMin;
              if (acc[o] < 65535) acc[o]++;
            }
          }
        }
      }
      // Rim pixels a full circle would give on this grid: about 2 pi r,
      // halved for sampling every other row and column.
      final found = <(double, int, int, int)>[];
      for (var cy = 0; cy < gh; cy++) {
        for (var cx = 0; cx < gw; cx++) {
          for (var r = rMin; r <= rMax; r++) {
            // Votes land a pixel or a radius off: count the neighbours.
            var v = 0;
            for (var dy = -1; dy <= 1; dy++) {
              for (var dx = -1; dx <= 1; dx++) {
                final yy = cy + dy, xx = cx + dx;
                if (yy < 0 || xx < 0 || yy >= gh || xx >= gw) continue;
                for (var dr = -1; dr <= 1; dr++) {
                  final rr = r + dr;
                  if (rr < rMin || rr > rMax) continue;
                  v += acc[(yy * gw + xx) * nr + rr - rMin];
                }
              }
            }
            final score = v / (math.pi * r);
            if (score >= 2.6) found.add((score, cx, cy, r));
          }
        }
      }
      found.sort((a, b) => b.$1.compareTo(a.$1));
      final kept = <(int, int, int)>[];
      final have = [...taken.where((t) => !_backgrounds.contains(t.kind) && t.kind != 'logo'), ...out.where((f) => f.kind != 'logo')];
      for (final (_, cx, cy, r) in found) {
        if (kept.any((k) => math.sqrt(((k.$1 - cx) * (k.$1 - cx) + (k.$2 - cy) * (k.$2 - cy)).toDouble()) < math.max(k.$3, r) * 0.8)) continue;
        final rad = r * ds.toDouble();
        final bx = cx * ds, by = cy * ds;
        final box = [(bx - rad) / perMm, (by - rad) / perMm, 2 * rad / perMm, 2 * rad / perMm];
        if (have.any((t) => _overlap(t.mm, box) > 0.3)) continue;
        // A real round edge all the way round: inside and outside differ
        // at most angles (a square port or a corner only fits in parts).
        var edgeAt = 0;
        for (var k = 0; k < 32; k++) {
          final a = k * math.pi / 16, ca = math.cos(a), sa = math.sin(a);
          double at(double f) {
            final x = (bx + ca * rad * f).round().clamp(0, w - 1), y = (by + sa * rad * f).round().clamp(0, h - 1);
            return lum[y * w + x];
          }

          if ((at(0.82) - at(1.18)).abs() > 0.05) edgeAt++;
        }
        if (edgeAt < 24) continue;
        kept.add((cx, cy, r));
        final f = roundPart(bx, by, rad);
        if (f != null) {
          out.add(f);
          have.add(f);
        }
        if (kept.length > 200) break;
      }
    }
  }

  // Printed lettering and marks: what is left, grouped into words, traced.
  final busy = [...taken.where((t) => !_backgrounds.contains(t.kind)), ...out];
  final free = List<bool>.from(fg);
  for (final t in busy) {
    final m = 0.6;
    for (var y = math.max(0, ((t.mm[1] - m) * perMm).floor()); y < math.min(h, ((t.mm[1] + t.mm[3] + m) * perMm).ceil()); y++) {
      for (var x = math.max(0, ((t.mm[0] - m) * perMm).floor()); x < math.min(w, ((t.mm[0] + t.mm[2] + m) * perMm).ceil()); x++) {
        free[y * w + x] = false;
      }
    }
  }
  final bits = <List<double>>[];
  for (final c in _components(free, w, h)) {
    final wMm = c.w / perMm, hMm = c.h / perMm;
    if (hMm < 1.2 || hMm > 14 || wMm > 60 || c.count < 0.8 * perMm * perMm) continue;
    bits.add([c.x / perMm, c.y / perMm, wMm, hMm]);
  }
  bits.sort((a, b) => a[0].compareTo(b[0]));
  final words = <List<double>>[];
  for (final b in bits) {
    List<double>? into;
    for (final g in words) {
      final top = math.max(g[1], b[1]), bottom = math.min(g[1] + g[3], b[1] + b[3]);
      final gap = b[0] - (g[0] + g[2]);
      if (bottom - top > 0.5 * math.min(g[3], b[3]) && gap < 0.8 * math.max(g[3], b[3])) {
        into = g;
        break;
      }
    }
    if (into == null) {
      words.add([...b]);
    } else {
      final xa = math.min(into[0], b[0]), ya = math.min(into[1], b[1]);
      final xb = math.max(into[0] + into[2], b[0] + b[2]), yb = math.max(into[1] + into[3], b[1] + b[3]);
      into
        ..[0] = xa
        ..[1] = ya
        ..[2] = xb - xa
        ..[3] = yb - ya;
    }
  }
  for (final g in words) {
    if (g[2] < 1.5 && g[3] < 1.5) continue;
    out.add(Feature(id('print'), 'logo', [g[0] - 0.5, g[1] - 0.5, g[2] + 1, g[3] + 1], 'detected'));
  }
  return out;
}

/// Drive bays from their grilles: three or more grilles of one size, in
/// rows at a steady pitch, are the mesh of a row of bays. Each bay takes
/// one pitch of the row; its latch colour is the saturated colour in it.
List<Feature> _baysFromGrilles(_Work photo, PanelSpec spec, List<Feature> features) {
  final grilles = [
    for (final f in features)
      if (f.kind == 'vent' && f.src == 'detected' && f.mm[3] >= 5 && f.mm[3] <= 25 && f.mm[2] <= 120) f
  ];
  if (grilles.length < 3) return const [];
  // The commonest size, within 25 %.
  List<Feature> like(Feature g) => [for (final o in grilles) if ((o.mm[2] - g.mm[2]).abs() < 0.25 * g.mm[2] && (o.mm[3] - g.mm[3]).abs() < 0.25 * g.mm[3]) o];
  final group = grilles.map(like).reduce((a, b) => a.length >= b.length ? a : b);
  if (group.length < 3) return const [];
  double cx(Feature f) => f.mm[0] + f.mm[2] / 2;
  double cy(Feature f) => f.mm[1] + f.mm[3] / 2;
  final rows = <List<Feature>>[];
  for (final g in [...group]..sort((a, b) => cy(a).compareTo(cy(b)))) {
    if (rows.isNotEmpty && (cy(rows.last.first) - cy(g)).abs() < g.mm[3] * 0.5) {
      rows.last.add(g);
    } else {
      rows.add([g]);
    }
  }
  final steps = <double>[];
  for (final r in rows) {
    r.sort((a, b) => cx(a).compareTo(cx(b)));
    for (var i = 1; i < r.length; i++) {
      steps.add(cx(r[i]) - cx(r[i - 1]));
    }
  }
  if (steps.isEmpty) return const [];
  steps.sort();
  final pitchX = steps[steps.length ~/ 2];
  // Steady: most steps are one pitch (or a whole number of pitches).
  final steady = steps.where((d) => ((d / pitchX) - (d / pitchX).round()).abs() < 0.12).length;
  if (steady < steps.length * 0.7 || pitchX < group.first.mm[2] * 1.05) return const [];
  final rowStep = rows.length > 1 ? (cy(rows.last.first) - cy(rows.first.first)) / (rows.length - 1) : group.first.mm[3] * 1.6;
  final bw = pitchX * 0.96, bh = math.min(rowStep * 0.92, group.first.mm[3] * 2.2);
  final k = photo.k, perMm = spec.scale * k;
  // Bays the grille finder missed: any place one pitch along a row (or in
  // another row) that looks like a found bay is one too.
  final pw = (bw * perMm).round(), ph = (bh * perMm).round();
  List<double>? patch(double x, double y) {
    final px0 = (x * perMm).round(), py0 = (y * perMm).round();
    if (px0 < 0 || py0 < 0 || px0 + pw > photo.w || py0 + ph > photo.h) return null;
    final v = <double>[];
    for (var j = 0; j < ph; j += 2) {
      for (var i = 0; i < pw; i += 2) {
        final o = (py0 + j) * photo.w + px0 + i;
        v.add(0.2126 * photo.r[o] + 0.7152 * photo.g[o] + 0.0722 * photo.b[o]);
      }
    }
    final m = v.reduce((a, b) => a + b) / v.length;
    var sd = 0.0;
    for (var i = 0; i < v.length; i++) {
      v[i] -= m;
      sd += v[i] * v[i];
    }
    sd = math.sqrt(sd);
    if (sd == 0) return null;
    return [for (final e in v) e / sd];
  }

  double ncc(List<double> a, List<double> b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }

  final centres = [for (final g in group) (cx(g), cy(g))];
  final refs = [for (final c in centres.take(4)) patch(c.$1 - bw / 2, c.$2 - bh / 2)].whereType<List<double>>().toList();
  final rowYs = [for (final r in rows) cy(r.first)];
  if (refs.isNotEmpty) {
    for (final y in rowYs) {
      for (final (x0, _) in [...centres]) {
        for (var step = -12; step <= 12; step++) {
          final x = x0 + step * pitchX;
          if (centres.any((c) => (c.$1 - x).abs() < pitchX * 0.4 && (c.$2 - y).abs() < bh * 0.4)) continue;
          final p = patch(x - bw / 2, y - bh / 2);
          if (p == null) continue;
          if (refs.map((r) => ncc(r, p)).reduce(math.max) > 0.55) centres.add((x, y));
        }
      }
    }
  }
  final out = <Feature>[];
  for (final (gx, gy) in centres) {
    final box = [gx - bw / 2, gy - bh / 2, bw, bh];
    // The latch: the saturated colour beside the grille, if any. It also
    // says where the tray starts: the latch sits at its end.
    // Each side of the grille within half a pitch; the side with more of
    // the colour has the latch.
    final sums = [List<double>.filled(5, 0), List<double>.filled(5, 0)]; // r, g, b, x, count
    for (var y = (box[1] * perMm).round(); y < ((box[1] + box[3]) * perMm).round(); y++) {
      for (var x = ((gx - pitchX * 0.5) * perMm).round(); x < ((gx + pitchX * 0.5) * perMm).round(); x++) {
        if (x < 0 || y < 0 || x >= photo.w || y >= photo.h) continue;
        final o = y * photo.w + x;
        final mx = math.max(photo.r[o], math.max(photo.g[o], photo.b[o])), mn = math.min(photo.r[o], math.min(photo.g[o], photo.b[o]));
        if (mx > 100 && (mx - mn) / mx > 0.5) {
          final t = sums[x / perMm < gx ? 0 : 1];
          t[0] += photo.r[o];
          t[1] += photo.g[o];
          t[2] += photo.b[o];
          t[3] += x / perMm;
          t[4]++;
        }
      }
    }
    final props = <String, Object?>{};
    final t = sums[0][4] >= sums[1][4] ? sums[0] : sums[1];
    if (t[4] > 0) {
      props['latch'] = colourName(nearest(_rgb(t[0] / t[4], t[1] / t[4], t[2] / t[4])));
      final lx = t[3] / t[4];
      if (lx < gx) {
        box[0] = lx - 0.06 * bw - 0.5;
      } else {
        box[0] = lx + 0.06 * bw + 0.5 - bw;
        props['flip'] = true;
      }
    }
    out.add(Feature('bay${out.length + 1}', 'bay', box, 'detected', props));
  }
  out.sort((a, b) => a.mm[0] == b.mm[0] ? a.mm[1].compareTo(b.mm[1]) : a.mm[0].compareTo(b.mm[0]));
  return [for (var i = 0; i < out.length; i++) Feature('bay${i + 1}', 'bay', out[i].mm, 'detected', {...out[i].props, 'label': '$i'})];
}

/// Grilles as what they are: many small holes of one size in a regular
/// 2-D pattern (honeycomb, perforation, slots). Holes are found against
/// their own surroundings, so a grille in a dark bay counts as well as one
/// on a light face; lettering is one row of unequal shapes and does not.
List<Feature> _findGrilles(_Work wk, PanelSpec spec) {
  final w = wk.w, h = wk.h, n = w * h;
  final perMm = spec.scale * wk.k;
  final lum = Float32List(n);
  for (var i = 0; i < n; i++) {
    lum[i] = (0.2126 * wk.r[i] + 0.7152 * wk.g[i] + 0.0722 * wk.b[i]) / 255;
  }
  // Local mean over about 4 mm.
  final t = Float64List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var row = 0.0;
    for (var x = 0; x < w; x++) {
      row += lum[y * w + x];
      t[(y + 1) * (w + 1) + x + 1] = t[y * (w + 1) + x + 1] + row;
    }
  }
  final r = math.max(2, (2 * perMm).round());
  final hole = List<bool>.generate(n, (i) {
    if (wk.a[i] < 128) return false;
    final x = i % w, y = i ~/ w;
    final x0 = math.max(0, x - r), y0 = math.max(0, y - r), x1 = math.min(w, x + r + 1), y1 = math.min(h, y + r + 1);
    final mean = (t[y1 * (w + 1) + x1] - t[y0 * (w + 1) + x1] - t[y1 * (w + 1) + x0] + t[y0 * (w + 1) + x0]) / ((x1 - x0) * (y1 - y0));
    return lum[i] < mean - 0.06;
  });
  final cells = <(double, double, double, double)>[]; // cx, cy, w, h in mm
  for (final c in _components(hole, w, h)) {
    final cw = c.w / perMm, ch = c.h / perMm;
    if (math.min(cw, ch) < 0.6 || math.min(cw, ch) > 5 || math.max(cw, ch) > 14) continue;
    if (c.count < 0.35 * c.w * c.h) continue;
    cells.add(((c.x + c.w / 2) / perMm, (c.y + c.h / 2) / perMm, cw, ch));
  }
  // Cluster neighbours of a like size.
  final parent = List<int>.generate(cells.length, (i) => i);
  int find(int i) => parent[i] == i ? i : (parent[i] = find(parent[i]));
  final order = List<int>.generate(cells.length, (i) => i)..sort((a, b) => cells[a].$1.compareTo(cells[b].$1));
  for (var ai = 0; ai < order.length; ai++) {
    final a = cells[order[ai]];
    for (var bi = ai + 1; bi < order.length; bi++) {
      final b = cells[order[bi]];
      final reach = 1.6 * math.max(math.max(a.$3, a.$4), math.max(b.$3, b.$4)) + 0.5;
      if (b.$1 - a.$1 > reach) break;
      if ((a.$2 - b.$2).abs() > reach) continue;
      if ((a.$3 - b.$3).abs() > 0.35 * math.max(a.$3, b.$3) || (a.$4 - b.$4).abs() > 0.35 * math.max(a.$4, b.$4)) continue;
      parent[find(order[ai])] = find(order[bi]);
    }
  }
  final groups = <int, List<int>>{};
  for (var i = 0; i < cells.length; i++) {
    groups.putIfAbsent(find(i), () => []).add(i);
  }
  final out = <Feature>[];
  final rack = (spec.wMm - rackWidthMm).abs() < 1;
  for (final g in groups.values) {
    if (g.length < 8) continue;
    final xs = g.map((i) => cells[i].$1), ys = g.map((i) => cells[i].$2);
    final mw = g.map((i) => cells[i].$3).reduce((a, b) => a + b) / g.length, mh = g.map((i) => cells[i].$4).reduce((a, b) => a + b) / g.length;
    final x0 = xs.reduce(math.min) - mw / 2 - 0.5, x1 = xs.reduce(math.max) + mw / 2 + 0.5;
    final y0 = ys.reduce(math.min) - mh / 2 - 0.5, y1 = ys.reduce(math.max) + mh / 2 + 0.5;
    // Two or more rows of holes (a line of text is one).
    final rowsDown = (y1 - y0) / (mh * 1.2);
    final colsAcross = (x1 - x0) / (mw * 1.2);
    if (rowsDown < 1.8 || colsAcross < 1.8) continue;
    if (x1 - x0 < 6 || y1 - y0 < 4) continue;
    if (rack && (x0 < 15 || x1 > spec.wMm - 15)) continue;
    // Filled: holes cover a fair part of the box (not a scatter of marks).
    final cover = g.length * mw * mh / ((x1 - x0) * (y1 - y0));
    if (cover < 0.2) continue;
    final aspect = mw / mh;
    final pattern = aspect > 2.2 ? 'slots' : aspect < 0.45 ? 'vslots' : (mw > 1.8 ? 'honeycomb' : 'dots');
    out.add(Feature('grille${out.length + 1}', 'vent', [x0, y0, x1 - x0, y1 - y0], 'detected', {'pattern': pattern, 'cells': g.length}));
  }
  return out;
}

/// Front widths gear comes in: 19 in with its rack ears, a 19 in chassis
/// photographed without ears, and half-rack.
const panelWidthsMm = [rackWidthMm, 438.0, 222.0];

/// Renders a picture whose size is not known, or only partly. [j] is a
/// spec (FORMAT.md "Panel art") that may leave out the size: with `sizeMm`
/// it is used as it is; with only `u` the width follows from the picture's
/// shape; with neither, each standard width is tried (height from the
/// shape, snapped to whole rack units) and the one whose parts come out at
/// their real sizes wins: a combo jack is only a combo jack at the scale
/// where it measures 24 mm, and only 19 in gear has ears with holes.
Panel renderAuto(List<int> bytes, Map<String, Object?> j) {
  if (j['sizeMm'] != null) return renderPanel(bytes, PanelSpec.fromJson(j));
  final im = img.decodeImage(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
  if (im == null) throw const FormatException('not an image');
  final crop = j['crop'] is List ? [for (final v in j['crop'] as List) (v as num).toDouble()] : null;
  final aspect = crop != null ? crop[2] / crop[3] : im.width / im.height;
  double snapU(double hMm) {
    final u = (hMm / unitMm).round();
    return u >= 1 && (hMm - u * unitMm).abs() <= 0.12 * u * unitMm ? u * unitMm : hMm;
  }

  if (j['u'] is num) {
    final hMm = (j['u'] as num) * unitMm;
    var wMm = (j['widthMm'] as num?)?.toDouble() ?? hMm * aspect;
    for (final c in panelWidthsMm) {
      if ((wMm - c).abs() < 0.1 * c) wMm = c;
    }
    return renderPanel(bytes, PanelSpec.fromJson({...j, 'sizeMm': [wMm, hMm]}..remove('u')));
  }
  final widths = j['widthMm'] is num ? [(j['widthMm'] as num).toDouble()] : panelWidthsMm;
  Panel? best;
  var bestScore = -1.0;
  for (final wMm in widths) {
    final raw = wMm / aspect, hMm = snapU(raw);
    final whole = hMm != raw;
    // Too flat or too tall for this width: not a rack unit shape.
    if (!whole && widths.length > 1 && wMm != widths.last) continue;
    final p = renderPanel(bytes, PanelSpec.fromJson({...j, 'sizeMm': [wMm, hMm]}..remove('widthMm')));
    // Parts that measure their standard size at this scale count fully;
    // a part that only fits its kind loosely counts little.
    var score = 0.0;
    for (final f in p.features) {
      if (f.src != 'detected') continue;
      if (f.kind == 'bay') score += 1;
      final std = standardMm[f.kind], seen = f.props['seenMm'];
      if (std == null || seen is! List || const {'hole', 'screw'}.contains(f.kind)) continue;
      final big = math.max((seen[0] as num).toDouble(), (seen[1] as num).toDouble());
      final e = math.log(big / math.max(std.$1, std.$2)) / 0.25;
      score += math.exp(-e * e);
    }
    // Half-rack is only believed on the evidence of parts that measure
    // right at that scale; a bare face is taken as 19 in.
    if (wMm < 300 && score < 1.5) continue;
    // Ears: a pair of holes (top and bottom) at each end.
    final holes = p.features.where((f) => f.kind == 'hole');
    if (wMm == rackWidthMm && holes.where((f) => f.mm[0] < wMm / 2).length >= 2 && holes.where((f) => f.mm[0] > wMm / 2).length >= 2) score += 4;
    // The closer the shape is to whole rack units at this width, the
    // likelier the width.
    final u = (hMm / unitMm).round();
    if (whole) score += 3 * (1 - (raw - u * unitMm).abs() / (0.12 * u * unitMm));
    // Printed labels are about 2.5 mm tall on almost all gear.
    final texts = [for (final f in p.features) if (f.kind == 'logo' && f.id.startsWith('print') && f.mm[3] < 9) f.mm[3] - 1]..sort();
    if (texts.length >= 8) score -= 4 * (math.log(texts[texts.length ~/ 2] / 2.5)).abs();
    if (score > bestScore) {
      bestScore = score;
      best = p;
    }
  }
  return best ?? renderPanel(bytes, PanelSpec.fromJson({...j, 'sizeMm': [438.0, 438.0 / aspect]}));
}
