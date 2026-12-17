import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'events.dart';
import 'history.dart';

/// What a device's history shows, in words: "battery drains 1.2 %/h with
/// the screen off", "CPU busiest in the afternoon". Built from the history
/// files every device already keeps (FORMAT.md "Patterns"), so any device
/// can work out any other device's patterns without asking it.
///
/// Every pattern says how much history it rests on ([hours]); one resting on
/// less than [minHours] is not shown at all, so a few minutes of data never
/// turn into a claim.
class Pattern {
  const Pattern({required this.key, required this.group, required this.text, required this.hours, this.value, this.unit, this.estimated = false});
  final String key, group, text;
  final double? value;
  final String? unit;

  /// Hours of history it is based on.
  final double hours;

  /// Worked out from measurements (like "a full charge lasts"), not measured.
  final bool estimated;

  Map<String, Object?> toJson() => {
        'key': key,
        'group': group,
        'text': text,
        if (value != null) 'value': value,
        if (unit != null) 'unit': unit,
        'hours': (hours * 10).roundToDouble() / 10,
        if (estimated) 'src': 'estimated',
      };

  /// One entry of a `patterns.json` (written by computers and phones);
  /// null when it lacks the fields every writer sets.
  static Pattern? fromJson(Object? j) {
    if (j is! Map || j['key'] is! String || j['text'] is! String) return null;
    return Pattern(
      key: j['key'] as String,
      group: j['group'] is String ? j['group'] as String : '',
      text: j['text'] as String,
      hours: j['hours'] is num ? (j['hours'] as num).toDouble() : 0,
      value: j['value'] is num ? (j['value'] as num).toDouble() : null,
      unit: j['unit'] is String ? j['unit'] as String : null,
      estimated: j['src'] == 'estimated',
    );
  }
}

/// A device's or thing's current `patterns.json`: when it was written and
/// what it says, exactly as published (a container's "restarted 3 times
/// this week" included), so screens show it without recomputing from a
/// partial log.
class PatternsFile {
  PatternsFile(this.time, this.patterns);
  final DateTime time;
  final List<Pattern> patterns;
}

/// Reads `<dir>/patterns.json` ([dir] is `folder.deviceDir(id)` or
/// `folder.thingDir(host, thing)`). Null when there is none yet or it is
/// not readable; entries a reader doesn't understand are skipped.
PatternsFile? readPatterns(String dir) {
  try {
    final j = jsonDecode(File('$dir${Platform.pathSeparator}patterns.json').readAsStringSync());
    if (j is! Map || j['patterns'] is! List) return null;
    final t = j['t'] is num ? DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt() * 1000, isUtc: true) : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return PatternsFile(t, [for (final p in j['patterns'] as List) if (Pattern.fromJson(p) case final x?) x]);
  } catch (_) {
    return null;
  }
}

const minHours = 1.0;

/// history/patterns/YYYY.jsonl: one line per local day with every pattern's
/// value, `{"t": day start, "<pattern key>": value, ...}`. Patterns thus
/// outlast the detail and hourly files they were worked out from, and
/// `seriesOf(lines, key)` charts how one changes over months.
String patternsYearName(DateTime d) => '${d.year}.jsonl';

/// Writes today's line (replacing an earlier one from today).
void recordPatterns(String deviceDir, List<Pattern> list, DateTime now) {
  final sep = Platform.pathSeparator;
  final local = now.toLocal();
  final t = DateTime(local.year, local.month, local.day).millisecondsSinceEpoch ~/ 1000;
  final line = <String, Object?>{
    't': t,
    for (final p in list)
      if (p.value != null) p.key: (p.value! * 100).roundToDouble() / 100,
  };
  if (line.length == 1) return;
  final dir = Directory('$deviceDir${sep}history${sep}patterns')..createSync(recursive: true);
  final name = patternsYearName(local);
  final f = File('${dir.path}$sep$name');
  final lines = [...readLines(f)]
    ..removeWhere((l) => l['t'] == t)
    ..add(line)
    ..sort((a, b) => (a['t']! as num).compareTo(b['t']! as num));
  final tmp = File('${dir.path}$sep.syncthing.$name.tmp');
  tmp.writeAsStringSync('${lines.map(jsonEncode).join('\n')}\n', flush: true);
  tmp.renameSync(f.path);
}

