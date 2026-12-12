import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'device_page.dart';
import 'dive.dart';
import 'hardware_panel.dart';
import 'home_glance.dart';
import 'inventory_page.dart';
import 'inventory_photos.dart';
import 'machine_views.dart';
import 'map_view.dart';
import 'parts.dart';
import 'past_moment_page.dart';
import 'planning_page.dart';
import 'room/room_icon.dart';
import 'room/room_page.dart';
import 'setup_page.dart';
import 'state.dart';
import 'summary_page.dart';
import 'theme.dart';
import 'timeline.dart';
import 'timeline_activity.dart';
import 'widgets.dart';

class RoomHome extends StatelessWidget {
  const RoomHome(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      // The emulator review (ROOM_REVIEW) has no shared folder: the room
      // and store anyway.
      if (!state.folder.exists && !RoomPageState.review) return HomePage(state);
      final setupNeeded = state.reports[state.host.id] == null;
      return RoomPage(
        state,
        key: ValueKey(state.folder.root),
        bootToDesk: true,
        onSettings: () => _openSetup(context, state),
        onNetwork: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => HomePage(state))),
        roomActions: [
          IconButton(
            tooltip: 'Devices and network map',
            icon: const RoomIcon(RoomGlyph.network),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => HomePage(state)),
            ),
          ),
          IconButton(
            tooltip: 'Setup and updates',
            icon: Badge(
              isLabelVisible: setupNeeded || state.update != null,
              smallSize: 8,
              child: const RoomIcon(RoomGlyph.setup),
            ),
            onPressed: () => _openSetup(context, state),
          ),
        ],
        // No bar over the room: the UPS shows on its own gauge in the rack
        // (Wilson 2026-12-06: "I don't need a giant bar at the top for my
        // UPS").
      );
    },
  );
}

void _openSetup(BuildContext context, AppState state) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SetupPage(state)));

