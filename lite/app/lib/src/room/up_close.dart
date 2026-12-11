import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../controls_view.dart';
import '../parts.dart';
import '../services_panel.dart';
import '../state.dart';
import '../theme.dart';
import 'pixels.dart' hide Pattern;

/// One number on a thing's up-close readout: a small label over a big
/// value, coloured by how it is doing; [estimated] values carry a "~".
class Readout {
  const Readout(this.label, this.value, {this.level = Level.ok, this.estimated = false});
  final String label, value;
  final Level level;
  final bool estimated;
}

Reading? _r(Report r, String key) => r.readings.where((x) => x.key == key).firstOrNull;

String _num(Object? v, {int digits = 0}) => v is num ? v.toStringAsFixed(digits) : '$v';

/// What a thing shows up close, most important first (Wilson 2026-12-06:
/// the room should "actively show important information"). A UPS shows
/// power, charge, runtime and load; a container its state, CPU, memory and
/// whether its page answers; a computer the parts its dashboard tiles
/// had (CPU, memory, disk, network, battery). Unknown values are left out,
/// never shown as 0.
List<Readout> readoutsOf(Report r, Map<String, String> names, {Set<String> away = const {}}) {
  final out = <Readout>[];
  void add(String key, String label, String Function(Reading) text, {Level Function(Reading)? level}) {
    final x = _r(r, key);
    if (x == null || x.value == null || x.src == 'unknown') return;
    out.add(Readout(label, text(x), level: level?.call(x) ?? Level.ok, estimated: x.src == 'estimated'));
  }

  if (r.readings.any((x) => x.key.startsWith('ups.'))) {
    add('ups.status', 'POWER', (x) => '${x.value}'.toUpperCase(), level: (x) => x.value == 'mains' ? Level.ok : Level.warn);
    add('ups.charge', 'CHARGE', (x) => '${_num(x.value)}%', level: (x) => (x.value as num? ?? 100) < 35 ? Level.warn : Level.ok);
    add('ups.runtime', 'RUNTIME', (x) => '${_num(x.value)} MIN');
    add('ups.load', 'LOAD', (x) => '${_num(x.value)}%', level: (x) => (x.value as num? ?? 0) > 80 ? Level.warn : Level.ok);
    return out;
  }
  if (r.readings.any((x) => x.key == 'ct.state')) {
    add('ct.state', 'STATE', (x) {
      final h = _r(r, 'ct.health')?.value;
      return (h is String && h.isNotEmpty ? '${x.value} · $h' : '${x.value}').toUpperCase();
    }, level: (x) => x.value == 'running' ? (_r(r, 'ct.health')?.value == 'unhealthy' ? Level.fault : Level.ok) : Level.fault);
    add('ct.cpu', 'CPU', (x) => '${_num(x.value, digits: 1)}%');
    add('ct.mem', 'MEMORY', (x) => '${_num(x.value)} MB');
    add('ct.http', 'PAGE', (x) => x.value is num && (x.value as num) < 400 ? 'ANSWERS' : 'HTTP ${x.value}',
        level: (x) => x.value is num && (x.value as num) < 400 ? Level.ok : Level.warn);
    return out;
  }
  for (final p in partsOf(r, names, away: away)) {
    if (p.id.startsWith('g:')) continue;
    out.add(Readout(p.title.toUpperCase(), p.value.toUpperCase(), level: p.level));
    if (out.length == 6) break;
  }
  return out;
}