/// The pattern lines of the last [years] years, oldest first.
List<Map<String, Object?>> readPatternHistory(String deviceDir, DateTime now, {int years = 5}) {
  final sep = Platform.pathSeparator;
  final y = now.toUtc().add(const Duration(hours: 14)).year;
  return [
    for (var i = years; i >= 0; i--) ...readLines(File('$deviceDir${sep}history${sep}patterns$sep${y - i}.jsonl')),
  ];
}

/// The last [days] of detail lines (one a minute or so), oldest first.
List<Map<String, Object?>> readDetail(String deviceDir, DateTime now, {int days = 7}) {
  final sep = Platform.pathSeparator;
  final from = now.subtract(Duration(days: days));
  final out = <Map<String, Object?>>[];
  // Named in the writing device's local time: see historyNames.
  for (final n in historyNames(from, now, detailName)) {
    out.addAll(readLines(File('$deviceDir${sep}history${sep}detail$sep$n')));
  }
  final f = from.millisecondsSinceEpoch ~/ 1000;
  out.removeWhere((l) => (l['t']! as num) < f);
  out.sort((a, b) => (a['t']! as num).compareTo(b['t']! as num));
  return out;
}

/// The hour starts a device reported in, from its hourly summaries.
Set<int> hoursUp(List<Map<String, Object?>> hourly) => {for (final l in hourly) (l['t']! as num).toInt()};

/// The last [days] of hourly summary lines, oldest first.
List<Map<String, Object?>> readHourly(String deviceDir, DateTime now, {int days = 30}) {
  final sep = Platform.pathSeparator;
  final from = now.subtract(Duration(days: days));
  final out = <Map<String, Object?>>[];
  for (final m in historyNames(from, now, hourlyName, step: const Duration(days: 1))) {
    out.addAll(readLines(File('$deviceDir${sep}history${sep}hourly$sep$m')));
  }
  final f = from.millisecondsSinceEpoch ~/ 1000;
  out.removeWhere((l) => (l['t']! as num) < f);
  out.sort((a, b) => (a['t']! as num).compareTo(b['t']! as num));
  return out;
}

/// Patterns in one device's history. [names] turns peer ids into names.
///
/// [upHours] (peer id -> the hour starts it reported in, from its own hourly
/// file) leaves out hours a peer was off: not reaching a device that was
/// switched off is not a connection problem.
List<Pattern> findPatterns(List<Map<String, Object?>> detail, List<Map<String, Object?>> hourly, {Map<String, String> names = const {}, Map<String, Set<int>>? upHours}) {
  return [
    ..._battery(detail),
    ..._byTimeOfDay(hourly, 'cpu', 'Processor', 'CPU'),
    ..._weekdays(hourly, 'cpu', 'Processor', 'CPU'),
    ..._onHours(hourly),
    ..._usual(hourly, 'mem', 'Memory', 'Memory'),
    ..._usual(hourly, 'temp.cpu', 'Temperature', 'CPU temperature', unit: '°C'),
    ..._traffic(hourly),
    ..._reach(hourly, names, upHours),
    ..._usual(hourly, 'ups.load', 'Power', 'UPS load'),
    ..._powerCuts(detail),
    ..._fullRuntime(detail),
    ..._conditions(detail),
    ..._runtimeByLoad(detail),
    ..._usual(hourly, 'ct.mem', 'Container', 'Memory', unit: 'MB'),
  ];
}

