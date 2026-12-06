/// What a container poster says about each container: one "crate" per
/// container, from the readings in its `now.json` (FORMAT.md "Containers")
/// and its `patterns.json`. Pure data, so the poster drawing and its tests
/// agree on what each crate means.
library;

enum CrateState {
  /// Running, and healthy or with no health check.
  running,

  /// Running, but its health check is still starting.
  starting,

  /// Running, and its health check fails.
  unhealthy,

  /// Not running (exited, created, dead, paused).
  stopped,

  /// Nothing new from its computer for a while: what it last said, faded.
  stale,
}

class Crate {
  Crate({required this.name, required this.state, this.was, this.staleFor, this.cpu, this.memMb, this.uptime, this.restarts, this.pageDown = false, this.image, this.port});
  final String name;
  final CrateState state;

  /// For a stale crate: the state it was last seen in.
  final CrateState? was;
  final Duration? staleFor;

  /// CPU in % of one core, and memory in MB, as last measured.
  final double? cpu, memMb;

  /// How long it has been up ("9 h"), or for a stopped one how long ago
  /// it stopped; from Docker's own status line.
  final String? uptime;

  /// Times it started in the last 7 days (its restarts pattern).
  final int? restarts;

  /// It publishes a page, and the page did not answer.
  final bool pageDown;

  /// Its image without registry, digest or tag ("pihole/pihole"), and
  /// the port its page is on.
  final String? image;
  final int? port;

  bool get needsLook => state == CrateState.unhealthy || state == CrateState.stopped || pageDown || (restarts ?? 0) >= 3;
}

/// A crate from a container's readings. [staleFor] is how long ago its
/// computer last wrote about it, when that is too long ago to trust;
/// [restartsPerDay] is the `ct.restarts` pattern's value.
Crate crateOf({
  required String name,
  Object? state,
  Object? status,
  Object? health,
  Object? cpu,
  Object? mem,
  Object? http,
  Object? image,
  Object? url,
  Duration? staleFor,
  double? restartsPerDay,
}) {
  final s = state is String ? state.toLowerCase() : '';
  final h = health is String ? health.toLowerCase() : '';
  final live = s == 'running'
      ? switch (h) {
          'unhealthy' => CrateState.unhealthy,
          'starting' => CrateState.starting,
          _ => CrateState.running,
        }
      : CrateState.stopped;
  return Crate(
    name: name,
    state: staleFor != null ? CrateState.stale : live,
    was: staleFor != null ? live : null,
    staleFor: staleFor,
    cpu: cpu is num ? cpu.toDouble() : null,
    memMb: mem is num ? mem.toDouble() : null,
    uptime: status is String ? upFor(status) : null,
    restarts: restartsPerDay == null ? null : (restartsPerDay * 7).round(),
    // Any HTTP status means the page answered; "no answer" means it didn't.
    pageDown: http is String && http.isNotEmpty,
    image: image is String ? imageName(image) : null,
    port: url is String ? Uri.tryParse(url)?.port : null,
  );
}

/// "pihole/pihole" from "docker.io/pihole/pihole:latest@sha256:...".
String imageName(String image) {
  var s = image.split('@').first;
  final slash = s.lastIndexOf('/');
  final colon = s.lastIndexOf(':');
  if (colon > slash) s = s.substring(0, colon);
  final parts = s.split('/');
  if (parts.length > 1 && (parts.first.contains('.') || parts.first.contains(':'))) parts.removeAt(0);
  return parts.join('/');
}

/// "9 h" from Docker's "Up 9 hours (healthy)", "2 d" from "Exited (0) 2
/// days ago"; null when the line says no time.
String? upFor(String status) {
  final l = status.toLowerCase();
  if (l.contains('less than a second')) return '1 s';
  if (l.contains('about a minute')) return '1 min';
  if (l.contains('about an hour')) return '1 h';
  final m = RegExp(r'(\d+)\s*(second|minute|hour|day|week|month|year)s?').firstMatch(l);
  if (m == null) return null;
  final unit = switch (m.group(2)) {
    'second' => 's',
    'minute' => 'min',
    'hour' => 'h',
    'day' => 'd',
    'week' => 'wk',
    'month' => 'mo',
    _ => 'yr',
  };
  return '${m.group(1)} $unit';
}

/// "2 d" for a duration, the way crates show ages.
String shortAge(Duration d) => d.inMinutes < 1
    ? '${d.inSeconds} s'
    : d.inHours < 1
        ? '${d.inMinutes} min'
        : d.inHours < 48
            ? '${d.inHours} h'
            : '${d.inDays} d';
