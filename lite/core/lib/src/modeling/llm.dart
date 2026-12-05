import 'dart:convert';

import '../fetch.dart' show Http, realHttp;
import 'kit.dart';
import 'spec.dart';

/// A small local model fills in the facts; it never places geometry.
///
/// Wilson (2026-12-05): "a system for modeling that I can point at a
/// locally run model (low level that can run on my rx6600) and it produce
/// correct and good looking models". Small models are poor at 3D
/// coordinates and arithmetic, and good at reading a page and filling a
/// form. So the model gets the manual or spec-sheet text and fills a short
/// fact sheet ([factSheetSchema]): sizes as printed (with their unit), the
/// parts on each face in reading order with counts, colours. The answer is
/// held to that schema by the server (grammar-constrained), the code does
/// the unit conversion, counting and layout ([specFromFacts]), and the
/// result is checked ([checkSpec], [ungroundedNumbers]). Every problem goes
/// back to the model as plain sentences, a few times at most. Geometry is
/// built by modeling/build.dart from the standard parts in modeling/kit.dart.
///
/// Any server works: Ollama (its own /api/chat with a JSON-schema
/// `format`), or anything with the OpenAI chat API and `response_format`
/// json_schema (llama.cpp's llama-server, LM Studio, vLLM, Ollama's /v1).
const defaultEndpoint = 'http://127.0.0.1:11434';

/// About 5 GB at Q4: fits an 8 GB RX 6600 with room for the context.
const defaultLocalModel = 'qwen3:8b';

class LocalModel {
  LocalModel({required this.endpoint, required this.model, this.http = realHttp, this.temperature = 0});
  final String endpoint, model;
  final Http http;
  final double temperature;

  /// One structured answer: [system] and [user] in, a JSON object held to
  /// [schema] out (null when the server sent none).
  Future<Map<String, Object?>?> ask(String system, String user, Map<String, Object?> schema) async {
    final base = endpoint.endsWith('/') ? endpoint.substring(0, endpoint.length - 1) : endpoint;
    final messages = [
      {'role': 'system', 'content': system},
      {'role': 'user', 'content': user},
    ];
    String? text;
    // Ollama's own API first (it constrains to the schema natively), then
    // the OpenAI-style API everything else speaks.
    if (!base.endsWith('/v1')) {
      try {
        final (code, body) = await http('POST', Uri.parse('$base/api/chat'), {'Content-Type': 'application/json'},
            jsonEncode({'model': model, 'messages': messages, 'stream': false, 'format': schema, 'options': {'temperature': temperature, 'num_ctx': 16384}, 'think': false}));
        if (code == 200) text = ((jsonDecode(body) as Map)['message'] as Map?)?['content'] as String?;
      } catch (_) {}
    }
    if (text == null) {
      final v1 = base.endsWith('/v1') ? base : '$base/v1';
      final (code, body) = await http('POST', Uri.parse('$v1/chat/completions'), {'Content-Type': 'application/json'},
          jsonEncode({
            'model': model,
            'messages': messages,
            'temperature': temperature,
            'response_format': {
              'type': 'json_schema',
              'json_schema': {'name': 'fact_sheet', 'strict': true, 'schema': schema},
            },
          }));
      if (code != 200) throw StateError('$v1/chat/completions answered $code: ${body.length > 300 ? body.substring(0, 300) : body}');
      text = (((jsonDecode(body) as Map)['choices'] as List).first as Map)['message']['content'] as String?;
    }
    if (text == null) return null;
    return jsonObjectIn(text);
  }
}

/// The first JSON object in [text] (models sometimes wrap it in prose or a
/// code fence, or think out loud first).
Map<String, Object?>? jsonObjectIn(String text) {
  final t = text.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '');
  final start = t.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inStr = false;
  for (var i = start; i < t.length; i++) {
    final c = t[i];
    if (inStr) {
      if (c == '\\') {
        i++;
      } else if (c == '"') {
        inStr = false;
      }
      continue;
    }
    if (c == '"') inStr = true;
    if (c == '{') depth++;
    if (c == '}' && --depth == 0) {
      try {
        final j = jsonDecode(t.substring(start, i + 1));
        return j is Map ? j.cast<String, Object?>() : null;
      } catch (_) {
        return null;
      }
    }
  }
  return null;
}

/// The part kinds a model may name (the kit's).
List<String> get factKinds => stdParts.keys.toList();