/// "Usage X under condition Y" from consecutive detail lines (at most 20
/// minutes apart, same condition at both ends): battery drain with the app
/// open somewhere (`w`) or not, data a day by network type (`nt`), and CPU
/// temperature when idle against busy.
List<Pattern> _conditions(List<Map<String, Object?>> lines) {
  final out = <Pattern>[];
  final drain = <String, List<double>>{};
  final bytes = <int, double>{}, secs = <int, double>{};
  final temp = <String, List<double>>{};
  for (var i = 0; i < lines.length; i++) {
    final b = lines[i];
    final cpu = _num(b, 'cpu'), tc = _num(b, 'temp.cpu');
    if (cpu != null && tc != null && (cpu < 25 || cpu >= 60)) {
      (temp[cpu < 25 ? 'idle' : 'busy'] ??= []).add(tc.toDouble());
    }
    if (i == 0) continue;
    final a = lines[i - 1];
    final dt = ((b['t']! as num) - (a['t']! as num)).toDouble();
    if (dt <= 0 || dt > 1200) continue;
    final ba = _num(a, 'b'), bb = _num(b, 'b');
    if (ba != null && bb != null && _num(a, 'c') == 0 && _num(b, 'c') == 0 && !(ba >= 99 && bb >= 99) && (_num(a, 'w') ?? 0) == (_num(b, 'w') ?? 0)) {
      final x = drain.putIfAbsent((_num(b, 'w') ?? 0) == 1 ? 'watched' : 'quiet', () => [0, 0]);
      x[0] += (ba - bb).toDouble();
      x[1] += dt;
    }
    final na = _num(a, 'nt'), nb = _num(b, 'nt');
    final rate = (_num(b, 'rx') ?? 0) + (_num(b, 'tx') ?? 0);
    if (na != null && nb != null && na == nb && nb != 0 && (b.containsKey('rx') || b.containsKey('tx'))) {
      final k = nb.toInt();
      bytes[k] = (bytes[k] ?? 0) + rate * dt;
      secs[k] = (secs[k] ?? 0) + dt;
    }
  }
  for (final e in drain.entries) {
    final hours = e.value[1] / 3600;
    if (hours < minHours) continue;
    final rate = e.value[0] / hours;
    final when = e.key == 'watched' ? 'while the app is open somewhere' : 'while nobody has the app open';
    out.add(Pattern(key: 'battery.drain.${e.key}', group: 'Battery', text: 'On battery it drains ${_f(math.max(rate, 0))} %/h $when (over ${_h(hours)})',
        value: math.max(rate, 0), unit: '%/h', hours: hours));
  }
  if (lines.length > 1) {
    final span = ((lines.last['t']! as num) - (lines.first['t']! as num)) / 86400;
    const names = {1: ('wifi', 'Wi-Fi'), 2: ('mobile', 'mobile data'), 3: ('wired', 'a cable')};
    for (final e in bytes.entries) {
      final hours = secs[e.key]! / 3600;
      if (hours < minHours || span <= 0 || !names.containsKey(e.key)) continue;
      final perDay = e.value / math.max(span, hours / 24);
      final (k, label) = names[e.key]!;
      out.add(Pattern(key: 'net.perDay.$k', group: 'Network', text: 'Moves about ${_size(perDay)} a day over $label (on it ${_h(hours)} of the last ${_h(span * 24)})',
          value: perDay, unit: 'B/day', hours: hours));
    }
  }
  final idle = temp['idle'], busy = temp['busy'];
  if (idle != null && busy != null && idle.length >= 60 && busy.length >= 30) {
    double med(List<double> v) => (v..sort())[v.length ~/ 2];
    out.add(Pattern(key: 'temp.cpu.byLoad', group: 'Temperature',
        text: 'CPU temperature is about ${_f(med(idle))} °C when idle and ${_f(med(busy))} °C when busy (over ${_h((idle.length + busy.length) / 60)})',
        value: med(busy) - med(idle), unit: '°C', hours: (idle.length + busy.length) / 60));
  }
  return out;
}

String _size(double bytes) => bytes >= 1e9
    ? '${_f(bytes / 1e9)} GB'
    : bytes >= 1e6
        ? '${_f(bytes / 1e6)} MB'
        : '${_f(bytes / 1e3)} KB';