class HomePage extends StatelessWidget {
  const HomePage(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final a = state.assessment;
        final setupNeeded = !state.folder.exists || state.reports[state.host.id] == null;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 20,
            title: const Text('Monitor'),
            actions: [
              if (state.update != null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: TextButton.icon(
                    onPressed: () => _openSetup(context, state),
                    icon: const Icon(Icons.system_update_alt, size: 18),
                    label: Text('Update ${state.update!.version}'),
                  ),
                ),
              IconButton(
                tooltip: state.showMap ? 'Show as cards' : 'Show as a map',
                onPressed: () => state.setShowMap(!state.showMap),
                icon: Icon(state.showMap ? Icons.grid_view_rounded : Icons.hub_outlined),
              ),
              IconButton(
                tooltip: 'Projects',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => PlanningPage(
                    state.projectDrafts.putIfAbsent(state.folder.root, () => []),
                    store: state.folder.exists ? ProjectStore(state.folder.root, state.host.id) : null,
                    monitoredEquipment: () => {
                      for (final report in state.reports.values) report.id: report.name,
                      for (final thing in state.things.values)
                        if (const {'ups', 'audio-interface'}.contains(thing.report.node?.type))
                          thing.id: thing.report.name,
                    },
                    openMonitorReport: (context, id) => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => DevicePage(state, id)),
                    ),
                  )),
                ),
                icon: const Icon(Icons.architecture_outlined),
              ),
              IconButton(
                tooltip: 'Inventory',
                icon: const Icon(Icons.inventory_2_outlined),
                onPressed: !state.folder.exists ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => InventoryPage(
                    ModelStore(state.folder.root, state.host.id),
                    photos: InventoryPhotos(state.host.stateDir),
                  ),
                )),
              ),
              IconButton(
                tooltip: 'Setup and updates',
                onPressed: () => _openSetup(context, state),
                icon: Badge(isLabelVisible: setupNeeded, smallSize: 8, child: const Icon(Icons.tune)),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () async {
              await state.host.nudge();
              state.refresh(force: true);
            },
            child: LayoutBuilder(builder: (context, box) {
              final pad = box.maxWidth > 700 ? 24.0 : 14.0;
              return CustomScrollView(slivers: [
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  sliver: SliverToBoxAdapter(
                    child: HomeGlance(state.things, onOpen: (id) {
                      Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => DevicePage(state, id),
                      ));
                    }),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 4, pad, 14),
                  sliver: SliverToBoxAdapter(
                    child: _Banner(a.network, setupNeeded: setupNeeded, onSetup: () => _openSetup(context, state), attention: _attention(a), onOpen: (d, p) {
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PartPage(state, d, p)));
                    }),
                  ),
                ),
                if (state.folder.exists && canSummarize(state.reports.values, DateTime.now()))
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(builder: (_) => SummaryPage(state)),
                          ),
                          icon: const Icon(Icons.summarize_outlined),
                          label: const Text('Summarize my week'),
                        ),
                      ),
                    ),
                  ),
                if (state.showMap)
                  // The map takes the whole width and the rest of the screen
                  // below the banner (at least enough to read on a phone).
                  SliverLayoutBuilder(builder: (context, c) {
                    final rest = c.viewportMainAxisExtent - c.precedingScrollExtent - 24;
                    return SliverPadding(
                      padding: EdgeInsets.fromLTRB(pad, 0, pad, 24),
                      sliver: SliverToBoxAdapter(
                        child: SizedBox(height: math.max(rest, 420), child: _MapPanel(state, key: ValueKey(state.folder.root))),
                      ),
                    );
                  })
                else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, 24),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 420,
                      mainAxisExtent: a.machines.any((machine) => machine.others.isNotEmpty) ? 286 : 262,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 14,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final machine = a.machines[i];
                        return DeviceCard(
                          machine.current,
                          otherSystems: machine.others,
                          isMe: machine.systems.any((system) => system.report.id == state.host.id),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => DevicePage(state, machine.id),
                          )),
                        );
                      },
                      childCount: a.machines.length,
                    ),
                  ),
                ),
                if (state.hiddenReports.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 28),
                    sliver: SliverToBoxAdapter(
                      child: Section(
                        'Hidden on this device',
                        Column(children: [
                          for (final r in state.hiddenReports)
                            Row(children: [
                              Icon(kindIcon(r.kind, r.name), color: C.muted, size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text('${r.name}  ·  last seen ${ago(DateTime.now().toUtc().difference(r.time))} ago',
                                    style: const TextStyle(color: C.muted)),
                              ),
                              TextButton(onPressed: () => state.unhide(r.id), child: const Text('Show')),
                            ]),
                        ]),
                      ),
                    ),
                  ),
              ]);
            }),
          ),
        );
      },
    );
  }

  /// Parts that need a look on devices that are reporting now, worst first.
  List<(String, Part, Report)> _attention(Assessment a) {
    final names = {for (final d in a.devices) d.report.id: d.report.name};
    final away = {for (final d in a.devices) if (d.level == Level.inactive) d.report.id};
    final out = <(String, Part, Report)>[];
    for (final machine in a.machines) {
      final d = machine.current;
      if (!d.fresh) continue;
      for (final p in partsOf(d.report, names, away: away)) {
        if (p.level == Level.warn || p.level == Level.fault) out.add((d.report.id, p, d.report));
      }
    }
    out.sort((x, y) => (y.$2.level == Level.fault ? 1 : 0).compareTo(x.$2.level == Level.fault ? 1 : 0));
    return out;
  }

}

class _Banner extends StatelessWidget {
  const _Banner(this.n, {required this.setupNeeded, required this.onSetup, required this.attention, required this.onOpen});
  final NetworkStatus n;
  final bool setupNeeded;
  final VoidCallback onSetup;
  final List<(String, Part, Report)> attention;
  final void Function(String device, String part) onOpen;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: const BoxDecoration(
        color: C.surface,
        border: panelBorder,
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(n.level, size: 12)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            if (n.detail.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(n.detail, style: const TextStyle(color: C.muted, height: 1.35)),
            ],
            if (attention.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final x in attention.take(4))
                InkWell(
                  onTap: () => onOpen(x.$1, x.$2.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Icon(x.$2.level == Level.fault ? Icons.error_outline : Icons.warning_amber_rounded, size: 16, color: C.of(x.$2.level)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(x.$2.id == 'links' ? '${x.$3.name} · ${x.$2.sub}' : '${x.$3.name} · ${x.$2.title}: ${x.$2.value}${x.$2.sub != null ? ' (${x.$2.sub})' : ''}',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                      ),
                      const Icon(Icons.chevron_right, size: 18, color: C.muted),
                    ]),
                  ),
                ),
              if (attention.length > 4)
                Text('and ${attention.length - 4} more', style: const TextStyle(color: C.muted, fontSize: 12)),
            ],
            if (setupNeeded) ...[
              const SizedBox(height: 10),
              FilledButton.tonal(onPressed: onSetup, child: const Text('Finish setup on this device')),
            ],
          ]),
        ),
      ]),
    );
  }
}

