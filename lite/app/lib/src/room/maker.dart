// Make your own thing for the room (Wilson's step 6): snap boxes and
// cylinders together, drag to size them, colour them, mark the thing owned
// or virtual, and save it as a shape file that goes in the room and the
// inventory like any other.
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../theme.dart';
import 'pixels.dart';
import 'shapes.dart' show ShapeView;
import 'up_close.dart' show PxButton;

/// Opens the maker; gives the saved shape (already in the library and,
/// with a folder, in `model/shapes/`), or null.
Future<ShapeDef?> makeThing(BuildContext context, {String? root, required String me, ShapeDef? from}) =>
    Navigator.of(context).push<ShapeDef>(MaterialPageRoute(builder: (_) => MakerPage(root: root, me: me, from: from)));

class MakerPage extends StatefulWidget {
  const MakerPage({super.key, this.root, required this.me, this.from});
  final String? root;
  final String me;

  /// A made thing to change instead of starting from one box.
  final ShapeDef? from;

  @override
  State<MakerPage> createState() => MakerPageState();
}

/// What a made thing is, for its inventory tab: (label, kind).
const madeKinds = [('Furniture', 'table'), ('Shelf', 'shelf'), ('Cabinet', 'cabinet'), ('Lamp', 'lamp'), ('Plant', 'plant'), ('Decor', 'picture'), ('Shape', 'box')];

const _primNames = {'box': 'Box', 'rbox': 'Rounded', 'cylinder': 'Cylinder', 'wedge': 'Wedge'};

/// The colours offered: three steps of every ramp, dark to light.
final makerColours = [
  for (final e in ramps.entries)
    for (final s in {e.value.length ~/ 4, e.value.length ~/ 2, e.value.length - 2}) '${e.key}.$s',
];

class MakerPageState extends State<MakerPage> {
  late final ShapeDraft draft = widget.from == null ? ShapeDraft() : ShapeDraft.of(widget.from!);
  late final TextEditingController name = TextEditingController(text: widget.from?.name ?? 'My thing');
  late String kind = widget.from?.kind ?? 'table';
  late String own = widget.from?.tags.contains('owned') ?? false ? 'owned' : 'virtual';
  String? note;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  String get _id {
    if (widget.from != null) return widget.from!.id;
    return madeShapeId(name.text, ShapeLibrary.active.shapes.keys.toSet());
  }

  ShapeDef get shape => draft.toShape(id: _id, name: name.text.trim().isEmpty ? 'My thing' : name.text.trim(), kind: kind, own: own);

  void change(void Function() f) => setState(() {
        f();
        note = null;
      });

  /// Saves the thing and goes back with it.
  void save() {
    final s = shape;
    final problems = validateShape(s.toJson());
    if (problems.isNotEmpty) {
      setState(() => note = problems.first);
      return;
    }
    final root = widget.root;
    try {
      if (root != null) ShapeStore(root, widget.me).put(s);
      ShapeLibrary.active.addAll([s]);
    } catch (e) {
      setState(() => note = 'Could not save: $e');
      return;
    }
    Navigator.of(context).pop(s);
  }

