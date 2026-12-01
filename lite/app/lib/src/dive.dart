import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'gap_diagnostics.dart';
import 'history_coverage.dart';
import 'machine_history.dart';
import 'machine_views.dart';
import 'parts.dart';
import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/// The device "opened up": the device in the middle, its parts around it,
/// joined by lines. Each part shows its value and a live line; tap one to
/// dive into it.
class DeviceHub extends StatelessWidget {
  const DeviceHub({super.key, required this.status, required this.parts, required this.live, required this.onOpen});
  final DeviceStatus status;
  final List<Part> parts;
  final List<Report> live;
  final void Function(Part) onOpen;

  static const tileH = 104.0, gap = 12.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 760;
      return wide ? _wide(box.maxWidth) : _narrow(box.maxWidth);
    });
  }

  Widget _tile(Part p) => SizedBox(height: tileH, child: PartTile(p, live: live, showUnusual: status.fresh, onTap: () => onOpen(p)));

  Widget _center({double? width}) {
    final r = status.report;
    final color = C.of(status.level);
    return Container(
      width: width,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.7), width: 1.5),
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.12), blurRadius: 20)],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(kindIcon(r.kind, r.name), size: 40, color: C.flow),
        const SizedBox(height: 8),
        Text(r.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(r.os ?? r.kind, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(color: C.muted, fontSize: 11.5)),
        const SizedBox(height: 8),
        StatusChip(status.level, status.title),
      ]),
    );
  }

  /// Parts in two columns either side of the device, elbow lines between.
  Widget _wide(double w) {
    final left = <Part>[], right = <Part>[];
    for (var i = 0; i < parts.length; i++) {
      (i.isEven ? left : right).add(parts[i]);
    }
    final rows = math.max(left.length, right.length);
    final h = rows * tileH + (rows - 1) * gap;
    final colW = (w - 260 - 2 * 48) / 2;
    return SizedBox(
      height: math.max(h, 220),
      child: Stack(children: [
        Positioned.fill(child: CustomPaint(painter: _HubPainter(left: left.length, right: right.length, colW: colW, height: math.max(h, 220)))),
        Positioned(left: 0, top: 0, width: colW, child: Column(children: [for (final p in left) ...[_tile(p), const SizedBox(height: gap)]])),
        Positioned(right: 0, top: 0, width: colW, child: Column(children: [for (final p in right) ...[_tile(p), const SizedBox(height: gap)]])),
        Positioned(left: colW + 48, width: 260, top: 0, bottom: 0, child: Center(child: _center(width: 260))),
      ]),
    );
  }

  /// Phone: the device on top, a trunk down the middle, parts either side.
  Widget _narrow(double w) {
    final rows = (parts.length / 2).ceil();
    final colW = (w - 24) / 2;
    return Column(children: [
      _center(width: math.min(w, 320)),
      SizedBox(
        height: rows * tileH + rows * gap + 6,
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _TrunkPainter(rows: rows, count: parts.length, colW: colW))),
          for (var i = 0; i < parts.length; i++)
            Positioned(
              left: i.isEven ? 0 : colW + 24,
              top: 18 + (i ~/ 2) * (tileH + gap),
              width: colW,
              child: _tile(parts[i]),
            ),
        ]),
      ),
    ]);
  }
}

class _HubPainter extends CustomPainter {
  _HubPainter({required this.left, required this.right, required this.colW, required this.height});
  final int left, right;
  final double colW, height;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = C.flow.withValues(alpha: 0.45)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    final cy = height / 2;
    double y(int i) => i * (DeviceHub.tileH + DeviceHub.gap) + DeviceHub.tileH / 2;
    final lx = colW, rx = size.width - colW;
    final cl = colW + 48, cr = size.width - colW - 48;
    for (var i = 0; i < left; i++) {
      final path = Path()
        ..moveTo(lx, y(i))
        ..lineTo(lx + 24, y(i))
        ..lineTo(lx + 24, cy)
        ..lineTo(cl, cy);
      canvas.drawPath(path, p);
    }
    for (var i = 0; i < right; i++) {
      final path = Path()
        ..moveTo(rx, y(i))
        ..lineTo(rx - 24, y(i))
        ..lineTo(rx - 24, cy)
        ..lineTo(cr, cy);
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(_HubPainter o) => o.left != left || o.right != right || o.colW != colW || o.height != height;
}

class _TrunkPainter extends CustomPainter {
  _TrunkPainter({required this.rows, required this.count, required this.colW});
  final int rows, count;
  final double colW;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = C.flow.withValues(alpha: 0.45)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    final x = colW + 12;
    double y(int row) => 18 + row * (DeviceHub.tileH + DeviceHub.gap) + DeviceHub.tileH / 2;
    canvas.drawLine(Offset(x, 0), Offset(x, y(rows - 1)), p);
    for (var i = 0; i < count; i++) {
      final yy = y(i ~/ 2);
      canvas.drawLine(Offset(x, yy), Offset(i.isEven ? colW : colW + 24, yy), p);
    }
  }