/// How long a full UPS expects to last at each load it has seen (10 % steps,
/// readings with the battery at 95 % or more, at least 30 per step).
List<Pattern> _runtimeByLoad(List<Map<String, Object?>> lines) {
  final by = <int, List<double>>{};
  for (final l in lines) {
    final load = _num(l, 'ups.load'), rt = _num(l, 'ups.runtime'), ch = _num(l, 'ups.charge');
    if (load == null || rt == null || ch == null || ch < 95 || (_num(l, 'ups.onBattery') ?? 0) == 1) continue;
    (by[load ~/ 10] ??= []).add(rt.toDouble());
  }
  final steps = by.entries.where((e) => e.value.length >= 30).toList()..sort((a, b) => a.key.compareTo(b.key));
  if (steps.length < 2) return const [];
  double med(List<double> v) => (v..sort())[v.length ~/ 2];
  final n = steps.fold<int>(0, (a, e) => a + e.value.length);
  return [
    Pattern(
        key: 'ups.runtime.byLoad',
        group: 'Power',
        text: 'When full, the UPS expects ${steps.map((e) => '${_f(med(e.value))} min at ${e.key * 10}-${e.key * 10 + 10} % load').join(', ')}',
        value: med(steps.first.value),
        unit: 'min',
        hours: n / 60,
        estimated: true),
  ];
}

/// Restarts per container, from the host's events: `container.started` in
/// the last 7 days for [subject].
List<Pattern> restartsPattern(List<Event> events, String subject, DateTime now) {
  final from = now.subtract(const Duration(days: 7));
  final n = events.where((e) => e.type == 'container.started' && e.subject == subject && e.time.isAfter(from)).length;
  return [Pattern(key: 'ct.restarts', group: 'Container', text: n == 0 ? 'Not restarted in 7 days' : 'Started $n ${n == 1 ? 'time' : 'times'} in 7 days (${_f(n / 7)} a day)', value: n / 7, unit: '/day', hours: 168)];
}

/// Power cuts a UPS rode through: from `ups.onBattery` in detail lines (the
/// last 7 days). A gap over 20 minutes between readings is not counted as
/// either state.
List<Pattern> _powerCuts(List<Map<String, Object?>> lines) {
  var cuts = 0, covered = 0.0, onBattery = 0.0, longest = 0.0, run = 0.0;
  for (var i = 1; i < lines.length; i++) {
    final a = _num(lines[i - 1], 'ups.onBattery'), b = _num(lines[i], 'ups.onBattery');
    final dt = ((lines[i]['t']! as num) - (lines[i - 1]['t']! as num)).toDouble();
    if (a == null || b == null || dt <= 0 || dt > 1200) {
      run = 0;
      continue;
    }
    covered += dt;
    if (a == 0 && b == 1) cuts++;
    if (a == 1) {
      onBattery += dt;
      run += dt;
      longest = math.max(longest, run);
    }
    if (b == 0) run = 0;
  }
  final hours = covered / 3600;
  if (hours < 6) return const [];
  if (cuts == 0 && onBattery == 0) {
    return [Pattern(key: 'ups.cuts', group: 'Power', text: 'No power cuts (over ${_h(hours)})', value: 0, unit: 'cuts', hours: hours)];
  }
  final n = cuts == 0 ? 1 : cuts;
  return [
    Pattern(
        key: 'ups.cuts',
        group: 'Power',
        text: 'On battery ${n == 1 ? 'once' : '$n times'}, ${_f(onBattery / 60)} min in all, longest ${_f(longest / 60)} min (over ${_h(hours)})',
        value: n.toDouble(),
        unit: 'cuts',
        hours: hours),
  ];
}

/// The runtime the UPS itself estimates when full and on mains: falling
/// over months is the battery wearing out (kept in the pattern history).
List<Pattern> _fullRuntime(List<Map<String, Object?>> lines) {
  final r = [
    for (final l in lines)
      if ((_num(l, 'ups.charge') ?? 0) >= 99 && _num(l, 'ups.onBattery') == 0 && _num(l, 'ups.runtime') != null) _num(l, 'ups.runtime')!.toDouble(),
  ]..sort();
  if (r.length < 30) return const [];
  final usual = r[r.length ~/ 2];
  final hours = r.length / 60; // about one reading a minute
  return [
    Pattern(key: 'ups.runtime.full', group: 'Power', text: 'When full, the UPS expects to last about ${_f(usual)} min at the usual load', value: usual, unit: 'min', hours: hours, estimated: true),
  ];
}

num? _num(Map<String, Object?> l, String k) => l[k] is num ? l[k] as num : null;

/// The average of a summary value ([min, avg, max]) or a plain number.
double? _avg(Map<String, Object?> l, String k) {
  final v = l[k];
  if (v is num) return v.toDouble();
  if (v is List && v.length == 3 && v[1] is num) return (v[1] as num).toDouble();
  return null;
}

