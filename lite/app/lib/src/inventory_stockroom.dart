import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'inventory_cable_hook.dart';
import 'room/panel_art.dart';
import 'room/room_icon.dart';
import 'room/scene.dart';

enum StockArea {
  overview('Stockroom', 1260),
  equipment('Gear shelves', 2030),
  cables('Cable wall', 1260),
  rack('Rack display', 440);

  const StockArea(this.label, this.firstBay);
  final String label;
  final double firstBay;
}

class StockroomView extends StatefulWidget {
  const StockroomView({
    super.key,
    required this.area,
    required this.select,
    required this.racks,
    required this.cables,
    required this.gear,
    required this.openItem,
  });
  final StockArea area;
  final ValueChanged<StockArea> select;
  final List<List<RackSlot>> racks;
  final List<Item> cables;
  final List<(Item, ShapeDef)> gear;
  final ValueChanged<String> openItem;

  @override
  State<StockroomView> createState() => _StockroomViewState();
}

class _StockroomViewState extends State<StockroomView>
    with SingleTickerProviderStateMixin {
  static const double _bayWidth = 820;
  late final _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  final _hits = RoomHits();
  RoomCamera? _shown, _start;
  Offset _pan = Offset.zero;

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(StockroomView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.area != oldWidget.area) {
      _start = _shown;
      _pan = Offset.zero;
      _glide.forward(from: 0);
    }
  }

  int _count(StockArea area) => math.max(1, switch (area) {
    StockArea.cables => (widget.cables.length / 6).ceil(),
    StockArea.equipment => (widget.gear.length / 6).ceil(),
    StockArea.rack => widget.racks.length,
    StockArea.overview => 1,
  });

  Offset _clamp(Offset pan) => Offset(
    pan.dx.clamp(-(_count(widget.area) - 1) * _bayWidth - 103, 103),
    pan.dy.clamp(-420, 510),
  );

  void _move(Offset mm) {
    _glide.stop();
    setState(() => _pan = _clamp(_pan + mm));
  }

  void _step(Offset mm) {
    _start = _shown;
    setState(() => _pan = _clamp(_pan + mm));
    _glide.forward(from: 0);
  }

  (Room, Map<String, (StockArea, String?)>) _room(
    RoomCamera camera,
    Size size,
  ) {
    final room = Room(id: 'stockroom', name: 'Stockroom', layout: 'open')
      ..shapes = ShapeLibrary({
        'inventory-pegboard': _pegboard,
        'inventory-wire-shelf': _wireShelf,
      });
    final actions = <String, (StockArea, String?)>{};
    final overview = widget.area == StockArea.overview;
    final areas = overview
        ? [StockArea.equipment, StockArea.cables, StockArea.rack]
        : [widget.area];
    final half = size.width / camera.zoom / 2 + _bayWidth;
    for (final area in areas) {
      final count = _count(area);
      final center = (area.firstBay - camera.target.$1) / _bayWidth;
      final radius = half / _bayWidth;
      final low = overview ? 0 : (center - radius).floor().clamp(0, count - 1);
      final high = overview ? 0 : (center + radius).ceil().clamp(0, count - 1);
      for (var index = low; index <= high; index++) {
        final x = area.firstBay - index * _bayWidth;
        final id = index == 0 ? area.name : '${area.name}-$index';
        final slots = area == StockArea.rack && widget.racks.length > index
            ? widget.racks[index]
            : <RackSlot>[];
        final units = math.max(14, slots.isEmpty ? 0 : slots.last.u.$2);
        final (shape, kind, w, d, h) = switch (area) {
          StockArea.cables => (
            'inventory-pegboard',
            'box',
            720.0,
            320.0,
            1300.0,
          ),
          StockArea.equipment => (
            'inventory-wire-shelf',
            'shelf',
            710.0,
            430.0,
            1270.0,
          ),
          _ => ('rack', 'rack', 580.0, 490.0, rackHeightMm(units)),
        };
        room.objects.add(
          RoomObject(
            id: id,
            kind: kind,
            shape: shape,
            name: area.label,
            a: x,
            b: 500,
            w: w,
            d: d,
            h: h,
            units: area == StockArea.rack ? units : null,
            slots: slots,
          ),
        );
        actions[id] = (area, null);

        if (area == StockArea.cables) {
          for (final (i, item)
              in widget.cables.skip(index * 6).take(6).indexed) {
            final shape = stockHookShape(item);
            room.library.addAll([shape]);
            final (w, d, h) = shape.size;
            final hook = 'stock-cable-$index-$i';
            actions[hook] = (area, item.id);
            room.objects.add(
              RoomObject(
                id: hook,
                shape: shape.id,
                kind: 'cable',
                name: item.name,
                a: x - 215 + (i % 3) * 215,
                b: 453,
                z: (i < 3 ? 1080.0 : 760.0) - 119,
                w: w,
                d: d,
                h: h,
              ),
            );
          }
        }
        if (area == StockArea.equipment) {
          for (final (i, (item, shape))
              in widget.gear.skip(index * 6).take(6).indexed) {
            room.library.addAll([shape]);
            final (w, d, h) = shape.size;
            final scale = math.min(
              1,
              math.min(302 / w, math.min(360 / d, 342 / h)),
            );
            final id = 'stock-gear-$index-$i';
            actions[id] = (area, item.id);
            room.objects.add(
              RoomObject(
                id: id,
                shape: shape.id,
                kind: 'inventory-item',
                name: item.name,
                a: x + (i.isEven ? 170 : -170),
                b: 520,
                z: [859.0, 454.0, 59.0][i ~/ 2],
                w: w * scale,
                d: d * scale,
                h: h * scale,
              ),
            );
          }
        }
      }
    }
    return (room, actions);
  }

  @override
  Widget build(BuildContext context) {
    final overview = widget.area == StockArea.overview;
    return Column(
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).width > 620 ? 275 : 188,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, c) {
              final size = Size(c.maxWidth, c.maxHeight);
              return AnimatedBuilder(
                animation: _glide,
                builder: (context, _) {
                  final pan = _clamp(_pan);
                  final zoom = overview
                      ? math.min(size.width / 2430, size.height / 1450)
                      : math.min(size.width / 800, size.height / 924);
                  final aim = RoomCamera(
                    target: (
                      widget.area.firstBay + pan.dx,
                      500,
                      (widget.area == StockArea.rack ? 540.0 : 735.0) + pan.dy,
                    ),
                    yaw: 270,
                    pitch: 0,
                    zoom: zoom,
                  );
                  final camera = _glide.isAnimating && _start != null
                      ? _start!.lerp(
                          aim,
                          Curves.easeInOut.transform(_glide.value),
                        )
                      : aim;
                  _shown = camera;
                  final (room, actions) = _room(camera, size);
                  return GestureDetector(
                    key: const ValueKey('inventory-stockroom'),
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (drag) => _move(drag.delta / camera.zoom),
                    onTapUp: (tap) {
                      final at = tap.localPosition - size.center(Offset.zero);
                      final fixture = _hits.objectAt(at.dx, at.dy);
                      if (fixture == null) return;
                      final action = actions[fixture.id];
                      if (action == null) return;
                      final (area, item) = action;
                      if (widget.area != area) {
                        widget.select(area);
                      } else if (item != null) {
                        widget.openItem(item);
                      } else if (area == StockArea.rack) {
                        final slot = pickSlot(
                          room,
                          fixture,
                          camera,
                          at.dx,
                          at.dy,
                        );
                        if (slot?.extra['inventoryItem'] case final String id) {
                          widget.openItem(id);
                        }
                      }
                    },
                    child: ClipRect(
                      child: CustomPaint(
                        size: size,
                        painter: RoomPainter(
                          room: room,
                          cam: camera,
                          hits: _hits,
                          tags: false,
                          shell: false,
                          panels: {
                            for (final rack in room.objects.where(
                              (o) => o.kind == 'rack',
                            ))
                              for (final slot in rack.slots)
                                RoomPainter.slotKey(rack, slot):
                                    ?PanelArt.bundledFor(slot),
                          },
                          live: RoomLive(
                            level: (_) => Level.ok,
                            value: (_, _) => null,
                            name: (_) => null,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Wrap(
          spacing: 4,
          alignment: WrapAlignment.center,
          children: [
            for (final area in StockArea.values)
              TextButton(
                onPressed: () => widget.select(area),
                child: Text(
                  area.label,
                  style: TextStyle(
                    fontWeight: area == widget.area
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
                ),
              ),
          ],
        ),
        if (!overview)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (icon, label, move) in [
                (RoomGlyph.back, 'Move left', const Offset(_bayWidth, 0)),
                (RoomGlyph.up, 'Move up', const Offset(0, 340)),
                (RoomGlyph.down, 'Move down', const Offset(0, -340)),
                (RoomGlyph.forward, 'Move right', const Offset(-_bayWidth, 0)),
              ])
                IconButton(
                  tooltip: label,
                  onPressed: () => _step(move),
                  icon: RoomIcon(icon),
                ),
              if (_count(widget.area) > 1)
                Text(
                  'Bay ${(1 - _clamp(_pan).dx / _bayWidth).round().clamp(1, _count(widget.area))} of ${_count(widget.area)}',
                ),
            ],
          ),
      ],
    );
  }
}

final _wireShelf = ShapeDef(
  id: 'inventory-wire-shelf',
  name: 'Wire shelves',
  kind: 'shelf',
  size: (710, 430, 1270),
  palette: {'steel': 'grey.7', 'wire': 'grey.9', 'foot': 'grey.3'},
  parts: [
    for (final (i, (x, y)) in [
      (-342.0, -200.0),
      (-342.0, 200.0),
      (342.0, -200.0),
      (342.0, 200.0),
    ].indexed) ...[
      ShapePart(
        id: 'post-$i',
        shape: 'cylinder',
        at: (x, y, 8),
        size: (20, 20, 1262),
        color: 'steel',
        sides: 12,
      ),
      ShapePart(
        id: 'foot-$i',
        shape: 'cylinder',
        at: (x, y, 0),
        size: (26, 26, 18),
        color: 'foot',
        sides: 12,
      ),
    ],
    for (final z in [51.0, 446.0, 851.0, 1210.0]) ...[
      for (final y in [-200.0, 200.0])
        ShapePart(
          id: 'rail-${z.round()}-${y.round()}',
          shape: 'rbox',
          at: (0, y, z - 11),
          size: (685, 21, 19),
          r: 5,
          color: 'steel',
        ),
      for (final x in [-342.0, 342.0])
        ShapePart(
          id: 'side-${z.round()}-${x.round()}',
          shape: 'rbox',
          at: (x, 0, z - 11),
          size: (20, 410, 19),
          r: 5,
          color: 'steel',
        ),
      for (var i = 0; i < 9; i++)
        ShapePart(
          id: 'wire-${z.round()}-$i',
          shape: 'box',
          at: ((i - 4) * 80.0, 0, z),
          size: (9, 414, 8),
          color: 'wire',
        ),
    ],
  ],
);

final _pegboard = ShapeDef(
  id: 'inventory-pegboard',
  name: 'Cable wall',
  kind: 'box',
  size: (720, 320, 1300),
  palette: {'wood': 'warm.3', 'rail': 'grey.5'},
  parts: [
    ShapePart(
      id: 'board',
      shape: 'box',
      at: (0, -110, 200),
      size: (720, 40, 1100),
      color: 'wood',
      faces: {'front': 'wood'},
    ),
    for (final x in [-300.0, 300.0])
      ShapePart(
        id: x < 0 ? 'left-foot' : 'right-foot',
        shape: 'box',
        at: (x, 0, 0),
        size: (44, 320, 250),
        color: 'wood',
      ),
    for (final z in [760.0, 1080.0])
      for (final x in [-215.0, 0.0, 215.0])
        ShapePart(
          id: 'peg-${z.round()}-${x.round()}',
          shape: 'rbox',
          at: (x, -55, z),
          size: (25, 80, 23),
          r: 5,
          color: 'rail',
        ),
  ],
);
