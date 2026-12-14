import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../theme.dart';
import 'pixels.dart';

// Plugging cables in the room: pick a socket on the thing selected, the
// socket at the other end, then which of your Inventory cables it is
// (desktop Inventory, ChatGPT's) or one not in your inventory yet. The room
// then hangs that cable at its own length (core settleCable) and says when
// it's too short. Design: docs/ARCHITECTURE.md "Room cable routing
// proposal".

/// What the sheet decided.
sealed class CableAction {}

class PlugAction extends CableAction {
  PlugAction(this.cable);
  final RoomCableDecl cable;
}

class UnplugAction extends CableAction {
  UnplugAction(this.id);
  final String id;
}

String _socketName(ShapePort p) => p.label ?? p.id;

String _connName(String kind) => portConnector(kind)?.label ?? kind;

String lengthText(double? mm) {
  if (mm == null) return 'length not known';
  final ft = mm / 304.8;
  return mm >= 1000 ? '${(mm / 1000).toStringAsFixed(mm >= 10000 ? 0 : 1)} m (${ft.toStringAsFixed(ft >= 10 ? 0 : 1)} ft)' : '${(mm / 10).round()} cm';
}

/// The sockets of [o] in [room].
List<ShapePort> socketsOf(Room room, RoomObject o) => shapePorts(room.library.forObject(o.shape, o.kind));

/// Opens the cable sheet for [object]; [items] are the inventory records
/// (only owned two-ended cables are offered).
Future<CableAction?> showCableSheet(BuildContext context, {required Room room, required RoomObject object, required List<Item> items}) =>
    showDialog<CableAction>(context: context, builder: (context) => CableSheet(room: room, object: object, items: items));

class CableSheet extends StatefulWidget {
  const CableSheet({super.key, required this.room, required this.object, required this.items});
  final Room room;
  final RoomObject object;
  final List<Item> items;
  @override
  State<CableSheet> createState() => _CableSheetState();
}

class _CableSheetState extends State<CableSheet> {
  ShapePort? socket;
  (RoomObject, ShapePort)? far;

  Room get room => widget.room;

  @override
  Widget build(BuildContext context) {
    final o = widget.object;
    final (title, body) = switch ((socket, far)) {
      (null, _) => ('Cables on ${o.name}', _sockets()),
      (final s?, null) => ('${_socketName(s)} to…', _farEnds(s)),
      (final s?, final f?) => ('Which cable?', _cables(s, f)),
    };
    return AlertDialog(
      key: const ValueKey('cable-sheet'),
      title: Text(title),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: body))),
      actions: [
        if (socket != null)
          TextButton(
            onPressed: () => setState(() => far != null ? far = null : socket = null),
            child: const Text('Back'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }

  Widget _row(String key, String text, String detail, {VoidCallback? onTap, Widget? trailing}) => InkWell(
        key: ValueKey(key),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text, style: TextStyle(color: px('grey', 12), fontSize: 14)),
                if (detail.isNotEmpty) Text(detail, style: TextStyle(color: px('grey', 9), fontSize: 12)),
              ]),
            ),
            ?trailing,
          ]),
        ),
      );

  Widget _note(String text) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(text, style: TextStyle(color: px('grey', 10), fontSize: 13)));

  /// Step 1: this thing's sockets, what's in each.
  List<Widget> _sockets() {
    final o = widget.object;
    final ports = socketsOf(room, o);
    if (ports.isEmpty) return [_note('${o.name} has no sockets modelled yet.')];
    final plugged = pluggedSockets(room);
    final decls = {for (final c in roomCableDecls(room)) c.id: c};
    final names = {for (final x in room.objects) x.id: x.name};
    final owned = {for (final i in widget.items) i.id: i};
    return [
      for (final p in ports)
        if (plugged['${o.id}/${p.id}'] case final id?)
          () {
            final c = decls[id]!;
            final other = c.from.object == o.id && c.from.port == p.id ? c.to : c.from;
            final otherPort = room.object(other.object) == null ? null : socketsOf(room, room.object(other.object)!).where((x) => x.id == other.port).firstOrNull;
            final what = c.item == null ? 'a cable not in your inventory' : (owned[c.item]?.name ?? 'inventory cable ${c.item}');
            return _row('socket-${p.id}', '${_socketName(p)} · to ${names[other.object] ?? other.object}${otherPort == null ? '' : ' ${_socketName(otherPort)}'}', '$what, ${lengthText(c.length)}',
                trailing: TextButton(key: ValueKey('unplug-${p.id}'), onPressed: () => Navigator.pop(context, UnplugAction(id)), child: const Text('Unplug')));
          }()
        else
          _row('socket-${p.id}', _socketName(p), '${_connName(p.kind)} · empty', onTap: viaFor(p.kind) == null ? null : () => setState(() => socket = p), trailing: const Text('Plug in')),
    ];
  }

  /// Step 2: free sockets elsewhere in the room a cable from [s] can go to.
  List<Widget> _farEnds(ShapePort s) {
    final via = viaFor(s.kind)!;
    final plugged = pluggedSockets(room);
    final inUse = cablesInUse(room);
    final rows = <Widget>[];
    for (final x in room.objects) {
      if (x.id == widget.object.id) continue;
      for (final p in socketsOf(room, x)) {
        if (plugged.containsKey('${x.id}/${p.id}') || cableMismatch(via, s, p) != null) continue;
        final n = ownedCablesBetween(s.kind, p.kind, widget.items, inUse: inUse).length;
        rows.add(_row('far-${x.id}-${p.id}', '${x.name} · ${_socketName(p)}', '${_connName(p.kind)} · ${n == 0 ? 'none of your cables fit' : '$n of your cables fit'}',
            onTap: () => setState(() => far = (x, p))));
      }
    }
    return rows.isEmpty ? [_note('Nothing else in the room has a free socket a ${_connName(s.kind)} cable goes into.')] : rows;
  }

  /// Step 3: which of your cables, or one you don't have in Inventory.
  List<Widget> _cables(ShapePort s, (RoomObject, ShapePort) f) {
    final (x, p) = f;
    final o = widget.object;
    final via = viaFor(s.kind)!;
    final from = CableEnd(o.id, s.id), to = CableEnd(x.id, p.id);
    final choices = ownedCablesBetween(s.kind, p.kind, widget.items, inUse: cablesInUse(room));
    String ends(Item i) {
      final e = cableEnds(i)!;
      return '${_connName(e.a['kind'] as String)} to ${_connName(e.b['kind'] as String)}';
    }

    return [
      _note('${o.name} ${_socketName(s)} to ${x.name} ${_socketName(p)}'),
      if (choices.isEmpty) _note('None of your owned cables in Inventory fit both. Add one on the desktop (Inventory), or plug one in without it.'),
      for (final c in choices)
        _row('cable-${c.item.id}', c.item.name, '${ends(c.item)} · ${lengthText(c.lengthMm)}',
            onTap: () => Navigator.pop(context, PlugAction(cableDeclFor(room, from, to, via: via, choice: c)))),
      const Divider(color: C.line),
      _row('cable-none', 'A cable not in my inventory', 'Hangs with a little slack; its length is an estimate',
          onTap: () => Navigator.pop(context, PlugAction(cableDeclFor(room, from, to, via: via)))),
    ];
  }
}
