import 'cables.dart';
import 'library.dart';
import 'model.dart';
import 'room.dart';

// Cables from the inventory, plugged in the room. ChatGPT's desktop
// Inventory records owned cables with an A end and a B end (connector,
// gender) and a length; the room draws cables declared in room.json
// (RoomCableDecl). This joins the two: which owned cables can go between
// two sockets, how long each is in mm, and the declaration that puts one
// in the room (`item` names the inventory record, so one physical cable is
// in one place at a time). Design: docs/ARCHITECTURE.md "Room cable routing
// proposal" (Music setup examples).

/// [cable]'s length in mm from its inventory `length` (mm, cm, m, in, ft);
/// null when it has none or it doesn't read.
double? cableLengthMm(Item cable) {
  final p = cable.props['length'];
  if (p == null || p.src == 'unknown') return null;
  final v = p.value;
  if (v is! num || !v.isFinite || v <= 0) return null;
  final per = switch (p.unit ?? 'ft') {
    'mm' => 1.0,
    'cm' => 10.0,
    'm' => 1000.0,
    'in' => 25.4,
    'ft' => 304.8,
    _ => null,
  };
  return per == null ? null : v * per;
}

/// Whether a cable end with connector [plug] goes into a socket of kind
/// [socket]: a connector id (`iec-c14`, `xlr3`) or a fit shared by several
/// (`jack-635`: any 1/4" plug).
bool plugGoesIn(String plug, String socket, [Library? library]) {
  final lib = library ?? Library.builtIn;
  final p = lib.connectors[plug];
  if (p == null) return false;
  if (lib.connectors.containsKey(socket)) return lib.mates(plug, socket);
  return p.fit == socket;
}

/// The cable kind ([cableVias]) whose ends have connector [kind]'s family.
String? viaFor(String kind, [Library? library]) {
  final c = portConnector(kind, library);
  if (c == null) return null;
  if (viaFamilies[c.family]?.contains(c.family) ?? false) return c.family;
  for (final e in viaFamilies.entries) {
    if (e.value.contains(c.family)) return e.key;
  }
  return null;
}

/// An owned cable that goes between two sockets: its A end in the first
/// socket, or the other way round ([flipped]).
class CableChoice {
  const CableChoice(this.item, {required this.flipped, this.lengthMm});
  final Item item;
  final bool flipped;
  final double? lengthMm;
}

/// The two ends of an inventory cable, when it has exactly one A and one B
/// connector (ChatGPT's rule for a two-ended path: a splitter's sockets
/// don't describe its wiring).
({Map<String, Object?> a, Map<String, Object?> b})? cableEnds(Item cable) {
  if (cable.type != 'cable') return null;
  final ends = [
    for (final p in cable.ports)
      if (p['kind'] is String && (p['kind'] as String).isNotEmpty) p
  ];
  final a = ends.where((p) => p['end'] == 'a').toList(), b = ends.where((p) => p['end'] == 'b').toList();
  if (a.length != 1 || b.length != 1 || ends.length != 2) return null;
  return (a: a.single, b: b.single);
}

/// Inventory items already plugged in somewhere in [room] (by item id).
Set<String> cablesInUse(Room room) => {
      for (final c in roomCableDecls(room))
        if (c.item != null) c.item!
    };

/// The cables you have in [items] (owned or installed) that go from a socket of kind [socketA] to
/// one of kind [socketB], shortest first (unknown lengths last). Cables in
/// [inUse] (plugged in elsewhere) are left out. A cable end that is itself
/// a socket (`receptacle`) doesn't plug into a socket.
List<CableChoice> ownedCablesBetween(String socketA, String socketB, Iterable<Item> items, {Library? library, Set<String> inUse = const {}}) {
  bool fits(Map<String, Object?> end, String socket) => end['gender'] != 'receptacle' && plugGoesIn(end['kind'] as String, socket, library);
  final out = <CableChoice>[];
  for (final item in items) {
    if (!const {'owned', 'installed'}.contains(item.state) || inUse.contains(item.id)) continue;
    final ends = cableEnds(item);
    if (ends == null) continue;
    final len = cableLengthMm(item);
    if (fits(ends.a, socketA) && fits(ends.b, socketB)) {
      out.add(CableChoice(item, flipped: false, lengthMm: len));
    } else if (fits(ends.b, socketA) && fits(ends.a, socketB)) {
      out.add(CableChoice(item, flipped: true, lengthMm: len));
    }
  }
  out.sort((x, y) => (x.lengthMm ?? double.infinity).compareTo(y.lengthMm ?? double.infinity));
  return out;
}

/// The sockets of [room]'s objects that have a plug in them, as
/// `object/port`, with the cable's id.
Map<String, String> pluggedSockets(Room room) => {
      for (final c in roomCableDecls(room))
        for (final e in [c.from, c.to])
          if (e.port != null) '${e.object}/${e.port}': c.id
    };

/// A new cable id for [room].
String newCableId(Room room) {
  final have = {for (final c in roomCableDecls(room)) c.id};
  var n = have.length + 1;
  while (have.contains('cable-$n')) {
    n++;
  }
  return 'cable-$n';
}

/// The declaration that plugs a cable from [from] to [to]: [choice] (an
/// owned inventory cable, with its length and jacket) or, without one, a
/// cable of kind [via] whose length isn't known (drawn with a little slack,
/// marked estimated).
RoomCableDecl cableDeclFor(Room room, CableEnd from, CableEnd to, {required String via, CableChoice? choice, String? id}) {
  final item = choice?.item;
  final dia = item?.props['diameter'];
  final diameter = dia != null && dia.value is num && (dia.unit == null || dia.unit == 'mm') ? (dia.value as num).toDouble() : null;
  return RoomCableDecl(
    id: id ?? newCableId(room),
    from: from,
    to: to,
    via: via,
    length: choice?.lengthMm,
    lengthSrc: item?.props['length']?.src == 'measured' ? 'measured' : 'declared',
    item: item?.id,
    diameter: diameter != null && diameter > 0 ? diameter : null,
  );
}
