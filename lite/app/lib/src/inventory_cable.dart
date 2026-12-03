import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'connector_library.dart';
import 'inventory_cable_hook.dart';

Future<bool?> editInventoryCable(
  BuildContext context,
  ModelStore store,
  Library library, {
  Item? item,
}) => showDialog<bool>(
  context: context,
  builder: (_) => _CableForm(store, library, item),
);

const _units = {
  'm': 'Metres',
  'cm': 'Centimetres',
  'mm': 'Millimetres',
  'ft': 'Feet',
  'in': 'Inches',
};
const _genders = {
  'plug': 'Plug',
  'receptacle': 'Socket',
  'genderless': 'Genderless',
};

String cableEndLabel(Map<String, Object?> end, Library library) {
  final kind = end['kind'];
  final label = library.connectors[kind]?.label ?? kind ?? 'Unknown end';
  final gender = end['gender'];
  return gender == 'plug' || gender == 'receptacle'
      ? '$label ${_genders[gender]!.toLowerCase()}'
      : '$label';
}

String cableLengthLabel(Prop? length) {
  if (length?.value == null) return 'Length unknown';
  final basis = switch (length!.src) {
    'measured' => 'measured',
    'declared' => 'nominal',
    'estimated' => 'estimated',
    _ => 'source unknown',
  };
  return '${length.value} ${length.unit ?? ''} · $basis';
}

class _CableForm extends StatefulWidget {
  const _CableForm(this.store, this.library, this.item);
  final ModelStore store;
  final Library library;
  final Item? item;

  @override
  State<_CableForm> createState() => _CableFormState();
}

class _CableFormState extends State<_CableForm> {
  late final _name = TextEditingController(text: widget.item?.name);
  Prop? get _savedLength => widget.item?.props['length'];
  late final _length = TextEditingController(
    text: _units.containsKey(_savedLength?.unit)
        ? '${_savedLength!.value ?? ''}'
        : '',
  );
  late String _unit = _units.containsKey(_savedLength?.unit)
      ? _savedLength!.unit!
      : 'm';
  late String _source = _savedLength?.src ?? 'declared';
  bool _lengthChanged = false;
  bool _colourChanged = false;
  late String _state = widget.item?.state ?? 'owned';
  late String _colour =
      cableJacketColours.containsKey(widget.item?.props['jacket.color']?.value)
      ? widget.item!.props['jacket.color']!.value as String
      : '';
  String? _error;
  late final _ends = [
    for (var i = 0; i < 2; i++)
      {
        ...((widget.item?.ports.length ?? 0) > i
            ? widget.item!.ports[i]
            : <String, Object?>{'id': i == 0 ? 'a' : 'b'}),
      },
  ];

  @override
  void dispose() {
    _name.dispose();
    _length.dispose();
    super.dispose();
  }

  Future<void> _choose(int index) async {
    final selected = await chooseConnector(
      context,
      widget.library,
      'Cable end ${index == 0 ? 'A' : 'B'}',
    );
    if (!mounted || selected == null) return;
    final end = _ends[index];
    setState(() {
      end['kind'] = selected.id;
      end['dir'] ??= 'both';
      if (!selected.genders.contains(end['gender'])) {
        end['gender'] = selected.genders.contains('plug')
            ? 'plug'
            : selected.genders.firstOrNull;
      }
    });
  }