double? _max(Map<String, Object?> l, String k) {
  final v = l[k];
  if (v is num) return v.toDouble();
  if (v is List && v.length == 3 && v[2] is num) return (v[2] as num).toDouble();
  return null;
}

String _f(double v) => v >= 10 ? v.round().toString() : v.toStringAsFixed(1);

String _h(double h) => h >= 48 ? '${(h / 24).round()} days' : '${_f(h)} h';

/// Battery: how fast it drains (by screen) and charges, from consecutive
/// readings no more than 20 minutes apart under the same condition.
List<Pattern> _battery(List<Map<String, Object?>> lines) {
  // condition -> [percent change, seconds]
  final acc = <String, List<double>>{};
  for (var i = 1; i < lines.length; i++) {
    final a = lines[i - 1], b = lines[i];
    final ba = _num(a, 'b'), bb = _num(b, 'b');
    final dt = (b['t']! as num) - (a['t']! as num);
    if (ba == null || bb == null || dt <= 0 || dt > 1200) continue;
    final ca = _num(a, 'c'), cb = _num(b, 'c');
    if (ca == null || ca != cb) continue;
    final String cond;
    if (ca == 1) {
      if (ba >= 99) continue; // full: not charging any more
      cond = 'charge';
    } else {
      // Held at 100 % "not charging" is a full battery on mains, not drain.
      if (ba >= 99 && bb >= 99) continue;
      final sa = _num(a, 's'), sb = _num(b, 's');
      cond = sa == null ? 'drain' : (sa != sb ? '' : (sa == 1 ? 'drain.on' : 'drain.off'));
      if (cond.isEmpty) continue;
    }
    final x = acc.putIfAbsent(cond, () => [0, 0]);
    x[0] += (bb - ba).toDouble();
    x[1] += dt.toDouble();
  }
  final out = <Pattern>[];
  for (final e in acc.entries) {
    final hours = e.value[1] / 3600;
    if (hours < minHours) continue;
    final rate = e.value[0] / hours;
    final over = '(over ${_h(hours)})';
    switch (e.key) {
      case 'charge':
        if (rate <= 0) continue;
        out.add(Pattern(key: 'battery.charge', group: 'Battery', text: 'Charges ${_f(rate)} %/h $over', value: rate, unit: '%/h', hours: hours));
      default:
        final drain = -rate;
        final when = switch (e.key) { 'drain.on' => ' with the screen on', 'drain.off' => ' with the screen off', _ => ' on battery' };
        if (drain <= 0.05) {
          out.add(Pattern(key: 'battery.${e.key}', group: 'Battery', text: 'Hardly drains$when $over', value: 0, unit: '%/h', hours: hours));
          continue;
        }
        out.add(Pattern(key: 'battery.${e.key}', group: 'Battery', text: 'Drains ${_f(drain)} %/h$when $over', value: drain, unit: '%/h', hours: hours));
        out.add(Pattern(key: 'battery.${e.key}.lasts', group: 'Battery', text: 'A full charge would last about ${_h(100 / drain)}$when', value: 100 / drain, unit: 'h', hours: hours, estimated: true));
    }
  }
  return out;
}

const _parts = ['at night', 'in the morning', 'in the afternoon', 'in the evening'];

/// When in the day a value runs highest and lowest (local time, 6-hour parts).
List<Pattern> _byTimeOfDay(List<Map<String, Object?>> hourly, String k, String group, String label) {
  final sum = List<double>.filled(4, 0), n = List<int>.filled(4, 0);
  for (final l in hourly) {
    final v = _avg(l, k);
    if (v == null) continue;
    final part = DateTime.fromMillisecondsSinceEpoch((l['t']! as num).toInt() * 1000).hour ~/ 6;
    sum[part] += v;
    n[part]++;
  }
  final parts = [
    for (var i = 0; i < 4; i++)
      if (n[i] >= 2) i
  ];
  final hours = n.fold<int>(0, (a, b) => a + b).toDouble();
  if (parts.length < 2 || hours < 6) return const [];
  double avg(int i) => sum[i] / n[i];
  // A server in Docker often runs on UTC: say so rather than call 3 AM "afternoon".
  final zone = DateTime.now().timeZoneOffset == Duration.zero ? ' (UTC)' : '';
  final hi = parts.reduce((a, b) => avg(a) >= avg(b) ? a : b);
  final lo = parts.reduce((a, b) => avg(a) <= avg(b) ? a : b);
  if (avg(hi) - avg(lo) < 2) {
    return [Pattern(key: '$k.steady', group: group, text: '$label is about ${_f(avg(hi))} % all day (over ${_h(hours)})', value: avg(hi), unit: '%', hours: hours)];
  }
  return [
    Pattern(
        key: '$k.busiest',
        group: group,
        text: '$label is busiest ${_parts[hi]} (${_f(avg(hi))} %) and quietest ${_parts[lo]} (${_f(avg(lo))} %)$zone, over ${_h(hours)}',
        value: avg(hi),
        unit: '%',
        hours: hours),
  ];
}

