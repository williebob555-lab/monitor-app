import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'pixel_profiles.dart';
import 'pixels.dart';

Future<ShapeDef?> traceShape(BuildContext context) => showDialog<ShapeDef>(
  context: context,
  builder: (_) => const _OutlineEditor(),
);

class _OutlineEditor extends StatefulWidget {
  const _OutlineEditor();

  @override
  State<_OutlineEditor> createState() => _OutlineEditorState();
}

class _OutlineEditorState extends State<_OutlineEditor> {
  final _name = TextEditingController();
  final _width = TextEditingController();
  final _depth = TextEditingController();
  final _height = TextEditingController();
  final _points = <Offset>[];
  String _material = 'wood';
  String? _error;

  static const _materials = {
    'wood': ('Wood', 'warm.3', 'wood'),
    'metal': ('Metal', 'grey.7', null),
    'plastic': ('Plastic', 'blue.2', null),
  };

  @override
  void dispose() {
    for (final controller in [_name, _width, _depth, _height]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _finish() {
    final name = _name.text.trim();
    final id = name
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final sizes = [
      _width,
      _depth,
      _height,
    ].map((input) => double.tryParse(input.text.trim())).toList();
    if (id.isEmpty ||
        sizes.any((size) => size == null || !size.isFinite || size <= 0)) {
      setState(
        () => _error =
            'Enter a name and three positive dimensions in millimetres.',
      );
      return;
    }
    final left = _points.map((p) => p.dx).reduce(math.min);
    final right = _points.map((p) => p.dx).reduce(math.max);
    final top = _points.map((p) => p.dy).reduce(math.min);
    final bottom = _points.map((p) => p.dy).reduce(math.max);
    if (left == right || top == bottom) {
      setState(() => _error = 'Trace around the outside of the shape.');
      return;
    }
    final (_, colour, finish) = _materials[_material]!;
    final problems = <String>[];
    final result = ShapeDef.parse({
      'v': 1,
      'id': id,
      'name': name,
      'kind': 'box',
      'size': sizes,
      'basis': 'estimated',
      'parts': [
        {
          'id': 'body',
          'shape': 'box',
          'at': [0, 0, 0],
          'size': sizes,
          'color': colour,
          if (finish != null) 'faces': {'front': finish, 'back': finish},
        },
      ],
      'x-pixel-profiles': [
        {
          'part': 'body',
          'bevel': .14,
          'outline': [
            for (final p in _points)
              [
                (p.dx - left) / (right - left),
                (bottom - p.dy) / (bottom - top),
              ],
          ],
        },
      ],
    }, problems);
    if (result != null) problems.addAll(PixelProfiles.of(result).problems);
    if (result == null || problems.isNotEmpty) {
      setState(() => _error = problems.first);
      return;
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Trace a 3D shape'),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 344,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 8),
            Row(
              spacing: 8,
              children: [
                for (final (label, entry) in [
                  ('Width', _width),
                  ('Depth', _depth),
                  ('Height', _height),
                ])
                  Expanded(
                    child: TextField(
                      controller: entry,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: label,
                        suffixText: 'mm',
                      ),
                    ),
                  ),
              ],
            ),
            DropdownButtonFormField(
              initialValue: _material,
              decoration: const InputDecoration(labelText: 'Material'),
              items: [
                for (final entry in _materials.entries)
                  DropdownMenuItem(
                    value: entry.key,
                    child: Text(entry.value.$1),
                  ),
              ],
              onChanged: (material) => setState(() => _material = material!),
            ),
            const SizedBox(height: 12),
            const Text(
              'Tap points around the front outline. The last point joins the first.',
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) {
                const height = 165.0;
                return GestureDetector(
                  key: const ValueKey('shape-outline-grid'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (tap) {
                    if (_points.length == 160) return;
                    setState(() {
                      _error = null;
                      _points.add(
                        Offset(
                          tap.localPosition.dx / box.maxWidth,
                          tap.localPosition.dy / height,
                        ),
                      );
                    });
                  },
                  child: CustomPaint(
                    size: Size(box.maxWidth, height),
                    painter: _TracePainter(
                      List.of(_points),
                      _materials[_material]!.$2,
                    ),
                  ),
                );
              },
            ),
            TextButton.icon(
              icon: const Icon(Icons.undo),
              label: const Text('Undo point'),
              onPressed: _points.isEmpty
                  ? null
                  : () => setState(() {
                      _error = null;
                      _points.removeLast();
                    }),
            ),
            if (_error case final error?) Text(error),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _points.length < 3 ? null : _finish,
        child: const Text('Preview in 3D'),
      ),
    ],
  );
}

class _TracePainter extends CustomPainter {
  const _TracePainter(this.points, this.material);
  final List<Offset> points;
  final String material;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, fill(px('grey', 2)));
    final grid = stroke(px('grey', 4), 1);
    for (var i = 1; i < 8; i++) {
      final x = size.width * i / 8, y = size.height * i / 8;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (points.isEmpty) return;
    final outline = [
      for (final p in points) Offset(p.dx * size.width, p.dy * size.height),
    ];
    final contour = Path()..addPolygon(outline, points.length >= 3);
    final (ramp, tone) = resolveInk(material);
    if (outline.length >= 3) canvas.drawPath(contour, fill(px(ramp, tone)));
    canvas.drawPath(contour, stroke(px('cyan', 3), 2));
    for (final vertex in outline) {
      canvas.drawRect(
        Rect.fromCenter(center: vertex, width: 5, height: 5),
        fill(px('cyan', 4)),
      );
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) => true;
}
