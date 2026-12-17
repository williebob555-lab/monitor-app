import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'apps.dart';
import 'desktop.dart';
import 'inventory_window.dart';
import 'retro.dart';

export 'apps.dart' show DeskHost, DeskPlace;
export 'icons.dart' show DeskIcon;

/// The desktop of the computer behind [host], full screen: the camera's
/// zoom into the monitor's glass ([from], screen rect) continues into it.
/// Esc or Start > Shut Down comes back to the room.
Future<void> openDesk(BuildContext context, DeskHost host, {Rect? from, List<String> startOpen = const [], bool instant = false}) {
  final link = DeskLink(host);
  final settings = DeskSettings(host.stateDir)..load();
  return Navigator.of(context)
      .push<void>(PageRouteBuilder(
        opaque: true,
        transitionDuration: instant ? Duration.zero : const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (context, _, _) => DeskPage(host: host, link: link, settings: settings, startOpen: startOpen),
        transitionsBuilder: (context, a, _, child) {
          if (from == null || !from.isFinite || a.isCompleted) return FadeTransition(opacity: a, child: child);
          final size = MediaQuery.sizeOf(context);
          final t = Curves.easeInCubic.transform(a.value);
          final r = Rect.lerp(from, Offset.zero & size, t)!;
          return Stack(children: [
            Positioned.fromRect(rect: r, child: FittedBox(fit: BoxFit.fill, child: SizedBox.fromSize(size: size, child: child))),
          ]);
        },
      ))
      .whenComplete(link.close);
}

class DeskPage extends StatelessWidget {
  const DeskPage({super.key, required this.host, required this.link, required this.settings, this.startOpen = const []});
  final DeskHost host;
  final DeskLink link;
  final DeskSettings settings;
  final List<String> startOpen;
  @override
  Widget build(BuildContext context) => PopScope(
        child: RetroDesk(
          apps: [
            ...deskApps(host, link, settings),
            if (InventoryScope.maybeOf(context) case final state?) inventoryDeskApp(state),
          ],
          machine: host.computer,
          readPreference: (key) => settings.get(key, ''),
          writePreference: settings.set,
          tray: host.watch((context) {
            final status = host.status;
            final level = host.state == null ? host.level : status?.level;
            final colour = switch (level) {
              Level.fault => W.fault,
              Level.warn => W.warn,
              Level.ok when status?.fresh != false => W.ok,
              _ => W.shadow,
            };
            return Semantics(
              label: '${host.computer}: ${status?.title ?? level?.name ?? 'No report'}',
              child: Container(
                key: const ValueKey('desk-status'),
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: colour, border: Border.all(color: W.dark)),
              ),
            );
          }),
          onShutDown: () => Navigator.of(context).pop(),
          startOpen: startOpen,
          pixelScale: int.tryParse(settings.get('pixelScale', '')),
          onPixelScale: (p) => settings.set('pixelScale', p == null ? '' : '$p'),
        ),
      );
}
