import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  test('a crate says what Docker says: state, health, uptime, CPU, memory', () {
    final c = crateOf(name: 'pihole', state: 'running', status: 'Up 9 hours (healthy)', health: 'healthy', cpu: 0.6, mem: 19.0, http: 404);
    expect(c.state, CrateState.running);
    expect(c.uptime, '9 h');
    expect(c.cpu, 0.6);
    expect(c.memMb, 19);
    // A 404 is still an answer.
    expect(c.pageDown, isFalse);
    expect(c.needsLook, isFalse);
    final d = crateOf(name: 'x', image: 'ghcr.io/gethomepage/homepage:v1.2@sha256:abc', url: 'http://127.0.0.1:8081');
    expect(d.image, 'gethomepage/homepage');
    expect(d.port, 8081);
    expect(imageName('pihole/pihole@sha256:66c7'), 'pihole/pihole');
    expect(imageName('localhost:5000/app:1'), 'app');
  });

  test('unhealthy, stopped, a page that does not answer, many restarts', () {
    expect(crateOf(name: 'x', state: 'running', health: 'unhealthy').state, CrateState.unhealthy);
    expect(crateOf(name: 'x', state: 'running', health: 'starting').state, CrateState.starting);
    final stopped = crateOf(name: 'x', state: 'exited', status: 'Exited (1) 2 days ago');
    expect(stopped.state, CrateState.stopped);
    expect(stopped.uptime, '2 d');
    expect(stopped.needsLook, isTrue);
    expect(crateOf(name: 'x', state: 'running', http: 'no answer').pageDown, isTrue);
    final flapping = crateOf(name: 'x', state: 'running', restartsPerDay: 4 / 7);
    expect(flapping.restarts, 4);
    expect(flapping.needsLook, isTrue);
  });

  test('stale is not down: it keeps what it was last seen as, and how long ago', () {
    final c = crateOf(name: 'pihole', state: 'running', health: 'healthy', staleFor: const Duration(days: 2));
    expect(c.state, CrateState.stale);
    expect(c.was, CrateState.running);
    expect(shortAge(c.staleFor!), '2 d');
    expect(c.needsLook, isFalse);
  });

  test('uptime from the ways Docker words it', () {
    expect(upFor('Up About an hour'), '1 h');
    expect(upFor('Up Less than a second'), '1 s');
    expect(upFor('Up 3 days (unhealthy)'), '3 d');
    expect(upFor('Up 45 minutes'), '45 min');
    expect(upFor('Created'), isNull);
  });
}
