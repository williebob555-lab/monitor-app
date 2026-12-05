import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

// A rack slot named the way people name gear finds its painted front.
void main() {
  final lib = ShapeLibrary({
    for (final f in ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json'])
      for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) s.id: s,
  });

  test('model numbers in a slot name pick the one rack shape they belong to', () {
    expect(lib.forRackSlot(name: 'MOTU 828')?.id, 'motu-828-2024');
    expect(lib.forRackSlot(name: 'CPS UPS OR500')?.id, 'cyberpower-or500lcdrm1u');
    expect(ShapeLibrary.panelOf(lib.forRackSlot(name: 'MOTU 828')!, 'front'), 'motu-828-2024-front');
  });

  test('no model number, or a product id that wins', () {
    expect(lib.forRackSlot(name: 'Patch panel'), isNull);
    expect(lib.forRackSlot(name: 'Empty'), isNull);
    expect(lib.forRackSlot(product: 'cyberpower-or500lcdrm1u', name: 'MOTU 828')?.id, 'cyberpower-or500lcdrm1u');
    // A tower UPS is not rack gear, whatever the slot says.
    expect(lib.forRackSlot(product: 'apc-br1500ms2'), isNull);
  });
}
