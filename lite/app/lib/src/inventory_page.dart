import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'inventory_catalog.dart';
import 'inventory_editor.dart';
import 'inventory_photos.dart';

class InventoryPage extends StatefulWidget {
  const InventoryPage(
    this.store, {
    super.key,
    this.photos,
    this.embedded = false,
  });

  final ModelStore store;
  final InventoryPhotos? photos;
  final bool embedded;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  final _search = TextEditingController();
  List<Item> _items = [];
  Map<String, Product> _products = {};
  Map<String, InventoryFit> _fits = {};
  Library _library = Library.builtIn;
  List<PortNeed> _ports = [];
  bool _unavailable = false,
      _cables = false,
      _photosOnly = false,
      _includeUnknown = false;
  String? _kind, _state, _target, _targetPort;
  InventoryOrder _order = InventoryOrder.name;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _read() {
    try {
      _items = widget.store.list();
      _unavailable = false;
    } on Exception {
      _items = [];
      _unavailable = true;
    }
    try {
      _library = Library.load(widget.store.root);
      _products = {
        for (final product in ProductStore(
          widget.store.root,
          widget.store.deviceId,
        ).list())
          product.id: product,
      };
    } on Exception {
      _products = {};
      _library = Library.builtIn;
    }
    final section = _items.where((i) => (i.type == 'cable') == _cables);
    if (!section.any((i) => i.type == _kind)) _kind = null;
    if (!section.any((i) => i.state == _state)) _state = null;
    _checkFits();
  }

  Item? get _targetItem => _items.where((i) => i.id == _target).firstOrNull;

  void _checkFits() {
    final target = _targetItem;
    if (target == null) {
      _fits = {};
      _target = _targetPort = null;
      return;
    }
    if (!target.ports.any((p) => p['id'] == _targetPort)) _targetPort = null;
    final cables = inventoryCableLinks(_items, _library).toList();
    _fits = {
      for (final item in _items)
        item.id: ?inventoryFit(
          item,
          target,
          _library,
          cables,
          targetPort: _targetPort,
        ),
    };
  }

  Future<void> _edit([Item? initial]) async {
    Item? item;
    try {
      if (initial != null) item = widget.store.get(initial.id);
    } on Exception {
      if (mounted) {
        await _message(
          'Could not open this item. Refresh inventory and try again.',
        );
      }
      return;
    }
    if (initial != null && (item == null || item.state == 'retired')) {
      setState(_read);
      return;
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => InventoryItemEditor(
        store: widget.store,
        library: _library,
        original: item,
        cable: _cables,
      ),
    );
    if (saved == true && mounted) setState(_read);
  }

  Future<void> _message(String message) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _picture(Item item) async {
    final photos = widget.photos;
    if (photos == null) {
      await _edit(item);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _InventoryPictureDialog(item, photos),
    );
    if (mounted) setState(() {});
  }