  @override
  bool shouldRepaint(_TrunkPainter o) => o.rows != rows || o.count != count || o.colW != colW;
}

/// One part on the hub: name, value and the live line.
class PartTile extends StatelessWidget {
  const PartTile(this.p, {super.key, required this.live, required this.onTap, this.showUnusual = false});
  final Part p;
  final List<Report> live;
  final VoidCallback onTap;
  final bool showUnusual;

  @override
  Widget build(BuildContext context) {
    final s = p.series.isEmpty ? null : p.series.first;
    final values = s == null ? const <double?>[] : [for (final r in live) s.live(r)];
    final border = p.level == Level.ok || p.level == Level.inactive ? C.line : C.of(p.level).withValues(alpha: 0.6);
    return Material(
      color: C.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(p.icon, size: 16, color: C.flow),
              const SizedBox(width: 6),
              Expanded(
                child: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              ),
              if (p.level == Level.warn || p.level == Level.fault) StatusDot(p.level, size: 8),
            ]),
            const SizedBox(height: 4),
            Text(p.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.level == Level.inactive ? C.muted : C.text,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            if (showUnusual && p.unusual.isNotEmpty)
              const Text('Unusual reading', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: C.muted, fontSize: 11))
            else if (p.sub != null)
              Text(p.sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted, fontSize: 11)),
            const Spacer(),
            if (values.whereType<double>().length >= 2) Spark(values, max: s!.max, height: 18, color: C.of(p.level == Level.ok ? Level.ok : p.level).withValues(alpha: 0.9)),
          ]),
        ),
      ),
    );
  }
}

/// A chart with its numbers: highest at the top, the time span underneath.
class Chart extends StatelessWidget {
  const Chart({super.key, required this.label, required this.values, required this.series, required this.span,
    this.height = 110, this.archivePlot, this.endLabel = 'now'});
  final String label;
  final List<double?> values;
  final Series series;
  final String span;
  final double height;
  final List<double?>? archivePlot;
  final String endLabel;

  @override
  Widget build(BuildContext context) {
    final v = values.whereType<double>().toList();
    if (archivePlot != null && v.isEmpty) {
      return Text('No archived readings for $label.', style: const TextStyle(color: C.muted, fontSize: 12));
    }
    final last = v.isEmpty ? null : v.last;
    final top = series.max ?? (v.isEmpty ? 1.0 : math.max(v.reduce(math.max), 1.0));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(label, style: const TextStyle(color: C.muted, fontSize: 12)),
        const Spacer(),
        Text(series.fmt(last), style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
      ]),
      const SizedBox(height: 6),
      Stack(children: [
        Spark(archivePlot ?? values, max: top, height: height, binned: archivePlot != null),
        Positioned(right: 0, top: 0, child: Text(series.fmt(top), style: const TextStyle(color: C.muted, fontSize: 10))),
      ]),
      const SizedBox(height: 3),
      Row(children: [
        Text(span, style: const TextStyle(color: C.muted, fontSize: 10.5)),
        const Spacer(),
        Text(endLabel, style: const TextStyle(color: C.muted, fontSize: 10.5)),
      ]),
      if (v.length >= 2) ...[
        const SizedBox(height: 4),
        Text('low ${series.fmt(v.reduce(math.min))}   ·   average ${series.fmt(v.reduce((a, b) => a + b) / v.length)}   ·   high ${series.fmt(v.reduce(math.max))}',
            style: const TextStyle(color: C.muted, fontSize: 11)),
      ],
    ]);
  }
}