/// What the local model fills in. Small on purpose: everything it can get
/// wrong by arithmetic or geometry is left to code.
Map<String, Object?> get factSheetSchema {
  final item = {
    'type': 'object',
    'properties': {
      'kind': {'type': 'string', 'enum': factKinds},
      'label': {'type': 'string'},
      'count': {'type': 'integer', 'minimum': 1, 'maximum': 32},
      'row': {'type': 'integer', 'minimum': 1, 'maximum': 4},
      'src': {'type': 'integer', 'minimum': 0},
      'dia': {'type': 'number'},
      'text': {'type': 'string'},
    },
    'required': ['kind', 'label', 'count', 'row', 'src'],
    'additionalProperties': false,
  };
  final faceList = {'type': 'array', 'items': item, 'maxItems': 40};
  return {
    'type': 'object',
    'properties': {
      'name': {'type': 'string'},
      'maker': {'type': 'string'},
      'model': {'type': 'string'},
      'form': {
        'type': 'string',
        'enum': ['rack', 'desktop'],
      },
      'size': {
        'type': 'object',
        'properties': {
          'w': {'type': 'number'},
          'd': {'type': 'number'},
          'h': {'type': 'number'},
          'unit': {
            'type': 'string',
            'enum': ['mm', 'cm', 'in'],
          },
          'src': {'type': 'integer', 'minimum': 0},
        },
        'required': ['w', 'd', 'h', 'unit', 'src'],
        'additionalProperties': false,
      },
      'colors': {
        'type': 'object',
        'properties': {
          'case': {'type': 'string'},
          'knobs': {'type': 'string'},
        },
        'required': ['case', 'knobs'],
        'additionalProperties': false,
      },
      'front': faceList,
      'back': faceList,
    },
    'required': ['name', 'maker', 'model', 'form', 'size', 'colors', 'front', 'back'],
    'additionalProperties': false,
  };
}

/// Source text for the model: blocks that start with a `Source: <url>`
/// line (and optionally `What:` and `Seen:` lines), numbered from 0.
List<({String url, String what, String seen, String text})> sourceBlocks(String sourceText, {String? today}) {
  final out = <({String url, String what, String seen, String text})>[];
  final day = today ?? DateTime.now().toUtc().toIso8601String().substring(0, 10);
  String? url;
  var what = 'product page', seen = day;
  final buf = StringBuffer();
  void flush() {
    if (url != null) out.add((url: url, what: what, seen: seen, text: buf.toString().trim()));
    buf.clear();
  }

  for (final line in const LineSplitter().convert(sourceText)) {
    final m = RegExp(r'^Source:\s*(https?://\S+)\s*$', caseSensitive: false).firstMatch(line);
    if (m != null) {
      flush();
      url = m.group(1);
      what = 'product page';
      seen = day;
      continue;
    }
    final w = RegExp(r'^What:\s*(.+)$', caseSensitive: false).firstMatch(line);
    if (w != null && buf.isEmpty) {
      what = w.group(1)!.trim();
      continue;
    }
    final s = RegExp(r'^Seen:\s*(\d{4}-\d{2}-\d{2})\s*$', caseSensitive: false).firstMatch(line);
    if (s != null && buf.isEmpty) {
      seen = s.group(1)!;
      continue;
    }
    buf.writeln(line);
  }
  flush();
  return out;
}

String factSheetPrompt() => '''
You read product pages and manuals and fill in a fact sheet about one piece of equipment. A program builds the 3D model from your fact sheet, so it must be exactly right.

Rules:
- Copy every number exactly as the source prints it, with its unit (mm, cm or in). Never convert units and never round. If a page gives both, use the mm figures.
- size: w = width across the front, d = depth front to back, h = height. For 19-inch rack gear w is the full width with the rack ears (19 in).
- form: "rack" for 19-inch rack-mount gear, otherwise "desktop".
- front and back: every connector, control, light and display on that face, as kinds from the list. One entry per group of identical parts with its count, e.g. 8 line inputs = one entry with count 8. Label as printed ("Line in", "Main out L").
- row: 1 for the top row of a face, 2 for the next, and so on; within a row, list entries left to right as you look at that face. If the source does not say, put everything in row 1.
- Parts that sit on the front are on the front; inputs and outputs listed without a side are usually on the back of rack gear, except headphone outputs, the power switch and combo inputs, which are usually on the front.
- src: the number of the source block the fact came from.
- colors: the colour words the source uses for the case and the knobs; "unknown" if it says nothing.
- A 1/4-inch jack is jack-6.35, a 3.5 mm jack is jack-3.5, an XLR/TRS combo is xlr-combo, a male XLR output is xlr-male, a female XLR input is xlr-female, MIDI is din-midi, ADAT or TOSLINK optical is optical, word clock is bnc, a power inlet is iec-c14, a power switch is rocker or button, a rotary control is knob (a big one with dia), an endless knob is encoder, a display is lcd.
- Do not invent parts the sources don't mention.
Answer with the JSON fact sheet only.''';

