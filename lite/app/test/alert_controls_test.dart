import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/room/alert_controls.dart';
import 'package:monitor_lite/src/state.dart';

class _Host extends Fake implements LocalHost {
  _Host(this.folder);
  @override
  final String folder;
  @override
  String get id => 'laptop';
  @override
  String get name => 'Laptop';
  @override
  bool get isAndroid => false;
  @override
  String get kind => 'windows';
  @override
  String get stateDir => '$folder/test-host';
  @override
  String get version => '2.12.0';
}

void main() {
  testWidgets('alerts on the readout: turn a rule on (asked first), quiet it for an hour, lift the quiet; the file changes for every device',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('alerts');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final j in defaultRules) {
      RuleSet.save(root.path, Rule.parse(j).$1!);
    }
    final st = AppState(_Host(root.path));
    addTearDown(st.dispose);
    final alpha = Report.tryParse({
      'v': 1, 'id': 'alpha', 'name': 'wc-alpha', 'kind': 'linux', 't': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'disk': {'used': 5, 'total': 10},
    })!;
    Rule disk() => RuleSet.load(root.path).rules.singleWhere((r) => r.id == 'disk-over-90');

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AlertControls(st, alpha)))));
    expect(find.text('ALERTS'), findsOneWidget);
    expect(find.text('DISK OVER 90 %'), findsOneWidget);
    // A UPS rule is not about a computer.
    expect(find.text('UPS ON BATTERY'), findsNothing);
    expect(find.byKey(const ValueKey('quiet-disk-over-90')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rule-disk-over-90')));
    await tester.pumpAndSettle();
    expect(find.text('Turn on "Disk over 90 %"?'), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(disk().enabled, isTrue);

    await tester.tap(find.byKey(const ValueKey('quiet-disk-over-90')));
    await tester.pump();
    final q = disk().quietUntil!;
    expect(q.difference(DateTime.now().toUtc()).inMinutes, inInclusiveRange(58, 60));
    expect(find.textContaining('QUIET TO'), findsOneWidget);
    // The file is still a valid rule for every other device.
    expect(validateRule(jsonDecode(File('${root.path}/rules/disk-over-90.json').readAsStringSync())), isEmpty);

    await tester.tap(find.byKey(const ValueKey('quiet-disk-over-90')));
    await tester.pump();
    expect(disk().quietUntil, isNull);

    // Off needs no asking.
    await tester.tap(find.byKey(const ValueKey('rule-disk-over-90')));
    await tester.pump();
    expect(disk().enabled, isFalse);
  });
}