  void _save() {
    final original = widget.item;
    final mm = _length.text.trim();
    final value = double.tryParse(mm);
    if (mm.isNotEmpty && (value == null || !value.isFinite || value <= 0)) {
      setState(
        () => _error = 'Enter a positive cable length or leave it blank.',
      );
      return;
    }
    final ends = _ends.where((end) => end['kind'] != null).toList();
    if (original == null && ends.length != 2) {
      setState(() => _error = 'Choose a connector at each end.');
      return;
    }
    final name = _name.text.trim();
    final endsText = ends
        .map((e) => widget.library.connectors[e['kind']]?.label ?? e['kind'])
        .toSet()
        .join(' to ');
    try {
      final item = original == null
          ? Item(
              id: newModelId(),
              type: 'cable',
              name: name.isEmpty ? '$endsText cable' : name,
              state: _state,
            )
          : widget.store.get(original.id);
      if (item == null ||
          item.state == 'retired' ||
          (original != null &&
              (item.rev, item.by, item.time) !=
                  (original.rev, original.by, original.time))) {
        setState(
          () => _error = 'This cable changed elsewhere. Reopen it to review the latest details.',
        );
        return;
      }
      final before = original == null ? null : jsonEncode(item.toJson());
      item
        ..name = name.isEmpty
            ? (endsText.isEmpty ? item.name : '$endsText cable')
            : name
        ..state = _state;
      item.ports.replaceRange(0, item.ports.length.clamp(0, 2), ends);
      if (original == null || _lengthChanged) {
        if (value == null) {
          item.props.remove('length');
        } else {
          item.props['length'] = Prop(value, unit: _unit, src: _source);
        }
      }
      if (_colour.isNotEmpty) {
        item.props['jacket.color'] = Prop(_colour);
      } else if (_colourChanged) {
        item.props.remove('jacket.color');
      }
      if (before == null || jsonEncode(item.toJson()) != before) {
        widget.store.put(item);
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      setState(() => _error = 'Could not save to the Monitor folder.');
    }
  }

  Widget _connector(int index) {
    final end = _ends[index];
    final title = 'End ${index == 0 ? 'A' : 'B'}';
    final genders = widget.library.connectors[end['kind']]?.genders ?? const [];
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton(
          onPressed: () => _choose(index),
          child: Text(
            end['kind'] == null
                ? 'Choose $title'
                : '$title · ${cableEndLabel(end, widget.library)}',
          ),
        ),
        if (genders.length > 1)
          DropdownButton<String>(
            value: genders.contains(end['gender'])
                ? end['gender'] as String
                : null,
            hint: const Text('End type'),
            items: [
              for (final g in genders)
                DropdownMenuItem(value: g, child: Text(_genders[g] ?? g)),
            ],
            onChanged: (g) => setState(() => end['gender'] = g),
          ),
      ],
    );
  }

  Widget _choice(
    String title,
    String value,
    Map<String, String> options,
    ValueChanged<String> update,
  ) => DropdownButtonFormField<String>(
    isExpanded: true,
    decoration: InputDecoration(labelText: title),
    initialValue: value,
    items: [
      for (final e in options.entries)
        DropdownMenuItem(value: e.key, child: Text(e.value)),
    ],
    onChanged: (next) {
      if (next != null) setState(() => update(next));
    },
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.item == null ? 'Add a cable' : 'Edit cable'),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Column(
        spacing: 10,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Cable name (optional)',
            ),
          ),
          _connector(0),
          _connector(1),
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: TextField(
                  controller: _length,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Length'),
                  onChanged: (_) => _lengthChanged = true,
                ),
              ),
              Expanded(
                child: _choice('Unit', _unit, _units, (v) {
                  _unit = v;
                  _lengthChanged = true;
                }),
              ),
            ],
          ),
          _choice(
            'Length source',
            _source,
            {
              'declared': 'Nominal',
              'measured': 'Measured',
              'estimated': 'Estimated',
              if (!const {
                'declared',
                'measured',
                'estimated',
              }.contains(_source))
                _source: 'Unknown source',
            },
            (v) {
              _source = v;
              _lengthChanged = true;
            },
          ),
          _choice(
            'Jacket color',
            _colour,
            {
              '': 'Unknown',
              for (final e in cableJacketColours.entries) e.key: e.value.$1,
            },
            (v) {
              _colour = v;
              _colourChanged = true;
            },
          ),
          _choice('Stock state', _state, const {
            'owned': 'Owned',
            'installed': 'Installed',
            'proposed': 'Proposed',
          }, (v) => _state = v),
          if (_error case final error?) Text(error),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
