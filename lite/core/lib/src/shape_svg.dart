import 'panelart/palette.dart';
import 'room.dart';
import 'room_view.dart';
import 'shape.dart';

/// A flat picture of [s] as the room view sees it, as SVG: each visible
/// face filled with its palette colour (tops lighter, faces turned away
/// darker, like the room view), and the name of each decoration written on
/// the face it sits on. For people and models without the app (`dart run
/// bin/shape_check.dart --svg`), so a drafted shape can be looked at.
/// Decorations themselves are drawn only by the app.
String shapeSvg(ShapeDef s, {double yaw = 240, double pitch = 28, double width = 480, double height = 360}) {
  const pad = 200.0;
  final room = Room(id: 'preview', name: 'Preview', layout: 'open', left: s.size.$1 + 2 * pad, right: s.size.$2 + 2 * pad, height: s.size.$3 + pad)
    ..shapes = ShapeLibrary({s.id: s})
    ..objects.add(RoomObject(id: 'it', kind: s.kind, name: s.name, a: s.size.$1 / 2 + pad, b: s.size.$2 / 2 + pad, w: s.size.$1, d: s.size.$2, h: s.size.$3, shape: s.id));
  final cam = objectViewpointFrom(room, room.objects.single, width, height, yaw: yaw, pitch: pitch);
  final out = StringBuffer()
    ..writeln('<svg xmlns="http://www.w3.org/2000/svg" width="${width.round()}" height="${height.round()}" viewBox="${-width / 2} ${-height / 2} $width $height" shape-rendering="crispEdges">')
    ..writeln('<rect x="${-width / 2}" y="${-height / 2}" width="$width" height="$height" fill="${_hex(ramps['grey']![1])}"/>');
  for (final b in sceneOrder(room, cam, open: (_) => true)) {
    final (ramp, step) = b.ink;
    for (final f in b.visibleFaces(cam)) {
      final shade = switch (f.side) {
        'top' => 2,
        'bottom' => -2,
        _ => _turnedLeft(f, cam) ? 1 : -1,
      };
      final r = ramps[ramp] ?? ramps['grey']!;
      final colour = r[(step + shade).clamp(0, r.length - 1)];
      final pts = [for (final p in f.corners) cam.project(p)];
      out.writeln('<polygon points="${pts.map((p) => '${_n(p.$1)},${_n(p.$2)}').join(' ')}" fill="${_hex(colour)}" stroke="${_hex(ramps['grey']![0])}" stroke-width="1"/>');
      final d = b.decorOn(f.side);
      if (d != null) {
        final cx = pts.map((p) => p.$1).reduce((a, b) => a + b) / pts.length, cy = pts.map((p) => p.$2).reduce((a, b) => a + b) / pts.length;
        out.writeln('<text x="${_n(cx)}" y="${_n(cy)}" font-family="monospace" font-size="10" text-anchor="middle" fill="${_hex(ramps['amber']![4])}">${_esc(d)}</text>');
      }
    }
  }
  final (w, dd, h) = s.size;
  out
    ..writeln('<text x="${-width / 2 + 6}" y="${height / 2 - 8}" font-family="monospace" font-size="11" fill="${_hex(ramps['grey']![11])}">${_esc('${s.id}  ${_n(w)} x ${_n(dd)} x ${_n(h)} mm  ${s.basis}')}</text>')
    ..writeln('</svg>');
  return out.toString();
}

bool _turnedLeft(Face f, RoomCamera cam) {
  final n = f.normal;
  final o = cam.project(f.origin), p = cam.project((f.origin.$1 + n.$1 * 100, f.origin.$2 + n.$2 * 100, f.origin.$3 + n.$3 * 100));
  return p.$1 < o.$1;
}

String _hex(int c) => '#${(c & 0xffffff).toRadixString(16).padLeft(6, '0')}';
String _n(double v) => (v * 10).roundToDouble() / 10 == v.roundToDouble() ? '${v.round()}' : (v * 10).round() / 10 == 0 ? '0' : '${(v * 10).round() / 10}';
String _esc(String t) => t.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

