import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../theme.dart';

String kindLabel(String kind) => switch (kind) {
  'corner-desk' => 'Corner desk',
  'tower' => 'Computer (tower)',
  'box' => 'Other box',
  _ => kind[0].toUpperCase() + kind.substring(1),
};

/// The room's name and size. True when changed.
Future<bool?> editRoom(BuildContext context, Room room) {
  final name = TextEditingController(text: room.name);
  final left = TextEditingController(text: _mmText(room.left));
  final right = TextEditingController(text: _mmText(room.right));
  final height = TextEditingController(text: _mmText(room.height));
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

String _mmText(double value) => value.toString().replaceFirst(RegExp(r'\.0$'), '');

String roomDimensions(double width, double depth, double height) =>
    '${_mmText(width)} × ${_mmText(depth)} × ${_mmText(height)} mm';

int rackModelUnits(ShapeDef shape) {
  if (shape.id == 'rack') return 12;
  for (final tag in shape.tags) {
    final match = RegExp(r'^([1-9]\d?)u$').firstMatch(tag.toLowerCase());
    if (match != null) return int.parse(match.group(1)!);
  }
  return ((shape.size.$3 - rackHeightMm(0)) / rackUnitMm).floor().clamp(1, 60);
}

Widget _mm(TextEditingController c, String label, {bool validate = false}) => TextFormField(
  controller: c,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  decoration: InputDecoration(labelText: label, suffixText: 'mm'),
  validator: validate ? (value) => _num(value ?? '') == null ? 'Enter a size above zero' : null : null,
);

/// Millimetres from what was typed: "600", "60 cm", "0.6 m", "24 in", "2 ft".
double? _num(String s) {
  final m = RegExp(r'^\s*([0-9]+(?:[.,][0-9]+)?(?:[eE][+-]?[0-9]+)?)\s*(mm|cm|m|in|"|ft)?\s*$').firstMatch(s);
  if (m == null) return null;
  final v = double.parse(m.group(1)!.replaceAll(',', '.'));
  final mm = switch (m.group(2)) {
    'cm' => v * 10,
    'm' => v * 1000,
    'in' || '"' => v * 25.4,
    'ft' => v * 304.8,
    _ => v,
  };
  return mm.isFinite && mm > 0 ? mm : null;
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
  final dimensions = GlobalKey<FormState>();
  late final name = TextEditingController(text: o.name);
  late final w = TextEditingController(text: _mmText(o.w));
  late final d = TextEditingController(text: _mmText(o.d));
  late final h = TextEditingController(text: _mmText(o.h));
  late final units = TextEditingController(text: '${o.units ?? 12}');

  @override
  void dispose() {
    for (final controller in [name, w, d, h, units]) {
      controller.dispose();
    }
    super.dispose();
  }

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

  void _selectRackModel(ShapeDef shape) {
    setState(() {
      final (width, depth, height) = shape.size;
      final capacity = rackModelUnits(shape);
      o.shape = shape.id == 'rack' ? null : shape.id;
      o.units = capacity;
      o.h = height;
      w.text = _mmText(width);
      d.text = _mmText(depth);
      units.text = '$capacity';
    });
  }

  @override
  Widget build(BuildContext context) {
    final rack = o.kind == 'rack';
    final rackModels = rack
        ? widget.room.library.shapes.values.where((s) => s.kind == 'rack').toList()
        : const <ShapeDef>[];
    final namedRack = rack && rackModels.any((s) => s.id != 'rack' && s.id == o.shape);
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
            if (rackModels.length > 1) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: namedRack ? o.shape : 'rack',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Rack model'),
                items: [
                  for (final model in rackModels)
                    DropdownMenuItem(value: model.id, child: Text(model.id == 'rack' ? 'Generic rack' : model.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (id) => _selectRackModel(rackModels.firstWhere((s) => s.id == id)),
              ),
              const SizedBox(height: 8),
            ],
            Form(
              key: dimensions,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _mm(w, 'Width', validate: true)),
                  const SizedBox(width: 8),
                  Expanded(child: _mm(d, 'Depth', validate: true)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: rack
                        ? TextFormField(
                            controller: units,
                            keyboardType: TextInputType.number,
                            readOnly: namedRack,
                            decoration: const InputDecoration(labelText: 'Units', suffixText: 'U'),
                            validator: (value) => (int.tryParse(value?.trim() ?? '') ?? 0) > 0 ? null : 'Enter at least 1 U',
                          )
                        : _mm(h, 'Height', validate: true),
                  ),
                ],
              ),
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
    if (!dimensions.currentState!.validate()) return;
    o.name = name.text.trim().isEmpty ? o.name : name.text.trim();
    o.w = _num(w.text)!;
    o.d = _num(d.text)!;
    if (o.kind == 'rack') {
      final n = int.parse(units.text.trim());
      if (n != o.units) {
        o.units = n;
        o.h = rackHeightMm(n);
      }
    } else {
      o.h = _num(h.text)!;
    }
    Navigator.pop(context, [o]);
  }
}
