import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'theme.dart';

class HomeGlance extends StatelessWidget {
  const HomeGlance(this.things, {super.key, required this.onOpen, this.now, this.includeDisks = true, this.onlyTrouble = false});

  final Map<String, Thing> things;
  final ValueChanged<String> onOpen;
  final DateTime? now;
  final bool includeDisks;

  /// Only lines that need attention (warn or fault: a UPS on battery, a
  /// failing disk). Over the room, calm news lives on the things
  /// themselves (the UPS's own screen), not in a banner.
  final bool onlyTrouble;

  @override
  Widget build(BuildContext context) {
    final at = now ?? DateTime.now();
    final rows = glance({
      for (final entry in things.entries)
        if (entry.value.report.node?.type != 'disk' ||
            (includeDisks && thingStatus(entry.value, now: at).fresh))
          entry.key: entry.value,
    }, now: at).where((r) => !onlyTrouble || r.level == Level.warn || r.level == Level.fault).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        children: [
          for (final row in rows) ...[
            if (row != rows.first) const Divider(height: 1, color: C.line),
            _tile(row, at),
          ],
        ],
      ),
    );
  }

  Widget _tile(GlanceLine row, DateTime at) {
    final thing = things[row.thingId];
    if (thing != null && thing.report.node?.type == 'ups') {
      return _upsTile(row, thing, at);
    }
    return ListTile(
      leading: ExcludeSemantics(
        child: Icon(Icons.storage, color: C.of(row.level)),
      ),
      title: Text(
        row.label,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(row.text),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () => onOpen(row.thingId),
    );
  }

  Widget _upsTile(GlanceLine row, Thing thing, DateTime at) {
    final readings = {
      for (final reading in thing.report.readings) reading.key: reading,
    };
    final fresh = thingStatus(thing, now: at).fresh;
    final source = readings['ups.status'];
    final power = fresh && source?.src != 'unknown' ? source?.value : null;
    final onBattery = power == 'battery' || power == 'battery, low';
    final tint = power == 'battery, low'
        ? C.fault
        : onBattery
        ? C.warn
        : C.muted;
    final reportedCharge = fresh ? _number(readings['ups.charge']) : null;
    final charge = reportedCharge != null && reportedCharge <= 100
        ? reportedCharge
        : null;
    final runtime = fresh ? _number(readings['ups.runtime']) : null;
    final status = switch (power) {
      'mains' => 'On mains',
      'battery' => 'On battery',
      'battery, low' => 'Low battery',
      _ when thing.report.connected == false => 'Disconnected',
      _ when !fresh => 'Not reported',
      _ => 'Power source unavailable',
    };
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: ExcludeSemantics(
        child: Icon(
          power == 'battery, low'
              ? Icons.battery_alert
              : onBattery
              ? Icons.battery_std
              : Icons.power,
          color: tint,
        ),
      ),
      title: Text(
        row.label,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(status, style: TextStyle(color: tint)),
          if (charge != null || runtime != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (charge != null)
                  _ChargeGauge(
                    charge,
                    tint,
                    estimated: readings['ups.charge']?.src == 'estimated',
                  ),
                if (runtime != null)
                  Text(
                    '${_display(runtime)} min${onBattery ? ' left' : ''}'
                    '${readings['ups.runtime']?.src == 'estimated' ? ' (estimated)' : ''}',
                  ),
              ],
            ),
          ],
        ],
      ),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () => onOpen(row.thingId),
    );
  }

  double? _number(Reading? reading) {
    final value = reading?.value;
    return reading?.src != 'unknown' &&
            value is num &&
            value.isFinite &&
            value >= 0
        ? value.toDouble()
        : null;
  }
}

String _display(double value) => value == value.roundToDouble()
    ? '${value.round()}'
    : value.toStringAsFixed(1);

class _ChargeGauge extends StatelessWidget {
  const _ChargeGauge(this.percent, this.tint, {required this.estimated});

  final double percent;
  final Color tint;
  final bool estimated;

  @override
  Widget build(BuildContext context) => Semantics(
    label:
        '${_display(percent)} percent charged${estimated ? ', estimated' : ''}',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 50,
          height: 19,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            border: Border.all(color: tint),
            color: C.bg,
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: percent / 100,
            child: DecoratedBox(decoration: BoxDecoration(color: tint)),
          ),
        ),
        Container(width: 3, height: 7, decoration: BoxDecoration(color: tint)),
        const SizedBox(width: 6),
        Text(
          '${estimated ? '≈' : ''}${_display(percent)}%',
          style: const TextStyle(color: C.text, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
