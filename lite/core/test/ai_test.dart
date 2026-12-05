import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('ai'));
  tearDown(() => root.deleteSync(recursive: true));
  final now = DateTime.utc(2026, 11, 27, 22);
  Report pc(String id, String name, {String? models, int ageS = 10, String kind = 'linux'}) => Report(
      id: id, name: name, kind: kind, time: now.subtract(Duration(seconds: ageS)), nextSeconds: 60,
      readings: [if (models != null) Reading(key: 'ai.models', value: models)]);

  test('alpha answers when up; beta when alpha is down; none without models', () {
    final alpha = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b');
    final beta = pc('ebad35097c54', 'wc-beta', models: 'qwen2.5:3b');
    expect(aiHost(root.path, {alpha.id: alpha, beta.id: beta}, now), alpha.id);
    final down = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b', ageS: 3600);
    expect(aiHost(root.path, {down.id: down, beta.id: beta}, now), beta.id);
    expect(aiHost(root.path, {'x': pc('x', 'laptop')}, now), isNull);
  });

  test('biggest model for the host, smallest on demand', () {
    expect(pickModel(['qwen2.5:3b', 'llama3.1:70b', 'llama3.1:8b']), 'llama3.1:70b');
    expect(pickModel(['qwen2.5:3b', 'llama3.1:8b'], small: true), 'qwen2.5:3b');
  });

  test('a week summary request is answered once, by the host, from the events', () async {
    final alpha = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b');
    final laptop = pc('301230114386', 'laptop');
    final reports = {alpha.id: alpha, laptop.id: laptop};
    final id = requestAi(root.path, laptop.id, 'week-summary', now: now);
    String? prompt;
    Future<(int, String)> fake(String m, Uri u, Map<String, String> h, String? b) async {
      prompt = (jsonDecode(b!) as Map)['prompt'] as String;
      return (200, jsonEncode({'response': ' All quiet. '}));
    }

    expect(await answerAiRequests(root.path, laptop.id, reports, const [], now, http: fake), isEmpty);
    final log = await answerAiRequests(root.path, alpha.id, reports, ['llama3.1:8b'], now, http: fake);
    expect(log.single, contains('week-summary'));
    expect(prompt, contains('last 7 days'));
    expect(aiAnswer(root.path, id)!['text'], 'All quiet.');
    expect(await answerAiRequests(root.path, alpha.id, reports, ['llama3.1:8b'], now, http: fake), isEmpty);
  });

  test('small on demand: the requester answers itself', () async {
    final alpha = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b');
    final laptop = pc('301230114386', 'laptop', models: 'qwen2.5:3b');
    final reports = {alpha.id: alpha, laptop.id: laptop};
    final id = requestAi(root.path, laptop.id, 'explain', text: 'physical: a USB-C plug does not go into a USB-A', small: true, now: now);
    Future<(int, String)> fake(String m, Uri u, Map<String, String> h, String? b) async => (200, jsonEncode({'response': 'ok'}));
    expect(await answerAiRequests(root.path, alpha.id, reports, ['llama3.1:8b'], now, http: fake), isEmpty);
    await answerAiRequests(root.path, laptop.id, reports, ['qwen2.5:3b'], now, http: fake);
    expect(aiAnswer(root.path, id)!['model'], 'qwen2.5:3b');
  });

  test('a shape request: a bad first answer is sent back with its reasons, the fixed one kept', () async {
    final alpha = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b');
    final reports = {alpha.id: alpha};
    final id = requestAi(root.path, alpha.id, 'shape', text: 'A black box speaker, 170 wide, 222 deep, 285 tall', now: now);
    final prompts = <String>[];
    final good = {
      'id': 'black-speaker', 'name': 'Black speaker', 'kind': 'speaker', 'size': [170, 222, 285], 'basis': 'estimated',
      'palette': {'body': 'grey.1'},
      'parts': [{'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [170, 222, 285], 'color': 'body', 'faces': {'front': 'cone'}}],
    };
    Future<(int, String)> fake(String m, Uri u, Map<String, String> h, String? b) async {
      final req = jsonDecode(b!) as Map;
      expect(req['format'], 'json');
      prompts.add(req['prompt'] as String);
      // First try: a part too big for the shape.
      final answer = prompts.length == 1
          ? {...good, 'parts': [{'id': 'body', 'shape': 'box', 'at': [0, 0, 0], 'size': [170, 222, 400], 'color': 'body'}]}
          : good;
      return (200, jsonEncode({'response': 'Here you go: ${jsonEncode(answer)}'}));
    }

    await answerAiRequests(root.path, alpha.id, reports, ['llama3.1:8b'], now, http: fake);
    expect(prompts, hasLength(2));
    expect(prompts.last, contains('reaches outside'));
    final a = aiAnswer(root.path, id)!;
    expect((a['shape'] as Map)['id'], 'black-speaker');
    expect(a['problems'], isNull);
  });

  test('a shape request that stays bad comes back as problems and a draft, never as a shape', () async {
    final alpha = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b');
    final id = requestAi(root.path, alpha.id, 'shape', text: 'a thing', now: now);
    Future<(int, String)> fake(String m, Uri u, Map<String, String> h, String? b) async => (200, jsonEncode({'response': '{"id": "Thing"}'}));
    await answerAiRequests(root.path, alpha.id, {alpha.id: alpha}, ['llama3.1:8b'], now, http: fake);
    final a = aiAnswer(root.path, id)!;
    expect(a['shape'], isNull);
    expect((a['problems'] as List).join(' '), contains('id must be'));
    expect(a['draft'], {'id': 'Thing'});
  });

  test('a local model can supply measurements for a validated socket assembly', () async {
    final alpha = pc('d8fea3c0a082', 'wc-alpha', models: 'llama3.1:8b');
    final id = requestAi(root.path, alpha.id, 'shape', text: 'Black enclosure with one recessed socket', now: now);
    var calls = 0;
    Future<(int, String)> fake(String method, Uri uri, Map<String, String> headers, String? body) async {
      final prompt = (jsonDecode(body!) as Map)['prompt'] as String;
      expect(prompt, contains('recessed-socket'));
      if (calls++ == 1) expect(prompt, contains('must fit within the face'));
      return (200, jsonEncode({'response': jsonEncode({
        'assembly': 'recessed-socket',
        'id': 'socket-box',
        'name': 'Socket box',
        'size': [110, 80, 40],
        'material': 'black-metal',
        'socket': {'face': 'back', 'at': [40, 14], 'diameter': 10, 'depth': calls == 1 ? 80 : 12},
      })}));
    }

    await answerAiRequests(root.path, alpha.id, {alpha.id: alpha}, ['llama3.1:8b'], now, http: fake);
    expect(calls, 2);
    final answer = aiAnswer(root.path, id)!;
    expect(answer['problems'], isNull);
    final problems = <String>[];
    final shape = ShapeDef.parse(answer['shape'], problems)!;
    expect(problems, isEmpty);
    expect(shape.parts.map((p) => p.id), ['enclosure', 'socket-liner']);
    expect(shapePorts(shape), isEmpty);
  });

  test('equipment drafts use the small model and retry compiler errors', () async {
    final device = pc('local', 'Local', models: 'qwen2.5:3b llama3.1:8b');
    final id = requestAi(root.path, device.id, 'equipment',
        text: 'Measured facts', small: true, now: now);
    final raw = File('../shapes/examples/radial-prodi.json').readAsStringSync();
    final recipe = (jsonDecode(raw) as Map)['recipe'] as Map;
    var count = 0;
    Future<(int, String)> model(String method, Uri url,
        Map<String, String> headers, String? body) async {
      expect(url, Uri.parse('http://127.0.0.1:11434/api/generate'));
      final request = jsonDecode(body!) as Map;
      expect(request['model'], 'qwen2.5:3b');
      expect(request['format'], equipmentDraftFormat);
      if (count++ == 0) {
        return (200, jsonEncode({'response': jsonEncode({
          ...recipe, 'size': [32, 108, 44],
        })}));
      }
      expect(request['prompt'], contains('input overlaps the edge'));
      return (200, jsonEncode({'response': jsonEncode(recipe)}));
    }

    await answerAiRequests(root.path, device.id, {device.id: device},
        ['llama3.1:8b', 'qwen2.5:3b'], now, http: model);
    expect(count, 2);
    final answer = aiAnswer(root.path, id)!;
    expect(answer['problems'], isNull);
    expect((answer['recipe'] as Map)['basis'], 'estimated');
    expect((answer['shape'] as Map)['id'], 'radial-prodi-study');
  });

  test('a missing measurement is reported with no geometry', () async {
    final device = pc('local', 'Local');
    final id = requestAi(root.path, device.id, 'equipment',
        text: 'Box', small: true, now: now);
    var count = 0;
    Future<(int, String)> model(String method, Uri url,
        Map<String, String> headers, String? body) async {
      count++;
      return (200, jsonEncode({'response': '{"missing":["case dimensions"]}'}));
    }

    await answerAiRequests(root.path, device.id, {device.id: device},
        ['qwen2.5:3b'], now, http: model);
    expect(count, 1);
    final answer = aiAnswer(root.path, id)!;
    expect(answer['shape'], isNull);
    expect(answer['problems'], ['Missing: case dimensions']);
  });
}
