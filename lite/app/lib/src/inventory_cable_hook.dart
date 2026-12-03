import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'room/pixels.dart';
import 'room/solid_art.dart';

const cableJacketColours = {
  'black': ('Black', 'grey', 4),
  'white': ('White', 'grey', 10),
  'red': ('Red', 'red', 3),
  'orange': ('Orange', 'orange', 3),
  'green': ('Green', 'green', 4),
  'blue': ('Blue', 'blue', 4),
  'purple': ('Purple', 'violet', 3),
};

/// A small 3D display of one inventory cable on a peg. The stored length
/// is shown separately; the coil is wound to fit the display.
class CableHookPreview extends StatelessWidget {
  const CableHookPreview(this.item, {super.key});
  final Item item;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 118,
    width: double.infinity,
    child: CustomPaint(painter: _HookPainter(item)),
  );
}

class _HookPainter extends CustomPainter {
  _HookPainter(this.item);
  final Item item;

  @override
  void paint(Canvas canvas, Size size) {
    final camera = RoomCamera(
      target: (0, 0, 66),
      yaw: 285,
      pitch: 11,
      zoom: math.min(size.width / 169, size.height / 163),
    );
    final surfaces = <SolidFace>[];
    void add(Iterable<Face> faces, String ramp, int tone) {
      for (final face in faces) {
        if (!face.visibleFor(camera)) continue;
        final (x, y, z) = face.normal;
        final light = (z * .8 + y * .25 - x * .4).clamp(-1.0, 1.0);
        surfaces.add((
          geometry: face,
          colour: px(ramp, tone + (light * 2).round()),
          artwork: null,
          hairline: true,
          grain: false,
          glass: null,
        ));
      }
    }

    void tube(List<P3> points, double radius, String ramp, int tone) =>
        add(tubeFaces(points, radius, sides: 10), ramp, tone);

    final back = RoomObject(
      id: 'pegboard',
      kind: 'box',
      name: 'Pegboard',
      a: 0,
      b: -25,
      w: 154,
      d: 8,
      h: 156,
    );
    final board = SceneBox(
      object: back,
      part: 'board',
      a: 0,
      b: -25,
      z: -12,
      w: 154,
      d: 8,
      h: 156,
      rot: 0,
    );
    add(board.faces(), 'warm', 2);
    tube([(0, -21, 120), (0, 34, 120)], 5.5, 'grey', 7);
    tube([(0, 33, 120), (0, 38, 120)], 8, 'grey', 6);

    final (
      ramp,
      tone,
    ) = switch (cableJacketColours[item.props['jacket.color']?.value]) {
      (_, final r, final t) => (r, t),
      _ => ('grey', 4),
    };
    final trail = _woundCable(item.props['length']);
    final left = trail.first, right = trail.last;
    tube(trail, 2.9, ramp, tone);

    void connector(P3 end, Map<String, Object?> port) {
      final (x, y, z) = end;
      final kind = '${port['kind'] ?? ''}';
      final plug = port['gender'] != 'receptacle';
      List<P3> segment(double a, double b) => [(x, y, z - a), (x, y, z - b)];
      tube(segment(0, 5.5), 3.8, 'grey', 4);
      final quarter = const {
        'jack-635',
        'ts-635',
        'trs-635',
        'jack-35',
        'trs-35',
      }.contains(kind);
      if (quarter && plug) {
        tube(segment(5, 16), 6.7, 'grey', 6);
        tube(segment(15, 26), 3.05, 'grey', 10);
        tube(segment(20, 21), 3.13, 'grey', 2);
        if (kind.startsWith('trs')) tube(segment(17.5, 18.6), 3.13, 'grey', 2);
      } else if (kind.startsWith('xlr')) {
        tube(segment(5, 15), 9.4, 'grey', 5);
        add(_sleeve(x, y, z - 15, 10, 8.8, 6.8), 'grey', 9);
        final underside = z - 19;
        for (var i = 0; i < 3; i++) {
          final angle = i * 2 * math.pi / 3 - math.pi / 2;
          final pinX = x + math.cos(angle) * 3.5;
          final pinY = y + math.sin(angle) * 3.5;
          if (plug) {
            tube(
              [(pinX, pinY, underside + 4), (pinX, pinY, underside - 5)],
              1.25,
              'grey',
              10,
            );
          }
        }
      } else if (quarter) {
        tube(segment(5, 15), 7, 'grey', 5);
        add(_sleeve(x, y, z - 15, 8, 6.5, 3.4), 'grey', 9);
      } else {
        final plugSize = kind.isEmpty ? 5.0 : 7.0;
        final body = SceneBox(
          object: back,
          part: 'plug',
          a: x,
          b: y,
          z: z - 17,
          w: plugSize * 2,
          d: plugSize * 1.3,
          h: 12,
          rot: 0,
        );
        add(body.faces(), 'grey', 5);
      }
    }

    if (item.ports.isNotEmpty) connector(left, item.ports.first);
    if (item.ports.length > 1) connector(right, item.ports[1]);

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    paintSolidArt(canvas, size, camera, surfaces);
    canvas.restore();
  }

