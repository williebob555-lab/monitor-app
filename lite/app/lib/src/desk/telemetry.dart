import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../device_activity.dart';
import '../services_panel.dart' show serviceVisibility;
import '../state.dart';
import '../theme.dart' show fmtBytes, fmtRate;
import 'desktop.dart';
import 'icons.dart';
import 'retro.dart';

enum Utility {
  tasks('Task Manager', DeskIcon.tasks),
  disks('Disk Utility', DeskIcon.disk),
  network('Network', DeskIcon.network),
  power('Power', DeskIcon.power),
  devices('Device Manager', DeskIcon.system),
  audio('Audio Mixer', DeskIcon.audio),
  phone('Phone', DeskIcon.phone),
  explorer('Report Explorer', DeskIcon.file),
  history('History', DeskIcon.tasks),
  maintenance('Maintenance', DeskIcon.settings),
  events('Event Viewer', DeskIcon.events);

  const Utility(this.title, this.icon);
  final String title;
  final DeskIcon icon;
}

List<DeskApp> telemetryApps(
  AppState state,
  String initialId,
  VoidCallback? overview,
) => [
  for (final tool in Utility.values)
    DeskApp(
      id: tool.name,
      title: tool.title,
      icon: tool.icon,
      onDesktop: const {
        Utility.tasks,
        Utility.disks,
        Utility.network,
        Utility.explorer,
      }.contains(tool),
      size: const Size(385, 330),
      menus: (desk, win) => [
        DeskMenu('File', [
          if (tool == Utility.network && overview != null)
            DeskMenuItem('Open overview and map...', overview),
          DeskMenuItem('Close', () => desk.close(win)),
        ]),
        DeskMenu('Tools', [
          for (final other in Utility.values)
            DeskMenuItem(
              other.title,
              () => desk.open(other.name),
              checked: other == tool,
            ),
        ]),
      ],
      build: (desk, win) => _UtilityWindow(
        state,
        initialId,
        tool,
        (name) => desk.retitle(win, '${tool.title} - $name'),
      ),
    ),
];

class _UtilityWindow extends StatefulWidget {
  const _UtilityWindow(this.source, this.initialId, this.tool, this.title);
  final ValueChanged<String> title;
  final AppState source;
  final String initialId;
  final Utility tool;
  @override
  State<_UtilityWindow> createState() => _UtilityWindowState();
}

String _stamp(DateTime t) => t.toLocal().toString().split('.').first;