String factSheetRequest(List<({String url, String what, String seen, String text})> sources, {List<String> problems = const [], Map<String, Object?>? previous}) {
  final b = StringBuffer();
  for (final (i, s) in sources.indexed) {
    b.writeln('=== Source $i: ${s.url} ===');
    b.writeln(s.text.length > 12000 ? s.text.substring(0, 12000) : s.text);
    b.writeln();
  }
  if (problems.isNotEmpty) {
    b.writeln('Your last fact sheet was refused. Here it is:');
    b.writeln(jsonEncode(previous));
    b.writeln('Fix exactly these problems and answer with the whole corrected fact sheet:');
    for (final p in problems) {
      b.writeln('- $p');
    }
  } else {
    b.writeln('Fill in the fact sheet for this product.');
  }
  return b.toString();
}

/// Turns a fact sheet into a spec: units to mm, counts into numbered
/// parts, rows kept for the builder's layout, positions marked estimated.
/// Problems are about the fact sheet's own fields, for the model.
(Map<String, Object?>?, List<String>) specFromFacts(Map<String, Object?> facts, String id, List<({String url, String what, String seen, String text})> sources) {
  final problems = <String>[];
  final size = facts['size'];
  if (size is! Map) return (null, ['size is missing.']);
  final unit = size['unit'];
  final k = switch (unit) { 'mm' => 1.0, 'cm' => 10.0, 'in' => 25.4, _ => 0.0 };
  if (k == 0) problems.add('size.unit must be mm, cm or in.');
  double mm(Object? v) => v is num ? double.parse((v * k).toStringAsFixed(2)) : 0;
  final form = facts['form'] == 'rack' ? 'rack' : 'desktop';
  final faces = <String, Object?>{};
  for (final face in ['front', 'back']) {
    final list = facts[face];
    if (list is! List) continue;
    final items = <Map<String, Object?>>[];
    for (final (i, e) in list.indexed) {
      if (e is! Map) continue;
      final count = (e['count'] as num?)?.toInt() ?? 1;
      if (count < 1 || count > 32) problems.add('$face[$i] (${e['label']}): count must be 1 to 32.');
      final label = '${e['label'] ?? e['kind']}'.trim();
      for (var n = 1; n <= count.clamp(1, 32); n++) {
        items.add({
          'kind': e['kind'],
          'label': count > 1 ? '$label $n' : label,
          'row': ((e['row'] as num?)?.toInt() ?? 1).clamp(1, 9),
          'src': e['src'],
          'basis': 'estimated',
          if (e['dia'] is num && (e['dia'] as num) > 0) 'dia': e['dia'],
          if (e['text'] is String && (e['text'] as String).isNotEmpty) 'text': e['text'],
          if ((e['kind'] == 'label' || e['kind'] == 'logo') && e['text'] is! String) 'text': label,
        });
      }
    }
    // A part kind that needs a size the fact sheet can't give: a usual one.
    for (final it in items) {
      final std = stdParts[it['kind']];
      if (std != null && std.needsSize) it['size'] = [std.w, std.h];
    }
    faces[face] = {'items': items};
  }
  final colors = facts['colors'] is Map ? (facts['colors'] as Map).cast<String, Object?>() : const <String, Object?>{};
  final spec = <String, Object?>{
    'id': id,
    'name': facts['name'],
    'maker': facts['maker'],
    'model': facts['model'],
    'size': {'w': mm(size['w']), 'd': mm(size['d']), 'h': mm(size['h']), 'src': size['src'], 'basis': 'spec'},
    'colors': {
      if (colors['case'] is String && colors['case'] != 'unknown') 'case': colors['case'],
      if (colors['knobs'] is String && colors['knobs'] != 'unknown') 'knobs': colors['knobs'],
    },
    'faces': faces,
    'sources': [
      for (final s in sources) {'url': s.url, 'what': s.what, 'seen': s.seen},
    ],
    'build': {'form': form},
    'notes': 'Facts read by a local model from the sources; part positions are laid out by row (estimated) until checked against a photo.',
  };
  return (problems.isEmpty ? spec : null, problems);
}

