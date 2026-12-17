import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late String root;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('ruleeval');
    root = '${dir.path}/Monitor';
    Directory('$root/devices').createSync(recursive: true);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  final t0 = DateTime.utc(2026, 11, 27, 14);
  Report rep(String id, String kind, DateTime t, {String app = '2.6.9', String? machine, Map<String, Object?> extra = const {}}) => Report.tryParse({
        'v': 2, 'id': id, 'name': id, 'kind': kind, 't': t.millisecondsSinceEpoch ~/ 1000, 'app': app, 'next': 60,
        if (machine != null) 'machine': machine, ...extra,
      })!;
  Rule rule(Map<String, Object?> j) => Rule.parse({'id': 'r', 'then': [{'type': 'notify'}, {'type': 'annotate'}], ...j}).$1!;
  RuleSet set(Rule r) => RuleSet([r], {});

  test('compound rule validates, round trips and fires once after the entire group holds', () {
    final cpu={'type':'value','path':'cpu.pct','op':'>','value':80};
    final battery={'type':'value','path':'battery.charging','op':'==','value':true};
    final expr={'type':'and','children':[cpu,{'type':'not','children':[battery]}]};
    final r=rule({'when':{'type':'logic','for':60,'expr':expr}});
    RuleSet.save(root,r);
    final rules=RuleSet.load(root);
    expect(rules.rules.single.when,r.when);
    expect(logicProblem({'type':'and','children':[]}),isNotNull);
    expect(logicProblem({'type':'not','children':[cpu,cpu]}),isNotNull);
    expect(logicProblem({'type':'or','children':List.filled(64,cpu)}),isNotNull);
    final engine=RuleEngine('${dir.path}/logic.json');
    List<Firing> tick(int minute,bool? charging){
      final now=t0.add(Duration(minutes:minute));
      final s=rep('a','windows',now,extra:{'cpu':{'pct':92},if(charging!=null)'battery':{'charging':charging}});
      expect(matchLogic(s,{'type':'or','children':[cpu,battery]}),true);
      return engine.evaluate(root:root,me:'a',rules:rules,reports:{'a':s},now:now);
    }
    for(var i=0;i<7;i++){expect(tick(i,true),isEmpty);}
    expect(tick(7,false),isEmpty);
    expect(tick(8,null),isEmpty);
    expect(tick(9,false),isEmpty);
    expect(tick(10,false).single.did,['notify','annotate']);
    expect(tick(11,false),isEmpty);
    expect(firedLines(root,'r').single['why'],contains('AND NOT'));
  });

  test('the evaluator is the lowest fresh computer on a new enough version', () {
    final now = t0;
    expect(ruleEvaluator({
      'b': rep('b', 'linux', now),
      'a': rep('a', 'windows', now, app: '2.6.8'),
      'c': rep('c', 'linux', now.subtract(const Duration(hours: 1))),
      '0': rep('0', 'android', now),
    }, now), 'b');
  });

  test('"laptop offline 10 min" fires exactly once, with the reason, across two evaluators', () {
    final r = rule({'id': 'laptop-offline', 'name': 'Laptop offline', 'when': {'type': 'offline', 'for': 600}, 'scope': {'devices': ['laptop']}});
    final a = RuleEngine('${dir.path}/a.json'), b = RuleEngine('${dir.path}/b.json');
    final fired = <Firing>[];
    final laptopLast = t0;
    // Both have been running (watching) since before the laptop went quiet.
    for (var m = -15; m <= 0; m++) {
      final now = t0.add(Duration(minutes: m));
      final reports = {'laptop': rep('laptop', 'windows', now), 'a': rep('a', 'linux', now), 'b': rep('b', 'linux', now)};
      a.evaluate(root: root, me: 'a', rules: set(r), reports: reports, now: now);
      b.evaluate(root: root, me: 'b', rules: set(r), reports: reports, now: now);
    }
    for (var m = 1; m <= 40; m++) {
      final now = t0.add(Duration(minutes: m));
      final reports = {'laptop': rep('laptop', 'windows', laptopLast), 'a': rep('a', 'linux', now), 'b': rep('b', 'linux', now)};
      fired.addAll(a.evaluate(root: root, me: 'a', rules: set(r), reports: reports, now: now));
      fired.addAll(b.evaluate(root: root, me: 'b', rules: set(r), reports: reports, now: now));
    }
    expect(fired, hasLength(1));
    expect(fired.single.why, 'laptop: no report for 10 min (last 14:00Z)');
    expect(fired.single.time, t0.add(const Duration(minutes: 10)));
    final lines = firedLines(root, 'laptop-offline');
    expect(lines.single['by'], 'a');
    expect(lines.single['did'], ['notify', 'annotate']);
    expect(readEvents(root, t0, t0.add(const Duration(hours: 1))).single.type, 'rule.fired');

    // Evaluator a goes away mid-episode; b takes over and does not repeat it.
    final now = t0.add(const Duration(minutes: 50));
    final reports = {'laptop': rep('laptop', 'windows', laptopLast), 'b': rep('b', 'linux', now)};
    expect(RuleEngine('${dir.path}/fresh.json').evaluate(root: root, me: 'b', rules: set(r), reports: reports, now: now), isEmpty);
  });

  test('a computer back from 42 h asleep does not call the others offline from its old copies', () {
    final r = rule({'id': 'alpha-offline', 'when': {'type': 'offline', 'for': 1800}, 'scope': {'devices': ['alpha']}});
    final e = RuleEngine('${dir.path}/laptop.json');
    // The laptop runs normally, then sleeps.
    for (var m = 0; m <= 30; m++) {
      final now = t0.add(Duration(minutes: m));
      e.evaluate(root: root, me: 'laptop', rules: set(r), reports: {'laptop': rep('laptop', 'windows', now), 'alpha': rep('alpha', 'linux', now), 'phone': rep('phone', 'android', now)}, now: now);
    }
    final slept = t0.add(const Duration(minutes: 30));
    final woke = slept.add(const Duration(hours: 42));
    final fired = <Firing>[];
    // On waking, its copies of the others are 42 h old until Syncthing catches up a few minutes later.
    for (var m = 0; m <= 60; m++) {
      final now = woke.add(Duration(minutes: m));
      final synced = m >= 3;
      fired.addAll(e.evaluate(root: root, me: 'laptop', rules: set(r), now: now, reports: {
        'laptop': rep('laptop', 'windows', now),
        'alpha': rep('alpha', 'linux', synced ? now : slept),
        'phone': rep('phone', 'android', synced ? now : slept),
      }));
    }
    expect(fired, isEmpty);
    expect(firedLines(root, 'alpha-offline'), isEmpty);

    // A restart of the agent (state kept, short gap) does not reset the watch:
    // alpha really stopping is still reported 30 min after it went quiet.
    final quiet = woke.add(const Duration(minutes: 60));
    final e2 = RuleEngine('${dir.path}/laptop.json');
    for (var m = 1; m <= 35; m++) {
      final now = quiet.add(Duration(minutes: m));
      fired.addAll(e2.evaluate(root: root, me: 'laptop', rules: set(r), now: now, reports: {
        'laptop': rep('laptop', 'windows', now), 'alpha': rep('alpha', 'linux', quiet), 'phone': rep('phone', 'android', now)}));
    }
    expect(fired, hasLength(1));
    expect(fired.single.time, quiet.add(const Duration(minutes: 30)));
  });

  test('a computer that hears from nobody does not call everyone offline', () {
    final r = rule({'id': 'any-offline', 'when': {'type': 'offline', 'for': 600}});
    final e = RuleEngine('${dir.path}/cut.json');
    final fired = <Firing>[];
    for (var m = 0; m <= 60; m++) {
      final now = t0.add(Duration(minutes: m));
      fired.addAll(e.evaluate(root: root, me: 'laptop', rules: set(r), now: now, reports: {
        'laptop': rep('laptop', 'windows', now), 'alpha': rep('alpha', 'linux', t0), 'beta': rep('beta', 'linux', t0)}));
    }
    expect(fired, isEmpty);
  });

  test('offline does not fire while the dual-boot twin is up', () {
    final r = rule({'when': {'type': 'offline'}});
    final e = RuleEngine('${dir.path}/s.json');
    for (var m = 0; m <= 20; m++) {
      final now = t0.add(Duration(minutes: m));
      final reports = {'desk': rep('desk', 'linux', t0, machine: 'pc'), 'alpha': rep('alpha', 'linux', now, machine: 'pc')};
      expect(e.evaluate(root: root, me: 'alpha', rules: set(r), reports: reports, now: now), isEmpty);
    }
  });

  test('value with "for" fires once per episode; a computer judges itself', () {
    final r = rule({'when': {'type': 'value', 'path': 'readings.ups.charge', 'op': '<', 'value': 50, 'for': 120}, 'cooldown': 0});
    final e = RuleEngine('${dir.path}/v.json');
    final out = <Firing>[];
    for (var m = 0; m < 12; m++) {
      final now = t0.add(Duration(minutes: m));
      final charge = m < 2 || (m >= 6 && m < 8) ? 100 : 40; // two episodes
      final self = rep('pc', 'linux', now, extra: {'readings': [{'key': 'ups.charge', 'value': charge}]});
      out.addAll(e.evaluate(root: root, me: 'pc', rules: set(r), reports: {'pc': self}, now: now));
    }
    expect(out.map((f) => f.time.minute), [4, 10]);
    expect(out.first.why, 'pc: readings.ups.charge is 40 (< 50)');
  });

  test('cooldown keeps a second episode quiet; unknown values never fire', () {
    final r = rule({'when': {'type': 'value', 'path': 'battery.pct', 'op': '<', 'value': 20}, 'cooldown': 3600});
    final e = RuleEngine('${dir.path}/c.json');
    var n = 0;
    for (var m = 0; m < 10; m++) {
      final now = t0.add(Duration(minutes: m));
      final pct = m.isEven ? 10 : 90;
      n += e.evaluate(root: root, me: 'pc', rules: set(r), reports: {'pc': rep('pc', 'linux', now, extra: {'battery': {'pct': pct}})}, now: now).length;
    }
    expect(n, 1);
    expect(e.evaluate(root: root, me: 'pc', rules: set(rule({'id': 'u', 'when': {'type': 'value', 'path': 'nope', 'op': '!=', 'value': 1}})), reports: {'pc': rep('pc', 'linux', t0)}, now: t0), isEmpty);
  });

  test('events: a matching event fires; old ones and other devices\' do not', () {
    final r = rule({'when': {'type': 'event', 'event': 'container.*'}, 'cooldown': 0});
    final e = RuleEngine('${dir.path}/e.json');
    appendEvents('$root/devices/pc', [Event(t0.subtract(const Duration(hours: 1)), 'container.stopped', subject: 'ctr-old')]);
    final reports = {'pc': rep('pc', 'linux', t0), 'other': rep('other', 'linux', t0)};
    expect(e.evaluate(root: root, me: 'pc', rules: set(r), reports: reports, now: t0), isEmpty);
    final t1 = t0.add(const Duration(minutes: 1));
    appendEvents('$root/devices/pc', [Event(t1.subtract(const Duration(seconds: 5)), 'container.stopped', subject: 'ctr-web', name: 'web')]);
    appendEvents('$root/devices/other', [Event(t1.subtract(const Duration(seconds: 5)), 'container.stopped', subject: 'ctr-x')]);
    final f = e.evaluate(root: root, me: 'pc', rules: set(r), reports: reports, now: t1);
    expect(f.single.subject, 'ctr-web');
    expect(f.single.why, 'pc: container.stopped web');
  });

  test('a control action sends a normal request from the evaluator', () {
    final r = rule({'when': {'type': 'unusual'}, 'then': [{'type': 'control', 'host': 'pc', 'target': 'ups', 'key': 'ups.alarm', 'value': 'off'}]});
    final self = rep('pc', 'linux', t0, extra: {'readings': [{'key': 'unusual.cpu', 'value': 'CPU 70 %, usually 8 % at night'}]});
    final f = RuleEngine('${dir.path}/k.json').evaluate(root: root, me: 'pc', rules: set(r), reports: {'pc': self}, now: t0);
    expect(f.single.did.single, startsWith('control ups.alarm=off sent to pc'));
    expect(SyncFolder(root).requestsFor('pc', t0).single.key, 'ups.alarm');
  });

  test('disk.pct is worked out from used and total', () {
    final r = rep('pc', 'linux', t0, extra: {'disk': {'used': 95, 'total': 100}});
    expect(ruleValue(r, 'disk.pct'), 95.0);
    final f = RuleEngine('${dir.path}/d.json').evaluate(root: root, me: 'pc', rules: set(Rule.parse({...defaultRules[2], 'enabled': true, 'when': {'type': 'value', 'path': 'disk.pct', 'op': '>', 'value': 90}}).$1!), reports: {'pc': r}, now: t0);
    expect(f.single.why, 'pc: disk.pct is 95 (> 90)');
  });

  test('a rule quieted from the room still fires and is recorded, but notifies nobody until the quiet ends', () {
    final base = rule({'id': 'disk', 'name': 'Disk', 'when': {'type': 'value', 'path': 'disk.pct', 'op': '>', 'value': 90}, 'cooldown': 0});
    final quiet = base.copyWith(quietUntil: t0.add(const Duration(hours: 1)));
    // Saved and read back, the quiet survives the file.
    RuleSet.save(root, quiet);
    final loaded = RuleSet.load(root).rules.single;
    expect(loaded.quietUntil, t0.add(const Duration(hours: 1)));
    expect(loaded.copyWith(clearQuiet: true).quietUntil, isNull);
    final full = rep('a', 'linux', t0, extra: {'disk': {'used': 95, 'total': 100}});
    final fired = RuleEngine('${dir.path}/q.json').evaluate(root: root, me: 'a', rules: set(loaded), reports: {'a': full}, now: t0);
    expect(fired.single.notify, isNull);
    expect(fired.single.did.first, startsWith('quiet until'));
    // After the hour, the next episode notifies again.
    final later = t0.add(const Duration(hours: 2));
    final again = RuleEngine('${dir.path}/q2.json')
        .evaluate(root: root, me: 'a', rules: set(loaded), reports: {'a': rep('a', 'linux', later, extra: {'disk': {'used': 96, 'total': 100}})}, now: later);
    expect(again.single.notify, isNotNull);
  });

  test("a thing's readout lists only the rules that can be about it", () {
    final rules = RuleSet([
      for (final j in defaultRules) Rule.parse(j).$1!,
      rule({'id': 'only-beta', 'when': {'type': 'offline'}, 'scope': {'devices': ['beta']}}),
    ], {});
    final alpha = rep('alpha', 'linux', t0, extra: {'disk': {'used': 5, 'total': 10}, 'readings': [{'key': 'net.dns', 'value': 'answers'}]});
    expect(rulesFor(rules, alpha).map((r) => r.id), containsAll(['device-offline', 'disk-over-90', 'dns-failing']));
    expect(rulesFor(rules, alpha).map((r) => r.id), isNot(contains('only-beta')));
    expect(rulesFor(rules, alpha).map((r) => r.id), isNot(contains('container-unhealthy')));
    final ups = Report(id: 'ups', name: 'UPS', kind: 'thing', time: t0, node: NodeDecl(id: 'ups', type: 'ups', parent: 'alpha'),
        readings: [Reading(key: 'ups.charge', value: 100)]);
    expect(rulesFor(rules, ups).map((r) => r.id), ['ups-on-battery']);
    final ctr = Report(id: 'ctr-a-x', name: 'x', kind: 'thing', time: t0, node: NodeDecl(id: 'ctr-a-x', type: 'container', parent: 'alpha'));
    expect(rulesFor(rules, ctr).map((r) => r.id), ['container-unhealthy']);
  });
}
