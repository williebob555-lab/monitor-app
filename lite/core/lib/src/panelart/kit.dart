import 'dart:convert';
import 'dart:io';

import 'font.dart';
import 'palette.dart';
import 'panelart.dart';

/// The app-wide pixel-art style kit (Wilson, 2026-12-01: the panel style
/// should apply to everything in the app, UI included). Writes plain files
/// the UI can load: the palette, both pixel fonts, every standard part and
/// a set of UI pieces drawn with the same rules (light from the top left,
/// 1 px outlines, palette ramps). `lite/style/README.md` says how to use
/// them.
void writeStyleKit(String dir) {
  Directory(dir).createSync(recursive: true);
  void put(String name, List<int> bytes) => File('$dir/$name').writeAsBytesSync(bytes);
  const enc = JsonEncoder.withIndent('  ');

  // Palette.
  put('palette.json', utf8.encode(enc.convert({
    'name': 'monitor-panel-1',
    'ramps': {for (final e in ramps.entries) e.key: [for (final c in e.value) hex(c)]},
    'led': {for (final e in ledColours.entries) e.key: {'off': hex(e.value[0]), 'on': hex(e.value[1]), 'glow': hex(e.value[2])}},
    'roles': {
      'background': 'grey.1', 'surface': 'grey.3', 'surfaceRaised': 'grey.4', 'outline': 'grey.0',
      'text': 'grey.11', 'textQuiet': 'grey.8', 'ok': 'green.3', 'warn': 'amber.3', 'fault': 'red.3',
      'transfer': 'cyan.3', 'planned': 'violet.3', 'inactive': 'grey.6', 'accent': 'blue.3',
    },
  })));
  final rows = ramps.entries.toList();
  final sw = Canvas(14 * 8, rows.length * 8, 0x0b0c0e);
  for (var r = 0; r < rows.length; r++) {
    for (var i = 0; i < rows[r].value.length; i++) {
      sw.rect(i * 8, r * 8, 8, 8, rows[r].value[i]);
    }
  }
  put('palette.png', encodeCanvas(sw.scaled(4)));

  // Fonts: a sheet per font (16 glyphs a row, 1 px gap) and the bitmaps.
  final fonts = <String, Object?>{};
  for (final (name, f) in [('3x5', font3x5), ('5x7', font5x7)]) {
    final chars = f.glyphs.keys.toList();
    final cols = 16, rowsN = (chars.length / cols).ceil();
    final sheet = Canvas(cols * (f.w + 1), rowsN * (f.h + 1));
    final map = <String, List<int>>{};
    for (var i = 0; i < chars.length; i++) {
      final gx = (i % cols) * (f.w + 1), gy = (i ~/ cols) * (f.h + 1);
      sheet.text(f, chars[i], gx, gy, 0xf7f8f9);
      map[chars[i]] = [gx, gy];
    }
    put('font$name.png', encodeCanvas(sheet));
    fonts[name] = {'cell': [f.w, f.h], 'advance': f.w + 1, 'lineHeight': f.h + 1, 'sheet': 'font$name.png', 'at': map, 'glyphs': f.glyphs};
  }
  put('fonts.json', utf8.encode(enc.convert(fonts)));

  // Every standard part at its standard size (2 px per mm), on a body.
  const scale = 2.0;
  final kinds = [
    ...standardMm.keys,
    'led', 'button', 'power', 'knob', 'bay', 'vent', 'screen',
  ];
  final parts = <String, Object?>{};
  final gallery = Canvas(16 + kinds.length * 64, 96, 0x31363d);
  var x = 12;
  for (final k in kinds) {
    final (wMm, hMm) = standardMm[k] ?? switch (k) {
      'led' => (3.0, 3.0),
      'button' => (12.0, 7.0),
      'power' => (8.0, 8.0),
      'knob' => (14.0, 14.0),
      'bay' => (28.0, 15.0),
      'vent' => (24.0, 12.0),
      _ => (26.0, 12.0),
    };
    final w = (wMm * scale).round(), h = (hMm * scale).round();
    final y = (96 - h) ~/ 2;
    drawPart(gallery, Part(k, x, y, w, h, {
      if (k == 'led') 'color': 'green',
      if (k == 'button') 'text': 'OK',
      if (k == 'screen') 'text': '48 KHZ',
      if (k == 'bay') 'latch': 'orange.2',
      if (k == 'vent') 'pattern': 'honeycomb',
    }));
    parts[k] = {'px': [x, y, w, h], 'mm': [wMm, hMm]};
    x += w + 12;
  }
  final g = Canvas(x, 96);
  for (var j = 0; j < 96; j++) {
    for (var i = 0; i < x; i++) {
      g.px[j * x + i] = gallery.get(i, j);
    }
  }
  put('parts.png', encodeCanvas(g));
  put('parts.json', utf8.encode(enc.convert({'scale': scale, 'body': 'grey.4', 'parts': parts})));

  // UI pieces, drawn like panel parts. Nine-slice: corners are `slice` px.
  final ui = <String, Object?>{};
  final sheet = Canvas(200, 40, -1);
  var ux = 4;
  void piece(String name, int w, int h, void Function(Canvas c, int x, int y) draw, {int slice = 3, String? note}) {
    draw(sheet, ux, 4);
    ui[name] = {'px': [ux, 4, w, h], 'slice': slice, if (note != null) 'note': note};
    ux += w + 4;
  }

  void box(Canvas c, int x, int y, int w, int h, int face, {bool raised = true}) {
    c.rect(x, y, w, h, face);
    c.hline(x, y, w, raised ? lighter(face) : darker(face, 2));
    c.vline(x, y, h, raised ? lighter(face) : darker(face));
    c.hline(x, y + h - 1, w, raised ? darker(face, 2) : lighter(face));
    c.vline(x + w - 1, y, h, raised ? darker(face) : lighter(face));
    for (final (i, j) in [(x, y), (x + w - 1, y), (x, y + h - 1), (x + w - 1, y + h - 1)]) {
      c.set(i, j, -1);
    }
  }

  piece('panel', 16, 16, (c, x, y) => box(c, x, y, 16, 16, 0x31363d), note: 'cards, the device box');
  piece('inset', 16, 16, (c, x, y) => box(c, x, y, 16, 16, 0x1c1f24, raised: false), note: 'wells, lists, chart backgrounds');
  piece('button', 16, 12, (c, x, y) => box(c, x, y, 16, 12, 0x3d434b));
  piece('buttonPressed', 16, 12, (c, x, y) => box(c, x, y, 16, 12, 0x31363d, raised: false));
  piece('buttonAccent', 16, 12, (c, x, y) => box(c, x, y, 16, 12, 0x2357a0));
  piece('buttonDanger', 16, 12, (c, x, y) => box(c, x, y, 16, 12, 0x8f1a1e));
  piece('screen', 16, 12, (c, x, y) {
    c.rect(x, y, 16, 12, 0x0b0c0e);
    c.rect(x + 1, y + 1, 14, 10, 0x0e2240);
    c.hline(x + 1, y + 1, 14, 0x17386a);
  }, note: 'readouts: numbers in font5x7, ink blue.4');
  ux = 4;
  var ly = 30;
  for (final e in ledColours.entries) {
    for (final on in [false, true]) {
      drawPart(sheet, Part('led', ux, ly, 4, 4, {'color': e.key, 'state': on ? 'on' : 'off'}));
      ui['led.${e.key}.${on ? 'on' : 'off'}'] = {'px': [ux, ly, 4, 4]};
      ux += 6;
    }
  }
  put('ui.png', encodeCanvas(sheet));
  put('ui.json', utf8.encode(enc.convert(ui)));
}
