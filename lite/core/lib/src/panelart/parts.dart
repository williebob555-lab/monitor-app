import 'dart:math' as math;
import 'dart:typed_data';

import 'font.dart';
import 'palette.dart';

/// A pixel grid in palette colours. -1 is transparent.
class Canvas {
  final int w, h;
  final Int32List px;
  Canvas(this.w, this.h, [int fill = -1]) : px = Int32List(w * h)..fillRange(0, w * h, fill);

  bool inside(int x, int y) => x >= 0 && y >= 0 && x < w && y < h;
  int get(int x, int y) => inside(x, y) ? px[y * w + x] : -1;
  void set(int x, int y, int c) {
    if (inside(x, y)) px[y * w + x] = c;
  }

  void rect(int x, int y, int rw, int rh, int c) {
    for (var j = y; j < y + rh; j++) {
      for (var i = x; i < x + rw; i++) {
        set(i, j, c);
      }
    }
  }

  void hline(int x, int y, int len, int c) => rect(x, y, len, 1, c);
  void vline(int x, int y, int len, int c) => rect(x, y, 1, len, c);

  /// Moves an existing pixel [steps] along its ramp (lighting on the
  /// chassis around a part). Transparent stays transparent.
  void shade(int x, int y, int steps) {
    final c = get(x, y);
    if (c >= 0) set(x, y, steps > 0 ? lighter(c, steps) : darker(c, -steps));
  }

