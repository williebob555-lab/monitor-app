import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../theme.dart';
import 'pixels.dart';

String kindLabel(String kind) => switch (kind) {
  'corner-desk' => 'Corner desk',
  'tower' => 'Computer (tower)',
  'box' => 'Other box',
  _ => kind[0].toUpperCase() + kind.substring(1),
};

/// The room's name and size. True when changed.
Future<bool?> editRoom(BuildContext context, Room room) {
  final name = TextEditingController(text: room.name);
  final left = TextEditingController(text: room.left.round().toString());
  final right = TextEditingController(text: room.right.round().toString());
  final height = TextEditingController(text: room.height.round().toString());
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Room'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            _mm(left, 'Left wall length'),
            _mm(right, 'Right wall length'),
            _mm(height, 'Ceiling height'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () {
            room.name = name.text.trim().isEmpty ? room.name : name.text.trim();
            room.left = _num(left.text) ?? room.left;
            room.right = _num(right.text) ?? room.right;
            room.height = _num(height.text) ?? room.height;
            Navigator.pop(context, true);
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

Widget _mm(TextEditingController c, String label) => TextField(
  controller: c,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  decoration: InputDecoration(labelText: label, suffixText: 'mm'),
);

/// Millimetres from what was typed: "600", "60 cm", "0.6 m", "24 in", "2 ft".
double? _num(String s) {
  final m = RegExp(r'^\s*([0-9]+(?:[.,][0-9]+)?)\s*(mm|cm|m|in|"|ft)?\s*$').firstMatch(s);
  if (m == null) return null;
  final v = double.parse(m.group(1)!.replaceAll(',', '.'));
  final mm = switch (m.group(2)) {
    'cm' => v * 10,
    'm' => v * 1000,
    'in' || '"' => v * 25.4,
    'ft' => v * 304.8,
    _ => v,
  };
  return mm > 0 ? mm : null;
}

/// Edits [o]. Returns null when cancelled, an empty list when deleted, or
/// the changed object.
Future<List<RoomObject>?> editRoomObject(BuildContext context, Room room, RoomObject o, {required Map<String, String> names}) =>
    showModalBottomSheet<List<RoomObject>>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: _ObjectForm(room: room, object: o.copy(), names: names),
      ),
    );

class _ObjectForm extends StatefulWidget {
  const _ObjectForm({required this.room, required this.object, required this.names});
  final Room room;
  final RoomObject object;
  final Map<String, String> names;
  @override
  State<_ObjectForm> createState() => _ObjectFormState();
}

class _ObjectFormState extends State<_ObjectForm> {
  RoomObject get o => widget.object;
  late final name = TextEditingController(text: o.name);
  late final w = TextEditingController(text: o.w.round().toString());
  late final d = TextEditingController(text: o.d.round().toString());
  late final h = TextEditingController(text: o.h.round().toString());
  late final units = TextEditingController(text: '${o.units ?? 12}');

  Widget _device(String label, String? value, ValueChanged<String?> set) {
    final ids = widget.names.keys.toList()..sort((a, b) => widget.names[a]!.toLowerCase().compareTo(widget.names[b]!.toLowerCase()));
    return DropdownButtonFormField<String?>(
      initialValue: ids.contains(value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('None')),
        for (final id in ids)
          DropdownMenuItem<String?>(
            value: id,
            child: Text(widget.names[id]!, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: set,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rack = o.kind == 'rack';
    // Anything whose shape has a surface to stand on.
    final surfaces = widget.room.objects.where((x) => x.id != o.id && widget.room.library.forObject(x.shape, x.kind).surfaces.isNotEmpty).toList();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(kindLabel(o.kind), style: pixelTitle),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            Row(
              children: [
                Expanded(child: _mm(w, 'Width')),
                const SizedBox(width: 8),
                Expanded(child: _mm(d, 'Depth')),
                const SizedBox(width: 8),
                Expanded(
                  child: rack
                      ? TextField(
                          controller: units,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Units', suffixText: 'U'),
                        )
                      : _mm(h, 'Height'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Front faces', style: pixelLabel),
            Wrap(
              spacing: 6,
              children: [
                for (final (deg, label) in const [
                  (0.0, 'Out from left wall'),
                  (90.0, 'Out from right wall'),
                  (45.0, 'Out of the corner'),
                  (180.0, 'Toward left wall'),
                  (270.0, 'Toward right wall'),
                ])
                  ChoiceChip(label: Text(label), shape: const RoundedRectangleBorder(), selected: o.rot == deg, onSelected: (_) => setState(() => o.rot = deg)),
              ],
            ),
            if (!rack && o.kind != 'monitor') _device('Shows the status of', o.observes, (v) => setState(() => o.observes = v)),
            if (o.kind == 'monitor') _device('Screen of', o.shows, (v) => setState(() => o.shows = v)),
            if (surfaces.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: surfaces.any((x) => x.id == o.on) ? o.on : null,
                decoration: const InputDecoration(labelText: 'Stands on'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('The floor')),
                  for (final x in surfaces) DropdownMenuItem<String?>(value: x.id, child: Text(x.name)),
                ],
                onChanged: (v) => setState(() => o.on = v),
              ),
            if (rack) ...[
              const SizedBox(height: 12),
              const Text('In the rack (U1 is the bottom)', style: pixelLabel),
              for (final s in o.slots) _slotRow(s),
              TextButton.icon(
                onPressed: () => setState(() {
                  final top = o.slots.fold<int>(0, (m, s) => s.u.$2 > m ? s.u.$2 : m);
                  o.slots.add(RackSlot(u: (top + 1, top + 1)));
                }),
                icon: const Icon(Icons.add),
                label: const Text('Add a unit'),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, <RoomObject>[]),
                  style: TextButton.styleFrom(foregroundColor: C.fault),
                  child: const Text('Remove'),
                ),
                const Spacer(),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                FilledButton(onPressed: _save, child: const Text('Save')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _slotRow(RackSlot s) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      children: [
        SizedBox(
          width: 64,
          child: TextFormField(
            initialValue: s.u.$1 == s.u.$2 ? '${s.u.$1}' : '${s.u.$1}-${s.u.$2}',
            decoration: const InputDecoration(labelText: 'U'),
            onChanged: (v) {
              final m = RegExp(r'^\s*(\d+)\s*(?:-\s*(\d+))?\s*$').firstMatch(v);
              if (m == null) return;
              final lo = int.parse(m.group(1)!), hi = int.parse(m.group(2) ?? m.group(1)!);
              if (lo >= 1 && hi >= lo) s.u = (lo, hi);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: _device('Device', s.observes, (v) => setState(() => s.observes = v))),
        const SizedBox(width: 8),
        SizedBox(
          width: 96,
          child: TextFormField(
            initialValue: s.panel ?? '',
            decoration: const InputDecoration(labelText: 'Panel art'),
            onChanged: (v) => s.panel = v.trim().isEmpty ? null : v.trim(),
          ),
        ),
        IconButton(onPressed: () => setState(() => o.slots.remove(s)), icon: const Icon(Icons.close)),
      ],
    ),
  );

  void _save() {
    o.name = name.text.trim().isEmpty ? o.name : name.text.trim();
    o.w = _num(w.text) ?? o.w;
    o.d = _num(d.text) ?? o.d;
    if (o.kind == 'rack') {
      final n = int.tryParse(units.text.trim());
      if (n != null && n > 0) {
        o.units = n;
        o.h = rackHeightMm(n);
      }
    } else {
      o.h = _num(h.text) ?? o.h;
    }
    Navigator.pop(context, [o]);
  }
}

/// Swatches of every floor or wall finish. Returns the id picked; for a
/// wall, `both:<id>` when it should go on both walls.
Future<String?> pickFinish(BuildContext context, {required bool floor, required String current, required String title}) {
  final options = floor ? floorFinishes : wallFinishes;
  var both = false;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (context) => FutureBuilder<void>(
      // The swatches appear as their patterns are made (a few ms).
      future: Textures.loadAll(),
      builder: (context, _) => StatefulBuilder(
        builder: (context, set) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: pixelTitle),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final e in options.entries)
                      GestureDetector(
                        onTap: () => Navigator.pop(context, !floor && both ? 'both:${e.key}' : e.key),
                        child: SizedBox(
                          width: 88,
                          child: Column(
                            children: [
                              Container(
                                width: 88,
                                height: 56,
                                decoration: BoxDecoration(border: Border.all(color: e.key == current ? px('cyan', 3) : px('grey', 4), width: 2)),
                                child: CustomPaint(painter: _Swatch(floor ? Textures.floor(e.key) : Textures.wall(e.key))),
                              ),
                              const SizedBox(height: 4),
                              Text(e.value, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                if (!floor)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: both,
                    onChanged: (v) => set(() => both = v ?? false),
                    title: const Text('Both walls'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Swatch extends CustomPainter {
  _Swatch(this.image);
  final ui.Image? image;
  @override
  void paint(Canvas c, Size size) {
    if (image == null) return;
    // 4 screen px per texel: big enough to see the pattern.
    c.drawRect(Offset.zero & size, Textures.tiled(image!, 4));
  }

  @override
  bool shouldRepaint(_Swatch old) => old.image != image;
}
