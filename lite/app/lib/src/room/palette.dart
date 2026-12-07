import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'pixels.dart';
import 'scene.dart';
import 'shapes.dart';

/// The things you can put in a room, as pictures with names, like a
/// creative-mode inventory (Wilson 2026-12-03: "instead of a list of names
/// for objects, create a menu of sorts like the Minecraft creative menu
/// that has pictures and names of the objects that can be dragged into the
/// scene/out of the scene"). Drag a picture into the room to put it there,
/// tap it to put it in a free spot, and drag a thing from the room back
/// onto the palette to put it away.
class RoomPalette extends StatefulWidget {
  const RoomPalette({super.key, required this.catalog, required this.onTap, required this.onMore, this.putAway = false, this.root, this.onDoor, this.onWindow});
  final ShapeCatalog catalog;
  final VoidCallback? onDoor, onWindow;

  /// True while a picture dragged from the palette is over the room: the
  /// thing itself is in the room then, so the picture steps aside.
  static final overRoom = ValueNotifier(false);

  /// True while the palette is open as the full inventory: a big grid of
  /// everything, a few rows deep, instead of the strip (Wilson
  /// 2026-12-06 "I also still need my creative menu of objects"). It
  /// folds back to the strip as soon as a thing is lifted out, so the
  /// room is in view where it is dropped.
  static final full = ValueNotifier(false);
  final ValueChanged<ShapeDef> onTap;
  final VoidCallback onMore;

  /// A thing from the room is being dragged over the palette: dropping it
  /// here puts it away.
  final bool putAway;
  final String? root;

  @override
  State<RoomPalette> createState() => _RoomPaletteState();
}

class _RoomPaletteState extends State<RoomPalette> {
  final _strip = ScrollController(), _tabs = ScrollController();

  @override
  void dispose() {
    _strip.dispose();
    _tabs.dispose();
    super.dispose();
  }

  /// The group shown, or null for everything.
  String? group;
  String query = '';
  bool searching = false;

  List<ShapeDef> get shown {
    final q = query.trim().toLowerCase();
    final seen = <String>{};
    return [
      for (final (name, shapes) in widget.catalog.groups)
        if (group == null || group == name)
          for (final s in shapes)
            if (seen.add(s.id) && (q.isEmpty || s.name.toLowerCase().contains(q) || s.kind.contains(q) || (s.maker ?? '').toLowerCase().contains(q))) s,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final items = shown;
    // Two rows where there is room (tablets, desktops); one on a phone, so
    // the room keeps most of the screen.
    final rows = MediaQuery.sizeOf(context).height >= 900 ? 2 : 1;
    return ValueListenableBuilder(valueListenable: RoomPalette.full, builder: (context, full, _) => Stack(
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  IconButton(
                    tooltip: searching ? 'Close search' : 'Search things',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(searching ? Icons.close : Icons.search, size: 18),
                    onPressed: () => setState(() {
                      searching = !searching;
                      query = '';
                    }),
                  ),
                  Expanded(
                    child: searching
                        ? TextField(
                            autofocus: true,
                            style: TextStyle(color: px('grey', 12), fontSize: 13),
                            decoration: const InputDecoration(isDense: true, hintText: 'Find a thing', border: InputBorder.none),
                            onChanged: (v) => setState(() => query = v),
                          )
                        : SideWheel(
                            controller: _tabs,
                            child: ListView(
                            controller: _tabs,
                            scrollDirection: Axis.horizontal,
                            children: [
                              _tab('All', group == null, () => setState(() => group = null)),
                              for (final (name, _) in widget.catalog.groups) _tab(name, group == name, () => setState(() => group = name)),
                            ],
                          )),
                  ),
                  if (widget.onDoor != null)
                    IconButton(tooltip: 'Add a door', visualDensity: VisualDensity.compact, icon: const Icon(Icons.door_front_door_outlined, size: 18), onPressed: widget.onDoor),
                  if (widget.onWindow != null) IconButton(tooltip: 'Add a window', visualDensity: VisualDensity.compact, icon: const Icon(Icons.window_outlined, size: 18), onPressed: widget.onWindow),
                  IconButton(
                    tooltip: full ? 'Fold the inventory' : 'Open the full inventory',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(full ? Icons.expand_more : Icons.grid_view, size: 18),
                    onPressed: () => RoomPalette.full.value = !full,
                  ),
                  IconButton(tooltip: 'Make or find more', visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_box_outlined, size: 18), onPressed: widget.onMore),
                ],
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: full
                  ? (MediaQuery.sizeOf(context).height * 0.5).clamp(_Tile.height, 6 * _Tile.height + 30)
                  : rows * _Tile.height + (rows - 1) * 6,
              child: items.isEmpty
                  ? Center(
                      child: Text('Nothing matches', style: TextStyle(color: px('grey', 8), fontSize: 13)),
                    )
                  : full
                  ? GridView.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: _Tile.width + 6, mainAxisSpacing: 6, crossAxisSpacing: 6, mainAxisExtent: _Tile.height),
                      itemCount: items.length,
                      itemBuilder: (context, i) => _Tile(items[i], onTap: () => widget.onTap(items[i]), root: widget.root, inGrid: true),
                    )
                  : SideWheel(
                      controller: _strip,
                      child: GridView.builder(
                        controller: _strip,
                        scrollDirection: Axis.horizontal,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: rows, mainAxisSpacing: 6, crossAxisSpacing: 6, mainAxisExtent: _Tile.width),
                        itemCount: items.length,
                        itemBuilder: (context, i) => _Tile(items[i], onTap: () => widget.onTap(items[i]), root: widget.root),
                      ),
                    ),
            ),
          ],
        ),
        if (widget.putAway)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  color: px('red', 1).withValues(alpha: 0.85),
                  border: Border.all(color: px('red', 3), width: 2),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.inventory_2_outlined, color: px('red', 4)),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Let go to put it away',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: px('grey', 13), fontSize: 15),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ));
  }

  Widget _tab(String label, bool on, VoidCallback tap) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: InkWell(
      onTap: tap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? px('grey', 4) : null,
          border: Border(bottom: BorderSide(color: on ? px('cyan', 3) : Colors.transparent, width: 2)),
        ),
        child: Text(label, style: TextStyle(color: on ? px('grey', 13) : px('grey', 9), fontSize: 13)),
      ),
    ),
  );
}