class _UtilityWindowState extends State<_UtilityWindow> {
  late String id = widget.initialId;
  AppState get source => widget.source;
  Utility get tool => widget.tool;
  final search = TextEditingController();
  bool picking = false;
  int tab = 0;
  String get query => search.text.trim().toLowerCase();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.title(source.names[id] ?? id);
    });
  }

  void choose(String next) {
    widget.title(source.names[next] ?? next);
    setState(() {
      id = next;
      picking = false;
      search.clear();
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source,
    builder: (context, _) {
      final status = source.statusOf(id);
      final report = status?.report;
      final filter = picking || tool == Utility.explorer;
      final name = report?.name ?? id;
      return LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxHeight < 125;
          final controls = <Widget>[
            Row(
              children: [
                Expanded(
                  child: RButton(
                    key: const ValueKey('choose-device'),
                    down: picking,
                    onPressed: () => setState(() {
                      picking = !picking;
                      search.clear();
                    }),
                    child: Row(
                      children: [
                        DeskIconView(tool.icon),
                        const SizedBox(width: 5),
                        Expanded(
                          child: RText(
                            picking ? 'Back to $name' : name,
                            bold: true,
                          ),
                        ),
                        RText(picking ? 'Cancel' : 'Device...'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (filter)
              Row(
                children: [
                  const RText(' Find  '),
                  Expanded(
                    child: RTextBox(search, onChanged: (_) => setState(() {})),
                  ),
                  RButton.text(
                    'Clear',
                    width: 40,
                    onPressed: () => setState(search.clear),
                  ),
                ],
              ),
            if (!picking && tool == Utility.tasks)
              Row(
                children: [
                  for (final (i, t) in [
                    'Performance',
                    'Workloads',
                    'Collector',
                  ].indexed)
                    Expanded(
                      child: RButton(
                        padding: EdgeInsets.zero,
                        down: tab == i,
                        onPressed: () => setState(() => tab = i),
                        child: RText(t, bold: tab == i),
                      ),
                    ),
                ],
              ),
            if (!picking && status != null)
              ColoredBox(
                color: status.fresh ? W.light : W.tooltip,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: RText(
                    '${status.fresh ? "" : "STALE - "}${status.title}  |  ${_stamp(report!.time)}',
                    maxLines: compact ? null : 2,
                    bold: !status.fresh,
                  ),
                ),
              ),
          ];
          final body = picking
              ? _picker()
              : tool == Utility.events || tool == Utility.history
              ? <Widget>[
                  if (tool == Utility.history)
                    _note(
                      'Recorded samples / CPU, memory, disk and battery in %, rx and tx in bytes/s.',
                    ),
                  _Archive(
                    source,
                    id,
                    tool,
                    key: ValueKey((source.folder.root, id, tool)),
                  ),
                  if (tool == Utility.events) ...[
                    _heading('Requests from this device'),
                    for (final req in source.asked.values.where(
                      (e) => e.host == id || e.target == id,
                    ))
                      _pair(
                        req.key,
                        source.answerFor(req)?.message ?? 'No result received',
                        detail: _stamp(req.time),
                      ),
                  ],
                ]
              : status == null
              ? [
                  _note(
                    'No report for $id. Choose another device or wait for a report.',
                  ),
                ]
              : _content(status);
          return Padding(
            padding: const EdgeInsets.all(3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!compact) ...controls,
                Expanded(
                  child: RField(
                    child: ListView.builder(
                      key: ValueKey((id, tab, picking, query, compact)),
                      primary: false,
                      padding: EdgeInsets.zero,
                      itemCount: body.length + (compact ? controls.length : 0),
                      itemBuilder: (_, i) => compact && i < controls.length
                          ? controls[i]
                          : body[i - (compact ? controls.length : 0)],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );

  List<Widget> _picker() {
    final rows = <Widget>[];
    void add(DeviceStatus s, String parent) {
      final r = s.report;
      final info = [
        parent,
        r.os ?? r.node?.type ?? r.kind,
        r.id,
      ].where((x) => x.isNotEmpty).join(' / ');
      if (!('${r.name} $info'.toLowerCase().contains(query))) return;
      rows.add(
        RButton(
          key: ValueKey('source-${r.id}'),
          flat: true,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          onPressed: () => choose(r.id),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              RText(
                '${r.name}  -  ${s.fresh ? s.title : "Last report"}',
                bold: true,
                color: W.navy,
              ),
              RText(info),
            ],
          ),
        ),
      );
    }

    for (final m in source.assessment.machines) {
      add(m.current, '');
      for (final s in m.others) {
        add(s, 'Also boots on ${m.current.report.name}');
      }
    }
    for (final t in source.things.values) {
      add(source.statusOf(t.id)!, source.reports[t.host]?.name ?? t.host);
    }
    return rows.isEmpty ? [_note('No matching devices or equipment.')] : rows;
  }

  List<Widget> _content(DeviceStatus s) {
    final r = s.report;
    final children = source.things.values.where(
      (t) => t.host == r.id || t.report.node?.parent == r.id,
    );
    List<Widget> readings(Iterable<Reading> list) => [
      for (final x in list) _reading(x),
    ];
    List<Widget> group(Set<String> keys) => readings(
      r.readings.where((x) => keys.contains(x.key.split('.').first)),
    );
    List<Widget> attached(Set<String> types) {
      final results = <Widget>[];
      for (final thing in children.where(
        (t) => types.contains(t.report.node?.type),
      )) {
        final a = source.statusOf(thing.id)!;
        results.addAll([
          _heading(thing.report.name),
          _note(
            '${a.fresh ? "" : "STALE - "}${a.title}  |  ${_stamp(thing.report.time)}',
          ),
          ...readings(thing.report.readings),
        ]);
      }
      return results;
    }

    final battery = r.battery;
    final power = [
      if (battery != null) ...[
        _heading('Battery'),
        _meter('Charge', battery.pct),
        if (battery.charging != null)
          _pair('Charging', battery.charging! ? 'Yes' : 'No'),
        if (battery.plugged != null)
          _pair('Plugged in', battery.plugged! ? 'Yes' : 'No'),
        if (battery.tempC != null) _pair('Temperature', '${battery.tempC} °C'),
      ],
    ];
    switch (tool) {
      case Utility.tasks:
        if (tab == 1) {
          final blocked = serviceVisibility(s);
          final workloads = blocked == null
              ? attached({'container', 'compose-project'})
              : <Widget>[];
          return [
            _heading('Containers and projects'),
            ...group({'ct', 'cp', 'ph'}),
            if (blocked == null &&
                workloads.isEmpty &&
                !r.readings.any((x) => x.key.startsWith('ct.')))
              _note('No workloads reported.'),
            ...workloads,
            _note('The collector does not report individual OS processes.'),
          ];
        }
        if (tab == 2) {
          final cost = r.self;
          return [
            _heading('Monitor collector'),
            _pair('Last report', _stamp(r.time)),
            _pair('Sequence', '${r.seq}'),
            _pair('Interval', '${r.nextSeconds} s'),
            if (r.watchedBy.isNotEmpty)
              _pair('Watching', r.watchedBy.join(', ')),
            if (cost == null) _note('No collector costs reported.'),
            if (cost?.runMs != null) _pair('Run time', '${cost!.runMs} ms'),
            if (cost?.cpuMs != null) _pair('CPU time', '${cost!.cpuMs} ms'),
            if (cost?.rssMb != null) _pair('Memory', '${cost!.rssMb} MB'),
            for (final line in cost?.over ?? <String>[])
              _pair('Over budget', line),
          ];
        }
        final samples = source.live[id] ?? const <Report>[];
        return [
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, box) {
              Widget plot(
                String title,
                double? value,
                double? Function(Report) read,
              ) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: Row(
                      children: [
                        Expanded(child: RText(title)),
                        RText(
                          value == null
                              ? 'Not reported'
                              : '${value.toStringAsFixed(1)}%',
                          bold: true,
                          size: 10,
                          color: W.navy,
                        ),
                      ],
                    ),
                  ),
                  if (samples.length > 1) _trace(samples, read),
                ],
              );
              final cpu = plot('CPU', r.cpuPct, (x) => x.cpuPct);
              final memory = plot(
                'Memory',
                _percent(r.memUsed, r.memTotal),
                (x) => _percent(x.memUsed, x.memTotal),
              );
              return box.maxWidth < 280
                  ? Column(children: [cpu, memory])
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: cpu),
                        Expanded(child: memory),
                      ],
                    );
            },
          ),
          if (r.cpuNote != null) _note(r.cpuNote!),
          if (r.memUsed != null && r.memTotal != null)
            _pair(
              'Memory',
              '${fmtBytes(r.memUsed)} of ${fmtBytes(r.memTotal)}',
            ),
          if (_percent(r.memUsed, r.memTotal) != null)
            _pair('Free', fmtBytes(r.memTotal! - r.memUsed!)),
          ...group({'temp', 'unusual'}),
          ...group({'sys'}),
          if (samples.length > 1)
            _note(
              'Session samples  |  ${_stamp(samples.first.time)} to ${_stamp(samples.last.time)}',
            ),
          if (r.isThing) ...group({'ct', 'cp'}),
        ];
      case Utility.disks:
        final drives = attached({'disk'});
        return [
          _heading('Storage'),
          ..._capacity(r.diskUsed, r.diskTotal),
          ...group({'drive', 'disk'}),
          ...drives,
          if (drives.isEmpty &&
              !r.readings.any((x) => x.key.startsWith('disk.')))
            _note('No SMART report for this device.'),
        ];
      case Utility.network:
        final network = source.assessment.network;
        return [
          _heading('Fleet  /  ${network.title}'),
          _note(network.detail),
          _heading('Selected connection'),
          _pair('Link', r.netType ?? 'Not reported'),
          _pair('Receive', fmtRate(r.netRxBps)),
          _pair('Send', fmtRate(r.netTxBps)),
          if (r.tailscaleIp != null) _pair('Tailscale', r.tailscaleIp!),
          if (r.syncthingLocal != null)
            _pair(
              'Syncthing',
              r.syncthingLocal! ? 'Listening' : 'Not listening',
            ),
          ...group({'net', 'ts', 'st', 'ph'}),
          _heading('Peer checks'),
          if (r.peers.isEmpty) _note('No checks reported.'),
          for (final e in r.peers.entries)
            _pair(
              source.names[e.key] ?? e.key,
              [
                'TCP ${e.value.tcp ?? "unknown"}',
                if (e.value.tcpMs != null) 'handshake ${e.value.tcpMs} ms',
                if (e.value.pingMs != null) 'ping ${e.value.pingMs} ms',
                if (e.value.seenAge != null) 'report age ${e.value.seenAge} s',
              ].join(' / '),
            ),
        ];
      case Utility.power:
        final rows = [
          ...power,
          ...group({'ups'}),
          ...attached({'ups'}),
        ];
        return rows.isEmpty
            ? [_note('No battery or UPS readings reported.')]
            : rows;
      case Utility.audio:
        final rows = [
          ...group({'audio', 'mixer'}),
          ...attached({'audio-interface'}),
        ];
        return rows.isEmpty
            ? [_note('No audio interface reported.')]
            : [_heading('Playback and recording  /  read only'), ...rows];
      case Utility.phone:
        return [
          _heading(r.os ?? r.kind),
          _pair(
            'Screen',
            r.screenOn == null
                ? 'Not reported'
                : r.screenOn!
                ? 'On'
                : 'Off',
          ),
          _pair('Connection', r.netType ?? 'Not reported'),
          ...power,
          _heading('Last shared location'),
          if (!r.readings.any((x) => x.key == 'loc'))
            _note('No location reported.'),
          ...group({'loc'}),
        ];
      case Utility.devices:
        return [
          _heading('Properties'),
          _note(s.detail),
          _pair('ID', id),
          _pair('System', r.os ?? r.node?.type ?? r.kind),
          if (r.app != null) _pair('Monitor', r.app!),
          if (r.bootTime != null) _pair('Boot', _stamp(r.bootTime!)),
          if (r.machine != null) _pair('Machine', r.machine!),
          if (r.node?.parent case final parent?)
            _pair('Parent', source.names[parent] ?? parent),
          for (final link in r.node?.links ?? <NodeLink>[])
            _pair(link.via, source.names[link.to] ?? link.to),
          ...group({'sys', 'usb'}),
          for (final other in source.assessment.systemsOf(id).skip(1))
            _pair('Also boots', source.reports[other]?.os ?? other),
          _heading('Equipment and services'),
          if (children.isEmpty) _note('No attachments reported.'),
          for (final t in children)
            RButton(
              flat: true,
              onPressed: () => choose(t.id),
              child: Align(
                alignment: Alignment.centerLeft,
                child: RText(
                  '${t.report.name}  /  ${source.statusOf(t.id)!.title}',
                  color: W.navy,
                ),
              ),
            ),
        ];
      case Utility.explorer:
        final extra = {for (final x in r.readings) 'readings.${x.key}': x};
        final fields = {
          ...flattenJson(r.raw.isEmpty ? r.toJson() : r.raw),
          for (final x in extra.entries) x.key: x.value.value,
          ...flattenJson(source.things[id]?.params ?? {}, 'params'),
        };
        final rows = <Widget>[];
        for (final e in fields.entries) {
          final x = extra[e.key];
          if (!'${e.key} ${e.value} ${x?.toJson() ?? ""}'
              .toLowerCase()
              .contains(query)) {
            continue;
          }
          rows.add(
            x == null
                ? _pair(e.key, e.value?.toString() ?? 'Unknown')
                : _reading(x, path: e.key),
          );
        }
        return [
          _heading('${rows.length} fields  /  ${r.name}'),
          ...rows,
          if (rows.isEmpty) _note('No matching fields.'),
        ];
      case Utility.maintenance:
        final h = source.health;
        return [
          _pair('Installed', r.app ?? 'Not reported'),
          if (source.latestUpdateVersion != null)
            _pair('Latest known', source.latestUpdateVersion!),
          if (id == source.host.id && source.updateMessage != null)
            _note(source.updateMessage!),
          _heading('Shared folder'),
          if (h.clean) _note('No folder issues detected.'),
          for (final c in h.conflicts) _pair('Conflict', c),
          for (final u in h.unreadable) _pair('Unreadable', u),
          for (final e in h.empty) _pair('No report', e),
          for (final t in h.topology) _pair('Topology', t),
          if (!r.isThing) ...[
            _heading('Collector log'),
            _Archive(
              source,
              id,
              tool,
              key: ValueKey((source.folder.root, id, tool)),
            ),
          ],
        ];
      case Utility.history:
      case Utility.events:
        throw StateError('Events use the recorded stream.');
    }
  }
}

Widget _note(String text) => Padding(
  padding: const EdgeInsets.all(5),
  child: RText(text, maxLines: null),
);
Widget _heading(String title) => Bevelled(
  bevel: Bevel.thin,
  padding: const EdgeInsets.all(3),
  child: RText(title, bold: true, maxLines: null),
);
Widget _pair(
  String label,
  String value, {
  String? detail,
  bool alert = false,
}) => Container(
  decoration: const BoxDecoration(
    border: Border(bottom: BorderSide(color: W.light)),
  ),
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 4, child: RText(label, maxLines: null)),
          const SizedBox(width: 5),
          Expanded(
            flex: 5,
            child: RText(
              value,
              bold: true,
              maxLines: null,
              color: alert ? const Color(0xff800000) : W.navy,
            ),
          ),
        ],
      ),
      if (detail != null && detail.isNotEmpty)
        RText(detail, color: const Color(0xff505050), maxLines: null),
    ],
  ),
);
Widget _reading(Reading x, {String? path}) {
  final value = x.src == 'unknown' || x.value == null
      ? 'Unknown'
      : '${x.value}${x.unit == null ? "" : " ${x.unit}"}';
  return _pair(
    path ?? x.label ?? x.key,
    value,
    alert: x.level != null,
    detail: [
      if (path != null && x.label != null) x.label!,
      ?x.level,
      if (path != null || x.src != null && x.src != 'measured')
        x.src ?? 'measured',
      ?x.from,
      ?x.note,
    ].join(' / '),
  );
}