/// "CPU is about 12 % on weekdays and 3 % at weekends": only with at least
/// two of each kind of day and a real difference (2 points and half again).
List<Pattern> _weekdays(List<Map<String, Object?>> hourly, String k, String group, String label) {
  final sum = [0.0, 0.0], n = [0, 0];
  final days = [<int>{}, <int>{}];
  for (final l in hourly) {
    final v = _avg(l, k);
    if (v == null) continue;
    final d = DateTime.fromMillisecondsSinceEpoch((l['t']! as num).toInt() * 1000);
    final i = d.weekday >= DateTime.saturday ? 1 : 0;
    sum[i] += v;
    n[i]++;
    days[i].add(DateTime(d.year, d.month, d.day).millisecondsSinceEpoch);
  }
  if (days[0].length < 2 || days[1].length < 2 || n[0] < 6 || n[1] < 6) return const [];
  final wd = sum[0] / n[0], we = sum[1] / n[1];
  final hi = math.max(wd, we), lo = math.min(wd, we);
  if (hi - lo < 2 || hi < lo * 1.5) return const [];
  final hours = (n[0] + n[1]).toDouble();
  return [
    Pattern(
        key: '$k.weekend',
        group: group,
        text: '$label is about ${_f(wd)} % on weekdays and ${_f(we)} % at weekends (over ${_h(hours)})',
        value: we - wd,
        unit: '%',
        hours: hours),
  ];
}

/// When a device is usually on, from the hours it wrote a summary for
/// (a device writes nothing while off or asleep): "Usually on from 08:00 to
/// 23:00", or "On around the clock". Needs a week of hourly lines; an hour
/// counts as usual when the device was on in it on at least 60 % of days.
List<Pattern> _onHours(List<Map<String, Object?>> hourly) {
  if (hourly.length < 2) return const [];
  final first = (hourly.first['t']! as num).toInt(), last = (hourly.last['t']! as num).toInt();
  final span = (last - first) / 86400;
  if (span < 7) return const [];
  final seen = List<Set<int>>.generate(24, (_) => <int>{});
  for (final l in hourly) {
    final d = DateTime.fromMillisecondsSinceEpoch((l['t']! as num).toInt() * 1000);
    seen[d.hour].add(DateTime(d.year, d.month, d.day).millisecondsSinceEpoch);
  }
  final days = span.ceil();
  final on = [for (var h = 0; h < 24; h++) seen[h].length / days >= 0.6];
  final count = on.where((x) => x).length;
  final hours = hourly.length.toDouble();
  final zone = DateTime.now().timeZoneOffset == Duration.zero ? ' (UTC)' : '';
  if (count == 24) {
    return [Pattern(key: 'on.hours', group: 'Power', text: 'On around the clock (over ${_h(span * 24)})', value: 24, unit: 'h/day', hours: hours)];
  }
  if (count == 0) {
    return [Pattern(key: 'on.hours', group: 'Power', text: 'On now and then, at no usual time (over ${_h(span * 24)})', value: 0, unit: 'h/day', hours: hours)];
  }
  // The longest run of usual hours, wrapping past midnight.
  var bestStart = 0, bestLen = 0;
  for (var s = 0; s < 24; s++) {
    if (!on[s] || on[(s + 23) % 24]) continue;
    var len = 0;
    while (len < 24 && on[(s + len) % 24]) {
      len++;
    }
    if (len > bestLen) (bestStart, bestLen) = (s, len);
  }
  String hh(int h) => '${(h % 24).toString().padLeft(2, '0')}:00';
  final also = count > bestLen ? ', and some other hours' : '';
  return [
    Pattern(
        key: 'on.hours',
        group: 'Power',
        text: 'Usually on from ${hh(bestStart)} to ${hh(bestStart + bestLen)}$zone$also (over ${_h(span * 24)})',
        value: count.toDouble(),
        unit: 'h/day',
        hours: hours),
  ];
}