/// One part, opened: what it is now, its live line, its history, its details,
/// and anything else on the same device that needs a look.
class PartPage extends StatefulWidget {
  const PartPage(this.state, this.deviceId, this.partId, {super.key});
  final AppState state;
  final String deviceId;
  final String partId;
  @override
  State<PartPage> createState() => _PartPageState();
}

Future<List<Gap>?> _readCollectionGaps(
  String root,
  DateTime end,
  int days,
  Map<String, String> kinds,
  String deviceId,
) => Isolate.run(() => folderGaps(root, end, days: days, kinds: kinds)[deviceId]);

class _PartPageState extends State<PartPage> {
  HistoryRange range = HistoryRange.day;
  HistoryRange? _loadedRange;
  List<String> _loadedIds = const [];
  DateTime? _loadedAt;
  Future<Map<String, List<Map<String, Object?>>>>? _history;

  void _load(List<String> ids) {
    final now = DateTime.now();
    if (range == _loadedRange && listEquals(ids, _loadedIds) &&
        _loadedAt != null && now.difference(_loadedAt!) < const Duration(minutes: 2)) {
      return;
    }
    _loadedRange = range;
    _loadedIds = ids;
    _loadedAt = now;
    _history = compute(readMachineHistory, ({
      for (final id in ids) id: widget.state.dirOf(id),
    }, range, now));
  }

