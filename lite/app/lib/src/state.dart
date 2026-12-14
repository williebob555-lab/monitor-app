import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import 'gpu/gpu_room.dart';
import 'host.dart';
import 'planning_draft.dart';

/// Budget for the app itself while it is open.
/// Android counts the screen's graphics buffers in the app's memory, and a
/// Pixel 9 Pro XL screen alone takes about 50 MB of them (seen: 160-220 MB
/// with the app idle on Home), so phones get a higher line.
double get budgetAppRssMb => Platform.isAndroid ? 250.0 : 150.0;

/// Reads the shared folder while the app is visible. Nothing runs while the
/// app is in the background or the screen is off: the timer is cancelled.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState(this.host) : folder = SyncFolder(host.folder);

  final LocalHost host;
  final summaryRequests = <String, (String, DateTime)>{};
  SyncFolder folder;

  /// Work in progress for this app session.
  final projectDrafts = <String, List<ProjectDraft>>{};
  /// Reports shown (hidden ones removed).
  Map<String, Report> reports = {};

  /// Devices hidden on this device: id -> time hidden. Local only, never
  /// synced. A hidden device comes back by itself if it reports again.
  Map<String, DateTime> hidden = {};
  List<Report> hiddenReports = [];
  FolderHealth health = FolderHealth();

  /// Things attached to devices (UPS, audio interface), by thing id.
  Map<String, Thing> things = {};

  /// A device's or an attached thing's status, by id.
  DeviceStatus? statusOf(String id) {
    final d = assessment.devices.where((d) => d.report.id == id).firstOrNull;
    if (d != null) return d;
    final t = things[id];
    if (t == null) return null;
    // The device whose folder it is in: for a container, the Docker host.
    return thingStatus(t, hostName: reports[t.host]?.name);
  }

  /// The folder holding [id]'s files (and its history).
  String dirOf(String id) {
    final t = things[id];
    return t == null ? folder.deviceDir(id) : folder.thingDir(t.host, id);
  }

  /// Names of every device and thing, by id.
  Map<String, String> get names => {
        for (final r in reports.values) r.id: r.name,
        for (final t in things.values) t.id: t.report.name,
      };

  /// This device's name as the others see it (its collector's report).
  String get myName => reports[host.id]?.name ?? host.name;

  /// Changes this device asked other devices for, by request id. Loaded from
  /// its own requests folder, so they survive a restart of the app.
  Map<String, ControlRequest>? _asked;
  final Map<String, ControlResult> _answers = {};

  Map<String, ControlRequest> get asked =>
      _asked ??= {for (final r in folder.myRequests(host.id)) r.id: r};

  /// Asks the device that owns [target] (itself, or a thing's host) to set
  /// [key] to [value]. That device applies it on its next check and answers.
  void ask(String target, String key, String value) {
    final r = ControlRequest(
      id: ControlRequest.newId(),
      from: host.id,
      fromName: myName,
      host: things[target]?.host ?? target,
      target: target,
      key: key,
      value: value,
      time: DateTime.now().toUtc(),
    );
    folder.sendRequest(r);
    asked[r.id] = r;
    host.log('asked ${names[r.host] ?? r.host}: ${r.key}=${r.value} for ${names[target] ?? target}');
    // Our own collector checks for requests on each cycle: wake it now.
    if (r.host == host.id) host.nudge().then((_) => refresh(force: true));
    notifyListeners();
  }

  /// The newest request for [target]'s [key], and its answer once it came.
  (ControlRequest, ControlResult?)? lastAsk(String target, String key) {
    final r = asked.values.where((r) => r.target == target && r.key == key).fold<ControlRequest?>(
        null, (a, b) => a == null || b.time.isAfter(a.time) ? b : a);
    if (r == null) return null;
    return (r, answerFor(r));
  }

  ControlResult? answerFor(ControlRequest r) {
    final a = _answers[r.id] ?? folder.resultOf(r.host, r.id);
    if (a != null) _answers[r.id] = a;
    return a;
  }

  /// Picks up answers that arrived; true when one did.
  bool _collectAnswers() {
    var got = false;
    final now = DateTime.now().toUtc();
    for (final r in asked.values) {
      if (_answers.containsKey(r.id) || now.difference(r.time) > ControlRequest.maxAge * 2) continue;
      final a = folder.resultOf(r.host, r.id);
      if (a != null) {
        _answers[r.id] = a;
        got = true;
      }
    }
    return got;
  }

  /// Devices not running right now (not booted, old copy, long unseen).
  Set<String> get away => {for (final d in assessment.devices) if (d.level == Level.inactive) d.report.id};

  /// The things whose declared parent is [id], connected ones first.
  List<Thing> thingsOf(String id) => things.values.where((t) => t.report.node?.parent == id).toList()
    ..sort((a, b) => (a.report.connected == false ? 1 : 0) - (b.report.connected == false ? 1 : 0));
  Assessment assessment = assess(const {});
  Timer? _timer;
  String _sig = '';
  DateTime _lastNotify = DateTime(2000);
  DateTime? _lastBudgetLog;

  /// The last [liveWindow] of reports per device, as they arrived while the
  /// app was open: the live charts. Memory only, never written anywhere.
  final live = <String, List<Report>>{};
  static const liveWindow = Duration(minutes: 15);

  /// Home shows the device grid or the map.
  bool showMap = false;
  void setShowMap(bool v) {
    showMap = v;
    notifyListeners();
  }

  void _addLive(Map<String, Report> all, DateTime now) {
    for (final r in all.values) {
      final l = live.putIfAbsent(r.id, () => []);
      if (l.isEmpty || l.last.time.isBefore(r.time)) l.add(r);
      while (l.isNotEmpty && now.difference(l.first.time) > liveWindow) {
        l.removeAt(0);
      }
    }
  }

  UpdateInfo? update;
  String? latestUpdateVersion;
  String? updateMessage;
  bool checking = false;
  double? downloadProgress;
  DateTime? _lastUpdateCheck;

  File get _hiddenFile => File('${host.stateDir}${Platform.pathSeparator}hidden.json');

  void _loadHidden() {
    try {
      final j = jsonDecode(_hiddenFile.readAsStringSync()) as Map<String, Object?>;
      hidden = {
        for (final e in j.entries)
          if (e.value is num) e.key: DateTime.fromMillisecondsSinceEpoch((e.value! as num).toInt() * 1000, isUtc: true),
      };
    } catch (_) {}
  }

  void _saveHidden() {
    try {
      Directory(host.stateDir).createSync(recursive: true);
      _hiddenFile.writeAsStringSync(jsonEncode({for (final e in hidden.entries) e.key: e.value.millisecondsSinceEpoch ~/ 1000}));
    } catch (e) {
      host.log('could not save hidden list: $e');
    }
  }

  void hide(String id) {
    hidden[id] = DateTime.now().toUtc();
    _saveHidden();
    host.log('hid device $id');
    refresh(force: true);
  }

  void unhide(String id) {
    hidden.remove(id);
    _saveHidden();
    refresh(force: true);
  }

  int removeConflicts() {
    final n = folder.removeConflicts();
    host.log('removed $n Syncthing conflict copies');
    refresh(force: true);
    return n;
  }

  /// Android: devices this phone notifies about (kept by the collector).
  Set<String> notify = {};
  bool notificationsAllowed = false;

  Future<void> loadNotify() async {
    try {
      final (ids, allowed) = await host.notifyState();
      notify = ids;
      notificationsAllowed = allowed;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setNotify(String id, bool on) async {
    await host.setNotify(id, on);
    host.log('notifications for $id ${on ? 'on' : 'off'}');
    await loadNotify();
  }

  void start() {
    _loadHidden();
    loadNotify();
    WidgetsBinding.instance.addObserver(this);
    host.log('open ${host.kind} app ${host.version}, folder ${host.folder}');
    if (!_timing) SchedulerBinding.instance.addTimingsCallback(_frames);
    _timing = true;
    host.nudge().then((_) => refresh(force: true));
    _resume();
  }

  // ---- frame times, so lag shows in the device log ----

  /// Memory and GPU churn for the 5-minute line: the laptop's app grew to
  /// 2.7 GB on the GPU room (2026-12-12), so each line says how big it is
  /// and how many meshes and atlases were made in total.
  String get _memoryNote {
    final rss = ProcessInfo.currentRss / (1024 * 1024);
    return ', rss ${rss.toStringAsFixed(0)} MB, gpu meshes ${GpuRoomRenderer.meshBuilds} atlases ${GpuRoomRenderer.atlasUploads}';
  }

  bool _timing = false;
  int _frameCount = 0, _slowFrames = 0;
  Duration _worstBuild = Duration.zero, _worstRaster = Duration.zero, _worstTotal = Duration.zero;
  DateTime _framesSince = DateTime.now();

  /// Counts frames and the slow ones (over 33 ms, under 30 fps); every 5
  /// minutes with any slow frame it logs one line, so a laggy screen is in
  /// the log with where the time went (build = Dart/UI thread, raster =
  /// drawing). Wilson 2026-12-12: "laggy piece of garbage".
  void _frames(List<FrameTiming> timings) {
    for (final t in timings) {
      _frameCount++;
      final total = t.totalSpan;
      if (total > const Duration(milliseconds: 33)) _slowFrames++;
      if (total > _worstTotal) {
        _worstTotal = total;
        _worstBuild = t.buildDuration;
        _worstRaster = t.rasterDuration;
      }
    }
    final now = DateTime.now();
    final span = now.difference(_framesSince);
    if (span < const Duration(minutes: 5)) return;
    if (_slowFrames > 0) {
      host.log('frames: $_frameCount in ${span.inSeconds} s, $_slowFrames slow (>33 ms), worst ${_worstTotal.inMilliseconds} ms '
          '(build ${_worstBuild.inMilliseconds} ms, raster ${_worstRaster.inMilliseconds} ms)$_memoryNote');
    } else {
      final rss = ProcessInfo.currentRss / (1024 * 1024);
      if (rss > budgetAppRssMb) host.log('memory:${_memoryNote.substring(1)}');
    }
    _frameCount = _slowFrames = 0;
    _worstBuild = _worstRaster = _worstTotal = Duration.zero;
    _framesSince = now;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_timing) SchedulerBinding.instance.removeTimingsCallback(_frames);
    _timing = false;
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final s = state;
    if (s == AppLifecycleState.resumed) {
      loadNotify();
      host.nudge().then((_) => refresh(force: true));
      _resume();
    } else if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _timer?.cancel();
      _timer = null;
      folder.clearWatch(host.id);
      _lastWatch = null;
    }
  }

  DateTime? _lastWatch;

  /// While the app is on screen, every device collects at the live rate:
  /// this device's watch file tells them so (it expires by itself if the app
  /// is killed), and on Android this device collects itself every 10 s.
  void _live() {
    final now = DateTime.now().toUtc();
    if (_lastWatch == null || now.difference(_lastWatch!) >= const Duration(seconds: 30)) {
      folder.writeWatch(host.id, host.name, now);
      _lastWatch = now;
    }
    if (host.isAndroid) host.nudge(live: true).then((_) => refresh());
  }

  void _resume() {
    _timer?.cancel();
    _lastWatch = null;
    _live();
    refresh(force: true);
    _timer = Timer.periodic(const Duration(seconds: watchIntervalSeconds), (_) {
      _live();
      refresh();
    });
    if (_lastUpdateCheck == null || DateTime.now().difference(_lastUpdateCheck!) > const Duration(hours: 6)) {
      checkUpdate(quiet: true);
    }
  }

  Future<void> setFolder(String path) async {
    folder.clearWatch(host.id);
    _lastWatch = null;
    await host.setFolder(path);
    folder = SyncFolder(path);
    _asked = null;
    await host.nudge();
    refresh(force: true);
  }

  void refresh({bool force = false}) {
    Map<String, Report> all;
    try {
      all = folder.readReports();
    } catch (_) {
      all = {};
    }
    // Hidden stays hidden only while the device stays silent.
    final back = hidden.entries.where((e) => all[e.key] != null && all[e.key]!.time.isAfter(e.value)).map((e) => e.key).toList();
    if (back.isNotEmpty) {
      back.forEach(hidden.remove);
      _saveHidden();
    }
    _addLive(all, DateTime.now().toUtc());
    reports = {for (final e in all.entries) if (!hidden.containsKey(e.key)) e.key: e.value};
    hiddenReports = all.values.where((r) => hidden.containsKey(r.id)).toList()..sort((a, b) => a.name.compareTo(b.name));
    final now = DateTime.now().toUtc();
    try {
      things = folder.readThings();
    } catch (_) {
      things = {};
    }
    _addLive({for (final t in things.values) t.id: t.report}, now);
    final sig = [...reports.values.map((r) => r), ...things.values.map((t) => t.report)]
        .map((r) => '${r.id}:${r.seq}:${r.time.millisecondsSinceEpoch}')
        .join(',');
    // Redraw when data changed, or every 30 s so "x min ago" stays true.
    if (_collectAnswers()) force = true;
    if (!force && sig == _sig && now.difference(_lastNotify) < const Duration(seconds: 30)) return;
    _sig = sig;
    _lastNotify = now;
    assessment = assess(reports, myId: host.id, now: now);
    try {
      health = folder.health();
      health.topology.addAll(checkTopology(all, things));
    } catch (_) {}
    notifyListeners();
    _checkBudget();
  }

  void _checkBudget() {
    final now = DateTime.now();
    if (_lastBudgetLog != null && now.difference(_lastBudgetLog!) < const Duration(minutes: 30)) return;
    _lastBudgetLog = now;
    final rss = ProcessInfo.currentRss / (1024 * 1024);
    final line = 'app memory ${rss.toStringAsFixed(1)} MB, ${reports.length} devices';
    host.log(rss > budgetAppRssMb ? 'OVER BUDGET: $line > ${budgetAppRssMb.round()} MB' : line);
  }

  Future<void> checkUpdate({bool quiet = false}) async {
    if (checking) return;
    checking = true;
    if (!quiet) {
      updateMessage = 'Checking...';
      notifyListeners();
    }
    try {
      final offered = await checkForUpdate(
        host.kind,
        linuxPackage: host.kind == 'linux' ? host.linuxPackage : 'rpm',
        current: 'dev',
      );
      latestUpdateVersion = offered?.version;
      update = offered != null && compareVersions(offered.version, host.version) > 0
          ? offered
          : null;
      updateMessage = update == null ? 'No newer update offered for this device.' : null;
      _lastUpdateCheck = DateTime.now();
    } catch (e) {
      updateMessage = quiet ? null : 'Could not check for updates: $e';
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  Future<void> installUpdate() async {
    final u = update;
    if (u == null) return;
    try {
      downloadProgress = 0;
      notifyListeners();
      final f = await downloadUpdate(u, host.tempDir, progress: (p) {
        downloadProgress = p;
        notifyListeners();
      });
      downloadProgress = null;
      updateMessage = 'Downloaded and checked. Opening the installer...';
      notifyListeners();
      final r = await host.install(f);
      if (r == 'permission') {
        updateMessage = 'Android needs your OK first: switch on "Allow from this source" for Monitor App, come back, and tap Install again.';
        notifyListeners();
      }
    } catch (e) {
      downloadProgress = null;
      updateMessage = 'Update failed: $e';
      host.log('update failed: $e');
      notifyListeners();
    }
  }
}