  Future<void> _findCompatible() async {
    final choice = await showDialog<Item>(
      context: context,
      builder: (_) => _ChooseTarget(_items),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _target = choice.id;
      _targetPort = null;
      _includeUnknown = false;
      _checkFits();
    });
  }

  Future<void> _addPortFilter() async {
    final need = await showDialog<PortNeed>(
      context: context,
      builder: (_) => PortNeedDialog(library: _library, cable: _cables),
    );
    if (need != null && mounted) setState(() => _ports = [..._ports, need]);
  }

  void _reset() {
    _search.clear();
    _kind = _state = _target = _targetPort = null;
    _ports = [];
    _fits = {};
    _photosOnly = _includeUnknown = false;
  }

  Widget _select<T extends Object>(
    String label,
    T? selected,
    Map<T, String> options,
    ValueChanged<T?> update, {
    bool nullable = true,
    Key? key,
  }) => SizedBox(
    width: 164,
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: key,
          value: selected,
          isDense: true,
          isExpanded: true,
          padding: const EdgeInsets.symmetric(vertical: 7),
          items: [
            if (nullable) const DropdownMenuItem(child: Text('Any')),
            for (final entry in options.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Text(entry.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: update,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final section = _items
        .where((i) => (i.type == 'cable') == _cables)
        .toList();
    final kinds = section.map((i) => i.type).toSet().toList()..sort();
    final states = section.map((i) => i.state).toSet().toList()..sort();
    final target = _targetItem;
    final visible = [
      for (final item in section)
        if ((_kind == null || item.type == _kind) &&
            (_state == null || item.state == _state) &&
            (!_photosOnly || widget.photos?.has(item.id) == true) &&
            matchesInventoryText(
              item,
              _products[item.extra['product']],
              _library,
              _search.text,
            ) &&
            hasInventoryPorts(item, _ports) &&
            (target == null ||
                (_fits[item.id]?.verified ?? false) ||
                (_includeUnknown && _fits.containsKey(item.id))))
          item,
    ]..sort((a, b) => compareInventory(a, b, _order));
    final filters =
        _search.text.isNotEmpty ||
        _kind != null ||
        _state != null ||
        _ports.isNotEmpty ||
        target != null ||
        _photosOnly;
    final content = ColoredBox(
      color: scheme.surface,
      child: CustomScrollView(
        key: const ValueKey('inventory-scroll'),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final (name, cables) in [
                        ('Equipment', false),
                        ('Cables', true),
                      ])
                        ChoiceChip(
                          selected: _cables == cables,
                          label: Text(name),
                          onSelected: (_) {
                            if (_cables != cables) {
                              setState(() {
                                _cables = cables;
                                _reset();
                              });
                            }
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  LayoutBuilder(
                    builder: (context, box) {
                      final search = TextField(
                        key: const ValueKey('inventory-search'),
                        controller: _search,
                        decoration: const InputDecoration(
                          labelText: 'Find an item',
                          hintText: 'Name, function, port, spec…',
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      );
                      final add = FilledButton(
                        onPressed: _unavailable ? null : () => _edit(),
                        child: Text(_cables ? 'Add a cable' : 'Add a thing'),
                      );
                      return box.maxWidth < 290
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                search,
                                const SizedBox(height: 6),
                                add,
                              ],
                            )
                          : Row(
                              spacing: 8,
                              children: [
                                Expanded(child: search),
                                add,
                              ],
                            );
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.start,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _select(
                        'Sort by',
                        _order,
                        {for (final o in InventoryOrder.values) o: o.label},
                        (value) => setState(() => _order = value!),
                        nullable: false,
                        key: const ValueKey('inventory-sort'),
                      ),
                      if (!_cables)
                        _select(
                          'Kind',
                          kinds.contains(_kind) ? _kind : null,
                          {
                            for (final kind in kinds)
                              kind: inventoryLabel(kind),
                          },
                          (value) => setState(() => _kind = value),
                          key: const ValueKey('inventory-kind'),
                        ),
                      _select(
                        'Status',
                        states.contains(_state) ? _state : null,
                        {
                          for (final state in states)
                            state: inventoryLabel(state),
                        },
                        (value) => setState(() => _state = value),
                        key: const ValueKey('inventory-status'),
                      ),
                      if (widget.photos != null)
                        FilterChip(
                          label: const Text('With photo'),
                          selected: _photosOnly,
                          onSelected: (value) =>
                              setState(() => _photosOnly = value),
                        ),
                      OutlinedButton(
                        onPressed: _addPortFilter,
                        child: const Text('Require a connector'),
                      ),
                      OutlinedButton(
                        onPressed: _items.isEmpty ? null : _findCompatible,
                        child: const Text('Compatible with…'),
                      ),
                    ],
                  ),
                  if (_ports.isNotEmpty || target != null) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (var i = 0; i < _ports.length; i++)
                          InputChip(
                            label: Text(_ports[i].label(_library)),
                            onDeleted: () => setState(() => _ports.removeAt(i)),
                          ),
                        if (target != null) ...[
                          InputChip(
                            label: Text(target.name),
                            onDeleted: () => setState(() {
                              _target = null;
                              _checkFits();
                            }),
                          ),
                          if (target.ports.isNotEmpty)
                            _select(
                              'Target port',
                              _targetPort,
                              {
                                for (final p in inventoryPorts(target))
                                  if (p.raw['id'] is String)
                                    p.raw['id'] as String: p.port.name,
                              },
                              (value) => setState(() {
                                _targetPort = value;
                                _checkFits();
                              }),
                            ),
                          FilterChip(
                            label: const Text('Include specs needed'),
                            selected: _includeUnknown,
                            onSelected: (value) =>
                                setState(() => _includeUnknown = value),
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (target != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      'Checks recorded ports directly or through one owned cable. Length and free cable stock are separate checks.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 9),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!_unavailable)
                        Text(
                          '${visible.length} of ${section.length} ${_cables ? 'cables' : 'items'}',
                        ),
                      if (filters)
                        TextButton(
                          onPressed: () => setState(_reset),
                          child: const Text('Clear filters'),
                        ),
                      if (widget.embedded)
                        TextButton(
                          onPressed: () => setState(_read),
                          child: const Text('Refresh'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_unavailable || visible.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _unavailable
                      ? 'Could not read the Monitor folder.'
                      : (filters
                            ? 'No matching items.'
                            : (_cables
                                  ? 'No cables in inventory. Add one to record its ends.'
                                  : 'No inventory items in the Monitor folder.')),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 242,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: 238,
                ),
                itemCount: visible.length,
                itemBuilder: (_, i) {
                  final item = visible[i];
                  final fit = target == null ? null : _fits[item.id];
                  return _InventoryTile(
                    key: ValueKey('inventory-item-${item.id}'),
                    item: item,
                    photo: widget.photos?.has(item.id) == true
                        ? inventoryThumbnail(
                            FileImage(widget.photos!.file(item.id)),
                          )
                        : null,
                    fit: fit,
                    onOpen: () => _edit(item),
                    onPhoto: widget.photos == null
                        ? null
                        : () => _picture(item),
                    subtitle: _cables
                        ? _cableSubtitle(item)
                        : inventoryFunction(item) ?? inventoryLabel(item.type),
                  );
                },
              ),
            ),
        ],
      ),
    );
    if (widget.embedded) return Material(child: content);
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
      body: content,
    );
  }

  String _cableSubtitle(Item item) {
    final length = item.props['length'];
    final color = item.props['color'];
    final ports = inventoryPorts(item).toList();
    final a = ports.where((p) => p.end == 'A').length;
    final b = ports.where((p) => p.end == 'B').length;
    return [
      if (length?.src != 'unknown' && length?.value != null)
        '${length!.value} ${length.unit ?? ''}'.trim(),
      if (color?.src != 'unknown' && color?.value != null) '${color!.value}',
      'A: $a · B: $b',
      if (ports.length > a + b) '${ports.length - a - b} unassigned',
    ].join(' · ');
  }
}

ImageProvider inventoryThumbnail(FileImage source) =>
    ResizeImage(source, width: 620, height: 440, policy: ResizeImagePolicy.fit);

class _InventoryTile extends StatelessWidget {
  const _InventoryTile({
    super.key,
    required this.item,
    required this.photo,
    required this.fit,
    required this.onOpen,
    required this.onPhoto,
    required this.subtitle,
  });
  final Item item;
  final ImageProvider? photo;
  final InventoryFit? fit;
  final VoidCallback onOpen;
  final VoidCallback? onPhoto;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 0,
      color: theme.colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.zero,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Semantics(
              button: onPhoto != null,
              label: photo == null
                  ? 'Add photo for ${item.name}'
                  : 'Enlarge photo of ${item.name}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onPhoto ?? onOpen,
                child: ColoredBox(
                  color: photo == null
                      ? theme.colorScheme.surfaceContainerHighest
                      : Colors.white,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(7),
                      child: photo == null
                          ? Text(
                              onPhoto == null ? 'No photo' : 'Add photo',
                              style: theme.textTheme.bodySmall,
                            )
                          : Image(
                              image: photo!,
                              fit: BoxFit.contain,
                              width: double.infinity,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, _, _) =>
                                  const Text('Photo unavailable'),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    inventoryLabel(item.state),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: item.state == 'owned' || item.state == 'installed'
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (fit != null)
                    Tooltip(
                      message: fit!.detail,
                      child: Text(
                        fit!.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: fit!.verified
                              ? theme.colorScheme.primary
                              : theme.colorScheme.tertiary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChooseTarget extends StatefulWidget {
  const _ChooseTarget(this.items);
  final List<Item> items;
  @override
  State<_ChooseTarget> createState() => _ChooseTargetState();
}

class _ChooseTargetState extends State<_ChooseTarget> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final items =
        widget.items.where((i) => i.name.toLowerCase().contains(query)).toList()
          ..sort((a, b) => compareInventory(a, b, InventoryOrder.name));
    return AlertDialog(
      title: const Text('Choose compatible equipment'),
      content: SizedBox(
        width: 390,
        height: 260,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(labelText: 'Find equipment'),
              onChanged: (value) =>
                  setState(() => query = value.trim().toLowerCase()),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ListTile(
                    title: Text(item.name),
                    subtitle: Text(
                      '${inventoryPorts(item).length} recorded connectors',
                    ),
                    onTap: () => Navigator.pop(context, item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _InventoryPictureDialog extends StatefulWidget {
  const _InventoryPictureDialog(this.item, this.photos);
  final Item item;
  final InventoryPhotos photos;
  @override
  State<_InventoryPictureDialog> createState() =>
      _InventoryPictureDialogState();
}

class _InventoryPictureDialogState extends State<_InventoryPictureDialog> {
  bool _busy = false;
  int _photoRevision = 0;
  String? _error;

  Future<void> _choose() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final photo = FileImage(widget.photos.file(widget.item.id));
      if (await widget.photos.select(widget.item.id)) {
        await photo.evict();
        await inventoryThumbnail(photo).evict();
        if (mounted) setState(() => _photoRevision++);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : 'Could not open that photo.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final has = widget.photos.has(widget.item.id);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(widget.item.name),
        scrollable: true,
        content: SizedBox(
          width: 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (has)
                SizedBox(
                  height:
                      MediaQuery.sizeOf(context).height
                          .clamp(260, 620)
                          .toDouble() *
                      0.55,
                  child: ColoredBox(
                    color: Colors.white,
                    child: InteractiveViewer(
                      maxScale: 5,
                      child: Image.file(
                        widget.photos.file(widget.item.id),
                        key: ValueKey(_photoRevision),
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) =>
                            const Center(child: Text('Photo unavailable')),
                      ),
                    ),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('Choose a clear picture of this item.'),
                ),
              const SizedBox(height: 7),
              const Text('Photos are stored on this device.'),
              if (_error != null) Text(_error!),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: _busy ? null : _choose,
            child: Text(has ? 'Replace photo…' : 'Choose photo…'),
          ),
          FilledButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
