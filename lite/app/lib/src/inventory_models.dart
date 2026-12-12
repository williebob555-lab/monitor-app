import 'package:monitor_core/monitor_core.dart';

import 'room/shapes.dart';

/// Resolves an inventory record to a made model without guessing a variant.
class InventoryModels {
  InventoryModels(this.library, this.rooms);
  final ShapeLibrary library;
  final List<Room> rooms;

  static Future<InventoryModels> load(ModelStore store) async {
    final catalog = await loadShapes(
      store.root,
      store.deviceId,
      publishToRoom: false,
    );
    return InventoryModels(
      catalog.library,
      RoomStore(store.root, store.deviceId).list(),
    );
  }

  ShapeDef? of(Item item, Product? product) {
    final explicit = item.extra['shape'];
    if (explicit is String) {
      if (library[explicit] case final shape?) return shape;
    }

    final placed = <ShapeDef>{};
    final observed = <ShapeDef>{};
    for (final room in rooms) {
      for (final object in room.objects) {
        final shape = library[object.shape ?? object.kind];
        final sameObservedThing =
            item.observes != null &&
            (object.observes == item.observes ||
                object.alsoObserves.contains(item.observes));
        if (shape != null && object.item == item.id) {
          placed.add(shape);
        } else if (shape != null && sameObservedThing) {
          observed.add(shape);
        }
        for (final slot in object.slots) {
          final linkedItem = slot.extra['item'] == item.id;
          if (!linkedItem &&
              (item.observes == null || slot.observes != item.observes)) {
            continue;
          }
          final rackShape = library.forRackSlot(
            product: slot.product,
            name: slot.name,
            face: slot.face,
          );
          if (rackShape != null) {
            (linkedItem ? placed : observed).add(rackShape);
          }
        }
      }
    }

    if (placed.length == 1) return placed.single;
    if (placed.isEmpty && observed.length == 1) return observed.single;

    final productId = product?.id ?? item.extra['product'];
    if (productId is String) {
      final linked = [
        for (final d in library.shapes.values)
          if (d.product == productId || d.id == productId) d,
      ];
      if (linked.length == 1) return linked.single;
      if (linked.length > 1) return null;
    }

    final model = _identity(product?.model), maker = _identity(product?.maker);
    final name = _identity(item.name);
    final matches = [
      for (final d in library.shapes.values)
        if ((model.isNotEmpty &&
                maker.isNotEmpty &&
                model == _identity(d.model) &&
                maker == _identity(d.maker)) ||
            (model.isEmpty &&
                name.isNotEmpty &&
                (name == _identity(d.name) ||
                    (d.maker != null &&
                        d.model != null &&
                        name == _identity('${d.maker} ${d.model}')))))
          d,
    ];
    return matches.length == 1 ? matches.single : null;
  }
}

String _identity(String? value) =>
    (value ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