/// One thing in the palette: its picture and its name. Dragging it up
/// carries it into the room; sideways scrolls the palette.
class _Tile extends StatelessWidget {
  const _Tile(this.shape, {required this.onTap, this.root, this.inGrid = false});
  final ShapeDef shape;

  /// In the full inventory, which scrolls up and down: a thing is lifted
  /// by holding it a moment (a quick swipe still scrolls).
  final bool inGrid;
  final VoidCallback onTap;
  final String? root;
  static const width = 84.0, height = 92.0;

  @override
  Widget build(BuildContext context) {
    Widget card({bool lifted = false}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: px('grey', lifted ? 4 : 3),
        border: Border.all(color: px(lifted ? 'cyan' : 'grey', lifted ? 3 : 5)),
      ),
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: ShapeThumb(shape, root: root),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(3, 0, 3, 4),
            child: Text(
              shape.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: px('grey', 11), fontSize: 10.5, height: 1.1),
            ),
          ),
        ],
      ),
    );
    final feedback = Material(
      type: MaterialType.transparency,
      child: ValueListenableBuilder(
        valueListenable: RoomPalette.overRoom,
        builder: (context, over, child) => Opacity(opacity: over ? 0 : 0.85, child: child),
        child: card(lifted: true),
      ),
    );
    Offset anchor(Draggable<Object> d, BuildContext context, Offset position) => const Offset(width / 2, height / 2);
    void lifted() => RoomPalette.full.value = false;
    void dropped(DraggableDetails _) => RoomPalette.overRoom.value = false;
    if (inGrid) {
      return LongPressDraggable<ShapeDef>(
        data: shape,
        delay: const Duration(milliseconds: 160),
        dragAnchorStrategy: anchor,
        feedback: feedback,
        onDragStarted: lifted,
        onDragEnd: dropped,
        child: InkWell(onTap: onTap, child: card()),
      );
    }
    return Draggable<ShapeDef>(
      data: shape,
      affinity: Axis.vertical,
      dragAnchorStrategy: anchor,
      feedback: feedback,
      childWhenDragging: Opacity(opacity: 0.4, child: card()),
      onDragEnd: dropped,
      child: InkWell(onTap: onTap, child: card()),
    );
  }
}

/// A still picture of [shape], drawn by the room painter from the corner
/// view's angle.
class ShapeThumb extends StatelessWidget {
  const ShapeThumb(this.shape, {super.key, this.root});
  final ShapeDef shape;
  final String? root;

  @override
  Widget build(BuildContext context) {
    final s = shape;
    final pad = 40.0;
    final room = Room(id: 'thumb', name: 'Thumb', layout: 'open', left: s.size.$1 + 2 * pad, right: s.size.$2 + 2 * pad, height: s.size.$3 + pad)
      ..shapes = ShapeLibrary({s.id: s})
      ..objects.add(RoomObject(id: 'it', kind: s.kind, name: s.name, a: s.size.$1 / 2 + pad, b: s.size.$2 / 2 + pad, w: s.size.$1, d: s.size.$2, h: s.size.$3, shape: s.id));
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          final cam = objectViewpointFrom(room, room.objects.single, box.maxWidth, box.maxHeight, yaw: RoomCamera.cornerYaw, pitch: 28);
          return CustomPaint(
            size: Size(box.maxWidth, box.maxHeight),
            painter: RoomPainter(
              room: room,
              cam: cam,
              live: RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (_) => null, root: root),
              panels: const {},
              tags: false,
              dpr: MediaQuery.devicePixelRatioOf(context),
              pixel: 1.5,
              thumb: true,
            ),
          );
        },
      ),
    );
  }
}

/// A sideways list that a mouse wheel or trackpad scrolls too, with a
/// scrollbar to drag (Wilson 2026-12-07: "there's no way to scroll on
/// computer").
class SideWheel extends StatelessWidget {
  const SideWheel({super.key, required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent || !controller.hasClients) return;
          final p = controller.position;
          // Up/down on a wheel moves it along; a trackpad's sideways
          // swipe already does.
          final by = e.scrollDelta.dy.abs() > e.scrollDelta.dx.abs() ? e.scrollDelta.dy : e.scrollDelta.dx;
          if (by == 0) return;
          GestureBinding.instance.pointerSignalResolver.register(e, (_) {
            controller.jumpTo((p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent));
          });
        },
        // A mouse drag on a tile carries it into the room, so the mouse
        // scrolls with the wheel and the bar instead.
        child: Scrollbar(controller: controller, thumbVisibility: true, interactive: true, child: child),
      );
}