  @override
  Widget build(BuildContext context) {
    final s = shape;
    final p = draft.part;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        title: const Text('Make a thing'),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: PxButton(widget.root == null ? 'Put it in' : 'Save and put it in', key: const Key('maker-save'), onPressed: save),
          ),
        ],
      ),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth > 760;
        final view = Padding(
          padding: const EdgeInsets.all(12),
          child: DecoratedBox(
            decoration: const BoxDecoration(color: C.bg, border: Border.fromBorderSide(BorderSide(color: C.edge))),
            child: Padding(padding: const EdgeInsets.all(2), child: ShapeView(s, key: const Key('maker-view'), root: widget.root)),
          ),
        );
        final tools = ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
          _label('Parts'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (i, q) in draft.parts.indexed)
              PxButton('${i + 1} ${_primNames[q.prim]}', key: Key('maker-part-$i'), on: i == draft.picked, onPressed: () => change(() => draft.picked = i)),
          ]),
          _label('Add against part ${draft.picked + 1}'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (side, label) in const [(Snap.top, 'On top'), (Snap.left, 'Left'), (Snap.right, 'Right'), (Snap.front, 'Front'), (Snap.back, 'Back')])
              PxButton(label, key: Key('maker-add-${side.name}'), onPressed: () => change(() => draft.add(p.prim, side))),
            PxButton('Remove', key: const Key('maker-remove'), quiet: true, onPressed: draft.parts.length > 1 ? () => change(draft.remove) : null),
          ]),
          _label('Part ${draft.picked + 1} is a'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final prim in ShapeDraft.prims)
              PxButton(_primNames[prim]!, key: Key('maker-prim-$prim'), on: p.prim == prim, onPressed: () => change(() => p.prim = prim)),
          ]),
          _label('Size (drag left or right)'),
          DragStrip('Wide', p.size.$1, key: const Key('maker-wide'), onDrag: (mm) => change(() => draft.resize(mm, 0, 0))),
          DragStrip('Deep', p.size.$2, key: const Key('maker-deep'), onDrag: (mm) => change(() => draft.resize(0, mm, 0))),
          DragStrip('Tall', p.size.$3, key: const Key('maker-tall'), onDrag: (mm) => change(() => draft.resize(0, 0, mm))),
          _label('Place (drag left or right)'),
          DragStrip('Across', p.at.$1, signed: true, key: const Key('maker-across'), onDrag: (mm) => change(() => draft.move(mm, 0, 0))),
          DragStrip('Back', p.at.$2, signed: true, key: const Key('maker-back'), onDrag: (mm) => change(() => draft.move(0, mm, 0))),
          DragStrip('Up', p.at.$3, key: const Key('maker-up'), onDrag: (mm) => change(() => draft.move(0, 0, mm))),
          _label('Colour of part ${draft.picked + 1}'),
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final c in makerColours)
              Semantics(
                button: true,
                label: c,
                selected: p.colour == c,
                child: GestureDetector(
                  key: Key('maker-colour-$c'),
                  onTap: () => change(() => p.colour = c),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: _ink(c),
                      border: Border.all(color: p.colour == c ? px('cyan', 4) : C.line, width: p.colour == c ? 3 : 1),
                    ),
                  ),
                ),
              ),
          ]),
          _label('Name'),
          TextField(key: const Key('maker-name'), controller: name, onChanged: (_) => setState(() {}), decoration: const InputDecoration(isDense: true)),
          _label('What it is'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (label, k) in madeKinds) PxButton(label, key: Key('maker-kind-$k'), on: kind == k, onPressed: () => change(() => kind = k)),
          ]),
          _label('Is it real?'),
          Wrap(spacing: 6, children: [
            PxButton('I own it', key: const Key('maker-owned'), on: own == 'owned', onPressed: () => change(() => own = 'owned')),
            PxButton('Virtual (just for the look)', key: const Key('maker-virtual'), on: own == 'virtual', onPressed: () => change(() => own = 'virtual')),
          ]),
          const SizedBox(height: 10),
          Text('${s.size.$1.round()} x ${s.size.$2.round()} x ${s.size.$3.round()} mm, ${s.parts.length} part${s.parts.length == 1 ? '' : 's'}', style: pixelLabel.copyWith(color: C.muted)),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(note!, style: TextStyle(color: px('amber', 3), fontSize: 13))),
        ]);
        return wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(flex: 3, child: view), SizedBox(width: 380, child: tools)])
            : Column(children: [SizedBox(height: box.maxHeight * .42, child: view), Expanded(child: tools)]);
      }),
    );
  }

  static Widget _label(String t) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text(t, style: pixelLabel.copyWith(color: C.muted)));

  static Color _ink(String c) {
    final i = c.lastIndexOf('.');
    return px(c.substring(0, i), int.parse(c.substring(i + 1)));
  }
}

/// A strip you drag sideways to change a size or place by whole mm (2 mm a
/// pixel, 10 mm steps), with its value on it. Works with a mouse and a
/// finger alike; the arrows nudge by 10 mm.
class DragStrip extends StatefulWidget {
  const DragStrip(this.label, this.value, {super.key, required this.onDrag, this.signed = false});
  final String label;
  final double value;
  final void Function(double mm) onDrag;
  final bool signed;

  @override
  State<DragStrip> createState() => _DragStripState();
}

class _DragStripState extends State<DragStrip> {
  double _carry = 0;

  @override
  Widget build(BuildContext context) {
    final v = widget.value.round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        PxButton('<', quiet: true, onPressed: () => widget.onDrag(-10)),
        Expanded(
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) {
                _carry += d.delta.dx * 2;
                final step = (_carry / 10).truncateToDouble() * 10;
                if (step != 0) {
                  _carry -= step;
                  widget.onDrag(step);
                }
              },
              onHorizontalDragEnd: (_) => _carry = 0,
              child: Container(
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: C.raised, border: Border.all(color: C.edge)),
                child: Text('${widget.label}  ${widget.signed && v > 0 ? '+' : ''}$v mm', style: pixelLabel.copyWith(color: C.text, fontSize: 12)),
              ),
            ),
          ),
        ),
        PxButton('>', quiet: true, onPressed: () => widget.onDrag(10)),
      ]),
    );
  }
}
