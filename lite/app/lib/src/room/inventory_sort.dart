import 'package:monitor_core/monitor_core.dart';

/// How the creative inventory sorts things (Wilson 2026-12-07: a real
/// creative-mode inventory with category tabs, and "generic objects having
/// coloring schemes attached to the object, rather than a bunch of the
/// same object in the menu with color variants").

/// The inventory tabs, in order.
const inventoryTabs = ['Rack gear', 'Computers', 'Audio', 'Instruments', 'Furniture', 'Decor', 'Shapes', 'Other'];

const _computers = {
  'computer', 'tower', 'laptop', 'mini-pc', 'nas', 'monitor', 'keyboard', 'mouse', 'phone', 'tablet', 'router', 'switch', 'sbc',
  'single-board-computer', 'server', 'camera', 'ups', 'container-poster',
};
const _audio = {
  'speaker', 'studio-monitor', 'audio-interface', 'mixer', 'headphones', 'microphone', 'mic-stand', 'amp', 'amplifier', 'bass-amp', 'receiver',
  'eq', 'pedal', 'multi-effects', 'radio',
};
const _instruments = {'guitar', 'bass', 'trombone', 'euphonium', 'piano', 'synth', 'drums', 'violin', 'ukulele'};
const _furniture = {'desk', 'corner-desk', 'table', 'shelf', 'chair', 'seat', 'bed', 'file-cabinet', 'cabinet', 'bookshelf', 'bookcase', 'display-case', 'sofa', 'beanbag', 'wardrobe'};
const _decor = {'plant', 'rug', 'lamp', 'picture', 'poster', 'clock', 'mug', 'plush', 'bin', 'ceiling-light', 'hanger', 'wall-panel', 'door', 'window', 'books'};
const _shapes = {'box', 'beam', 'truss', 'screw', 'panel', 'cylinder'};

/// The tab [d] belongs in.
String categoryOf(ShapeDef d) {
  final k = d.kind;
  if (k == 'rack' || k == 'rack-shelf' || isRackGear(d)) return 'Rack gear';
  if (_instruments.contains(k) || (k.endsWith('-stand') && _instruments.contains(k.substring(0, k.length - 6)))) return 'Instruments';
  if (_audio.contains(k)) return 'Audio';
  if (_computers.contains(k)) return 'Computers';
  if (_furniture.contains(k)) return 'Furniture';
  if (_decor.contains(k)) return 'Decor';
  if (_shapes.contains(k)) return 'Shapes';
  return 'Other';
}

/// The name of [d]'s family without its colour: "Electric guitar" for
/// "Electric guitar · red".
String familyName(ShapeDef d) => d.name.split(' · ').first.trim();

/// The colour or finish that makes [d] one of its family, or null.
String? variantName(ShapeDef d) {
  final i = d.name.indexOf(' · ');
  return i < 0 ? null : d.name.substring(i + 3).trim();
}

/// Things of one family (same kind and name but for the colour) share a
/// tile; their colours are picked on the thing once placed.
String familyKey(ShapeDef d) => '${d.kind}|${familyName(d)}';

/// [shapes] grouped by family, keeping their order (the first of each
/// family stands for it).
List<List<ShapeDef>> families(Iterable<ShapeDef> shapes) {
  final by = <String, List<ShapeDef>>{};
  for (final s in shapes) {
    (by[familyKey(s)] ??= []).add(s);
  }
  return by.values.toList();
}

/// The colour that stands for [d] on a swatch: its body, case or first
/// palette colour, as (ramp, step).
Ink3 swatchOf(ShapeDef d) {
  for (final k in ['body', 'case', 'top', 'finish']) {
    if (d.palette[k] case final c?) return resolveInk(c);
  }
  return d.palette.isEmpty ? ('grey', 5) : resolveInk(d.palette.values.first);
}

/// What a thing in the inventory is to you (Wilson 2026-12-03: owned, could
/// buy with a price tag, or virtual): [own] is one of [ownStates]; [price]
/// is the could-buy price label when a shop has one.
typedef InventoryMark = ({String own, String? price});

/// Each shape's mark, from where it already is: one you have standing as
/// your own in one of your rooms is owned; a real product (a maker on the
/// shape) or one the store sells is could-buy, with the store's price when
/// [priceOf] knows it; everything else (generic furniture, decor, plain
/// shapes) is virtual.
Map<String, InventoryMark> inventoryMarks(Iterable<ShapeDef> shapes, Iterable<Room> spaces, {String? Function(RoomObject o)? priceOf}) {
  final owned = <String>{};
  final sold = <String, String?>{};
  for (final r in spaces) {
    for (final o in r.objects) {
      final id = o.shape ?? o.kind;
      if (!r.closed && o.ownership == 'owned') owned.add(id);
      if (r.closed && o.ownership == 'buy') sold[id] = sold[id] ?? priceOf?.call(o);
    }
  }
  return {
    for (final d in shapes)
      d.id: owned.contains(d.id)
          ? (own: 'owned', price: null)
          : sold.containsKey(d.id) || (d.maker ?? '').isNotEmpty
              ? (own: 'buy', price: sold[d.id])
              : (own: 'virtual', price: null),
  };
}
