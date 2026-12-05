import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import '../widgets.dart';
import 'editor.dart' show roomDimensions;
import 'outline_editor.dart';
import 'panel_art.dart';
import 'pixel_profiles.dart';
import 'pixels.dart';
import 'scene.dart';
import 'socket_enclosure_form.dart';

/// Every shape the room view can draw, grouped for the tray: the built-in
/// furniture, the bundled equipment sets (assets/shapes/*.json, made from
/// published spec sheets) and the shared folder's own (model/shapes/).
class ShapeCatalog {
  ShapeCatalog(this.library, this.groups);
  final ShapeLibrary library;

  /// (group name, shapes), in tray order.
  final List<(String, List<ShapeDef>)> groups;

  static ShapeCatalog builtin() => ShapeCatalog(ShapeLibrary.builtin, [('Furniture and basics', _builtinGroup())]);

  static List<ShapeDef> _builtinGroup() => [for (final d in builtinShapes.values) if (!const {'door', 'window'}.contains(d.id)) d];
}

/// Loads the catalog, taking in anything waiting in `shapes/inbox/` first,
/// and makes it the library every room draws with.
Future<ShapeCatalog> loadShapes(String? root, String me) async {
  final groups = <(String, List<ShapeDef>)>[('Furniture and basics', ShapeCatalog._builtinGroup())];
  final lib = ShapeLibrary();
  try {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final sets = manifest.listAssets().where((a) => a.startsWith('assets/shapes/') && a.endsWith('.json')).toList()..sort();
    for (final a in sets) {
      final j = jsonDecode(await rootBundle.loadString(a));
      final (good, _) = parseShapeSet(j);
      lib.addAll(good);
      groups.add((j is Map && j['name'] is String ? j['name'] as String : a.split('/').last, good));
    }
    await Textures.loadShapeFaces();
  } catch (_) {
    // No bundled sets (tests, or a build without them): built-ins only.
  }
  if (root != null) {
    try {
      takeInShapes(root, me);
      final mine = ShapeStore(root, me).list();
      lib.addAll(mine);
      if (mine.isNotEmpty) groups.add(('Your shapes', mine));
    } catch (_) {}
  }
  ShapeLibrary.active = lib;
  return ShapeCatalog(lib, groups);
}

/// One shape on its own, turning under the finger: what the room view will
/// draw, before it goes into a room.
class ShapeView extends StatefulWidget {
  const ShapeView(this.shape, {super.key, this.root, this.faceArt = const {}});
  final ShapeDef shape;
  final String? root;
  final Map<String, PanelArt> faceArt;

  @override
  State<ShapeView> createState() => _ShapeViewState();
}

class _ShapeViewState extends State<ShapeView> {
  double _yaw = RoomCamera.cornerYaw;
  double _pitch = 28;

  @override
  Widget build(BuildContext context) {
    final s = widget.shape;
    // An open floor just bigger than the thing, the thing in the middle.
    final pad = 200.0;
    final room = Room(id: 'preview', name: 'Preview', layout: 'open', left: s.size.$1 + 2 * pad, right: s.size.$2 + 2 * pad, height: s.size.$3 + pad)
      ..shapes = (ShapeLibrary({s.id: s}))
      ..objects.add(RoomObject(id: 'it', kind: s.kind, name: s.name, a: s.size.$1 / 2 + pad, b: s.size.$2 / 2 + pad, w: s.size.$1, d: s.size.$2, h: s.size.$3, shape: s.id));
    return LayoutBuilder(builder: (context, box) {
      final cam = objectViewpointFrom(room, room.objects.single, box.maxWidth, box.maxHeight, yaw: _yaw, pitch: _pitch);
      return GestureDetector(
        onPanUpdate: (d) => setState(() {
          _yaw = (_yaw - d.delta.dx * 0.5) % 360;
          _pitch = (_pitch + d.delta.dy * 0.3).clamp(-70.0, 89.0);
        }),
        child: ClipRect(child: CustomPaint(
          size: Size(box.maxWidth, box.maxHeight),
          painter: RoomPainter(
            room: room,
            cam: cam,
            live: RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (_) => null, root: widget.root),
            panels: const {},
            faceArt: widget.faceArt,
            tags: false,
            shell: _pitch >= 0,
            dpr: MediaQuery.devicePixelRatioOf(context),
            pixel: RoomPainter.pixelFor(Size(box.maxWidth, box.maxHeight)),
            openAll: true,
          ),
        )),
      );
    });
  }
}

