import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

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
    } catch (_) {
      unavailable = true;
    }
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

  @override
  Widget build(BuildContext context) {
    final visible = items
        .where((item) => item.name.toLowerCase().contains(query))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inventory'),
        actions: [
          IconButton(
            tooltip: 'Refresh inventory',
            onPressed: () => setState(_read),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Find an item',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          setState(() => query = value.trim().toLowerCase()),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: () => _edit(),
                    child: const Text('Add a thing'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (unavailable)
                const Text(
                  'Could not read the Monitor folder.',
                  style: TextStyle(color: C.warn),
                )
              else if (visible.isEmpty)
                Text(
                  query.isEmpty
                      ? 'No inventory items in the Monitor folder.'
                      : 'No matching items.',
                  style: const TextStyle(color: C.muted),
                ),
              for (final (index, item) in visible.indexed) ...[
                if (index > 0) const Divider(height: 1),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  title: Text(item.name),
                  subtitle: Text(
                    '${kinds[item.type] ?? item.type} · ${states[item.state] ?? item.state}',
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: C.muted,
                  ),
                  onTap: () => _edit(item),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