  Widget _archive(Part part, Report current, Map<String, Report> reports) => FutureBuilder(
    future: _history,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Text('Archive unavailable.', style: TextStyle(color: C.muted));
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final end = _loadedAt ?? DateTime.now();
      final archives = snapshot.data ?? const <String, List<Map<String, Object?>>>{};
      final span = switch (range) {
        HistoryRange.day => '24 h ago',
        HistoryRange.week => '7 days ago',
        HistoryRange.year => 'a year ago',
      };
      final endLabel = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(end.toLocal()));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in archives.entries)
            if (entry.key == current.id ||
                entry.value.any((line) => part.series.any((series) => chartValue(line, series.historyKey) != null)))
              ...(() {
                final archive = HistoryCoverage(range, end, entry.value);
                final report = reports[entry.key];
                return [
                  if (archives.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 6),
                      child: Text(
                        report == null ? entry.key : systemName(report),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  CoverageBand(archive),
                  if (report != null && !report.isThing && range != HistoryRange.year)
                    GapDiagnostics(
                      key: ValueKey((entry.key, archive.end, range)),
                      read: () => _readCollectionGaps(
                        widget.state.folder.root,
                        archive.end,
                        range == HistoryRange.day ? 1 : 7,
                        reports.map((id, report) => MapEntry(id, report.kind)),
                        entry.key,
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (archive.records.isEmpty)
                    const Text('No readings in this archive window.', style: TextStyle(color: C.muted)),
                  if (archive.records.isNotEmpty && range != HistoryRange.day)
                    Text(
                      range == HistoryRange.week ? 'Charts show hourly averages.' : 'Charts show daily averages.',
                      style: const TextStyle(color: C.muted, fontSize: 12),
                    ),
                  if (archive.records.isNotEmpty)
                    for (final x in part.series) ...[
                      Chart(
                        label: x.label,
                        values: archive.values(x.historyKey),
                        archivePlot: archive.plot(x.historyKey),
                        series: x,
                        span: span,
                        endLabel: endLabel,
                      ),
                      if (x != part.series.last) const SizedBox(height: 14),
                    ],
                ];
              })(),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final s = widget.state.statusOf(widget.deviceId);
        if (s == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('This device has no readings yet.')));
        final r = s.report;
        final names = widget.state.names;
        final parts = partsOf(r, names, away: widget.state.away);
        final p = parts.where((x) => x.id == widget.partId).firstOrNull;
        if (p == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('This part is no longer reported.')));
        if (p.series.isNotEmpty) _load(widget.state.assessment.systemsOf(r.id));
        final live = widget.state.live[r.id] ?? const <Report>[];
        final others = parts.where((x) => x.id != p.id && (x.level == Level.warn || x.level == Level.fault)).toList();
        final liveSpan = live.length >= 2 ? 'last ${ago(live.last.time.difference(live.first.time))}' : 'since you opened the app';
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: Row(children: [
              Flexible(
                child: Text(r.name, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted, fontSize: 16)),
              ),
              const Icon(Icons.chevron_right, color: C.muted),
              Flexible(child: Text(p.title, overflow: TextOverflow.ellipsis)),
            ]),
          ),
          body: ListView(padding: const EdgeInsets.fromLTRB(14, 4, 14, 28), children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Icon(p.icon, color: C.flow, size: 30),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p.value, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                        if (p.sub != null) Text(p.sub!, style: const TextStyle(color: C.muted)),
                      ]),
                    ),
                    if (p.level == Level.warn || p.level == Level.fault) StatusChip(p.level, p.level == Level.fault ? 'Needs you' : 'Look at this'),
                  ]),
                  const SizedBox(height: 16),
                  if (s.fresh && p.unusual.isNotEmpty) ...[
                    Section(
                      'Unusual for this device',
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [for (final note in p.unusual) Text(note)],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (p.networkChecks.isNotEmpty) ...[
                    Section(
                      'Connection checks',
                      Column(
                        children: [
                          for (final reading in p.networkChecks)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: StatusDot(switch (reading.level) {
                                'warn' => Level.warn,
                                'fault' => Level.fault,
                                _ => Level.inactive,
                              }),
                              title: Text('${reading.label ?? reading.key} · ${readingText(reading)}'),
                              subtitle: reading.note == null || reading.value == null ? null : Text(reading.note!),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (p.series.isNotEmpty) ...[
                    Section(
                      'Live',
                      trailing: Text(r.live ? 'every ${r.nextSeconds} s' : 'every ${ago(Duration(seconds: r.nextSeconds))}',
                          style: TextStyle(color: r.live ? C.ok : C.muted, fontSize: 12)),
                      Column(children: [
                        for (final x in p.series) ...[
                          Chart(label: x.label, values: [for (final l in live) x.live(l)], series: x, span: liveSpan, height: 90),
                          if (x != p.series.last) const SizedBox(height: 14),
                        ],
                      ]),
                    ),
                    const SizedBox(height: 14),
                    Section(
                      'History',
                      trailing: IconButton(
                        tooltip: 'Reload archive',
                        onPressed: () => setState(() => _loadedRange = null),
                        icon: const Icon(Icons.refresh, size: 20),
                      ),
                      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SegmentedButton<HistoryRange>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(visualDensity: VisualDensity.compact),
                        segments: const [
                          ButtonSegment(value: HistoryRange.day, label: Text('24 h')),
                          ButtonSegment(value: HistoryRange.week, label: Text('7 days')),
                          ButtonSegment(value: HistoryRange.year, label: Text('Year')),
                        ],
                        selected: {range},
                        onSelectionChanged: (v) => setState(() => range = v.first),
                          ),
                        ),
                        const SizedBox(height: 12),
                        _archive(p, r, widget.state.reports),
                      ]),
                    ),
                    const SizedBox(height: 14),
                  ],
                  Section(
                    'Details',
                    Column(children: [
                      for (final f in p.facts)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(width: 130, child: Text(f.$1, style: const TextStyle(color: C.muted, fontSize: 12.5))),
                            Expanded(child: SelectableText(f.$2, style: const TextStyle(fontSize: 12.5))),
                          ]),
                        ),
                    ]),
                  ),
                  if (others.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Section(
                      'Also on ${r.name}',
                      Column(children: [
                        for (final o in others)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: StatusDot(o.level),
                            title: Text('${o.title}: ${o.value}'),
                            subtitle: o.sub == null ? null : Text(o.sub!, style: const TextStyle(color: C.muted)),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.of(context).pushReplacement(
                                MaterialPageRoute<void>(builder: (_) => PartPage(widget.state, widget.deviceId, o.id))),
                          ),
                      ]),
                    ),
                  ],
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}
