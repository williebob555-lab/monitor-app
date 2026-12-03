import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

Future<Map<String, Object?>?> buildSocketEnclosure(BuildContext context) =>
    showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const _SocketEnclosureForm(),
    );

class _SocketEnclosureForm extends StatefulWidget {
  const _SocketEnclosureForm();

  @override
  State<_SocketEnclosureForm> createState() => _SocketEnclosureFormState();
}

class _SocketEnclosureFormState extends State<_SocketEnclosureForm> {
  final _fields = {
    for (final name in [
      'Name',
      'Width',
      'Depth',
      'Height',
      'From left edge',
      'From bottom',
      'Opening diameter',
      'Recess depth',
    ])
      name: TextEditingController(),
  };
  String _material = 'black-metal';
  String _face = 'front';
  String _connector = '';
  String? _error;

  @override
  void dispose() {
    for (final entry in _fields.values) {
      entry.dispose();
    }
    super.dispose();
  }

  void _preview() {
    final name = _fields['Name']!.text.trim();
    final id = name
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    double? mm(String label) => double.tryParse(_fields[label]!.text.trim());
    final problems = <String>[];
    final shape = compileShapeAssembly({
      'assembly': 'recessed-socket',
      'name': name,
      'id': id,
      'size': [mm('Width'), mm('Depth'), mm('Height')],
      'material': _material,
      'socket': {
        'face': _face,
        'at': [mm('From left edge'), mm('From bottom')],
        'diameter': mm('Opening diameter'),
        'depth': mm('Recess depth'),
        if (_connector.isNotEmpty) 'kind': _connector,
      },
    }, problems);
    if (shape == null) {
      setState(() => _error = problems.first);
      return;
    }
    Navigator.of(context).pop(shape);
  }

  Widget _field(String label, {bool measure = true}) => TextField(
    controller: _fields[label],
    keyboardType: measure
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    decoration: InputDecoration(
      labelText: label,
      suffixText: measure ? 'mm' : null,
    ),
  );

  Widget _row(List<String> labels) => Row(
    spacing: 8,
    children: [for (final label in labels) Expanded(child: _field(label))],
  );

  Widget _choice(
    String label,
    String selected,
    Map<String, String> choices,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    initialValue: selected,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final entry in choices.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value)),
    ],
    onChanged: (next) {
      if (next != null) setState(() => change(next));
    },
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Enclosure with a recessed socket'),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            _field('Name', measure: false),
            _row(['Width', 'Depth', 'Height']),
            _choice('Finish', _material, {
              for (final entry in shapeAssemblyFinishes.entries)
                entry.key: entry.value.$1,
            }, (choice) => _material = choice),
            _choice('Socket face', _face, const {
              'front': 'Front',
              'back': 'Back',
            }, (choice) => _face = choice),
            const Text('Measure from the left edge as you face the front.'),
            _row(['From left edge', 'From bottom']),
            _row(['Opening diameter', 'Recess depth']),
            _choice('Cable port', _connector, const {
              '': 'None',
              'jack-635': '¼-inch jack',
              'jack-35': '3.5 mm jack',
            }, (choice) => _connector = choice),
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
      FilledButton(onPressed: _preview, child: const Text('Preview in 3D')),
    ],
  );
}
