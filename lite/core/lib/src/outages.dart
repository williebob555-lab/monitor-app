import 'events.dart';

/// Something that was down for a while (the room's outage calendar):
/// power off the mains, a device no one could hear from, a container
/// stopped. Built from the devices' events (events.dart), each start
/// paired with the next end for the same thing; [end] null while it is
/// still down.
class Outage {
  Outage(this.kind, this.subject, this.name, this.start, this.end);

  /// power, offline, or stopped.
  final String kind;
  final String subject;
  final String name;
  final DateTime start;
  DateTime? end;

  Duration length(DateTime now) => (end ?? now).difference(start);

  /// In plain words: "wc-beta offline", "power cut (UPS on battery)".
  String get what => switch (kind) {
        'power' => 'Power cut, $name on battery',
        'offline' => '$name offline',
        _ => '$name stopped',
      };
}

const _starts = {'power.battery': 'power', 'peer.offline': 'offline', 'container.stopped': 'stopped'};
const _ends = {'power.mains': 'power', 'peer.online': 'offline', 'container.started': 'stopped'};

/// The outages in [events] (oldest first, as readEvents gives them).
/// Several devices see the same device go offline: overlapping spans for
/// one thing are one outage. Ones shorter than [atLeast] are left out
/// (a sync hiccup is not an outage).
List<Outage> outagesFrom(List<Event> events, {Duration atLeast = const Duration(minutes: 2), DateTime? now}) {
  final open = <String, Outage>{};
  final out = <Outage>[];
  for (final e in events) {
    final subject = e.subject;
    if (subject == null) continue;
    if (_starts[e.type] case final kind?) {
      final key = '$kind:$subject';
      final last = out.lastWhereOrNull((o) => o.kind == kind && o.subject == subject);
      // Another device saw the same thing go down while it was down.
      if (open.containsKey(key)) continue;
      if (last != null && last.end != null && !e.time.isAfter(last.end!)) continue;
      final o = Outage(kind, subject, e.name ?? subject, e.time, null);
      open[key] = o;
      out.add(o);
    } else if (_ends[e.type] case final kind?) {
      final o = open.remove('$kind:$subject');
      if (o != null) o.end = e.time;
    }
  }
  final t = now ?? DateTime.now().toUtc();
  return [for (final o in out) if (o.length(t) >= atLeast) o];
}

/// [outages] by the local calendar day they touch (an outage over
/// midnight is on both days), as (year, month, day).
Map<(int, int, int), List<Outage>> outagesByDay(List<Outage> outages, {DateTime? now}) {
  final t = (now ?? DateTime.now()).toLocal();
  final by = <(int, int, int), List<Outage>>{};
  for (final o in outages) {
    final s = o.start.toLocal(), e = (o.end ?? t).toLocal();
    for (var d = DateTime(s.year, s.month, s.day); !d.isAfter(e); d = DateTime(d.year, d.month, d.day + 1)) {
      (by[(d.year, d.month, d.day)] ??= []).add(o);
    }
  }
  return by;
}

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (var i = length - 1; i >= 0; i--) {
      if (test(this[i])) return this[i];
    }
    return null;
  }
}