/// Which layer of a device's network works, up close (roadmap row 11,
/// Wilson 2026-12-11 "network diagnosis"): its router, DNS through this
/// network, the internet, and Tailscale; empty for a device that doesn't
/// check (older versions, things).
List<Readout> networkOf(Report r) {
  final out = <Readout>[];
  Level lv(Reading x) => switch (x.level) { 'fault' => Level.fault, 'warn' => Level.warn, _ => Level.ok };
  final g = _r(r, 'net.gateway'), d = _r(r, 'net.dns'), i = _r(r, 'net.internet'), t = _r(r, 'ts.state');
  if (i == null || i.value == null) return out;
  if (g?.value case final v?) out.add(Readout('ROUTER', v == 'answers' ? 'OK' : (lv(g!) == Level.ok ? 'QUIET' : 'NO ANSWER'), level: lv(g!)));
  if (d?.value case final v?) out.add(Readout('DNS', v == 'answers' ? 'OK' : 'NO ANSWER', level: lv(d!)));
  out.add(Readout('INTERNET', i.value == 'reachable' ? 'OK' : 'DOWN', level: i.value == 'reachable' ? Level.ok : Level.warn));
  if (t?.value case final v?) out.add(Readout('TAILNET', '$v'.toUpperCase(), level: lv(t!)));
  return out;
}

final _patterns = <String, (DateTime, PatternsFile?)>{};

/// [readPatterns] at most once a minute per folder: the up-close panel is
/// rebuilt with every frame of the room's animation, and a device writes
/// its patterns once an hour.
PatternsFile? patternsAt(String dir, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final hit = _patterns[dir];
  if (hit != null && t.difference(hit.$1) < const Duration(minutes: 1)) return hit.$2;
  final f = readPatterns(dir);
  _patterns[dir] = (t, f);
  return f;
}

/// The device's logbook up close: what it has learned about itself
/// (`patterns.json`), most telling first, at most [max] lines (Wilson
/// 2026-12-11: learned patterns instead of raw history, shown in the room).
List<String> logbookOf(PatternsFile? f, {int max = 3}) {
  if (f == null) return const [];
  int rank(Pattern p) {
    const order = ['on.hours', 'ct.restarts', 'cpu.busiest', 'cpu.weekend', 'cpu.steady', 'battery.', 'temp.cpu.byLoad', 'net.perDay', 'mem.usual', 'ct.mem.usual', 'ups.'];
    final i = order.indexWhere((o) => p.key == o || (o.endsWith('.') && p.key.startsWith(o)) || p.key.startsWith('$o.'));
    return i < 0 ? order.length : i;
  }
  final list = [...f.patterns]..sort((a, b) => rank(a).compareTo(rank(b)));
  return [for (final p in list.take(max)) p.text];
}

/// A computer's drives up close, one cell each (roadmap row 38, Wilson
/// 2026-12-11 "disk health ... shown on each drive in the room"): the
/// drive's model over its health and temperature, wear on SSDs. Red when
/// SMART says it is failing or it has uncorrectable sectors, amber when
/// hot, worn or remapping sectors, grey when it was left asleep or its
/// export is stale (unknown is never shown as passed).
List<Readout> drivesOf(Iterable<Report> disks) {
  final out = <Readout>[];
  for (final d in disks.toList()..sort((a, b) => a.name.compareTo(b.name))) {
    final health = _r(d, 'disk.health');
    if (health == null) continue;
    final label = _shortModel(d.name);
    if (health.value == null || health.src == 'unknown') {
      out.add(Readout(label, 'NO DATA', level: Level.inactive));
      continue;
    }
    if (health.value == 'asleep') {
      out.add(Readout(label, 'ASLEEP', level: Level.inactive));
      continue;
    }
    final bits = <String>['${health.value}'.toUpperCase()];
    if (_r(d, 'disk.temp')?.value case final num t) bits.add('${t.round()}°C');
    if (_r(d, 'disk.wear')?.value case final num w) bits.add('WEAR ${w.round()}%');
    final levels = [for (final x in d.readings) if (x.key.startsWith('disk.')) x.level];
    final level = levels.contains('fault') || health.value == 'FAILING'
        ? Level.fault
        : (levels.contains('warn') ? Level.warn : Level.ok);
    out.add(Readout(label, bits.join(' '), level: level));
  }
  return out;
}

/// "Samsung SSD 980 PRO 1TB" -> "SAMSUNG SSD 980 PRO 1TB", cut to fit a cell.
String _shortModel(String m) {
  final s = m.trim().toUpperCase();
  return s.length <= 22 ? s : '${s.substring(0, 21)}…';
}