double? _percent(int? used, int? total) =>
    used == null || total == null || total <= 0 || used < 0 || used > total
    ? null
    : 100 * used / total;
List<Widget> _capacity(int? used, int? total) => [
  _meter('Used', _percent(used, total)),
  if (used != null) _pair('In use', fmtBytes(used)),
  if (_percent(used, total) != null) _pair('Free', fmtBytes(total! - used!)),
  if (total != null) _pair('Total', fmtBytes(total)),
];
Widget _meter(String label, double? percent) => Padding(
  padding: const EdgeInsets.all(5),
  child: Column(
    children: [
      Row(
        children: [
          Expanded(child: RText(label, bold: true)),
          RText(
            percent == null ? 'Not reported' : '${percent.toStringAsFixed(1)}%',
          ),
        ],
      ),
      if (percent != null)
        Bevelled(
          bevel: Bevel.sunken,
          fill: W.white,
          child: SizedBox(
            height: 10,
            child: Row(
              children: [
                for (var i = 0; i < 40; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 1),
                      child: ColoredBox(
                        color: i < (percent * .4).round() ? W.navy : W.light,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
    ],
  ),
);
Widget _trace(List<Report> samples, double? Function(Report) extract) {
  final points = [for (final sample in samples) (sample.time, extract(sample))];
  if (points.where((p) => p.$2 != null).length < 2) {
    return const SizedBox.shrink();
  }
  return Padding(
    padding: const EdgeInsets.all(4),
    child: Bevelled(
      bevel: Bevel.sunken,
      fill: W.lcd,
      child: SizedBox(height: 46, child: CustomPaint(painter: _Plot(points))),
    ),
  );
}

class _Plot extends CustomPainter {
  _Plot(this.points);
  final List<(DateTime, double?)> points;
  @override
  void paint(Canvas c, Size size) {
    final pen = Paint()
      ..isAntiAlias = false
      ..color = W.lcdOff;
    for (double x = 0; x < size.width; x += 10) {
      c.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    }
    for (double y = 0; y < size.height; y += 9) {
      c.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    final span = points.last.$1.difference(points.first.$1).inMilliseconds;
    if (span <= 0) return;
    pen.color = W.lcdOn;
    Offset? previous;
    DateTime? last;
    pen.strokeWidth = 1;
    for (final (time, value) in points) {
      if (value == null || !value.isFinite) {
        previous = null;
        continue;
      }
      final x =
          (size.width - 2) *
          time.difference(points.first.$1).inMilliseconds /
          span;
      final y = (size.height - 2) * (1 - value.clamp(0, 100) / 100);
      if (previous != null &&
          last != null &&
          time.difference(last).inSeconds <= 90) {
        c.drawLine(previous, Offset(x, y), pen);
      }
      previous = Offset(x, y);
      last = time;
      c.drawRect(Rect.fromLTWH(x, y, 2, 2), pen);
    }
  }

  @override
  bool shouldRepaint(_Plot old) => true;
}

/// Read the selected archive once on opening or refresh. File access never
/// runs during a desktop repaint.
typedef _Records = List<(String, String, String?)>;
Future<_Records> _readRecords(
  String root,
  String dir,
  String id,
  Utility tool,
) => Isolate.run(() {
  final now = DateTime.now();
  if (tool == Utility.events) {
    return <(String, String, String?)>[
      for (final e in readDeviceActivity(root, id, now))
        (_stamp(e.time), e.type, [?e.device, ?e.name, ?e.detail].join(' / ')),
    ];
  }
  if (tool == Utility.maintenance) {
    final log = SyncFolder(root).readLog(id);
    return <(String, String, String?)>[
      for (final line in log.split('\n').reversed)
        if (line.trim().isNotEmpty) ('', line.trimRight(), null),
    ];
  }
  final detail = readDetail(dir, now);
  final hourly = readHourly(dir, now);
  final rows = <(String, String, String?)>[];
  if (detail.isNotEmpty) {
    final times = detail
        .map(
          (row) => DateTime.fromMillisecondsSinceEpoch(
            ((row['t'] as num) * 1000).round(),
          ),
        )
        .toList();
    rows.add((
      'Last 7 days',
      '${detail.length} samples',
      '${_stamp(times.first)} to ${_stamp(times.last)}',
    ));
    var largest = Duration.zero;
    for (var i = 1; i < times.length; i++) {
      final gap = times[i].difference(times[i - 1]);
      if (gap > largest) largest = gap;
    }
    if (times.length > 1) {
      rows.add((
        'Longest interval',
        '${largest.inSeconds} s',
        'Between recorded samples',
      ));
    }
  }
  if (hourly.isNotEmpty) {
    rows.add(('Last 30 days', '${hourly.length} hourly records', null));
  }
  for (final p in findPatterns(detail, hourly)) {
    rows.add((
      p.group,
      p.text,
      '${p.hours.toStringAsFixed(1)} h of data${p.estimated ? " / estimated" : ""}',
    ));
  }
  for (final line in detail.reversed) {
    final time = DateTime.fromMillisecondsSinceEpoch(
      ((line['t'] as num) * 1000).round(),
    );
    rows.add((
      _stamp(time),
      [
        for (final e in flattenJson(line).entries)
          if (e.key != 't') '${e.key} ${e.value}',
      ].join(' / '),
      null,
    ));
  }
  return rows;
});

class _Archive extends StatefulWidget {
  const _Archive(this.source, this.id, this.tool, {required super.key});
  final AppState source;
  final String id;
  final Utility tool;
  @override
  State<_Archive> createState() => _ArchiveState();
}

class _ArchiveState extends State<_Archive> {
  Future<_Records> load() => _readRecords(
    widget.source.folder.root,
    widget.source.dirOf(widget.id),
    widget.id,
    widget.tool,
  );
  late Future<_Records> records = load();
  int count = 25;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RButton.text(
        'Refresh',
        onPressed: () => setState(() {
          records = load();
          count = 25;
        }),
      ),
      FutureBuilder(
        future: records,
        builder: (context, s) {
          if (s.hasError) return _note('Could not read the selected records.');
          if (s.connectionState != ConnectionState.done) {
            return _note('Reading records...');
          }
          final rows = s.data!;
          if (rows.isEmpty) {
            return _note(switch (widget.tool) {
              Utility.events => 'No events in the last 7 days.',
              Utility.maintenance => 'No collector log available.',
              _ => 'No recorded history available.',
            });
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (key, value, detail) in rows.take(count))
                key.isEmpty ? _note(value) : _pair(key, value, detail: detail),
              if (rows.length > count)
                RButton.text(
                  'Show more',
                  onPressed: () => setState(() => count += 25),
                ),
            ],
          );
        },
      ),
    ],
  );
}
