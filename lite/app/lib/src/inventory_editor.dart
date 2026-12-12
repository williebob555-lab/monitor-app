import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'cable_preview.dart';
import 'inventory_catalog.dart';
import 'inventory_retro.dart';

class InventoryItemEditor extends StatefulWidget {
  const InventoryItemEditor({
    super.key,
    required this.store,
    required this.library,
    this.original,
    this.cable = false,
  });
  final ModelStore store;
  final Library library;
  final Item? original;
  final bool cable;

  @override
  State<InventoryItemEditor> createState() => _InventoryItemEditorState();
}

class _InventoryItemEditorState extends State<InventoryItemEditor> {
  static const kinds = [
    'thing',
    'device',
    'rack',
    'part',
    'cable',
    'adapter',
    'software',
    'service',
    'space',
  ];
  static const states = ['proposed', 'owned', 'installed'];
  static const units = ['mm', 'cm', 'm', 'in', 'ft'];
  final _form = GlobalKey<FormState>();
  late String _name = widget.original?.name ?? '';
  late String _kind =
      widget.original?.type ?? (widget.cable ? 'cable' : 'thing');
  late String _state = widget.original?.state ?? 'proposed';
  late String _unit = widget.original?.props['length']?.unit ?? 'ft';
  late final _function = TextEditingController(text: _originalText('function'));
  late final _length = TextEditingController(text: _originalText('length'));
  late final _color = TextEditingController(text: _originalText('color'));
  late final _modifiers = TextEditingController(
    text: _originalText('modifiers'),
  );
  late final _ports = [...?widget.original?.ports];
  CableArea _cableArea = CableArea.body;
  String? _error;

  String _originalText(String key) {
    final prop = widget.original?.props[key];
    return prop?.src == 'unknown' ? '' : prop?.value?.toString() ?? '';
  }

  @override
  void dispose() {
    for (final controller in [_function, _length, _color, _modifiers]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _connector({int? index, String? end}) async {
    final record = await showDialog<Map<String, Object?>>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) => _PortEditor(
        library: widget.library,
        existing: index == null ? null : _ports[index],
        cable: _kind == 'cable',
        end: end,
      ),
    );
    if (record == null || !mounted) return;
    setState(() {
      if (index == null) {
        _ports.add(record);
      } else {
        _ports[index] = record;
      }
    });
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final original = widget.original;
    final changes = <String, Prop?>{};
    void updateText(String key, TextEditingController controller) {
      final text = controller.text.trim();
      if (text != _originalText(key)) {
        changes[key] = text.isEmpty ? null : Prop(text, src: 'declared');
      }
    }

    updateText('function', _function);
    if (_kind == 'cable') {
      updateText('color', _color);
      updateText('modifiers', _modifiers);
      final text = _length.text.trim();
      if (text != _originalText('length') ||
          (_unit != (original?.props['length']?.unit ?? 'ft') &&
              text.isNotEmpty)) {
        final length = double.tryParse(text);
        if (text.isNotEmpty &&
            (length == null || !length.isFinite || length <= 0)) {
          setState(() => _error = 'Enter a positive cable length.');
          return;
        }
        changes['length'] = length == null
            ? null
            : Prop(length, unit: _unit, src: 'declared');
      }
    }
    try {
      final current = original == null
          ? Item(
              id: newModelId(),
              type: _kind,
              name: _name.trim(),
              state: _state,
            )
          : widget.store.get(original.id);
      if (current == null || current.state == 'retired') {
        setState(
          () => _error = 'This item is no longer available. Close the editor and refresh inventory.',
        );
        return;
      }
      bool conflicts(String old, String edited, String latest) =>
          edited != old && latest != old && edited != latest;
      final name = _name.trim();
      final portsChanged =
          jsonEncode(_ports) != jsonEncode(original?.ports ?? []);
      if (original != null &&
          (conflicts(original.name, name, current.name) ||
              conflicts(original.type, _kind, current.type) ||
              conflicts(original.state, _state, current.state) ||
              (portsChanged &&
                  jsonEncode(current.ports) != jsonEncode(original.ports) &&
                  jsonEncode(current.ports) != jsonEncode(_ports)) ||
              changes.entries.any((change) {
                final latest = jsonEncode(current.props[change.key]?.toJson());
                return latest !=
                        jsonEncode(original.props[change.key]?.toJson()) &&
                    latest != jsonEncode(change.value?.toJson());
              }))) {
        setState(
          () => _error = 'This item changed elsewhere. Reopen it to review the latest details.',
        );
        return;
      }
      final before = jsonEncode(current.toJson());
      if (original == null || name != original.name) current.name = name;
      if (original == null || _kind != original.type) current.type = _kind;
      if (original == null || _state != original.state) current.state = _state;
      if (portsChanged) {
        current.ports
          ..clear()
          ..addAll(_ports);
      }
      for (final entry in changes.entries) {
        if (entry.value case final prop?) {
          current.props[entry.key] = prop;
        } else {
          current.props.remove(entry.key);
        }
      }
      if (original == null || jsonEncode(current.toJson()) != before) {
        widget.store.put(current);
      }
      Navigator.pop(context, true);
    } on Exception {
      setState(
        () => _error = 'Could not save to the Monitor folder. Try again.',
      );
    }
  }