/// The drives SMART reports under [host] ([things] as AppState keeps them).
Iterable<Report> disksOf(Iterable<Thing> things, String host) =>
    things.where((t) => t.host == host && t.report.node?.type == 'disk').map((t) => t.report);

/// How often a device reports, up close (Wilson 2026-12-11 "collection
/// rate: fast while you're looking, slow otherwise"): the rate it says it
/// keeps (`next`), LIVE while someone has the app open, and, when the
/// reports that came in while this screen was open ([recent], oldest
/// first) arrived much slower than that, the rate it really kept (a phone
/// in Doze stretches 5 minutes to 9; the tablet did on 2026-12-11).
List<Readout> rateOf(Report r, {List<Report> recent = const []}) {
  if (r.isThing) return const [];
  String every(int s) => s < 120 ? '${s.round()} S' : '${(s / 60).round()} MIN';
  final live = r.watchedBy.isNotEmpty;
  final said = 'EVERY ${every(r.nextSeconds)}${live ? ' · LIVE' : ''}';
  final gaps = <int>[
    for (var i = 1; i < recent.length; i++) recent[i].time.difference(recent[i - 1].time).inSeconds,
  ]..sort();
  if (gaps.length >= 2) {
    final real = gaps[gaps.length ~/ 2];
    if (real > r.nextSeconds * 1.5 + 15) {
      return [Readout('UPDATES', '$said (REALLY ${every(real)})', level: Level.warn)];
    }
  }
  return [Readout('UPDATES', said)];
}

/// More about a container up close, from what its computer learned about
/// it (`things/<ct>/patterns.json`): restarts a day and its usual memory
/// (Wilson 2026-12-11 "Docker detail ... on the posters"; monitor only,
/// nothing here starts, stops or restarts anything).
List<Readout> containerExtrasOf(Report ct, PatternsFile? learned) {
  final out = <Readout>[];
  if (_r(ct, 'ct.httpMs')?.value case final num ms) out.add(Readout('ANSWERS IN', '${ms.round()} MS', level: ms > 1000 ? Level.warn : Level.ok));
  for (final p in learned?.patterns ?? const <Pattern>[]) {
    if (p.key == 'ct.restarts' && p.value != null) {
      final v = p.value!;
      out.add(Readout('RESTARTS', v == 0 ? 'NONE IN ${(p.hours / 24).round()} D' : '${v < 1 ? v.toStringAsFixed(1) : v.round()} A DAY',
          level: v >= 1 ? Level.warn : Level.ok));
    }
    if (p.key == 'ct.mem.usual' && p.value != null) out.add(Readout('USUALLY', '${p.value!.round()} MB'));
  }
  return out;
}

/// A computer's containers on its poster, in one line of cells: how many
/// run, how many are healthy, their CPU and memory together.
List<Readout> posterSummaryOf(Iterable<Report> containers) {
  final cs = containers.toList();
  if (cs.isEmpty) return const [];
  final running = cs.where((c) => _r(c, 'ct.state')?.value == 'running').length;
  final unhealthy = cs.where((c) => _r(c, 'ct.health')?.value == 'unhealthy').length;
  var cpu = 0.0, mem = 0.0;
  for (final c in cs) {
    if (_r(c, 'ct.cpu')?.value case final num v) cpu += v;
    if (_r(c, 'ct.mem')?.value case final num v) mem += v;
  }
  return [
    Readout('RUNNING', '$running OF ${cs.length}', level: running == cs.length ? Level.ok : Level.fault),
    if (unhealthy > 0) Readout('UNHEALTHY', '$unhealthy', level: Level.fault),
    Readout('CPU', '${cpu.toStringAsFixed(1)}%'),
    Readout('MEMORY', '${mem.round()} MB'),
  ];
}

/// The containers [host] runs ([things] as AppState keeps them).
Iterable<Report> containersOf(Iterable<Thing> things, String host) =>
    things.where((t) => t.host == host && t.report.node?.type == 'container').map((t) => t.report);

