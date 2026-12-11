import 'package:monitor_core/monitor_core.dart';

import 'indicators.dart';
import 'scene.dart';
import 'up_close.dart';

/// What a status object reads up close (Wilson 2026-12-06: the wall
/// thermometer, outage calendar, desk radio and charging dock). These
/// things stand for no one device: they read the whole room, so their
/// readout lists each device. Empty for anything else.
List<Readout> statusReadouts(Room room, RoomLive live, RoomObject o) {
  String name(String id) => (live.name(id) ?? id).toUpperCase();
  switch (o.kind) {
    case 'thermometer':
      return [
        for (final (:id, :c) in temperatures(devicesIn(room, live), live))
          Readout(name(id), '${c.round()} °C', level: c >= hotPulse ? Level.fault : c >= hotGlow ? Level.warn : Level.ok),
      ];
  }
  return const [];
}

/// The words under a status object's readout when it has nothing to show.
String? statusNote(Room room, RoomLive live, RoomObject o) => switch (o.kind) {
      'thermometer' when temperatures(devicesIn(room, live), live).isEmpty => 'No device in the room reports a temperature right now.',
      'thermometer' => 'The column stands at the hottest one. The scale is red from 80 °C.',
      _ => null,
    };