/// The usual level (median of hourly averages) and the highest seen.
List<Pattern> _usual(List<Map<String, Object?>> hourly, String k, String group, String label, {String unit = '%'}) {
  final avgs = hourly.map((l) => _avg(l, k)).whereType<double>().toList()..sort();
  if (avgs.length < 3) return const [];
  final peak = hourly.map((l) => _max(l, k)).whereType<double>().fold<double>(-1e9, math.max);
  final usual = avgs[avgs.length ~/ 2];
  final hours = avgs.length.toDouble();
  final sp = unit == '%' ? ' %' : ' $unit';
  return [Pattern(key: '$k.usual', group: group, text: '$label is usually ${_f(usual)}$sp, highest ${_f(peak)}$sp (over ${_h(hours)})', value: usual, unit: unit, hours: hours)];
}

/// Data used per day, from the hourly average rates.
List<Pattern> _traffic(List<Map<String, Object?>> hourly) {
  var rx = 0.0, tx = 0.0, hours = 0;
  for (final l in hourly) {
    final r = _avg(l, 'rx'), t = _avg(l, 'tx');
    if (r == null || t == null) continue;
    rx += r * 3600;
    tx += t * 3600;
    hours++;
  }
  if (hours < 6) return const [];
  String size(double bytesPerDay) => bytesPerDay >= 1e9
      ? '${_f(bytesPerDay / 1e9)} GB'
      : bytesPerDay >= 1e6
          ? '${_f(bytesPerDay / 1e6)} MB'
          : '${_f(bytesPerDay / 1e3)} KB';
  final perDay = 24 / hours;
  return [
    Pattern(
        key: 'net.perDay',
        group: 'Network',
        text: 'Downloads about ${size(rx * perDay)} and uploads ${size(tx * perDay)} a day (over ${_h(hours.toDouble())})',
        value: (rx + tx) * perDay,
        unit: 'B/day',
        hours: hours.toDouble()),
  ];
}

/// How often it reached each other device (Tailscale), from hourly lines.
List<Pattern> _reach(List<Map<String, Object?>> hourly, Map<String, String> names, Map<String, Set<int>>? upHours) {
  final sum = <String, double>{}, n = <String, int>{};
  for (final l in hourly) {
    for (final e in l.entries) {
      if (!e.key.startsWith('p.')) continue;
      final v = _avg(l, e.key);
      if (v == null) continue;
      final id = e.key.substring(2);
      final up = upHours?[id];
      if (upHours != null && (up == null || !up.contains((l['t']! as num).toInt()))) continue;
      sum[id] = (sum[id] ?? 0) + v;
      n[id] = (n[id] ?? 0) + 1;
    }
  }
  final always = <String>[];
  final out = <Pattern>[];
  for (final id in sum.keys) {
    final hours = n[id]!.toDouble();
    if (hours < 6) continue;
    final pct = 100 * sum[id]! / hours;
    final name = names[id] ?? id;
    if (pct >= 99) {
      always.add(name);
    } else {
      out.add(Pattern(
          key: 'reach.$id',
          group: 'Connections',
          text: pct < 1 ? 'Never reached $name (over ${_h(hours)})' : 'Reached $name ${_f(pct)} % of the time (over ${_h(hours)})',
          value: pct,
          unit: '%',
          hours: hours));
    }
  }
  if (always.isNotEmpty) {
    always.sort();
    final hours = n.values.fold<int>(0, math.max).toDouble();
    out.insert(0, Pattern(key: 'reach.always', group: 'Connections', text: 'Always reached ${always.join(', ')}', value: 100, unit: '%', hours: hours));
  }
  return out;
}
