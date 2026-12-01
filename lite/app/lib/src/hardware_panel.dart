import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'room/panel_art.dart';

/// The artwork assigned to a monitored device in the same room Home opens.
/// Conflicting front assignments leave the device with its usual icon.
Map<String, String> livePanelDirs(
  SyncFolder folder,
  String myId,
  Assessment assessment,
) {
  if (!folder.exists) return const {};
  final room = RoomStore(folder.root, myId).list().where((room) => room.walled).firstOrNull;
  if (room == null) return const {};
  final byDevice = <String, Set<String>>{};
  for (final object in room.objects) {
    for (final slot in object.slots) {
      final id = slot.observes;
      if (slot.face != 'front' || id == null) continue;
      if (panelDirFor(folder.root, slot) case final dir?) {
        byDevice.putIfAbsent(id, () => {}).add(dir);
      }
    }
  }
  for (final machine in assessment.machines) {
    final ids = machine.systems.map((system) => system.report.id).toList();
    final panels = {for (final id in ids) ...?byDevice[id]};
    if (panels.isNotEmpty) {
      for (final id in ids) {
        byDevice[id] = panels;
      }
    }
  }
  return {
    for (final entry in byDevice.entries)
      if (entry.value.length == 1) entry.key: entry.value.single,
  };
}

class HardwarePanel extends StatefulWidget {
  const HardwarePanel(
    this.dir,
    this.status, {
    required this.fallback,
    super.key,
  });

  final String dir;
  final DeviceStatus status;
  final Widget fallback;

  @override
  State<HardwarePanel> createState() => _HardwarePanelState();
}

class _HardwarePanelState extends State<HardwarePanel> {
  late Future<PanelArt?> _art = PanelArt.load(widget.dir);

  @override
  void didUpdateWidget(HardwarePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dir != widget.dir ||
        !identical(oldWidget.status.report, widget.status.report)) {
      _art = PanelArt.load(widget.dir);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PanelArt?>(
    future: _art,
    builder: (context, snapshot) {
      final art = snapshot.data;
      if (art == null || art.info.dir != widget.dir) {
        return Center(child: widget.fallback);
      }
      return ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            key: ValueKey('faceplate:${widget.status.report.id}'),
            painter: _HardwarePanelPainter(
              art,
              widget.status,
              MediaQuery.devicePixelRatioOf(context),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
    },
  );
}

class _HardwarePanelPainter extends CustomPainter {
  const _HardwarePanelPainter(this.art, this.status, this.pixelRatio);

  final PanelArt art;
  final DeviceStatus status;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = art.image.width;
    final h = art.image.height;
    final scale = crispZoom(
      math.min(size.width / w, size.height / h),
      pixelRatio,
      artPerMm: 1,
    );
    double snap(double value) =>
        (value * pixelRatio).roundToDouble() / pixelRatio;
    final bounds = Rect.fromLTWH(
      snap((size.width - w * scale) / 2),
      snap((size.height - h * scale) / 2),
      w * scale,
      h * scale,
    );
    canvas.save();
    canvas.clipRect(bounds);
    art.paint(
      canvas,
      bounds,
      level: status.fresh ? status.level : Level.inactive,
      read: (key) => readValue(status.report, key),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HardwarePanelPainter old) =>
      old.art != art || old.status != status || old.pixelRatio != pixelRatio;
}