class DeviceCard extends StatelessWidget {
  const DeviceCard(this.s, {super.key, required this.isMe, required this.onTap, this.otherSystems = const []});
  final DeviceStatus s;
  final bool isMe;
  final VoidCallback onTap;
  final List<DeviceStatus> otherSystems;

  @override
  Widget build(BuildContext context) {
    final r = s.report;
    final dim = s.level == Level.inactive || !s.fresh;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(kindIcon(r.kind, r.name), color: C.muted, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(r.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              if (isMe) const Text('THIS DEVICE', style: TextStyle(color: C.muted, fontSize: 10.5, letterSpacing: 1)),
            ]),
            const SizedBox(height: 10),
            StatusChip(s.level, s.title),
            const SizedBox(height: 8),
            Text(s.detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted, fontSize: 12.5, height: 1.3)),
            if (otherSystems.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                'Also boots ${otherSystems.map((system) => systemName(system.report)).join(', ')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: C.muted, fontSize: 12),
              ),
            ],
            const Spacer(),
            Opacity(
              opacity: dim ? 0.55 : 1,
              child: Column(children: [
                Row(children: [
                  Expanded(
                    child: r.battery?.pct != null
                        ? Meter('Battery', r.battery!.pct, inverse: true, suffix: r.battery!.charging == true ? 'charging' : null)
                        : Meter('CPU', r.cpuPct, note: r.kind == 'android' ? 'not on Android' : null),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: Meter('Memory', pct(r.memUsed, r.memTotal))),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: r.battery?.pct != null
                        ? Meter('CPU', r.cpuPct, note: r.kind == 'android' ? 'not on Android' : null)
                        : Meter('Disk', pct(r.diskUsed, r.diskTotal)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: _Net(r)),
                ]),
              ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              if (r.live && s.fresh) ...[
                const Icon(Icons.fiber_manual_record, size: 9, color: C.ok),
                const SizedBox(width: 4),
                Text('LIVE · every ${r.nextSeconds} s  ·  ', style: const TextStyle(color: C.ok, fontSize: 11)),
              ],
              Expanded(
                child: Text('Updated ${ago(s.age)} ago${r.app != null ? '  ·  v${r.app}' : ''}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted, fontSize: 11)),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Net extends StatelessWidget {
  const _Net(this.r);
  final Report r;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('Network${r.netType != null && r.netType != 'none' ? ' · ${r.netType}' : ''}',
              style: const TextStyle(color: C.muted, fontSize: 12)),
        ]),
        const SizedBox(height: 3),
        Text('↓ ${fmtRate(r.netRxBps)}   ↑ ${fmtRate(r.netTxBps)}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
      ]);
}


/// The map can show current reports or an archive snapshot.
class _MapPanel extends StatefulWidget {
  const _MapPanel(this.state, {super.key});
  final AppState state;

  @override
  State<_MapPanel> createState() => _MapPanelState();
}

class _MapPanelState extends State<_MapPanel> {
  static const dayMinutes = 24 * 60.0;

  DateTime? _selected;
  Future<Moment>? _recorded;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _select(DateTime? at, {bool dragging = false}) {
    _debounce?.cancel();
    setState(() {
      _selected = at;
      _recorded = null;
    });
    if (at == null) return;
    void load() {
      final root = widget.state.folder.root;
      final now = DateTime.now();
      setState(() {
        _recorded = compute(readRecordedMoment, (root, at, now));
      });
    }
    if (dragging) {
      _debounce = Timer(const Duration(milliseconds: 180), load);
    } else {
      load();
    }
  }

  Future<void> _chooseTime() async {
    final now = DateTime.now();
    final retained = Retention.load(widget.state.folder.root).hourlyDays;
    final first = DateUtils.dateOnly(now.subtract(Duration(days: retained)));
    final selected = (_selected ?? now).toLocal();
    final day = await showDatePicker(
      context: context,
      initialDate: selected.isBefore(first) ? first : selected,
      firstDate: first,
      lastDate: now,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime((_selected ?? now).toLocal()),
    );
    if (time == null || !mounted) return;
    final requested = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (requested.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a time in the past.')));
      return;
    }
    _select(requested);
  }

  void _showRecordedDevice(DeviceStatus status, List<DeviceStatus> attached) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(status.report.name),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(status.title),
            for (final item in attached.where((t) => t.report.node?.parent == status.report.id))
              Text('${item.report.name} · ${item.title}'),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
      ),
    );
  }

  Widget _map(AppState state) {
    if (_selected == null) {
      return NetworkMap(
        state.assessment.devices,
        key: const ValueKey('live topology'),
        myId: state.host.id,
        panelDirs: livePanelDirs(state.folder, state.host.id, state.assessment),
        things: [for (final t in state.things.values) state.statusOf(t.id)!],
        onOpen: (id) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DevicePage(state, id))),
      );
    }
    return FutureBuilder<Moment>(
      future: _recorded,
      builder: (context, snap) {
        if (snap.hasError) return const Center(child: Text('Could not read the recorded map.'));
        final moment = snap.data;
        if (snap.connectionState != ConnectionState.done || moment == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final topology = recordedTopology(moment, {
          ...state.reports,
          for (final t in state.things.values) t.id: t.report,
        }, hidden: state.hidden.keys.toSet());
        if (!topology.devices.any((device) => device.fresh)) {
          return const Center(child: Text('No device readings near this time.'));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(moment.fromHourly ? 'Hourly summaries' : 'Recorded readings', style: const TextStyle(color: C.muted)),
            Expanded(
              child: NetworkMap(
                topology.devices,
                key: const ValueKey('recorded topology'),
                myId: state.host.id,
                things: topology.things,
                onOpen: (id) {
                  final status = [...topology.devices, ...topology.things]
                      .where((status) => status.report.id == id).firstOrNull;
                  if (status != null) _showRecordedDevice(status, topology.things);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final now = DateTime.now();
    final local = _selected?.toLocal();
    final minutesBack = local == null ? 0.0 : (now.difference(local).inMilliseconds / 60000).clamp(0.0, dayMinutes);
    final locale = MaterialLocalizations.of(context);
    return Column(children: [
      Expanded(child: _map(state)),
      if (state.folder.exists) ...[
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              local == null ? 'Live map' : '${locale.formatShortDate(local)} · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(local))}',
              style: const TextStyle(color: C.muted),
            ),
            TextButton(onPressed: _chooseTime, child: const Text('Choose time')),
            if (_selected case final selected?)
              TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => PastMomentPage(state.folder.root, selected, topology: _recorded)),
                ),
                child: const Text('Recorded workspace'),
              ),
            if (local != null) TextButton(onPressed: () => _select(null), child: const Text('Back to live')),
          ],
        ),
        Row(children: [
          const SizedBox(width: 64, child: Text('24 h ago', style: TextStyle(color: C.muted, fontSize: 11.5))),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                tickMarkShape: SliderTickMarkShape.noTickMark,
                showValueIndicator: ShowValueIndicator.never,
              ),
              child: Slider(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                value: dayMinutes - minutesBack,
                max: dayMinutes,
                divisions: 24 * 4,
                semanticFormatterCallback: (value) => '${(dayMinutes - value).round()} minutes ago',
                onChanged: (value) => _select(
                  value == dayMinutes ? null : now.subtract(Duration(minutes: (dayMinutes - value).round())),
                  dragging: true,
                ),
              ),
            ),
          ),
          const SizedBox(
            width: 64,
            child: Text('Now', textAlign: TextAlign.right, style: TextStyle(color: C.muted, fontSize: 11.5)),
          ),
        ]),
        TimelineActivity(
          state.folder.root,
          key: ValueKey(state.folder.root),
          now: now,
          names: state.names,
          onSelect: _select,
        ),
      ],
    ]);
  }
}