  static Iterable<Face> _sleeve(
    double x,
    double y,
    double z,
    double depth,
    double outside,
    double inside,
  ) sync* {
    const sides = 16;
    P3 point(int i, double r, double up) {
      final theta = i * 2 * math.pi / sides;
      return (x + r * math.cos(theta), y + r * math.sin(theta), z + up);
    }

    Face quad(P3 a, P3 b, P3 d) => Face(
      'side',
      a,
      (b.$1 - a.$1, b.$2 - a.$2, b.$3 - a.$3),
      (d.$1 - a.$1, d.$2 - a.$2, d.$3 - a.$3),
    );
    for (var i = 0; i < sides; i++) {
      final a = point(i, outside, -depth), b = point(i + 1, outside, -depth);
      final c = point(i, inside, -depth), d = point(i + 1, inside, -depth);
      final top = point(i, outside, 0), innerTop = point(i, inside, 0);
      yield quad(a, top, b);
      yield quad(c, d, innerTop);
      yield Face(
        'rim',
        a,
        (b.$1 - a.$1, b.$2 - a.$2, 0),
        (c.$1 - a.$1, c.$2 - a.$2, 0),
        poly: [a, b, d, c],
      );
    }
  }

  @override
  bool shouldRepaint(_HookPainter old) => old.item != item;
}

ShapeDef stockHookShape(Item item) {
  final (material, ramp, tone) =
      cableJacketColours[item.props['jacket.color']?.value] ??
      cableJacketColours['black']!;
  final path = _woundCable(item.props['length']);
  List<double> normalized(P3 p) => [
    (p.$1 + 62) / 124,
    (p.$2 + 18) / 57,
    (p.$3 + 4) / 135,
  ];
  final normalizedPath = path.map(normalized).toList();
  return ShapeDef(
    id: 'hook-${item.id}',
    name: item.name,
    kind: 'cable',
    size: (124, 84, 135),
    tags: [material],
    parts: [
      ShapePart(
        id: 'jacket',
        shape: 'box',
        at: (0, 10.5, 0),
        size: (124, 57, 135),
        color: '$ramp.$tone',
      ),
      for (final (i, end) in [path.first, path.last].indexed)
        if (item.ports.length > i)
          ShapePart(
            id: 'end-$i',
            shape: 'cylinder',
            at: (end.$1, end.$2, 4),
            size: (14, 14, 21),
            color: 'grey.8',
            sides: 12,
          ),
    ],
    extra: {
      'x-pixel-rods': [
        for (var i = 0; i < normalizedPath.length - 1; i += 7)
          {
            'part': 'jacket',
            'diameter': 5.8 / 57,
            'path': normalizedPath.skip(i).take(8).toList(),
          },
      ],
    },
  );
}

List<P3> _woundCable(Prop? length) {
  final n = length?.value;
  final metres = n is num
      ? n *
            (const {
                  'm': 1,
                  'cm': .01,
                  'mm': .001,
                  'ft': .3048,
                  'in': .0254,
                }[length?.unit] ??
                1)
      : 1;
  final turns = metres.isFinite ? (metres / 2).ceil().clamp(1, 4) : 1;
  const start = -2.22;
  final stop = 2.22 + turns * 2 * math.pi;
  final steps = (turns + 1) * 24;
  final loops = <P3>[];
  for (var i = 0; i <= steps; i++) {
    final t = i / steps, angle = start + (stop - start) * t;
    loops.add((43 * math.sin(angle), -12 + t * 43, 66 + 61 * math.cos(angle)));
  }
  return [
    (loops.first.$1 - 5, loops.first.$2, 24.0),
    ...loops,
    (loops.last.$1 + 5, loops.last.$2, 24.0),
  ];
}