/// Looking at one shape: the turning preview, where its sizes came from,
/// and (with [edit]) the file itself, checked as you type, with the local
/// model to draft one from a description.
class ShapePage extends StatefulWidget {
  const ShapePage({super.key, this.shape, required this.root, required this.me, this.edit = false});
  final ShapeDef? shape;
  final String? root;
  final String me;
  final bool edit;

  @override
  State<ShapePage> createState() => ShapePageState();
}

class ShapePageState extends State<ShapePage> {
  late final TextEditingController text = TextEditingController(text: prettyShapeJson(widget.shape?.toJson() ?? _blank));
  final describe = TextEditingController();
  ShapeDef? shape;
  List<String> problems = const [];
  String? asking, note;
  Timer? _poll;

  static final _blank = builtinShapeJson.firstWhere((j) => j['id'] == 'box');

  @override
  void initState() {
    super.initState();
    shape = widget.shape;
    if (widget.edit) check();
  }

  @override
  void dispose() {
    _poll?.cancel();
    text.dispose();
    describe.dispose();
    super.dispose();
  }

  /// Re-reads the text: the preview follows whenever it is valid.
  void check() {
    Object? j;
    try {
      j = jsonDecode(text.text);
    } catch (e) {
      setState(() => problems = ['Not JSON yet: ${e is FormatException ? e.message : e}']);
      return;
    }
    final p = <String>[];
    final s = readAuthoredShape(j, p);
    if (s != null) p.addAll(PixelProfiles.of(s).problems);
    setState(() {
      problems = p;
      if (s != null && p.isEmpty) shape = s;
    });
  }

