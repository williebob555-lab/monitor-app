import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/home_glance.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/up_close.dart';
import 'package:monitor_lite/src/theme.dart';

Report _thing(String id, List<Reading> readings, {String type = 'ups'}) =>
    Report(id: id, name: id, kind: 'thing', time: DateTime.now(), node: NodeDecl(id: id, type: type, parent: 'alpha'), readings: readings);

void main() {
  test('a UPS up close shows power, charge, runtime (estimated) and load; unknowns are left out', () {
    final r = _thing('ups', [
      Reading(key: 'ups.status', value: 'battery', src: 'measured'),
      Reading(key: 'ups.charge', value: 64.0, src: 'measured'),
      Reading(key: 'ups.runtime', value: 22.0, src: 'estimated'),
      Reading(key: 'ups.load', value: null, src: 'unknown', note: 'not reported'),
    ]);
    final out = readoutsOf(r, const {});
    expect([for (final x in out) x.label], ['POWER', 'CHARGE', 'RUNTIME']);
    expect(out[0].value, 'BATTERY');
    expect(out[0].level, Level.warn);
    expect(out[2].estimated, isTrue);
  });

  test('a container up close: state with health, CPU, memory, and whether its page answers', () {
    final r = _thing('ctr-a-pihole', type: 'container', [
      Reading(key: 'ct.state', value: 'running'),
      Reading(key: 'ct.health', value: 'unhealthy', level: 'fault'),
      Reading(key: 'ct.cpu', value: 0.3),
      Reading(key: 'ct.mem', value: 19.6),
      Reading(key: 'ct.http', value: 404),
    ]);
    final out = {for (final x in readoutsOf(r, const {})) x.label: x};
    expect(out['STATE']!.value, 'RUNNING · UNHEALTHY');
    expect(out['STATE']!.level, Level.fault);
    expect(out['MEMORY']!.value, '20 MB');
    expect(out['PAGE']!.value, 'HTTP 404');
  });

  test("a container's loopback page opens at its computer's tailnet address, never at this device's loopback", () {
    Report c(String url) => _thing('ctr-a-filebrowser', type: 'container', [Reading(key: 'ct.url', value: url)]);
    expect(openableAt(c('http://127.0.0.1:8080'), hostIp: '100.101.108.97').toString(), 'http://100.101.108.97:8080');
    expect(openableAt(c('http://127.0.0.1:8080')), isNull);
    expect(openableAt(c('http://files.lan:8080')).toString(), 'http://files.lan:8080');
  });

  test('a tap on a poster lands on the crate drawn there', () {
    final ids = ['ctr-a-caddy', 'ctr-a-files', 'ctr-a-pihole'];
    final live = RoomLive(level: (_) => Level.ok, value: (_, _) => null, name: (_) => null, services: (h) => h == 'alpha' ? ids : const []);
    final poster = RoomObject(id: 'p', kind: 'poster', name: 'Alpha', a: 0, b: 0, w: 600, d: 20, h: 900, observes: 'alpha');
    final (:top, :rh, :rows, :more) = posterRows(600, 900, ids.length);
    expect(rows, 3);
    expect(more, 0);
    for (var i = 0; i < 3; i++) {
      expect(crateAt(live, poster, 600, 900, 300, top + (i + 0.5) * rh), ids[i]);
    }
    // The header and past the last row are not crates.
    expect(crateAt(live, poster, 600, 900, 300, top - 5), isNull);
    expect(crateAt(live, poster, 600, 900, 300, top + 3.5 * rh), isNull);
  });

  testWidgets('over the room, the glance shows only what needs attention', (tester) async {
    final now = DateTime.now();
    Map<String, Thing> ups(String status) => {
          'ups': Thing(
              Report(id: 'ups', name: 'UPS', kind: 'thing', time: now, node: NodeDecl(id: 'ups', type: 'ups', parent: 'alpha'), readings: [
                Reading(key: 'ups.status', value: status, src: 'measured'),
                Reading(key: 'ups.charge', value: 90.0, src: 'measured'),
              ]),
              'alpha'),
        };
    Future<void> show(String status) => tester.pumpWidget(MaterialApp(
        theme: buildTheme(), home: Scaffold(body: HomeGlance(ups(status), onlyTrouble: true, onOpen: (_) {}, now: now))));
    await show('mains');
    expect(find.text('On mains'), findsNothing);
    await show('battery');
    expect(find.text('On battery'), findsOneWidget);
  });

  test("a device's network up close: router, DNS, internet, tailnet; a router that ignores checks while the internet works is quiet, not a problem", () {
    Report dev(List<Reading> rs) => Report(id: 'pixel', name: 'pixel', kind: 'android', time: DateTime.now(), readings: rs);
    final ok = {
      for (final x in networkOf(dev([
        Reading(key: 'net.gateway', value: 'no answer', note: '10.172.0.1 ignores the check; the internet works through it'),
        Reading(key: 'net.dns', value: 'answers'),
        Reading(key: 'net.internet', value: 'reachable'),
        Reading(key: 'ts.state', value: 'Running'),
      ])))
        x.label: x
    };
    expect(ok['ROUTER']!.value, 'QUIET');
    expect(ok['ROUTER']!.level, Level.ok);
    expect(ok['TAILNET']!.value, 'RUNNING');
    final down = {
      for (final x in networkOf(dev([
        Reading(key: 'net.gateway', value: 'no answer', level: 'warn'),
        Reading(key: 'net.dns', value: 'no answer', level: 'warn'),
        Reading(key: 'net.internet', value: 'no', level: 'warn'),
      ])))
        x.label: x
    };
    expect(down['ROUTER']!.value, 'NO ANSWER');
    expect(down['INTERNET']!.value, 'DOWN');
    expect(down['DNS']!.level, Level.warn);
    expect(networkOf(dev(const [])), isEmpty);
  });

  test('the logbook up close leads with when a device is on and how busy it gets', () {
    final f = PatternsFile(DateTime.now(), const [
      Pattern(key: 'mem.usual', group: 'Memory', text: 'Memory is usually 12 %', hours: 300),
      Pattern(key: 'net.perDay', group: 'Network', text: 'Downloads 1 GB a day', hours: 300),
      Pattern(key: 'cpu.busiest', group: 'Processor', text: 'CPU is busiest in the afternoon', hours: 300),
      Pattern(key: 'on.hours', group: 'Power', text: 'On around the clock', hours: 300),
    ]);
    expect(logbookOf(f), ['On around the clock', 'CPU is busiest in the afternoon', 'Downloads 1 GB a day']);
    expect(logbookOf(null), isEmpty);
  });

  test("a computer's drives up close: health and temperature per drive, wear on SSDs; failing is red, asleep and stale are grey", () {
    final ok = _thing('disk-nvme-1', type: 'disk', [
      Reading(key: 'disk.health', value: 'passed', src: 'measured'),
      Reading(key: 'disk.temp', value: 38.0, src: 'measured'),
      Reading(key: 'disk.wear', value: 3, src: 'measured'),
    ]);
    final bad = _thing('disk-hdd-2', type: 'disk', [
      Reading(key: 'disk.health', value: 'FAILING', level: 'fault', src: 'measured'),
      Reading(key: 'disk.temp', value: 44.0, src: 'measured'),
    ]);
    final hot = _thing('disk-hdd-3', type: 'disk', [
      Reading(key: 'disk.health', value: 'passed', src: 'measured'),
      Reading(key: 'disk.temp', value: 61.0, level: 'warn', src: 'measured'),
    ]);
    final asleep = _thing('disk-hdd-4', type: 'disk', [Reading(key: 'disk.health', value: 'asleep', src: 'measured')]);
    final stale = _thing('disk-hdd-5', type: 'disk', [Reading(key: 'disk.health', value: null, src: 'unknown', note: 'last export 90 min ago')]);
    final out = {for (final x in drivesOf([ok, bad, hot, asleep, stale])) x.label: x};
    expect(out['DISK-NVME-1']!.value, 'PASSED 38°C WEAR 3%');
    expect(out['DISK-NVME-1']!.level, Level.ok);
    expect(out['DISK-HDD-2']!.level, Level.fault);
    expect(out['DISK-HDD-3']!.level, Level.warn);
    expect(out['DISK-HDD-4']!.value, 'ASLEEP');
    expect(out['DISK-HDD-5']!.value, 'NO DATA');
    expect(out['DISK-HDD-5']!.level, Level.inactive);
    // Only this computer's drives.
    final things = [Thing(ok, 'alpha'), Thing(bad, 'beta'), Thing(_thing('ups', const []), 'alpha')];
    expect(disksOf(things, 'alpha').map((r) => r.id), ['disk-nvme-1']);
  });

  test('how often a device reports: what it says, LIVE while watched, and the real rate when it is much slower', () {
    Report at(int s, {int next = 300, List<String> watch = const []}) => Report.tryParse({
          'v': 1, 'id': 'tab', 'name': 'tab', 'kind': 'android', 't': 1797000000 + s, 'next': next, if (watch.isNotEmpty) 'watch': watch,
        })!;
    expect(rateOf(at(0)).single.value, 'EVERY 5 MIN');
    expect(rateOf(at(0, next: 10, watch: ['Wilsons-Laptop'])).single.value, 'EVERY 10 S · LIVE');
    // The tablet on 2026-12-11: said 5 minutes, came every ~9.
    final slow = [at(0), at(534), at(1069), at(1604)];
    expect(rateOf(slow.last, recent: slow).single.value, 'EVERY 5 MIN (REALLY 9 MIN)');
    expect(rateOf(slow.last, recent: slow).single.level, Level.warn);
    // A little late is normal.
    final ok = [at(0), at(320), at(650)];
    expect(rateOf(ok.last, recent: ok).single.level, Level.ok);
  });

  test('a container up close adds answer time, restarts and usual memory; a poster sums its containers', () {
    final pihole = _thing('ctr-a-pihole', type: 'container', [
      Reading(key: 'ct.state', value: 'running'),
      Reading(key: 'ct.health', value: 'healthy'),
      Reading(key: 'ct.cpu', value: 0.3),
      Reading(key: 'ct.mem', value: 23.2),
      Reading(key: 'ct.httpMs', value: 1),
    ]);
    final learned = PatternsFile(DateTime.now(), const [
      Pattern(key: 'ct.mem.usual', group: 'Container', text: 'Memory is usually 22 MB', value: 21.7, unit: 'MB', hours: 342),
      Pattern(key: 'ct.restarts', group: 'Container', text: 'Not restarted in 7 days', value: 0, unit: '/day', hours: 168),
    ]);
    final x = {for (final r in containerExtrasOf(pihole, learned)) r.label: r};
    expect(x['ANSWERS IN']!.value, '1 MS');
    expect(x['RESTARTS']!.value, 'NONE IN 7 D');
    expect(x['USUALLY']!.value, '22 MB');
    final flappy = PatternsFile(DateTime.now(), const [Pattern(key: 'ct.restarts', group: 'Container', text: '', value: 3, hours: 168)]);
    expect(containerExtrasOf(pihole, flappy).singleWhere((r) => r.label == 'RESTARTS').value, '3 A DAY');
    expect(containerExtrasOf(pihole, flappy).singleWhere((r) => r.label == 'RESTARTS').level, Level.warn);

    final sick = _thing('ctr-a-files', type: 'container', [
      Reading(key: 'ct.state', value: 'running'),
      Reading(key: 'ct.health', value: 'unhealthy'),
      Reading(key: 'ct.cpu', value: 1.2),
      Reading(key: 'ct.mem', value: 40.0),
    ]);
    final stopped = _thing('ctr-a-caddy', type: 'container', [Reading(key: 'ct.state', value: 'exited')]);
    final p = {for (final r in posterSummaryOf([pihole, sick, stopped])) r.label: r};
    expect(p['RUNNING']!.value, '2 OF 3');
    expect(p['RUNNING']!.level, Level.fault);
    expect(p['UNHEALTHY']!.value, '1');
    expect(p['CPU']!.value, '1.5%');
    expect(p['MEMORY']!.value, '63 MB');
    expect(containersOf([Thing(pihole, 'a'), Thing(sick, 'b')], 'a').single.id, 'ctr-a-pihole');
  });
}
