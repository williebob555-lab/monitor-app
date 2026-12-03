import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'connector_library.dart';
import 'inventory_cable.dart';
import 'inventory_cable_hook.dart';
import 'inventory_stockroom.dart';
import 'room/room_icon.dart';
import 'room/shapes.dart';
import 'theme.dart';

class InventoryPage extends StatefulWidget {
  const InventoryPage(this.store, {super.key});

  final ModelStore store;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  List<Item> items = [];
  bool unavailable = false;
  String query = '';
  StockArea _area = StockArea.overview;
  String? _connector;
  late final Library _library = Library.load(widget.store.root);
  final _placements = <String, (String, String?)>{};
  final _racked = <String, RackSlot>{};

  static const kinds = {
    'thing': 'Thing',
    'device': 'Device',
    'rack': 'Rack',
    'part': 'Part',
    'cable': 'Cable',
  };
  static const states = {
    'proposed': 'Proposed',
    'owned': 'Owned',
    'installed': 'Installed',
  };

  @override
  void initState() {
    super.initState();
    _read();
  }

  void _read() {
    try {
      items = widget.store.list()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      unavailable = false;
      _readPlacements();
    } catch (_) {
      unavailable = true;
    }
  }

  void _readPlacements() {
    _placements.clear();
    _racked.clear();
    final ids = {for (final item in items) item.id};
    final byReport = {for (final item in items) ?item.observes: item.id};
    final rooms = RoomStore(widget.store.root, widget.store.deviceId).list();
    for (final room in rooms) {
      for (final object in room.objects) {
        final item = object.item ?? byReport[object.observes];
        if (ids.contains(item)) _placements[item!] = (room.name, object.shape);
        for (final slot in object.slots) {
          if (byReport[slot.observes] case final id?) {
            _racked[id] = slot;
            _placements[id] = ('${room.name} · ${object.name}', null);
          }
        }
      }
    }
  }

  Future<void> _filterConnectors() async {
    final selected = await chooseConnector(
      context,
      _library,
      'Filter by connector',
    );
    if (!mounted || selected == null) return;
    setState(() => _connector = selected.id);
  }

  Future<void> _editCable([Item? cable]) async {
    final updated = await editInventoryCable(
      context,
      widget.store,
      _library,
      item: cable,
    );
    if (updated == true && mounted) setState(_read);
  }

  bool _matches(Item item) {
    final cable = item.type == 'cable';
    if (_area == StockArea.cables && !cable ||
        _area == StockArea.equipment && cable ||
        _area == StockArea.rack && _rackUnits(item) == null) {
      return false;
    }
    if (_area == StockArea.cables &&
        _connector != null &&
        !item.ports.any((p) => p['kind'] == _connector)) {
      return false;
    }
    final terms = [
      item.name,
      item.type,
      item.state,
      _placements[item.id]?.$1,
      if (cable) ...[
        for (final p in item.ports) cableEndLabel(p, _library),
        for (final p in item.ports) p['kind'],
        cableLengthLabel(item.props['length']),
        cableJacketColours[item.props['jacket.color']?.value]?.$1,
      ],
    ].whereType<String>().join(' ').toLowerCase();
    return query.split(RegExp(r'\s+')).every(terms.contains);
  }

  int? _rackUnits(Item item) {
    if (_racked[item.id] case final slot?) return slot.units;
    final v = item.props['rackUnits']?.value;
    return v is num && v > 0 && v <= 24 && v == v.round() ? v.toInt() : null;
  }

  List<List<RackSlot>> _displayRacks(List<Item> visible) {
    final racks = <List<RackSlot>>[];
    final current = <(Item, int)>[];
    var filled = 0;

    void finishRack() {
      if (current.isEmpty) return;
      var u = math.max(14, filled) - filled + 1;
      final slots = <RackSlot>[];
      for (final (item, units) in current) {
        final installed = _racked[item.id];
        slots.add(
          RackSlot(
            u: (u, u + units - 1),
            name: item.name,
            panel: installed?.face == 'rear' ? null : installed?.panel,
            product: item.extra['product'] is String
                ? item.extra['product'] as String
                : installed?.product,
            extra: {'inventoryItem': item.id},
          ),
        );
        u += units;
      }
      racks.add(slots);
      current.clear();
      filled = 0;
    }

    for (final item in visible) {
      final units = _rackUnits(item);
      if (units == null) continue;
      if (filled + units > 14) finishRack();
      current.add((item, units));
      filled += units;
    }
    finishRack();
    return racks;
  }

