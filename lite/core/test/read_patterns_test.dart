import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  test('reads patterns.json as published, skipping what it cannot read', () {
    final d = Directory.systemTemp.createTempSync('pat');
    expect(readPatterns(d.path), isNull);
    File('${d.path}/patterns.json').writeAsStringSync(jsonEncode({
      'v': 1,
      't': 1795740000,
      'patterns': [
        {'key': 'ct.restarts', 'group': 'Container', 'text': 'Restarted 3 times this week', 'value': 3, 'hours': 168, 'future': 'kept'},
        {'key': 'battery.full', 'group': 'Battery', 'text': 'A full charge lasts 9 h', 'value': 9.2, 'unit': 'h', 'hours': 30.5, 'src': 'estimated'},
        {'group': 'broken'},
      ],
    }));
    final f = readPatterns(d.path)!;
    expect(f.time, DateTime.fromMillisecondsSinceEpoch(1795740000 * 1000, isUtc: true));
    expect(f.patterns.map((p) => p.key), ['ct.restarts', 'battery.full']);
    expect(f.patterns.first.text, 'Restarted 3 times this week');
    expect(f.patterns.last.estimated, isTrue);
    expect(f.patterns.last.toJson()['unit'], 'h');
    File('${d.path}/patterns.json').writeAsStringSync('{"v": 1, "patt');
    expect(readPatterns(d.path), isNull);
    d.deleteSync(recursive: true);
  });
}
