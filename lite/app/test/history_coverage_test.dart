import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/dive.dart';
import 'package:monitor_lite/src/gap_diagnostics.dart';
import 'package:monitor_lite/src/history_coverage.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/state.dart';
import 'package:monitor_lite/src/theme.dart';

class _Host extends Fake implements LocalHost {
  _Host(this.folder);
  @override
  String folder;
  @override
  String get id => 'alpha';
}

void main() {
  testWidgets('gap explanations present evidence returned by core', (
    tester,
  ) async {
    final start = DateTime.utc(2026, 11, 27, 12);
    final end = start.add(const Duration(hours: 1));
    final a = start.millisecondsSinceEpoch ~/ 1000;
    final gaps = findGaps([a, a + 1800], 60, from: start, to: end);
    explainGaps(
      gaps,
      'alpha',
      peerDetail: {
        'server': [
          {
            't': a + 300,
            'p': {'alpha': 1},
          },
          {
            't': a + 600,
            'p': {'alpha': 1},
          },
        ],
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: GapDiagnostics(read: () async => gaps)),
      ),
    );
    await tester.tap(find.text('Explain collection gaps'));
    await tester.pumpAndSettle();
    expect(find.text('Collection gaps · 1'), findsOneWidget);
    expect(
      find.textContaining('Device was reachable during the gap'),
      findsOneWidget,
    );
  });

  test('missing slots are retained while totals use all archive samples', () {
    final end = DateTime.utc(2026, 11, 27, 12);
    final start =
        end.subtract(const Duration(days: 1)).millisecondsSinceEpoch ~/ 1000;
    final window = HistoryCoverage(HistoryRange.day, end, [
      {'t': start - 1, 'cpu': 99},
      {'t': start + 10, 'cpu': 1},
      {'t': start + 230, 'cpu': 2},
      {'t': start + 600, 'cpu': 0},
      {'t': start + 601, 'mem': 30},
      {'t': start + 86401, 'cpu': 99},
    ]);
    expect(window.occupied.take(4), [true, false, true, false]);
    expect(window.plot('cpu').take(4), [2, null, 0, null]);
    expect(window.values('cpu'), [1, 2, 0, null]);
  });

  testWidgets('missing detail is distinct from a completed gap check', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('monitor-gap-detail-');
    addTearDown(() => root.deleteSync(recursive: true));
    final now = DateTime.now();

    Future<void> openCheck(String key) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: GapDiagnostics(
              key: ValueKey(key),
              read: () async => folderGaps(root.path, now, days: 1)['alpha'],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Explain collection gaps'));
      await tester.pumpAndSettle();
    }

    await openCheck('empty');
    expect(
      find.text('Detailed collection history is unavailable for this period.'),
      findsOneWidget,
    );

    final writer = HistoryWriter(
      SyncFolder(root.path).deviceDir('alpha'),
      '${root.path}/spool',
    );
    for (final minute in [11, 10]) {
      final at = now.subtract(Duration(minutes: minute));
      writer.add({'t': at.millisecondsSinceEpoch ~/ 1000, 'cpu': 20}, at);
    }
    writer.flush(now);

    await openCheck('with samples');
    expect(
      find.text('No collection gaps found between the available samples.'),
      findsOneWidget,
    );
  });

  testWidgets('part history displays coverage from the actual archive reader', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('monitor-coverage-');
    addTearDown(() => root.deleteSync(recursive: true));
    final state = AppState(_Host(root.path));
    addTearDown(state.dispose);
    final now = DateTime.now();
    final local = Report(
      id: 'alpha',
      name: 'Alpha',
      kind: 'linux',
      time: now,
      cpuPct: 55,
    );
    state.reports = {'alpha': local};
    state.assessment = assess(state.reports, myId: state.host.id);
    final writer = HistoryWriter(
      state.folder.deviceDir('alpha'),
      '${root.path}/spool',
    );
    for (final (hoursAgo, sample) in [(6, 22), (1, 35)]) {
      final time = now.subtract(Duration(hours: hoursAgo));
      writer.add({
        't': time.millisecondsSinceEpoch ~/ 1000,
        'cpu': sample,
      }, time);
    }
    writer.flush(now);
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> loadArchive(Future<void> Function() action) async {
      // The production chart reads on a background isolate. Pump the action
      // and wait for that read inside the real async zone.
      await tester.runAsync(() async {
        await action();
        await tester.pump();
        final archive = tester.widget<FutureBuilder<Map<String, List<Map<String, Object?>>>>>(
          find.byWidgetPredicate((widget) => widget is FutureBuilder<Map<String, List<Map<String, Object?>>>>),
        );
        await archive.future;
      });
      await tester.pumpAndSettle();
    }

    await loadArchive(() => tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: PartPage(state, 'alpha', 'cpu')),
    ));
    expect(find.text('Archive coverage'), findsOneWidget);
    expect(find.text('2 of 288 slots'), findsOneWidget);
    expect(
      find.text('5-minute slots · dark sections have no archived sample'),
      findsOneWidget,
    );
    final synced = now.subtract(const Duration(hours: 3));
    writer.add({'t': synced.millisecondsSinceEpoch ~/ 1000, 'cpu': 0}, synced);
    writer.flush(now);
    await loadArchive(() => tester.tap(find.byTooltip('Reload archive')));
    expect(find.text('3 of 288 slots'), findsOneWidget);

    await loadArchive(() => tester.tap(find.text('7 days')));
    expect(
      find.text('hourly slots · dark sections have no archived sample'),
      findsOneWidget,
    );
    expect(find.text('Charts show hourly averages.'), findsOneWidget);
  });
}
