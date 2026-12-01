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
    this.scale = 1,
    this.colours = 10,
    this.detect = true,
    this.bevel = true,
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
      corners = [for (final p in j['corners'] as List) [(p as List)[0] as num, p[1] as num].map((e) => e.toDouble()).toList()];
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
      scale: d(j['scale']) ?? 1,
      colours: (j['colours'] as num?)?.toInt() ?? 10,
      detect: j['detect'] != false,
      bevel: j['bevel'] != false,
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
  Feature(this.id, this.kind, this.mm, this.src, [this.props = const {}]);

  List<int> px(double scale) {
    final x = (mm[0] * scale).round(), y = (mm[1] * scale).round();
    return [x, y, math.max(1, (mm[2] * scale).round()), math.max(1, (mm[3] * scale).round())];
  }

  Map<String, Object?> toJson(double scale) {
    final out = <String, Object?>{'id': id, 'kind': kind, 'px': px(scale), 'mm': [for (final v in mm) double.parse(v.toStringAsFixed(1))], 'src': src};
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
    const uv = [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0], [0.0, 1.0]];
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
  final pts = [for (var i = 0; i < n; i++) if (opaque[i]) labs[i]];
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
    centres = [for (var c = 0; c < kk; c++) cnt[c] == 0 ? centres[c] : [for (var t = 0; t < 3; t++) sum[c][t] / cnt[c]]];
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
    final pattern = vs > hs * 1.6 ? 'slots' : hs > vs * 1.6 ? 'vslots' : 'dots';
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
    final size = math.max(2.0, math.max(wMm, hMm).roundToDouble().clamp(2.0, 4.0)) / spec.scale;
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
    final vents = _findVents(raw, cv.w, cv.h, spec, [for (final f in features) f.mm]);
    features.addAll([for (final v in vents) if (!declared.any((f) => f.kind == 'vent' && _overlap(f.mm, v.mm) > 0.3)) v]);
  }
  // Big things first so small ones (LEDs on a bay) draw on top.
  final order = [...features]..sort((a, b) => (b.mm[2] * b.mm[3]).compareTo(a.mm[2] * a.mm[3]));
  for (final f in order) {
    final p = f.px(spec.scale);
    drawPart(cv, Part(f.kind, p[0], p[1], p[2], p[3], f.props));
  }
  return Panel(spec, cv, features);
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