  /// Asks the local model (alpha or beta) to draft a shape.
  void ask({bool measured = false}) {
    final root = widget.root;
    final d = describe.text.trim();
    if (root == null || d.isEmpty) return;
    final id = measured
        ? requestAi(root, widget.me, 'equipment', text: d, small: true)
        : requestAi(root, widget.me, 'shape', text: '''
$d

Model the whole solid and the visible hardware from front, side and back
references. Give flat faces a material and add texture only where it
describes a real surface. Keep sockets and controls seated in the case.
For a curved solid, make one box part for its measured envelope and add
"x-pixel-profiles": [{"part": "body", "outline": [[0.1,0],[0.9,0],[1,0.3],[0.8,1],[0.1,0.9],[0,0.4]], "bevel": 0.14}].
Each outline point is [x across the front, z up] from 0 to 1 inside the
part. Use a simple outline of 3 to 160 points without repeating the first
point. The app gives it a front, back, sides and bevel from the part depth.
Adjust the outline to the specific object. Use full parts for hardware
that protrudes. Use "x-pixel-rods" for a round part that bends, with entries
{"part": "rod", "diameter": 0.1, "path": [[0.5,0.5,0],[0.6,0.3,1]]}.
Give it an envelope part named "rod". Diameter is relative to the part's
smallest dimension. Each path point is normalized [x,y,z].
Mark dimensions estimated when you have no measurements.
''');
    setState(() {
      asking = id;
      note = 'Asked the local model. It answers within a few minutes when wc-alpha or wc-beta is up.';
    });
    var tries = 0;
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (t) {
      final a = aiAnswer(root, id);
      if (a == null) {
        if (++tries > 100) {
          t.cancel();
          setState(() => note = 'No answer yet. The request stays in the folder and is answered when a model is up.');
        }
        return;
      }
      t.cancel();
      final draft = a['recipe'] ?? a['shape'] ?? a['draft'];
      final rejected = (a['problems'] as List?)?.whereType<String>().toList() ?? const <String>[];
      setState(() {
        asking = null;
        note = a['error'] != null
            ? 'The model could not answer: ${a['error']}'
            : a['shape'] != null
                ? 'Drafted by ${a['model']}. Compare it with the product references.'
                : 'The model needs more information or a corrected draft.';
        if (draft != null) text.text = prettyShapeJson(draft);
      });
      if (draft != null) check();
      if (rejected.isNotEmpty) setState(() => problems = rejected);
    });
  }

  Future<void> trace() async {
    final next = await traceShape(context);
    if (next == null || !mounted) return;
    text.text = prettyShapeJson(next.toJson());
    check();
  }

  Future<void> startWithSocket() async {
    final draft = await buildSocketEnclosure(context);
    if (draft == null || !mounted) return;
    text.text = prettyShapeJson(draft);
    check();
  }

  void save() {
    final root = widget.root, s = shape;
    if (root == null || s == null || problems.isNotEmpty) return;
    try {
      ShapeStore(root, widget.me).put(s);
      ShapeLibrary.active.addAll([s]);
      setState(() => note = 'Saved to your shapes.');
    } catch (e) {
      setState(() => note = 'Could not save: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = shape;
    final ok = problems.isEmpty && s != null;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        title: Text(widget.edit ? 'Make a shape' : (s?.name ?? 'Shape'), overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.edit && widget.root != null) IconButton(tooltip: 'Save to my shapes', onPressed: ok ? save : null, icon: const Icon(Icons.save_outlined)),
          if (s != null) IconButton(tooltip: 'Put it in the room', onPressed: ok ? () => Navigator.of(context).pop(s) : null, icon: const Icon(Icons.add_box_outlined)),
        ],
      ),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth > 700;
        final view = s == null ? const SizedBox() : Padding(
          padding: const EdgeInsets.all(12),
          child: DecoratedBox(
            decoration: const BoxDecoration(color: C.bg, border: panelBorder),
            child: Padding(padding: const EdgeInsets.all(2), child: ShapeView(s, root: widget.root)),
          ),
        );
        final info = ListView(padding: const EdgeInsets.all(12), children: [
          if (s != null) Section('Dimensions and sources', Column(crossAxisAlignment: CrossAxisAlignment.start, children: _about(s))),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(note!, style: TextStyle(color: px('cyan', 3), fontSize: 13))),
          if (widget.edit) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: trace, icon: const Icon(Icons.gesture), label: const Text('Start from an outline'),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: startWithSocket, icon: const Icon(Icons.settings_input_component),
                label: const Text('Start with a recessed socket'),
              ),
            ),
            if (widget.root != null)
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: describe,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Describe it (or paste the spec sheet)', isDense: true),
                  ),
                ),
                PopupMenuButton<bool>(
                  tooltip: 'Ask the local model',
                  enabled: asking == null,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  onSelected: (measured) => ask(measured: measured),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: true, child: Text('Draft measured equipment')),
                    PopupMenuItem(value: false, child: Text('Draft a freeform shape')),
                  ],
                ),
              ]),
            for (final p in problems) Text(p, style: TextStyle(color: px('amber', 3), fontSize: 12)),
            const SizedBox(height: 8),
            TextField(
              controller: text,
              onChanged: (_) => check(),
              maxLines: null,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: const InputDecoration(labelText: 'Shape file (docs/SHAPES.md)'),
            ),
          ],
        ]);
        return wide
            ? Row(children: [Expanded(flex: 3, child: view), Expanded(flex: 2, child: info)])
            : Column(children: [SizedBox(height: box.maxHeight * 0.45, child: view), Expanded(child: info)]);
      }),
    );
  }

  List<Widget> _about(ShapeDef s) {
    final t = TextStyle(color: px('grey', 10), fontSize: 13);
    final model = [if (s.maker != null) s.maker!, if (s.model != null) s.model!].join(' ');
    final basis = switch (s.basis) {
      'measured' => 'Measured',
      'spec' => 'Sizes from a published spec sheet',
      'estimated' => 'Sizes estimated',
      _ => 'Sizes guessed',
    };
    return [
      if (model.isNotEmpty && model.toLowerCase() != s.name.toLowerCase()) ...[
        Text(model, style: pixelLabel),
        const SizedBox(height: 6),
      ],
      Text('${roomDimensions(s.size.$1, s.size.$2, s.size.$3)} (w × d × h), ${s.parts.length} part${s.parts.length == 1 ? '' : 's'}', style: t),
      Text(basis, style: TextStyle(color: s.basis == 'measured' || s.basis == 'spec' ? px('green', 3) : px('amber', 3), fontSize: 13)),
      for (final src in s.sources) _source(src),
    ];
  }
  Widget _source(ShapeSource source) {
    final uri = Uri.tryParse(source.url ?? '');
    final web = uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;
    final label = [source.what, web ? uri.host : source.note, if (source.seen != null) 'read ${source.seen}']
        .whereType<String>().join(' · ');
    return InkWell(
      onTap: web ? () => launchUrl(uri, mode: LaunchMode.externalApplication) : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(alignment: Alignment.centerLeft, child: Text(label, style: TextStyle(color: web ? C.focus : C.muted, fontSize: 12))),
      ),
    );
  }
}

