import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'desk/icons.dart';
import 'desk/retro.dart';
import 'inventory_catalog.dart';
import 'inventory_models.dart';
import 'inventory_retro.dart';
import 'inventory_editor.dart';
import 'inventory_photos.dart';
import 'room/palette.dart';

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
  InventoryModels? _models;
  int _modelLoad = 0;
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
    _loadModels();
  }

  Future<void> _loadModels() async {
    final load = ++_modelLoad;
    try {
      final models = await InventoryModels.load(widget.store);
      if (mounted && load == _modelLoad) setState(() => _models = models);
    } on Exception {
      if (mounted && load == _modelLoad) setState(() => _models = null);
    }
  }

  ShapeDef? _model(Item item) =>
      _models?.of(item, _products[item.extra['product']]);

  void _refresh() {
    setState(_read);
    _loadModels();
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
      barrierColor: Colors.transparent,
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
    barrierColor: Colors.transparent,
    builder: (context) => InventoryDialog(
      title: const Text('Inventory'),
      content: Text(message),
      actions: [
        InventoryButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _picture(Item item, ShapeDef? model) async {
    final photos = widget.photos;
    if (photos == null && model == null) {
      await _edit(item);
      return;
    }
    await showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) => _InventoryPictureDialog(item, photos, model),
    );
    if (mounted) setState(() {});
  }

  Future<void> _findCompatible() async {
    final choice = await showDialog<Item>(
      context: context,
      barrierColor: Colors.transparent,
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
      barrierColor: Colors.transparent,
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
    width: 130,
    child: InventoryCombo<T>(
      label: label,
      dropdownKey: key,
      value: selected,
      onChanged: update,
      items: [
        if (nullable) const DropdownMenuItem(child: Text('Any')),
        for (final entry in options.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) =>
      InventoryAppearance(child: Builder(builder: _inventory));

  Widget _inventory(BuildContext context) {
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
            (!_photosOnly ||
                widget.photos?.has(item.id) == true ||
                _model(item) != null) &&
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
      color: W.face,
      child: CustomScrollView(
        key: const ValueKey('inventory-scroll'),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(7, 6, 7, 4),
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
                        InventoryTab(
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
                      if (widget.embedded)
                        InventoryButton(
                          onPressed: _refresh,
                          child: const Text('Refresh'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  LayoutBuilder(
                    builder: (context, box) {
                      final search = InventoryInset(
                        child: TextField(
                          key: const ValueKey('inventory-search'),
                          controller: _search,
                          decoration: const InputDecoration(
                            labelText: 'Find an item',
                            hintText: 'Name, function, port, spec...',
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      );
                      final add = InventoryButton(
                        primary: true,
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
                  const SizedBox(height: 5),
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
                      if (widget.photos != null || _models != null)
                        InventoryCheck(
                          label: const Text('With image'),
                          selected: _photosOnly,
                          onSelected: (value) =>
                              setState(() => _photosOnly = value),
                        ),
                      InventoryButton(
                        onPressed: _addPortFilter,
                        child: const Text('Require a connector'),
                      ),
                      InventoryButton(
                        onPressed: _items.isEmpty ? null : _findCompatible,
                        child: const Text('Compatible with...'),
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
                          InventoryTag(
                            label: Text(_ports[i].label(_library)),
                            onDeleted: () => setState(() => _ports.removeAt(i)),
                          ),
                        if (target != null) ...[
                          InventoryTag(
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
                          InventoryCheck(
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
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (filters)
                        InventoryButton(
                          onPressed: () => setState(_reset),
                          child: const Text('Clear filters'),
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
              padding: const EdgeInsets.fromLTRB(7, 0, 7, 8),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 195,
                  crossAxisSpacing: 7,
                  mainAxisSpacing: 7,
                  mainAxisExtent: widget.embedded ? 118 : 174,
                ),
                itemCount: visible.length,
                itemBuilder: (_, i) {
                  final item = visible[i];
                  final model = _model(item);
                  final fit = target == null ? null : _fits[item.id];
                  return _InventoryTile(
                    key: ValueKey('inventory-item-${item.id}'),
                    item: item,
                    photo: widget.photos?.has(item.id) == true
                        ? inventoryThumbnail(
                            FileImage(widget.photos!.file(item.id)),
                          )
                        : null,
                    model: model,
                    fit: fit,
                    onOpen: () => _edit(item),
                    onPhoto: widget.photos == null && model == null
                        ? null
                        : () => _picture(item, model),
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
    final workArea = Bevelled(
      bevel: Bevel.sunken,
      child: Column(
        children: [
          Expanded(child: content),
          Bevelled(
            bevel: Bevel.thinSunken,
            child: Row(
              children: [
                const SizedBox(width: 4),
                Expanded(
                  child: RText(
                    _unavailable
                        ? 'Monitor folder unavailable'
                        : '${visible.length} of ${section.length} ${_cables ? 'cables' : 'items'}',
                    size: 10,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (widget.embedded) return Material(color: W.face, child: workArea);
    return Scaffold(
      appBar: AppBar(
        title: const RText('Inventory', size: 14, color: W.white, bold: true),
        backgroundColor: W.navy,
        foregroundColor: W.white,
        actions: [
          IconButton(
            tooltip: 'Refresh inventory',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: workArea,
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
    required this.model,
    required this.fit,
    required this.onOpen,
    required this.onPhoto,
    required this.subtitle,
  });
  final Item item;
  final ImageProvider? photo;
  final ShapeDef? model;
  final InventoryFit? fit;
  final VoidCallback onOpen;
  final VoidCallback? onPhoto;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final label = photo != null
        ? 'Enlarge photo of ${item.name}'
        : (model != null
              ? 'Enlarge model preview of ${item.name}'
              : 'Add photo for ${item.name}');
    return Bevelled(
      bevel: Bevel.raised,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(5, 4, 5, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RText(item.name, bold: true, size: 11, maxLines: 2),
                  RText(subtitle, size: 10),
                  RText(
                    inventoryLabel(item.state),
                    size: 9,
                    color: item.state == 'owned' || item.state == 'installed'
                        ? W.navy
                        : W.dark,
                  ),
                  if (fit != null)
                    Tooltip(
                      message: fit!.detail,
                      child: RText(
                        fit!.label,
                        size: 9,
                        bold: true,
                        color: fit!.verified ? W.navy : const Color(0xff725400),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Semantics(
              button: onPhoto != null,
              label: label,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onPhoto ?? onOpen,
                child: InventoryInset(
                  fill: photo == null && model == null ? W.light : Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: photo != null
                        ? Image(
                            image: photo!,
                            fit: BoxFit.contain,
                            width: double.infinity,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, _, _) =>
                                const Center(child: Text('Photo unavailable')),
                          )
                        : model != null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: ShapeThumb(model!, fullResolution: true),
                              ),
                              const RText(
                                'Model preview',
                                align: TextAlign.center,
                                size: 9,
                              ),
                            ],
                          )
                        : Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 3,
                              children: [
                                const DeskIconView(DeskIcon.file),
                                RText(
                                  onPhoto == null ? 'No image' : 'Add photo',
                                  align: TextAlign.center,
                                  size: 10,
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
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
    return InventoryDialog(
      title: const Text('Choose compatible equipment'),
      content: SizedBox(
        width: 390,
        height: 260,
        child: Column(
          children: [
            InventoryInset(
              child: TextField(
                decoration: const InputDecoration(labelText: 'Find equipment'),
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
              ),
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
        InventoryButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _InventoryPictureDialog extends StatefulWidget {
  const _InventoryPictureDialog(this.item, this.photos, this.model);
  final Item item;
  final InventoryPhotos? photos;
  final ShapeDef? model;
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
      final photos = widget.photos!;
      final photo = FileImage(photos.file(widget.item.id));
      if (await photos.select(widget.item.id)) {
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
    final photos = widget.photos;
    final has = photos?.has(widget.item.id) ?? false;
    final model = widget.model;
    final Widget? visual = has
        ? Image.file(
            photos!.file(widget.item.id),
            key: ValueKey(_photoRevision),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) =>
                const Center(child: Text('Photo unavailable')),
          )
        : model == null
        ? null
        : ShapeThumb(model, fullResolution: true);
    return PopScope(
      canPop: !_busy,
      child: InventoryDialog(
        title: Text(widget.item.name),
        closable: !_busy,
        width: 740,
        scrollable: true,
        content: SizedBox(
          width: 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (visual != null)
                SizedBox(
                  height:
                      MediaQuery.sizeOf(context).height
                          .clamp(260, 620)
                          .toDouble() *
                      0.55,
                  child: InventoryInset(
                    child: InteractiveViewer(maxScale: 5, child: visual),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('Choose a clear picture of this item.'),
                ),
              const SizedBox(height: 7),
              if (!has && model != null) const Text('Model preview'),
              if (photos != null)
                const Text('Photos are stored on this device.'),
              if (_error != null) Text(_error!),
            ],
          ),
        ),
        actions: [
          if (photos != null)
            InventoryButton(
              onPressed: _busy ? null : _choose,
              child: Text(has ? 'Replace photo...' : 'Choose photo...'),
            ),
          InventoryButton(
            primary: true,
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
