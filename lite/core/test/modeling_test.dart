// The modeling pipeline (docs/MODELING.md): spec -> checked model, and a
// local model filling the fact sheet through a real HTTP exchange shape.
import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

Map<String, Object?> _spec(String id) => (jsonDecode(File('../shapes/specs/$id.json').readAsStringSync()) as Map).cast<String, Object?>();

void main() {
  test('every spec in lite/shapes/specs builds into a model that passes every check', () {
    final specs = Directory('../shapes/specs').listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList();
    expect(specs, isNotEmpty);
    for (final f in specs) {
      final r = makeModel(f.readAsStringSync());
      expect(r.problems, isEmpty, reason: f.path);
      // Nothing left as paint for lack of budget.
      expect(r.model!.notes.where((n) => n.startsWith('Simplified')), isEmpty, reason: f.path);
    }
  });

  test('the MOTU 828: ears on the rail holes, full chassis, sockets keep their ids', () {
    final m = makeModel(jsonEncode(_spec('motu-828-2024'))).model!;
    final shape = parseShapeSet(m.shape).$1.single;
    expect(checkModelStandard(shape), isEmpty);
    expect(rackScrews(shape), [(-232.55, 6.35), (-232.55, 38.1), (232.55, 6.35), (232.55, 38.1)]);
    expect(depthBehindEars(shape), greaterThan(300));
    final ids = {for (final p in shapePorts(shape)) p.id};
    expect(ids, containsAll(['in-1', 'in-2', 'phones-1', 'phones-2', 'usb', 'power-in', 'main-l', 'main-r', 'line-in-1', 'line-in-8', 'line-out-1', 'line-out-8']));
    // Labelled buttons carry their own painted caps; both panels are drawn.
    expect(m.faces.keys, containsAll(['motu-828-2024-front', 'motu-828-2024-back', 'motu-828-2024-cap-1']));
  });

  test('the spec checker names what is wrong in one sentence each', () {
    final j = _spec('motu-828-2024');
    final front = ((j['faces'] as Map)['front'] as Map)['items'] as List;
    // Two knobs in one place, one off the panel, a part with no source.
    front.add({'kind': 'knob', 'at': [92, 12], 'dia': 13, 'src': 2, 'basis': 'photo', 'label': 'Ghost'});
    front.add({'kind': 'jack-6.35', 'at': [480, 22], 'src': 2, 'basis': 'photo', 'label': 'Edge'});
    front.add({'kind': 'led', 'at': [300, 40]});
    (j['size'] as Map)['h'] = 60;
    final p = checkSpec(j);
    expect(p.any((s) => s.contains('Ghost') && s.contains('overlap')), isTrue, reason: '$p');
    expect(p.any((s) => s.contains('Edge') && s.contains('runs off the front face')), isTrue, reason: '$p');
    expect(p.any((s) => s.contains('src is missing')), isTrue, reason: '$p');
    expect(p.any((s) => s.contains('not a whole number of rack units')), isTrue, reason: '$p');
  });

  test('a local model fills the fact sheet; a made-up size is sent back and fixed', () async {
    final source = File('../shapes/eval/motu-828-2024/source.txt').readAsStringSync();
    Map<String, Object?> facts(num depth) => {
          'name': 'MOTU 828', 'maker': 'MOTU', 'model': '828', 'form': 'rack',
          'size': {'w': 19, 'd': depth, 'h': 1.75, 'unit': 'in', 'src': 0},
          'colors': {'case': 'unknown', 'knobs': 'unknown'},
          'front': [
            {'kind': 'xlr-combo', 'label': 'Input', 'count': 2, 'row': 1, 'src': 0},
            {'kind': 'jack-6.35', 'label': 'Phones', 'count': 2, 'row': 2, 'src': 0},
            {'kind': 'knob', 'label': 'Main volume', 'count': 1, 'row': 1, 'src': 0, 'dia': 28},
          ],
          'back': [
            {'kind': 'jack-6.35', 'label': 'Line in', 'count': 8, 'row': 1, 'src': 0},
            {'kind': 'jack-6.35', 'label': 'Line out', 'count': 8, 'row': 2, 'src': 0},
            {'kind': 'xlr-male', 'label': 'Main out', 'count': 2, 'row': 1, 'src': 0},
          ],
        };
    final asked = <Map>[];
    Future<(int, String)> http(String method, Uri url, Map<String, String> headers, String? body) async {
      expect(url.path, '/api/chat');
      final req = jsonDecode(body!) as Map;
      asked.add(req);
      expect(req['format'], isA<Map>(), reason: 'the answer is held to the fact-sheet schema');
      // First answer: a depth the page never prints. Second: the real one.
      final answer = facts(asked.length == 1 ? 13 : 12.25);
      return (200, jsonEncode({'message': {'content': jsonEncode(answer)}}));
    }

    final res = await specFromText(LocalModel(endpoint: 'http://127.0.0.1:11434', model: 'test', http: http), id: 'motu-828-2024', sourceText: source);
    expect(res.attempts, 2);
    expect(res.spec, isNotNull, reason: '${res.problems}');
    final retry = ((asked[1]['messages'] as List)[1] as Map)['content'] as String;
    expect(retry, contains('size.d'));
    final s = res.spec!;
    expect((s['size'] as Map)['d'], 311.15);
    expect((((s['faces'] as Map)['back'] as Map)['items'] as List).length, 18);
    // The builder makes a checked model from it straight away.
    final made = makeModel(jsonEncode(s));
    expect(made.problems, isEmpty);
    expect(made.model!.notes.any((n) => n.contains('spread evenly')), isTrue);
    // And it scores against the checked spec on everything it was given.
    final sc = scoreSpec(s, _spec('motu-828-2024'));
    expect(sc.misses.where((m) => m.startsWith('size') || m.startsWith('form')), isEmpty);
  });

  test('the scorecard gives a checked spec full marks against itself', () {
    expect(scoreSpec(_spec('motu-828-2024'), _spec('motu-828-2024')).score, 1.0);
  });

  test('a shape request with page text is answered through the fact sheet, faces into panels/', () async {
    final root = Directory.systemTemp.createTempSync('modeling').path;
    final source = File('../shapes/eval/motu-828-2024/source.txt').readAsStringSync();
    final now = DateTime.utc(2026, 12, 5, 3);
    final id = requestAi(root, 'me', 'shape', text: 'Id: motu-828-test\n$source', small: true, now: now);
    Future<(int, String)> http(String method, Uri url, Map<String, String> headers, String? body) async {
      final facts = {
        'name': 'MOTU 828', 'maker': 'MOTU', 'model': '828', 'form': 'rack',
        'size': {'w': 48.26, 'd': 31.1, 'h': 4.44, 'unit': 'cm', 'src': 0},
        'colors': {'case': 'black', 'knobs': 'silver'},
        'front': [{'kind': 'xlr-combo', 'label': 'Input', 'count': 2, 'row': 1, 'src': 0}],
        'back': [{'kind': 'iec-c14', 'label': 'Power in', 'count': 1, 'row': 1, 'src': 0}],
      };
      return (200, jsonEncode({'message': {'content': jsonEncode(facts)}}));
    }

    final me = Report(id: 'me', name: 'me', kind: 'linux', time: now, readings: [Reading(key: 'ai.models', value: 'qwen3:8b')]);
    await answerAiRequests(root, 'me', {'me': me}, ['qwen3:8b'], now, http: http);
    final a = aiAnswer(root, id)!;
    expect(a['problems'], isNull, reason: '${a['problems']}');
    expect((a['shape'] as Map)['id'], 'motu-828-test');
    expect(File('$root/panels/motu-828-test-front/panel.png').existsSync(), isTrue);
    expect(File('$root/panels/motu-828-test-front/panel.json').existsSync(), isTrue);
  });
}