/// The tray's full list: every shape by group, searchable. Returns the one
/// picked, or null.
Future<ShapeDef?> pickShape(BuildContext context, ShapeCatalog catalog, {String? root, required String me}) {
  return showModalBottomSheet<ShapeDef>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _ShapePicker(catalog: catalog, root: root, me: me),
  );
}

class _ShapePicker extends StatefulWidget {
  const _ShapePicker({required this.catalog, required this.root, required this.me});
  final ShapeCatalog catalog;
  final String? root;
  final String me;
  @override
  State<_ShapePicker> createState() => _ShapePickerState();
}

class _ShapePickerState extends State<_ShapePicker> {
  String q = '';

  bool _match(ShapeDef s) {
    if (q.isEmpty) return true;
    final hay = [s.name, s.kind, s.maker ?? '', s.model ?? '', ...s.tags].join(' ').toLowerCase();
    return q.toLowerCase().split(' ').where((w) => w.isNotEmpty).every(hay.contains);
  }

  Future<void> _open(ShapeDef? s, {bool edit = false}) async {
    final picked = await Navigator.of(context).push<ShapeDef>(MaterialPageRoute(builder: (_) => ShapePage(shape: s, root: widget.root, me: widget.me, edit: edit)));
    if (picked != null && mounted) Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    final groups = [
      for (final (name, shapes) in widget.catalog.groups) (name, shapes.where(_match).toList()),
    ];
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 0), child: Text('Shapes', style: pixelTitle)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(children: [
              Expanded(
                child: TextField(
                  autofocus: false,
                  onChanged: (v) => setState(() => q = v),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search shapes', isDense: true),
                ),
              ),
              TextButton.icon(onPressed: () => _open(null, edit: true), icon: const Icon(Icons.add), label: const Text('Make one')),
            ]),
          ),
          Expanded(
            child: ListView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, children: [
              if (groups.every((group) => group.$2.isEmpty))
                const Padding(padding: EdgeInsets.all(16), child: Text('No shapes match this search.')),
              for (final (name, shapes) in groups)
                if (shapes.isNotEmpty) ...[
                  Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(name, style: pixelLabel.copyWith(color: C.muted))),
                  for (final s in shapes)
                    ListTile(
                      title: Text(s.name),
                      subtitle: Text('${s.size.$1.round()} x ${s.size.$2.round()} x ${s.size.$3.round()} mm${s.basis == 'spec' ? ' · spec sheet' : s.basis == 'measured' ? ' · measured' : ''}'),
                      onTap: () => Navigator.of(context).pop(s),
                      trailing: IconButton(tooltip: 'Preview ${s.name}', icon: const Icon(Icons.threed_rotation), onPressed: () => _open(s)),
                    ),
                ],
            ]),
          ),
        ]),
      ),
    );
  }
}