  Future<void> _edit([Item? item]) async {
    if (item != null) {
      try {
        final latest = widget.store.get(item.id);
        if (latest == null || latest.state == 'retired') {
          setState(_read);
          return;
        }
        item = latest;
      } on Exception {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this item.')),
        );
        return;
      }
    }
    final form = GlobalKey<FormState>();
    var name = item?.name ?? '';
    var kind = item?.type ?? 'thing';
    var lifecycle = item?.state ?? 'proposed';
    final kindOptions = {if (!kinds.containsKey(kind)) kind: kind, ...kinds};
    final stateOptions = {
      if (!states.containsKey(lifecycle)) lifecycle: lifecycle,
      ...states,
    };
    String? saveError;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: Text(item == null ? 'Add a thing' : 'Edit thing'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (value) => name = value,
                  validator: (value) =>
                      value?.trim().isNotEmpty == true ? null : 'Enter a name.',
                ),
                _selector('Kind', kind, kindOptions, (value) => kind = value),
                _selector(
                  'State',
                  lifecycle,
                  stateOptions,
                  (value) => lifecycle = value,
                ),
                if (item != null && item.props.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final entry in item.props.entries)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(entry.key),
                      subtitle: Text(_propertyText(entry.value)),
                    ),
                ],
                if (saveError case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: const TextStyle(color: C.warn),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                final error = _saveEdit(item, name.trim(), kind, lifecycle);
                if (error == null) {
                  Navigator.pop(context, true);
                } else {
                  updateDialog(() => saveError = error);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) setState(_read);
  }

  String? _saveEdit(Item? original, String name, String kind, String state) {
    try {
      if (original == null) {
        widget.store.put(
          Item(id: newModelId(), type: kind, name: name, state: state),
        );
        return null;
      }

      final current = widget.store.get(original.id);
      if (current == null || current.state == 'retired') {
        return 'This item is no longer available. Close the editor and refresh inventory.';
      }

      bool conflicts(
        String originalValue,
        String editedValue,
        String latestValue,
      ) =>
          editedValue != originalValue &&
          latestValue != originalValue &&
          latestValue != editedValue;

      if (conflicts(original.name, name, current.name) ||
          conflicts(original.type, kind, current.type) ||
          conflicts(original.state, state, current.state)) {
        return 'This item changed elsewhere. Reopen it to review the latest details.';
      }

      final savedName = name == original.name ? current.name : name;
      final savedKind = kind == original.type ? current.type : kind;
      final savedState = state == original.state ? current.state : state;
      if (savedName != current.name ||
          savedKind != current.type ||
          savedState != current.state) {
        widget.store.put(
          current
            ..name = savedName
            ..type = savedKind
            ..state = savedState,
        );
      }
      return null;
    } catch (_) {
      return 'Could not save to the Monitor folder. Try again.';
    }
  }

  String _propertyText(Prop property) {
    final value = property.value;
    final text = switch (value) {
      null => 'Not available',
      true => 'Yes',
      false => 'No',
      _ => '$value',
    };
    final source = switch (property.src) {
      'measured' => 'Measured',
      'declared' => 'Declared',
      'estimated' => 'Estimated',
      _ => 'Unknown source',
    };
    return [
      '$text${value != null && property.unit != null ? ' ${property.unit}' : ''}',
      source,
    ].join(' · ');
  }

  Widget _selector(
    String label,
    String initial,
    Map<String, String> options,
    ValueChanged<String> setValue,
  ) => DropdownButtonFormField<String>(
    initialValue: initial,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final option in options.entries)
        DropdownMenuItem(value: option.key, child: Text(option.value)),
    ],
    onChanged: (value) {
      if (value != null) setValue(value);
    },
  );

  ShapeDef? _model(Item item) {
    final shape = _placements[item.id]?.$2;
    return shape == null ? null : ShapeLibrary.active[shape];
  }

  Widget _cableTile(Item item) {
    final color = cableJacketColours[item.props['jacket.color']?.value]?.$1;
    return Card(
      child: InkWell(
        onTap: () => _editCable(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CableHookPreview(item),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  for (final end in item.ports.take(2))
                    Text(cableEndLabel(end, _library)),
                  Text(cableLengthLabel(item.props['length'])),
                  Text([states[item.state] ?? item.state, ?color].join(' · ')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = items.where(_matches).toList();
    final cables = _area == StockArea.cables;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inventory'),
        actions: [
          IconButton(
            tooltip: 'Refresh inventory',
            onPressed: () => setState(_read),
            icon: const RoomIcon(RoomGlyph.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: LayoutBuilder(
            builder: (context, frame) {
              return Column(
                children: [
                  if (frame.maxHeight > 300)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: StockroomView(
                        area: _area,
                        select: (area) => setState(() => _area = area),
                        racks: _displayRacks(visible),
                        cables: visible
                            .where((item) => item.type == 'cable')
                            .toList(),
                        gear: [
                          for (final item in visible)
                            if (item.type != 'cable' &&
                                _rackUnits(item) == null)
                              if (_model(item) case final model?) (item, model),
                        ],
                        openItem: (id) {
                          final item = items
                              .where((i) => i.id == id)
                              .firstOrNull;
                          if (item == null) return;
                          if (item.type == 'cable') {
                            _editCable(item);
                          } else {
                            _edit(item);
                          }
                        },
                      ),
                    ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      children: [
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                decoration: const InputDecoration(
                                  labelText: 'Find an item',
                                  prefixIcon: RoomIcon(RoomGlyph.search),
                                ),
                                onChanged: (value) => setState(
                                  () => query = value.trim().toLowerCase(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            FilledButton(
                              onPressed: cables
                                  ? () => _editCable()
                                  : () => _edit(),
                              child: Text(
                                cables ? 'Add a cable' : 'Add a thing',
                              ),
                            ),
                          ],
                        ),
                        if (cables) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton(
                                onPressed: _filterConnectors,
                                child: const Text('Filter by connector'),
                              ),
                              if (_connector case final kind?)
                                InputChip(
                                  label: Text(
                                    _library.connectors[kind]?.label ?? kind,
                                  ),
                                  deleteIcon: const RoomIcon(RoomGlyph.close),
                                  onDeleted: () =>
                                      setState(() => _connector = null),
                                ),
                            ],
                          ),
                          if (visible.isNotEmpty)
                            Text(
                              [
                                for (final (state, label) in [
                                  ('owned', 'owned'),
                                  ('installed', 'installed'),
                                  ('proposed', 'proposed'),
                                ])
                                  '${visible.where((i) => i.state == state).length} $label',
                              ].join(' · '),
                            ),
                        ],
                        const SizedBox(height: 12),
                        if (unavailable)
                          const Text(
                            'Could not read the Monitor folder.',
                            style: TextStyle(color: C.warn),
                          )
                        else if (visible.isEmpty)
                          Text(
                            query.isNotEmpty || (cables && _connector != null)
                                ? 'No matching items.'
                                : switch (_area) {
                                    StockArea.cables =>
                                      'No cables on this wall yet.',
                                    StockArea.rack => 'No inventory items with a known rack height.',
                                    _ => 'No inventory items in this view.',
                                  },
                            style: const TextStyle(color: C.muted),
                          ),
                        if (cables)
                          for (
                            var index = 0;
                            index < visible.length;
                            index += 2
                          )
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: _cableTile(visible[index])),
                                if (index + 1 < visible.length)
                                  Expanded(
                                    child: _cableTile(visible[index + 1]),
                                  )
                                else
                                  const Spacer(),
                              ],
                            )
                        else
                          for (final (index, item) in visible.indexed) ...[
                            if (index > 0) const Divider(height: 1),
                            ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              title: Text(item.name),
                              leading:
                                  _area == StockArea.equipment &&
                                      _model(item) != null
                                  ? SizedBox(
                                      width: 56,
                                      height: 46,
                                      child: ShapeView(_model(item)!),
                                    )
                                  : null,
                              subtitle: Text(
                                [
                                  kinds[item.type] ?? item.type,
                                  states[item.state] ?? item.state,
                                  if (_rackUnits(item) case final units?)
                                    '${units}U',
                                  ?_placements[item.id]?.$1,
                                ].join(' · '),
                              ),
                              trailing: const RoomIcon(RoomGlyph.next),
                              onTap: () => item.type == 'cable'
                                  ? _editCable(item)
                                  : _edit(item),
                            ),
                          ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
