import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../inventory_page.dart';
import '../inventory_photos.dart';
import '../state.dart';
import 'desktop.dart';
import 'icons.dart';

/// Makes the inventory source available to any desktop entry point, including
/// the boot desktop and a room monitor.
class InventoryScope extends InheritedWidget {
  const InventoryScope({super.key, required this.state, required super.child});
  final AppState state;

  static AppState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InventoryScope>()?.state;

  @override
  bool updateShouldNotify(InventoryScope oldWidget) => state != oldWidget.state;
}

DeskApp inventoryDeskApp(AppState state) => DeskApp(
  id: 'inventory',
  title: 'Inventory',
  icon: DeskIcon.store,
  size: const Size(565, 430),
  build: (_, _) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      if (!state.folder.exists) {
        return const Center(
          child: Text('Set up the Monitor folder to open inventory.'),
        );
      }
      return InventoryPage(
        ModelStore(state.folder.root, state.host.id),
        key: ValueKey(state.folder.root),
        photos: InventoryPhotos(state.host.stateDir),
        embedded: true,
      );
    },
  ),
);