/// Asks [llm] for the spec of product [id] from [sourceText], checking and
/// sending problems back up to [tries] times.
Future<({Map<String, Object?>? spec, Map<String, Object?>? draft, List<String> problems, int attempts})> specFromText(LocalModel llm,
    {required String id, required String sourceText, int tries = 3, void Function(String)? log}) async {
  final sources = sourceBlocks(sourceText);
  if (sources.isEmpty) {
    return (spec: null, draft: null, problems: ['The source text has no "Source: https://..." line; start each page\'s text with one.'], attempts: 0);
  }
  var problems = <String>[];
  Map<String, Object?>? facts, spec;
  var attempt = 0;
  while (attempt < tries) {
    attempt++;
    facts = await llm.ask(factSheetPrompt(), factSheetRequest(sources, problems: problems, previous: facts), factSheetSchema);
    if (facts == null) {
      problems = ['The answer was not one JSON object.'];
      log?.call('try $attempt: no JSON');
      continue;
    }
    final (s, p) = specFromFacts(facts, id, sources);
    problems = [...p];
    if (s != null) {
      problems.addAll(checkSpec(s));
      problems.addAll(_factProblems(ungroundedNumbers(s, sources.map((x) => x.text).join('\n'))));
    }
    log?.call('try $attempt: ${problems.isEmpty ? 'accepted' : '${problems.length} problem(s)'}');
    if (problems.isEmpty) {
      spec = s;
      break;
    }
  }
  return (spec: spec, draft: facts, problems: problems, attempts: attempt);
}

/// Grounding problems in the fact sheet's own words.
List<String> _factProblems(List<String> specProblems) => [
      for (final p in specProblems)
        if (p.startsWith('size.')) p.replaceAll(RegExp(r' mm is marked spec but'), ' (after unit conversion) is not what the source prints:').replaceAll('copy it from the text or mark size basis estimated', 'copy the number and its unit exactly as printed') else p,
    ];

/// How close a spec a model wrote ([got]) is to a checked one ([gold]):
/// the scorecard for choosing a local model (docs/MODELING.md). Sizes
/// count when within 1 %; parts are compared by kind and count per face
/// (printing, logos and screws aside: text rarely lists them).
({double score, List<String> misses}) scoreSpec(Map<String, Object?> got, Map<String, Object?> gold) {
  final misses = <String>[];
  var points = 0.0, total = 0.0;
  final gs = gold['size'] as Map, ms = got['size'] is Map ? got['size'] as Map : const {};
  for (final k in ['w', 'd', 'h']) {
    total += 1;
    final g = (gs[k] as num).toDouble(), m = (ms[k] as num?)?.toDouble();
    if (m != null && (m - g).abs() <= g * 0.01) {
      points += 1;
    } else {
      misses.add('size.$k: ${m ?? 'missing'} (should be $g)');
    }
  }
  total += 1;
  final gForm = ((gold['build'] as Map?)?['form']) ?? 'desktop', mForm = ((got['build'] as Map?)?['form']) ?? 'desktop';
  if (gForm == mForm) {
    points += 1;
  } else {
    misses.add('form: $mForm (should be $gForm)');
  }
  Map<String, int> kinds(Map<String, Object?> spec, String face) {
    final out = <String, int>{};
    final f = (spec['faces'] as Map?)?[face];
    for (final i in (f is Map ? f['items'] as List? : null) ?? const []) {
      final k = (i as Map)['kind'] as String;
      if (const {'label', 'logo', 'screw', 'led'}.contains(k)) continue;
      out[k] = (out[k] ?? 0) + 1;
    }
    return out;
  }

  for (final face in ['front', 'back']) {
    final g = kinds(gold, face), m = kinds(got, face);
    for (final k in {...g.keys, ...m.keys}) {
      final a = g[k] ?? 0, b = m[k] ?? 0;
      final most = a > b ? a : b;
      total += most;
      points += a < b ? a : b;
      if (a != b) misses.add('$face $k: $b (should be $a)');
    }
  }
  return (score: total == 0 ? 0 : points / total, misses: misses);
}