  String _property(Prop p) {
    final v = p.value;
    final src = switch (p.src) {
      'measured' => 'Measured',
      'declared' => 'Declared',
      'estimated' => 'Estimated',
      _ => 'Unknown source',
    };
    return '${v ?? 'Not available'}${v != null && p.unit != null ? ' ${p.unit}' : ''} · $src';
  }

  Widget _end(String label, String? code) {
    final members = [
      for (final (i, port) in _ports.indexed)
        if (code == null
            ? (_kind != 'cable' || !const ['a', 'b'].contains(port['end']))
            : port['end'] == code)
          (i, port),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.titleSmall),
            ),
            if (code != null || _kind != 'cable')
              InventoryButton(
                onPressed: () => _connector(end: code),
                child: Text(code == null ? 'Add port' : 'Add to $label'),
              ),
          ],
        ),
        for (final (i, p) in members)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${p['label'] ?? p['id'] ?? p['kind'] ?? 'Connector'}'),
            subtitle: Text(
              '${connectorLabel(widget.library, '${p['kind'] ?? 'Unknown'}')} · ${portDirection('${p['dir'] ?? ''}')}',
            ),
            trailing: const Icon(Icons.edit_outlined, size: 18),
            onTap: () => _connector(index: i, end: code),
          ),
      ],
    );
  }

  List<int> _indices(CableArea area) => [
    for (final (index, port) in _ports.indexed)
      if (port['end'] == area.name) index,
  ];

  Future<void> _openCableArea(CableArea area) async {
    setState(() => _cableArea = area);
    await showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (dialog) => StatefulBuilder(
        builder: (context, redraw) {
          void change([VoidCallback? update]) {
            setState(update ?? () {});
            redraw(() {});
          }

          final body = area == CableArea.body;
          final title = body ? 'Cable body' : 'End ${area.name.toUpperCase()}';
          return InventoryDialog(
            title: Text(title),
            alignment: Alignment.bottomCenter,
            width: 420,
            scrollable: true,
            content: body
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: _field(
                              _length,
                              'Length',
                              limit: 16,
                              number: true,
                              changed: (_) => change(),
                            ),
                          ),
                          SizedBox(
                            width: 90,
                            child: inventoryChoice(
                              'Unit',
                              _unit,
                              [if (!units.contains(_unit)) _unit, ...units],
                              (v) => change(() => _unit = v),
                              labels: (v) => v,
                            ),
                          ),
                        ],
                      ),
                      _field(
                        _color,
                        'Color',
                        limit: 80,
                        changed: (_) => change(),
                      ),
                      Wrap(
                        spacing: 5,
                        runSpacing: 3,
                        children: [
                          for (final entry in cableColors.entries)
                            Tooltip(
                              message: entry.key,
                              child: InventoryTab(
                                label: Container(
                                  width: 14,
                                  height: 12,
                                  color: entry.value,
                                ),
                                selected:
                                    _color.text.trim().toLowerCase() ==
                                    entry.key.toLowerCase(),
                                onSelected: (_) =>
                                    change(() => _color.text = entry.key),
                              ),
                            ),
                        ],
                      ),
                      _field(
                        _modifiers,
                        'Modifiers',
                        hint: 'For example, right-angle or braided',
                        limit: 180,
                        changed: (_) => change(),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final index in _indices(area))
                        InventoryButton(
                          onPressed: () async {
                            await _connector(index: index, end: area.name);
                            if (dialog.mounted) redraw(() {});
                          },
                          child: Text(
                            '${_ports[index]['label'] ?? _ports[index]['kind']} · ${connectorLabel(widget.library, '${_ports[index]['kind']}')}',
                          ),
                        ),
                      if (_indices(area).isEmpty)
                        const Text('This end has no connectors yet.'),
                    ],
                  ),
            actions: [
              if (!body)
                InventoryButton(
                  onPressed: () async {
                    await _connector(end: area.name);
                    if (dialog.mounted) redraw(() {});
                  },
                  child: Text('Add to $title'),
                ),
              InventoryButton(
                primary: true,
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _cableBuilder() {
    List<String> connectors(CableArea area) => [
      for (final index in _indices(area))
        connectorLabel(widget.library, '${_ports[index]['kind'] ?? 'Unknown'}'),
    ];
    final body = [
      if (_length.text.trim().isNotEmpty) '${_length.text.trim()} $_unit',
      if (_color.text.trim().isNotEmpty) _color.text.trim(),
      if (_modifiers.text.trim().isNotEmpty) _modifiers.text.trim(),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 9),
        CablePreview(
          a: connectors(CableArea.a),
          b: connectors(CableArea.b),
          jacket: cableJacket(_color.text),
          body: body.isEmpty ? 'Edit cable details' : body,
          selected: _cableArea,
          onArea: _openCableArea,
          onPlug: (area, row) {
            setState(() => _cableArea = area);
            _connector(index: _indices(area)[row], end: area.name);
          },
        ),
        if (_ports.any((p) => !const ['a', 'b'].contains(p['end'])))
          _end('Unassigned connectors', null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final original = widget.original;
    final cable = _kind == 'cable';
    return InventoryDialog(
      title: Text(
        original == null
            ? (cable ? 'Add a cable' : 'Add a thing')
            : (cable ? 'Edit cable' : 'Edit thing'),
      ),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InventoryInset(
                child: TextFormField(
                  initialValue: _name,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (value) => _name = value,
                  validator: (value) =>
                      value?.trim().isNotEmpty == true ? null : 'Enter a name.',
                ),
              ),
              if (!cable || !widget.cable)
                inventoryChoice('Kind', _kind, [
                  if (!kinds.contains(_kind)) _kind,
                  ...kinds,
                ], (v) => setState(() => _kind = v)),
              inventoryChoice('State', _state, [
                if (!states.contains(_state)) _state,
                ...states,
              ], (v) => setState(() => _state = v)),
              _field(
                _function,
                'Function or purpose',
                hint: 'For example, level conversion or headphone monitoring',
                limit: 180,
              ),
              if (cable) _cableBuilder() else _end('Ports', null),
              if (original != null)
                for (final entry in original.props.entries)
                  if (entry.key != 'function' &&
                      (!cable ||
                          !const [
                            'length',
                            'color',
                            'modifiers',
                          ].contains(entry.key)))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(entry.key),
                      subtitle: Text(_property(entry.value)),
                    ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        InventoryButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        InventoryButton(
          primary: true,
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

Widget _field(
  TextEditingController controller,
  String label, {
  String? hint,
  int? limit,
  bool number = false,
  ValueChanged<String>? changed,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 4),
  child: InventoryInset(
    child: TextField(
      controller: controller,
      onChanged: changed,
      maxLength: limit,
      keyboardType: number
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
      ),
    ),
  ),
);

Widget inventoryChoice(
  String label,
  String value,
  Iterable<String> values,
  ValueChanged<String> update, {
  String Function(String)? labels,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 4),
  child: InventoryCombo<String>(
    label: label,
    value: value,
    items: [
      for (final v in values)
        DropdownMenuItem(
          value: v,
          child: Text(
            (labels ?? inventoryLabel)(v),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (v) {
      if (v != null) update(v);
    },
  ),
);

Future<ConnectorDef?> _chooseInventoryConnector(
  BuildContext context,
  Library library,
) => showDialog<ConnectorDef>(
  context: context,
  barrierColor: Colors.transparent,
  builder: (context) {
    var query = '';
    return StatefulBuilder(
      builder: (context, redraw) {
        final options =
            library.connectors.values
                .where(
                  (c) => '${c.label} ${c.id} ${c.family}'
                      .toLowerCase()
                      .contains(query),
                )
                .toList()
              ..sort((a, b) => a.label.compareTo(b.label));
        return InventoryDialog(
          title: const Text('Choose connector type'),
          content: SizedBox(
            height: 280,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 5,
              children: [
                InventoryInset(
                  child: TextField(
                    decoration: const InputDecoration(
                      labelText: 'Find connector',
                    ),
                    onChanged: (value) =>
                        redraw(() => query = value.trim().toLowerCase()),
                  ),
                ),
                Expanded(
                  child: InventoryInset(
                    child: options.isEmpty
                        ? const Center(child: Text('No matching connectors.'))
                        : Scrollbar(
                            child: ListView.builder(
                              itemCount: options.length,
                              itemBuilder: (context, index) {
                                final option = options[index];
                                return InventoryButton(
                                  onPressed: () =>
                                      Navigator.pop(context, option),
                                  child: Text(
                                    option.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            InventoryButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  },
);

class _PortEditor extends StatefulWidget {
  const _PortEditor({
    required this.library,
    this.existing,
    this.end,
    required this.cable,
  });
  final Library library;
  final Map<String, Object?>? existing;
  final String? end;
  final bool cable;
  @override
  State<_PortEditor> createState() => _PortEditorState();
}

class _PortEditorState extends State<_PortEditor> {
  late final _connector = TextEditingController(
    text: widget.existing?['kind']?.toString() ?? '',
  );
  late final _name = TextEditingController(
    text: widget.existing?['label']?.toString() ?? '',
  );
  late final _signals = TextEditingController(
    text: widget.existing?['signals'] is List
        ? (widget.existing!['signals'] as List).join(', ')
        : '',
  );
  late String _dir = switch (widget.existing?['dir']) {
    'in' => 'in',
    'out' => 'out',
    'both' => 'both',
    _ => widget.cable ? 'both' : '',
  };
  late String _gender = switch (widget.existing?['gender']) {
    'plug' => 'plug',
    'receptacle' => 'receptacle',
    'genderless' => 'genderless',
    _ => '',
  };
  late String _end = switch (widget.existing?['end'] ?? widget.end) {
    'a' => 'a',
    'b' => 'b',
    _ => 'a',
  };
  String? error;

  @override
  void dispose() {
    for (final c in [_connector, _name, _signals]) {
      c.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final kind = _connector.text.trim();
    if (kind.isEmpty) {
      setState(() => error = 'Enter or choose a connector type.');
      return;
    }
    final old = widget.existing;
    final signals = _signals.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    final result = <String, Object?>{
      ...?old,
      'id': old?['id'] ?? newModelId(),
      'kind': kind,
      'label': _name.text.trim().isEmpty
          ? connectorLabel(widget.library, kind)
          : _name.text.trim(),
    };
    for (final (k, v) in [
      ('dir', _dir),
      ('gender', _gender),
      ('signals', signals),
    ]) {
      if (v == '' || (v is List && v.isEmpty)) {
        result.remove(k);
      } else {
        result[k] = v;
      }
    }
    if (widget.cable) result['end'] = _end;
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => InventoryDialog(
    title: Text(widget.existing == null ? 'Add connector' : 'Edit connector'),
    scrollable: true,
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(
            _connector,
            'Connector type',
            hint: 'Library ID or your own name',
            limit: 80,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: InventoryButton(
              onPressed: () async {
                final c = await _chooseInventoryConnector(
                  context,
                  widget.library,
                );
                if (c != null && mounted) {
                  setState(() => _connector.text = c.id);
                }
              },
              child: const Text('Browse connector library'),
            ),
          ),
          _field(
            _name,
            'Port label',
            hint: 'For example, Left channel or Main Out',
            limit: 80,
          ),
          if (widget.cable)
            inventoryChoice(
              'Cable end',
              _end,
              ['a', 'b'],
              (v) => setState(() => _end = v),
              labels: (v) => 'End ${v.toUpperCase()}',
            ),
          inventoryChoice(
            'Direction',
            _dir,
            ['', 'in', 'out', 'both'],
            (v) => setState(() => _dir = v),
            labels: portDirection,
          ),
          inventoryChoice(
            'Physical end',
            _gender,
            ['', 'plug', 'receptacle', 'genderless'],
            (v) => setState(() => _gender = v),
            labels: (v) => v.isEmpty ? 'Unspecified' : inventoryLabel(v),
          ),
          _field(
            _signals,
            'Supported signal IDs',
            hint: 'Comma separated, for example audio-line-balanced',
            limit: 240,
          ),
          if (widget.library.connectors[_connector.text.trim()]
              case final known?)
            Wrap(
              spacing: 4,
              runSpacing: 3,
              children: [
                for (final id in known.signals)
                  InventoryOption(
                    label: Text(widget.library.signals[id]?.label ?? id),
                    onPressed: () {
                      final values = _signals.text
                          .split(',')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toSet();
                      if (!values.add(id)) values.remove(id);
                      setState(() => _signals.text = values.join(', '));
                    },
                  ),
              ],
            ),
          if (error != null) Text(error!),
        ],
      ),
    ),
    actions: [
      InventoryButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      InventoryButton(
        primary: true,
        onPressed: _apply,
        child: const Text('Keep connector'),
      ),
    ],
  );
}

class PortNeedDialog extends StatefulWidget {
  const PortNeedDialog({super.key, required this.library, required this.cable});
  final Library library;
  final bool cable;
  @override
  State<PortNeedDialog> createState() => _PortNeedDialogState();
}

class _PortNeedDialogState extends State<PortNeedDialog> {
  final _connector = TextEditingController();
  String _dir = '', _end = '';
  String? _error;

  @override
  void dispose() {
    _connector.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InventoryDialog(
    title: const Text('Require a connector'),
    scrollable: true,
    content: SizedBox(
      width: 350,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(_connector, 'Connector type', limit: 80),
          InventoryButton(
            onPressed: () async {
              final c = await _chooseInventoryConnector(
                context,
                widget.library,
              );
              if (c != null && mounted) setState(() => _connector.text = c.id);
            },
            child: const Text('Browse connector library'),
          ),
          inventoryChoice(
            'Direction',
            _dir,
            ['', 'in', 'out'],
            (v) => setState(() => _dir = v),
            labels: (v) => v.isEmpty ? 'Any' : portDirection(v),
          ),
          if (widget.cable)
            inventoryChoice(
              'Cable end',
              _end,
              ['', 'A', 'B'],
              (v) => setState(() => _end = v),
              labels: (v) => v.isEmpty ? 'Either end' : 'End $v',
            ),
          if (_error != null) Text(_error!),
        ],
      ),
    ),
    actions: [
      InventoryButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      InventoryButton(
        primary: true,
        onPressed: () {
          final connector = _connector.text.trim();
          if (connector.isEmpty) {
            setState(() => _error = 'Enter or choose a connector type.');
          } else {
            Navigator.pop(
              context,
              PortNeed(
                connector,
                dir: _dir.isEmpty ? null : _dir,
                end: _end.isEmpty ? null : _end,
              ),
            );
          }
        },
        child: const Text('Add requirement'),
      ),
    ],
  );
}
