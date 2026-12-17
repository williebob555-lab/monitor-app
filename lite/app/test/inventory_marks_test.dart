import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/inventory_sort.dart';

void main() {
  test('inventory marks: owned where it stands in your room, could-buy with the store price, virtual for generic things', () {
    final shapes = [
      ...builtinShapes.values,
      for (final f in ['assets/shapes/library.json', 'assets/shapes/equipment.json']) ...parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1,
    ];
    final real = shapes.firstWhere((d) => (d.maker ?? '').isNotEmpty);
    final sold = shapes.firstWhere((d) => (d.maker ?? '').isNotEmpty && d.id != real.id);
    final generic = shapes.firstWhere((d) => (d.maker ?? '').isEmpty && d.id != 'desk');
    final home = Room(id: 'room', name: 'Room', left: 3000, right: 3000)
      ..objects.add(RoomObject(id: 'a', kind: real.kind, name: real.name, shape: real.id, a: 500, b: 500, w: 100, d: 100, h: 100))
      ..objects.add(RoomObject(id: 'd', kind: 'desk', name: 'Desk', a: 1500, b: 1500, w: 1400, d: 700, h: 740));
    final store = Room(id: 'store', name: 'Store', layout: 'closed', left: 9000, right: 9000)
      ..objects.add(RoomObject(id: 's', kind: sold.kind, name: sold.name, shape: sold.id, a: 500, b: 500, w: 100, d: 100, h: 100, own: 'buy'));
    final m = inventoryMarks(shapes, [home, store], priceOf: (o) => o.id == 's' ? '\$129' : null);
    expect(m[real.id], (own: 'owned', price: null));
    expect(m['desk']?.own, 'owned');
    expect(m[sold.id], (own: 'buy', price: '\$129'));
    expect(m[generic.id]?.own, 'virtual');
  });
}
