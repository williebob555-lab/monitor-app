import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  const a = '13e15a76088f', b = '301230114386';
  setUp(() {
    root = Directory.systemTemp.createTempSync('allow');
    for (final id in [a, b]) {
      Directory('${root.path}/devices/$id').createSync(recursive: true);
    }
    File('${root.path}/settings.json').writeAsStringSync(jsonEncode({
      'history': {'maxMb': 50},
      'controls': {'allow': [a], 'other': 1},
    }));
  });
  tearDown(() => root.deleteSync(recursive: true));

  Map settings() => jsonDecode(File('${root.path}/settings.json').readAsStringSync()) as Map;

  test('saves exactly the chosen devices and keeps everything else', () {
    expect(setControlsAllowed(root.path, {b, a}).$1, ControlsSave.saved);
    expect(controlsAllowed(root.path), {a, b});
    expect(settings()['history'], {'maxMb': 50});
    expect((settings()['controls'] as Map)['other'], 1);
  });

  test('empty set allows none, null restores the default', () {
    setControlsAllowed(root.path, {});
    expect(controlsAllowed(root.path), isEmpty);
    setControlsAllowed(root.path, null);
    expect(controlsAllowed(root.path), isNull);
    expect((settings()['controls'] as Map).containsKey('allow'), isFalse);
  });

  test('an id that is not a device here writes nothing', () {
    final (r, bad) = setControlsAllowed(root.path, {a, 'deadbeef00', '../x'});
    expect(r, ControlsSave.unknownDevice);
    expect(bad, ['../x', 'deadbeef00']);
    expect(controlsAllowed(root.path), {a});
  });

  test('an unreadable settings file is left alone', () {
    File('${root.path}/settings.json').writeAsStringSync('{"history": ');
    expect(setControlsAllowed(root.path, {a}).$1, ControlsSave.unreadable);
    expect(File('${root.path}/settings.json').readAsStringSync(), '{"history": ');
  });

  test('no settings file yet: creates one', () {
    File('${root.path}/settings.json').deleteSync();
    expect(setControlsAllowed(root.path, {b}).$1, ControlsSave.saved);
    expect(controlsAllowed(root.path), {b});
  });
}
