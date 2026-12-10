import 'dart:math' as math;

/// The one palette every panel is drawn in (pixel-art pipeline). Colours
/// come in ramps, dark to light, so lighting is "one step up the ramp" on
/// every panel, whatever the photo looked like. Changing a value here
/// restyles every panel on the next render; the ramp *names* are part of
/// the format (`panel.json` features name them as `ramp.step`).
const Map<String, List<int>> ramps = {
  // Chassis greys: graphite to aluminium. Slightly cool, like the app.
  'grey': [
    0x0b0c0e, 0x14161a, 0x1c1f24, 0x262a30, 0x31363d, 0x3d434b, 0x4b525b, //
    0x5c646e, 0x707983, 0x87909a, 0xa3abb4, 0xc3c9cf, 0xe2e6ea, 0xf7f8f9,
  ],
  // Warm greys (beige gear, cream labels).
  'warm': [0x2b2620, 0x4a4238, 0x6e6455, 0x9a8f7c, 0xc8bea8, 0xece4d0],
  'blue': [0x0e2240, 0x17386a, 0x2357a0, 0x3a7bd5, 0x74a8ef, 0xb9d6fb],
  'cyan': [0x0c3a40, 0x12666e, 0x1fa3ad, 0x6fd6dc, 0xc2f1f3],
  'green': [0x0f3a1c, 0x18652f, 0x22a04a, 0x5fd67d, 0xb4f5c3],
  'lime': [0x2d3a0c, 0x55701a, 0x8cbf2a, 0xc8ef6a],
  'amber': [0x4a3208, 0x8a5c0c, 0xd18f12, 0xf5c542, 0xfbe7a1],
  'orange': [0x4a1d08, 0x8a3610, 0xd0551a, 0xf28a45, 0xfac39a],
  'red': [0x4a0e10, 0x8f1a1e, 0xd42f35, 0xf47b7f, 0xfbc4c6],
  'violet': [0x231842, 0x3f2b78, 0x6a4fc0, 0x9a82e6, 0xd2c6f7],
  'pink': [0x4a1036, 0x8c2468, 0xd1479e, 0xf28cc8],
  // Wood: dark walnut stain to pale birch plywood, in steps fine enough
  // that a top lit two steps up still reads as the same wood.
  'brown': [0x1c110a, 0x2e1b0f, 0x432816, 0x5a371e, 0x744828, 0x925d34, 0xb07a48, 0xcd9a62, 0xe6bd85, 0xf6dcae],
};

/// Named colours the part sprites use, so every port looks the same.
class Ink {
  static const black = 0x0b0c0e; // deepest hole
  static const hole = 0x14161a; // inside of a port
  static const holeLip = 0x262a30;
  static const metalDark = 0x707983;
  static const metal = 0x87909a;
  static const metalLight = 0xa3abb4;
  static const shine = 0xe2e6ea;
  static const white = 0xf7f8f9;
  static const gold = 0xd18f12;
  static const goldDark = 0x8a5c0c;
  static const usb3 = 0x2357a0;
}

/// LED colour names (`led` feature `color`) to (off, on, glow) colours.
const Map<String, List<int>> ledColours = {
  'green': [0x18652f, 0x5fd67d, 0xb4f5c3],
  'amber': [0x8a5c0c, 0xf5c542, 0xfbe7a1],
  'orange': [0x8a3610, 0xf28a45, 0xfac39a],
  'red': [0x8f1a1e, 0xf47b7f, 0xfbc4c6],
  'blue': [0x17386a, 0x74a8ef, 0xb9d6fb],
  'cyan': [0x12666e, 0x6fd6dc, 0xc2f1f3],
  'white': [0x3d434b, 0xe2e6ea, 0xf7f8f9],
  'violet': [0x3f2b78, 0x9a82e6, 0xd2c6f7],
};

final List<int> allColours = [for (final r in ramps.values) ...r];
final Map<int, (String, int)> _where = {
  for (final e in ramps.entries)
    for (var i = 0; i < e.value.length; i++) e.value[i]: (e.key, i),
};

/// `grey.3`-style name of a palette colour, or `#rrggbb`.
String colourName(int c) {
  final w = _where[c];
  return w == null ? hex(c) : '${w.$1}.${w.$2}';
}

String hex(int c) => '#${c.toRadixString(16).padLeft(6, '0')}';

/// Parses `#rrggbb`, `ramp.step` or a bare ramp name (its middle step).
int? parseColour(Object? v) {
  if (v is! String) return null;
  final s = v.trim().toLowerCase();
  if (s.startsWith('#') && s.length == 7) return int.tryParse(s.substring(1), radix: 16);
  final m = RegExp(r'^([a-z]+)(?:\.(\d+))?$').firstMatch(s);
  if (m == null) return null;
  final r = ramps[m.group(1)];
  if (r == null) return null;
  final i = m.group(2) == null ? r.length ~/ 2 : int.parse(m.group(2)!);
  return r[i.clamp(0, r.length - 1)];
}

/// One step lighter on its own ramp (unchanged at the top).
int lighter(int c, [int steps = 1]) => _step(c, steps);
int darker(int c, [int steps = 1]) => _step(c, -steps);

int _step(int c, int by) {
  final w = _where[c];
  if (w == null) return nearest(c);
  final r = ramps[w.$1]!;
  return r[(w.$2 + by).clamp(0, r.length - 1)];
}

/// Relative luminance 0..1 of an sRGB colour.
double luma(int c) {
  double ch(int v) {
    final s = v / 255.0;
    return s <= 0.04045 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * ch((c >> 16) & 255) + 0.7152 * ch((c >> 8) & 255) + 0.0722 * ch(c & 255);
}

/// CIE Lab of an sRGB colour (D65).
List<double> lab(int c) {
  double ch(int v) {
    final s = v / 255.0;
    return s <= 0.04045 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = ch((c >> 16) & 255), g = ch((c >> 8) & 255), b = ch(c & 255);
  final x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
  final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  final z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
  double f(double t) => t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  final fx = f(x), fy = f(y), fz = f(z);
  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
}

final List<List<double>> _paletteLab = [for (final c in allColours) lab(c)];

/// The palette colour closest to [c] (Lab distance, chroma weighted a
/// little less so near-greys stay grey instead of picking up a tint).
int nearest(int c) => nearestLab(lab(c));

int nearestLab(List<double> l) {
  var best = 0;
  var bd = double.infinity;
  for (var i = 0; i < _paletteLab.length; i++) {
    final p = _paletteLab[i];
    final dl = l[0] - p[0], da = l[1] - p[1], db = l[2] - p[2];
    final d = dl * dl + 0.8 * (da * da + db * db);
    if (d < bd) {
      bd = d;
      best = i;
    }
  }
  return allColours[best];
}

/// Text colour that reads on [background]: a light grey on dark, a dark
/// grey on light.
int textOn(int background) => luma(background) < 0.25 ? 0xc3c9cf : 0x262a30;