/// The address to open a container's own page at from this device: its
/// `ct.url`, with a loopback host swapped for [hostIp], its computer's
/// tailnet address (127.0.0.1 on wc-alpha is not 127.0.0.1 here); null
/// when it is loopback and that address is not known.
Uri? openableAt(Report container, {String? hostIp}) {
  final u = serviceInterface(container);
  if (u == null) return null;
  if (u.host != '127.0.0.1' && u.host != 'localhost' && u.host != '::1') return u;
  return hostIp == null ? null : u.replace(host: hostIp);
}

/// The readout strip: a dark LCD band of label-over-value cells.
class ReadoutStrip extends StatelessWidget {
  const ReadoutStrip(this.items, {super.key});
  final List<Readout> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 2),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(color: px('grey', 0), border: Border.all(color: px('grey', 3))),
      child: Wrap(spacing: 18, runSpacing: 6, children: [
        for (final x in items)
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(x.label, style: pixelLabel.copyWith(color: px('grey', 9), fontSize: 10)),
            Text('${x.estimated ? '~' : ''}${x.value}',
                style: pixelTitle.copyWith(fontSize: 18, color: x.level == Level.ok ? px('green', 4) : C.of(x.level))),
          ]),
      ]),
    );
  }
}

/// A square pixel push-button: raised while up, lit (cyan) while it is
/// the current setting, dim while it cannot be pressed.
class PxButton extends StatelessWidget {
  const PxButton(this.label, {super.key, this.onPressed, this.on = false, this.quiet = false});
  final String label;
  final VoidCallback? onPressed;
  final bool on, quiet;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final face = on ? C.flow : (quiet ? Colors.transparent : C.raised);
    final ink = on ? C.line : (enabled ? (quiet ? C.flow : C.text) : C.inactive);
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onPressed,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: quiet
              ? null
              : BoxDecoration(
                  color: face,
                  border: Border(
                    top: BorderSide(color: on ? px('cyan', 5) : C.edge),
                    left: BorderSide(color: on ? px('cyan', 5) : C.edge),
                    right: const BorderSide(color: C.line),
                    bottom: const BorderSide(color: C.line, width: 2),
                  ),
                ),
          child: Text(label, textAlign: TextAlign.center, style: pixelLabel.copyWith(color: ink, fontSize: 12)),
        ),
      ),
    );
  }
}

/// A thing's settings as buttons on the thing (the UPS alarm, Update now
/// on a computer): pressing one asks first, in the app, then writes the
/// request its owning device applies on its next check. Shows where the
/// last request stands.
class ObjectControls extends StatelessWidget {
  const ObjectControls(this.st, this.r, {super.key});
  final AppState st;
  final Report r;

  @override
  Widget build(BuildContext context) {
    if (r.controls.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final c in r.controls) ...[
        const SizedBox(height: 6),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 6, children: [
          Text(c.label.toUpperCase(), style: pixelLabel.copyWith(color: px('grey', 10))),
          ..._buttons(context, c),
        ]),
        if (st.lastAsk(r.id, c.key) case final last?)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(askStatus(st, last.$1, last.$2),
                maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: last.$2?.ok == false ? C.fault : C.muted, fontSize: 12)),
          ),
      ],
    ]);
  }

  List<Widget> _buttons(BuildContext context, Control c) {
    final last = st.lastAsk(r.id, c.key);
    final waiting = last != null && last.$2 == null && DateTime.now().toUtc().difference(last.$1.time) < ControlRequest.maxAge;
    if (c.options.length == 1) {
      return [PxButton(actionLabel(c.options.single), onPressed: waiting ? null : () => confirmAsk(context, st, r, c, c.options.single))];
    }
    return [
      for (final o in c.options)
        PxButton(o, on: o == c.value, onPressed: waiting || o == c.value ? null : () => confirmAsk(context, st, r, c, o)),
    ];
  }
}
