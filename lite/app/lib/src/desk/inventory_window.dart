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
  menus: (_, _) => const [],
  build: (_, _) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      if (!state.folder.exists) {
        return const Center(
          child: Text('Set up the Monitor folder to open inventory.'),
        );
      }
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xff152565),
        primary: const Color(0xff152565),
        surface: const Color(0xfff8f7f0),
        surfaceContainer: const Color(0xffeeede5),
        surfaceContainerHighest: const Color(0xffe4e5e0),
      );
      final shape = const RoundedRectangleBorder();
      return Theme(
        data: ThemeData(
          colorScheme: scheme,
          fontFamily: 'Inter',
          visualDensity: VisualDensity.compact,
          inputDecorationTheme: const InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.zero),
          ),
          chipTheme: ChipThemeData(shape: shape),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(shape: shape),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(shape: shape),
          ),
        ),
        child: InventoryPage(
          ModelStore(state.folder.root, state.host.id),
          key: ValueKey(state.folder.root),
          photos: InventoryPhotos(state.host.stateDir),
          embedded: true,
        ),
      );
    },
  ),
);
