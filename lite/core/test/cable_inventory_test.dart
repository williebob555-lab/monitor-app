import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

// Owned cables from the desktop Inventory, plugged between sockets in the
// room (docs/ARCHITECTURE.md "Room cable routing proposal", Music setup).

ShapeDef _box(String id, double w, double d, double h, List<Map<String, Object?>> ports) => ShapeDef.parse({
      'id': id,
      'name': id,
      'kind': id,
      'size': [w, d, h],
      'palette': {'body': 'grey.5'},
      'parts': [
        {'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [w, d, h]},
      ],
      'ports': ports,
    })!;

Room _room() {
  final room = Room(id: 'bench', name: 'Bench', layout: 'open', left: 3000, right: 2000);
  room.shapes = ShapeLibrary()
    ..addAll([
      _box('pedal', 300, 200, 80, [
        {'id': 'amp-out', 'kind': 'jack-635', 'at': [-150, 0, 40], 'dir': [-1, 0, 0], 'label': 'Amp Out'},
      ]),
      _box('amp', 400, 300, 400, [
        {'id': 'input', 'kind': 'jack-635', 'at': [-120, 150, 300], 'dir': [0, 1, 0]},
        {'id': 'power', 'kind': 'iec-c14', 'at': [0, -150, 50], 'dir': [0, -1, 0]},
      ]),
    ]);
  room.objects.addAll([
    RoomObject(id: 'pedal', kind: 'pedal', name: 'Pedal', a: 600, b: 1000, w: 300, d: 200, h: 80),
    RoomObject(id: 'amp', kind: 'amp', name: 'Amp', a: 2500, b: 1000, w: 400, d: 300, h: 400),
  ]);
  return room;
}

/// An inventory cable as the desktop Inventory editor saves it.
Item _cable(String id, String a, String b, {num? length, String unit = 'ft', String state = 'owned', String? aGender = 'plug', String? bGender = 'plug'}) => Item(
      id: id,
      type: 'cable',
      name: id,
      state: state,
      props: {if (length != null) 'length': Prop(length, unit: unit)},
      ports: [
        {'id': 'a1', 'kind': a, 'end': 'a', if (aGender != null) 'gender': aGender, 'dir': 'both'},
        {'id': 'b1', 'kind': b, 'end': 'b', if (bGender != null) 'gender': bGender, 'dir': 'both'},
      ],
    );

void main() {
  test('lengths read in every unit the Inventory offers', () {
    expect(cableLengthMm(_cable('x', 'ts-635', 'ts-635', length: 10)), closeTo(3048, 1e-6));
    expect(cableLengthMm(_cable('x', 'ts-635', 'ts-635', length: 3, unit: 'm')), 3000);
    expect(cableLengthMm(_cable('x', 'ts-635', 'ts-635', length: 18, unit: 'in')), closeTo(457.2, 1e-6));
    expect(cableLengthMm(_cable('x', 'ts-635', 'ts-635', length: 50, unit: 'cm')), 500);
    expect(cableLengthMm(_cable('x', 'ts-635', 'ts-635')), isNull);
  });

  test('plugs go into sockets by fit, both ways round', () {
    expect(plugGoesIn('ts-635', 'jack-635'), isTrue);
    expect(plugGoesIn('trs-635', 'jack-635'), isTrue);
    expect(plugGoesIn('xlr3', 'jack-635'), isFalse);
    expect(plugGoesIn('iec-c13', 'iec-c14'), isTrue);
    expect(plugGoesIn('usb-c', 'iec-c14'), isFalse);
    expect(viaFor('jack-635'), 'audio');
    expect(viaFor('iec-c14'), 'power');
    expect(viaFor('usb-c'), 'usb');
  });

  test('only owned two-ended cables that fit both sockets, free ones, shortest first', () {
    final items = [
      _cable('long-ts', 'ts-635', 'ts-635', length: 20),
      _cable('short-ts', 'ts-635', 'ts-635', length: 3),
      _cable('xlr', 'xlr3', 'xlr3', length: 10),
      _cable('wanted', 'ts-635', 'ts-635', length: 1, state: 'proposed'),
      _cable('jack-socket', 'ts-635', 'ts-635', length: 1, bGender: 'receptacle'),
      _cable('in-use', 'ts-635', 'ts-635', length: 2),
      _cable('power', 'nema-5-15', 'iec-c13', length: 6),
    ];
    final fits = ownedCablesBetween('jack-635', 'jack-635', items, inUse: {'in-use'});
    expect(fits.map((c) => c.item.id), ['short-ts', 'long-ts']);
    // The power cable's IEC end goes in the amp's inlet with its B end.
    final power = ownedCablesBetween('iec-c14', 'nema-5-15', items);
    expect(power.single.item.id, 'power');
    expect(power.single.flipped, isTrue);
  });

  test('an owned cable plugged in the room hangs at its own length, and too short says so', () {
    final room = _room();
    final short = _cable('short-ts', 'ts-635', 'ts-635', length: 3);
    final long = _cable('long-ts', 'ts-635', 'ts-635', length: 15);
    final from = const CableEnd('pedal', 'amp-out'), to = const CableEnd('amp', 'input');

    final choice = ownedCablesBetween('jack-635', 'jack-635', [long]).single;
    plugCable(room, cableDeclFor(room, from, to, via: 'audio', choice: choice));
    final decl = roomCableDecls(room).single;
    expect(decl.item, 'long-ts');
    expect(decl.length, closeTo(4572, 1e-6));
    expect(cableProblems(room), isEmpty);
    expect(cablesInUse(room), {'long-ts'});
    expect(pluggedSockets(room), {'pedal/amp-out': decl.id, 'amp/input': decl.id});
    final hung = roomCables(room, const []).single;
    expect(hung.route!.shortBy, 0);

    // The same cable can't be offered again while it is plugged in.
    expect(ownedCablesBetween('jack-635', 'jack-635', [long], inUse: cablesInUse(room)), isEmpty);

    // Swap it for a 3 ft cable: the pedal is ~1.9 m from the amp, so it's short.
    final swap = ownedCablesBetween('jack-635', 'jack-635', [short]).single;
    plugCable(room, cableDeclFor(room, from, to, via: 'audio', choice: swap, id: decl.id));
    final c = roomCables(room, const []).single;
    expect(roomCableDecls(room).single.item, 'short-ts');
    expect(c.route!.shortBy, greaterThan(500));

    // Without an inventory cable: no length, drawn with slack, estimated.
    unplugCable(room, decl.id);
    plugCable(room, cableDeclFor(room, from, to, via: 'audio'));
    final est = roomCableDecls(room).single;
    expect(est.item, isNull);
    expect(est.length, isNull);
    expect(roomCables(room, const []).single.route!.shortBy, 0);
  });
}