  /// Most common colour in a box (what the chassis is around a part).
  int dominant(int x, int y, int rw, int rh) {
    final n = <int, int>{};
    for (var j = y; j < y + rh; j++) {
      for (var i = x; i < x + rw; i++) {
        final c = get(i, j);
        if (c >= 0) n[c] = (n[c] ?? 0) + 1;
      }
    }
    if (n.isEmpty) return 0x3d434b;
    return n.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  /// Most common colour on the 1 px ring just outside a box.
  int ringDominant(int x, int y, int rw, int rh) {
    final n = <int, int>{};
    void add(int i, int j) {
      final c = get(i, j);
      if (c >= 0) n[c] = (n[c] ?? 0) + 1;
    }

    for (var i = x - 1; i <= x + rw; i++) {
      add(i, y - 1);
      add(i, y + rh);
    }
    for (var j = y; j < y + rh; j++) {
      add(x - 1, j);
      add(x + rw, j);
    }
    if (n.isEmpty) return dominant(x, y, rw, rh);
    return n.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  void text(PixelFont f, String s, int x, int y, int c) => f.draw(s, x, y, (a, b) => set(a, b, c));

  /// [s] centred in a box; picks 5x7 when it fits, else 3x5; returns false
  /// when even 3x5 does not fit (nothing drawn).
  bool textIn(String s, int x, int y, int rw, int rh, int c, {bool bold = false, bool small = false}) {
    final lines = s.split('\n');
    for (final f in small ? [font3x5] : [font5x7, font3x5]) {
      final thick = bold && f == font5x7; // bold 3x5 runs letters together
      final tw = lines.map(f.widthOf).fold(0, math.max) + (thick ? 1 : 0);
      final th = lines.length * (f.h + 1) - 1;
      if (tw <= rw && th <= rh) {
        var ty = y + (rh - th) ~/ 2;
        for (final l in lines) {
          final tx = x + (rw - f.widthOf(l) - (thick ? 1 : 0)) ~/ 2;
          text(f, l, tx, ty, c);
          if (thick) text(f, l, tx + 1, ty, c);
          ty += f.h + 1;
        }
        return true;
      }
    }
    return false;
  }

  /// Pixel disc of diameter [d] with top-left (x, y).
  void disc(int x, int y, int d, int c) {
    final r = d / 2;
    for (var j = 0; j < d; j++) {
      for (var i = 0; i < d; i++) {
        final dx = i + 0.5 - r, dy = j + 0.5 - r;
        if (dx * dx + dy * dy <= r * r + 0.25) set(x + i, y + j, c);
      }
    }
  }

  /// Ring of thickness 1 around a disc of diameter [d].
  void ring(int x, int y, int d, int c) {
    final r = d / 2;
    for (var j = 0; j < d; j++) {
      for (var i = 0; i < d; i++) {
        final dx = i + 0.5 - r, dy = j + 0.5 - r, q = dx * dx + dy * dy;
        if (q <= r * r + 0.25 && q > (r - 1) * (r - 1) + 0.25) set(x + i, y + j, c);
      }
    }
  }

  /// Upscaled copy with nearest neighbour (previews).
  Canvas scaled(int k) {
    final o = Canvas(w * k, h * k);
    for (var y = 0; y < o.h; y++) {
      for (var x = 0; x < o.w; x++) {
        o.px[y * o.w + x] = px[(y ~/ k) * w + x ~/ k];
      }
    }
    return o;
  }
}

/// Every part kind the renderer draws. Unknown kinds draw as `opening`.
const partKinds = [
  'rj45', 'sfp', 'usb-a', 'usb-c', 'vga', 'hdmi', 'serial', 'opening', //
  'led', 'screen', 'button', 'power', 'bay', 'vent', 'label', 'logo', //
  'xlr', 'trs', 'knob', 'iec', 'handle', 'plate', 'recess',
];

/// A placed part: box in panel pixels plus its properties from the spec.
class Part {
  final String kind;
  final int x, y, w, h;
  final Map<String, Object?> p;
  Part(this.kind, this.x, this.y, this.w, this.h, [this.p = const {}]);
  String? s(String k) => p[k] is String ? p[k] as String : null;
  bool b(String k) => p[k] == true;
  int? c(String k) => parseColour(p[k]);
}

/// Draws [part] onto [cv] in the standard style. Light comes from the top:
/// holes are darkest at their top edge and the chassis lip below a hole
/// catches light; raised parts are lit on top and shaded below.
void drawPart(Canvas cv, Part part) {
  final x = part.x, y = part.y, w = math.max(1, part.w), h = math.max(1, part.h);
  final body = cv.dominant(x - 1, y - 1, w + 2, h + 2);
  switch (part.kind) {
    case 'rj45':
      _rj45(cv, x, y, w, h, part.b('flip'), part.c('color'));
    case 'sfp':
      _hole(cv, x, y, w, h);
      cv.rect(x, y, w, 1, Ink.metalLight);
      cv.rect(x, y, 1, h, Ink.metal);
      cv.rect(x + w - 1, y, 1, h, Ink.metal);
      cv.rect(x, y + h - 1, w, 1, Ink.metalDark);
      if (w > 6 && h > 4) cv.rect(x + 2, y + h - 3, w - 4, 1, Ink.holeLip);
    case 'usb-a':
      _hole(cv, x, y, w, h);
      _frame(cv, x, y, w, h, Ink.metalLight, Ink.metal);
      final tongue = part.s('color') == null ? (part.b('usb3') ? Ink.usb3 : Ink.shine) : part.c('color')!;
      if (h > w) {
        // Upright port: the tongue runs down one side.
        if (w > 3 && h > 4) cv.rect(x + 1 + (part.b('flip') ? (w - 2) ~/ 2 : 0), y + 2, math.max(1, (w - 2) ~/ 2), h - 4, tongue);
      } else if (w > 4 && h > 3) {
        cv.rect(x + 2, y + 1 + (part.b('flip') ? (h - 2) ~/ 2 : 0), w - 4, math.max(1, (h - 2) ~/ 2), tongue);
      }
    case 'usb-c':
      _hole(cv, x, y, w, h);
      _frame(cv, x, y, w, h, Ink.metalLight, Ink.metal);
      for (final (i, j) in [(x, y), (x + w - 1, y), (x, y + h - 1), (x + w - 1, y + h - 1)]) {
        cv.set(i, j, body);
      }
      if (w > 4 && h > 2) cv.rect(x + 2, y + h ~/ 2, w - 4, 1, Ink.metalDark);
    case 'vga' || 'serial' || 'hdmi':
      _hole(cv, x, y, w, h);
      _frame(cv, x, y, w, h, Ink.metalLight, Ink.metal);
      // Trapezoid: bottom corners cut.
      cv.set(x, y + h - 1, body);
      cv.set(x + w - 1, y + h - 1, body);
      if (part.kind != 'hdmi') {
        for (var j = y + 1; j < y + h - 1; j++) {
          for (var i = x + 2 + (j - y) % 2; i < x + w - 2; i += 2) {
            cv.set(i, j, Ink.metalDark);
          }
        }
      } else if (w > 4 && h > 3) {
        cv.rect(x + 2, y + 1, w - 4, 1, Ink.gold);
      }
    case 'led':
      _led(cv, x, y, w, h, part);
    case 'screen':
      _screen(cv, x, y, w, h, part, body);
    case 'button':
      final face = part.c('color') ?? lighter(body);
      cv.rect(x, y, w, h, face);
      cv.hline(x, y, w, lighter(face));
      cv.hline(x, y + h - 1, w, darker(face, 2));
      cv.vline(x + w - 1, y, h, darker(face));
      final t = part.s('text');
      // Inside the bevel when it fits, else over it.
      if (t != null && !cv.textIn(t, x + 1, y + 1, w - 2, h - 2, textOn(face), small: true)) cv.textIn(t, x + 1, y, w - 2, h, textOn(face), small: true);
    case 'power':
      final d = math.min(w, h);
      final face = part.c('color') ?? darker(body);
      cv.disc(x, y, d, face);
      cv.ring(x, y, d, darker(face, 2));
      for (var i = 1; i < d - 1; i++) {
        cv.set(x + i, y + 1, lighter(face));
      }
      if (d >= 7) {
        final g = part.c('glyph') ?? textOn(face);
        final cx = x + d ~/ 2;
        cv.vline(cx, y + 2, d ~/ 2 - 1, g);
        cv.ring(x + 2, y + 2, d - 4, g);
        cv.set(cx, y + 2, g);
        if (d >= 9) cv.set(cx - 1, y + 2, face);
        if (d >= 9) cv.set(cx + 1, y + 2, face);
      }
    case 'bay':
      _bay(cv, x, y, w, h, part, body);
    case 'vent':
      final face = part.c('color') ?? body;
      cv.rect(x, y, w, h, face);
      _vent(cv, x, y, w, h, part.s('pattern') ?? 'slots', face);
    case 'label' || 'logo':
      final t = part.s('text') ?? '';
      // Clear the printed text the photo had, then letter it cleanly.
      final ground = part.c('ground') ?? cv.ringDominant(x, y, w, h);
      if (part.p['clear'] != false) cv.rect(x, y, w, h, ground);
      final c = part.c('color') ?? textOn(ground);
      if (!cv.textIn(t, x, y, w, h, c, bold: part.kind == 'logo', small: part.b('small'))) {
        cv.hline(x, y + h ~/ 2, math.min(w, 2 * t.length), c);
      }
    case 'xlr':
      final d = math.min(w, h);
      cv.disc(x, y, d, Ink.metalDark);
      cv.disc(x + 1, y + 1, d - 2, Ink.hole);
      cv.ring(x, y, d, Ink.metal);
      for (var i = x + 2; i < x + d - 2; i++) {
        cv.set(i, y, Ink.metalLight);
      }
      if (d >= 8) {
        // Combo jack: three pins around a 1/4" hole.
        final c = d ~/ 2;
        cv.set(x + c - 2, y + 2, Ink.metalLight);
        cv.set(x + c + 1, y + 2, Ink.metalLight);
        cv.set(x + c - 1, y + d - 3, Ink.metalLight);
        cv.disc(x + c - 1, y + c - 1, 2, Ink.black);
      }
    case 'trs':
      final d = math.min(w, h);
      cv.disc(x, y, d, Ink.metal);
      cv.disc(x + 1, y + 1, math.max(1, d - 2), Ink.black);
      for (var i = x + 1; i < x + d - 1; i++) {
        if (cv.get(i, y) == Ink.metal) cv.set(i, y, Ink.metalLight);
      }
    case 'knob':
      final d = math.min(w, h);
      final face = part.c('color') ?? 0x31363d;
      cv.disc(x, y, d, darker(face, 2));
      cv.disc(x, y, d - 1, face);
      cv.disc(x + 1, y + 1, math.max(1, d ~/ 2), lighter(face));
      cv.disc(x + 1, y + 1, math.max(1, d - 3), face);
      final a = ((part.p['angle'] as num?) ?? 0) * math.pi / 180;
      final cx = x + (d - 1) / 2, cy = y + (d - 1) / 2;
      for (var r = d / 6; r <= d / 2 - 1.5; r += 0.5) {
        cv.set((cx + r * math.sin(a)).round(), (cy - r * math.cos(a)).round(), part.c('mark') ?? Ink.shine);
      }
    case 'iec':
      _hole(cv, x, y, w, h);
      _frame(cv, x, y, w, h, Ink.metal, Ink.metalDark);
      cv.set(x, y + h - 1, body);
      cv.set(x + w - 1, y + h - 1, body);
      if (w >= 6 && h >= 5) {
        cv.rect(x + 2, y + h ~/ 2 - 1, 1, 2, Ink.metalLight);
        cv.rect(x + w - 3, y + h ~/ 2 - 1, 1, 2, Ink.metalLight);
        cv.rect(x + w ~/ 2, y + 1, 1, 2, Ink.metalLight);
      }
    case 'plate' || 'recess':
      // A flat area of the face: raised (lit on top) or recessed (shaded
      // on top). Bezels, module blanks, port blocks.
      final face = part.c('color') ?? body;
      final raised = part.kind == 'plate';
      cv.rect(x, y, w, h, face);
      cv.hline(x, y, w, raised ? lighter(face) : darker(face, 2));
      cv.vline(x, y, h, raised ? lighter(face) : darker(face));
      cv.hline(x, y + h - 1, w, raised ? darker(face, 2) : lighter(face));
      cv.vline(x + w - 1, y, h, raised ? darker(face) : lighter(face));
    case 'handle':
      final face = part.c('color') ?? lighter(body, 2);
      cv.rect(x, y, w, h, face);
      cv.hline(x, y, w, lighter(face));
      cv.hline(x, y + h - 1, w, darker(face, 2));
      cv.vline(x, y, h, lighter(face));
      cv.vline(x + w - 1, y, h, darker(face));
    default:
      _hole(cv, x, y, w, h);
  }
}

/// A recessed opening: dark inside, darkest along the top, lit lip below.
void _hole(Canvas cv, int x, int y, int w, int h) {
  for (var i = x; i < x + w; i++) {
    cv.shade(i, y + h, 1);
  }
  cv.rect(x, y, w, h, Ink.hole);
  cv.hline(x, y, w, Ink.black);
}

void _frame(Canvas cv, int x, int y, int w, int h, int top, int side) {
  cv.hline(x, y, w, top);
  cv.vline(x, y, h, side);
  cv.vline(x + w - 1, y, h, side);
  cv.hline(x, y + h - 1, w, darker(side));
}

void _rj45(Canvas cv, int x, int y, int w, int h, bool flip, int? accent) {
  // The jack opening: a wide body plus the narrower latch notch.
  final th = math.max(1, (h * 0.22).round());
  final tw = math.max(2, (w * 0.42).round() + ((w - (w * 0.42).round()) % 2));
  final tx = x + (w - tw) ~/ 2;
  final bodyY = flip ? y + th : y, tabY = flip ? y : y + h - th;
  for (var i = x; i < x + w; i++) {
    cv.shade(i, flip ? y + h : bodyY + h - th, 1);
  }
  for (var i = tx; i < tx + tw; i++) {
    cv.shade(i, flip ? y + h : tabY + th, 1);
  }
  cv.rect(x, bodyY, w, h - th, Ink.holeLip);
  cv.rect(tx, tabY, tw, th, Ink.black);
  // Shadow inside the top edge and down the left side.
  cv.hline(x, flip ? bodyY + h - th - 1 : bodyY, w, Ink.black);
  cv.vline(x, bodyY, h - th, Ink.hole);
  cv.vline(x + w - 1, bodyY, h - th, Ink.hole);
  if (accent != null) {
    // Console ports and the like have a coloured surround.
    cv.vline(x, bodyY, h - th, accent);
    cv.vline(x + w - 1, bodyY, h - th, accent);
  }
  // Eight gold contacts at the side away from the latch.
  if (w >= 6 && h >= 5) {
    final cy = flip ? bodyY + h - th - 2 : bodyY + 1;
    for (var i = x + 2; i < x + w - 2; i++) {
      cv.set(i, cy, (i - x) % 2 == 0 ? Ink.gold : Ink.goldDark);
    }
  }
}

void _led(Canvas cv, int x, int y, int w, int h, Part part) {
  final name = part.s('color') ?? 'green';
  final set = ledColours[name] ?? ledColours['green']!;
  final on = part.s('state') != 'off';
  final c = on ? set[1] : set[0];
  if (w >= 3 && h >= 3 && w == h) {
    cv.disc(x, y, w, c);
  } else {
    cv.rect(x, y, w, h, c);
  }
  if (on) cv.set(x, y, set[2]);
}

void _screen(Canvas cv, int x, int y, int w, int h, Part part, int body) {
  final glass = part.c('color') ?? 0x0e2240;
  final ink = part.c('ink') ?? lighter(glass, 3);
  cv.rect(x - 1, y - 1, w + 2, h + 2, Ink.black);
  cv.rect(x, y, w, h, glass);
  // Glass catches light along its top edge.
  cv.hline(x, y, w, lighter(glass));
  final t = part.s('text');
  if (t != null) cv.textIn(t, x + 1, y + 2, w - 2, h - 3, ink);
}

void _bay(Canvas cv, int x, int y, int w, int h, Part part, int body) {
  final face = part.c('color') ?? 0x262a30;
  cv.rect(x, y, w, h, face);
  cv.hline(x, y, w, lighter(face));
  cv.hline(x, y + h - 1, w, darker(face));
  // Mesh in the middle, latch at the side.
  final latchW = math.max(3, math.min(h - 4, (w * 0.12).round()));
  final latch = part.c('latch');
  final lx = part.b('flip') ? x + w - latchW - 1 : x + 1;
  final mx0 = part.b('flip') ? x + 2 : x + latchW + 2, mx1 = part.b('flip') ? x + w - latchW - 2 : x + w - 2;
  for (var j = y + 2; j < y + h - 2; j++) {
    for (var i = mx0; i < mx1; i++) {
      if ((i + j) % 2 == 0) cv.set(i, j, darker(face, 2));
    }
  }
  if (latch != null) {
    final d = math.min(latchW, h - 2);
    cv.disc(lx, y + (h - d) ~/ 2, d, latch);
    cv.set(lx + 1, y + (h - d) ~/ 2 + 1, lighter(latch));
  } else {
    cv.rect(lx, y + 1, latchW - 1, h - 2, lighter(face));
  }
}

void _vent(Canvas cv, int x, int y, int w, int h, String pattern, int body) {
  final slot = darker(body, 2);
  for (var j = y; j < y + h; j++) {
    for (var i = x; i < x + w; i++) {
      final dx = i - x, dy = j - y;
      final on = switch (pattern) {
        'vslots' => dx % 2 == 0 && dy > 0 && dy < h - 1,
        'dots' => dx % 2 == 0 && dy % 2 == 0,
        'honeycomb' => dy % 3 != 2 && (dx + (dy ~/ 3) % 2 * 2) % 4 < 3,
        _ => dy % 2 == 0 && dx > 0 && dx < w - 1,
      };
      if (on) cv.set(i, j, slot);
    }
  }
}
