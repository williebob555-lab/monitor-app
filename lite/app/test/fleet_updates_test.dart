import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/host.dart';
import 'package:monitor_lite/src/setup_page.dart';
import 'package:monitor_lite/src/state.dart';
import 'package:monitor_lite/src/theme.dart';

class _Host extends Fake implements LocalHost {
  _Host(this.folder);
  @override
  String folder;
  @override
  String get id => 'local';
  @override
  String get name => 'Local computer';
  @override
  String get kind => 'windows';
  @override
  String get version => '2.6.6';
  @override
  bool get isAndroid => false;
  @override
  Future<Map<String, Object?>> androidPermissions() async => {};
  @override
  void log(String line) {}
}

void main() {
  testWidgets(
    'fleet requests and acknowledgements stay separate from installed versions',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('monitor-fleet-');
      addTearDown(() => root.deleteSync(recursive: true));
      final state = AppState(_Host(root.path))..latestUpdateVersion = '2.6.6';
      addTearDown(state.dispose);
      final now = DateTime.now();
      Report device(
        String id,
        String name,
        String kind,
        String version, {
        bool stale = false,
        bool oldCopy = false,
      }) {
        return Report(
          id: id,
          name: name,
          kind: kind,
          app: version,
          time: now.subtract(
            Duration(hours: stale ? 1 : 0, seconds: oldCopy ? 1 : 0),
          ),
          controls: kind == 'linux'
              ? []
              : [
                  Control(
                    key: 'update',
                    label: 'Update',
                    options: ['update'],
                    value: version,
                  ),
                ],
        );
      }

      void reports(String phoneVersion, {bool phoneStale = false}) {
        state.reports = {
          'phone': device(
            'phone',
            'Phone',
            'android',
            phoneVersion,
            stale: phoneStale,
          ),
          'old-phone': device(
            'old-phone',
            'Phone',
            'android',
            '2.6.6',
            oldCopy: true,
            stale: phoneStale,
          ),
          'laptop': device('laptop', 'Laptop', 'windows', '2.6.0'),
          'old': device('old', 'Old computer', 'windows', '2.6.6', stale: true),
          'server': device('server', 'Server', 'linux', '2.6.6'),
        };
        state.assessment = assess(state.reports, myId: state.host.id);
        state.setShowMap(false);
      }

      await tester.binding.setSurfaceSize(const Size(390, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      reports('2.4.0');
      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: SetupPage(state)),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          '1 of 3 other devices reporting a version are on 2.6.6 or newer',
        ),
        findsOneWidget,
      );
      expect(find.text('Last reported version 2.6.6'), findsNWidgets(2));
      expect(find.text('Old copy'), findsOneWidget);
      await tester.tap(find.text('Request updates for 2 devices'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('On Android, open Monitor App'),
        findsOneWidget,
      );
      expect(state.folder.myRequests('local'), isEmpty);
      await tester.tap(find.text('Send requests'));
      await tester.pumpAndSettle();
      final requests = state.folder.myRequests('local');
      expect(
        requests.map((request) => request.target),
        unorderedEquals(['laptop', 'phone']),
      );
      expect(find.text('Waiting for device'), findsNWidgets(2));

      final phone = requests.firstWhere((request) => request.target == 'phone');
      state.folder.writeResult(
        phone.host,
        ControlResult(
          id: phone.id,
          ok: true,
          message: 'Update notification posted',
          time: DateTime.now(),
        ),
      );
      state.setShowMap(false);
      await tester.pumpAndSettle();
      expect(find.text('Open Monitor App to install'), findsOneWidget);
      expect(find.text('Version confirmed'), findsOneWidget);

      reports('2.4.0', phoneStale: true);
      await tester.pumpAndSettle();
      expect(find.text('Open Monitor App to install'), findsNothing);
      expect(find.text('Last reported version 2.4.0'), findsOneWidget);
      expect(
        find.text('Last reply: Update notification posted'),
        findsOneWidget,
      );

      reports('2.6.6');
      await tester.pumpAndSettle();
      expect(find.text('Open Monitor App to install'), findsNothing);
      expect(find.text('Version confirmed'), findsNWidgets(2));
    },
  );

  testWidgets('setting access is checked again when sending fleet requests', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('monitor-fleet-allow-');
    addTearDown(() => root.deleteSync(recursive: true));
    final state = AppState(_Host(root.path))..latestUpdateVersion = '2.7.4';
    addTearDown(state.dispose);
    state.reports = {
      'laptop': Report(
        id: 'laptop',
        name: 'Laptop',
        kind: 'windows',
        time: DateTime.now(),
        app: '2.7.1',
        controls: [
          Control(key: 'update', label: 'Update', options: ['update']),
        ],
      ),
    };
    state.assessment = assess(state.reports, myId: state.host.id);
    await tester.binding.setSurfaceSize(const Size(390, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: SetupPage(state)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Request update'));
    await tester.pumpAndSettle();
    File.fromUri(root.uri.resolve('settings.json'))
        .writeAsStringSync('{"controls":{"allow":[]}}');
    await tester.tap(find.text('Send requests'));
    await tester.pumpAndSettle();

    expect(state.folder.myRequests('local'), isEmpty);
    expect(find.text('Request update'), findsNothing);
    expect(find.text('This device cannot send requests'), findsOneWidget);
  });
}
