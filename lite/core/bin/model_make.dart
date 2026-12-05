// Builds 3D models from product specs, checks them, and (with --ask) gets
// the spec from a local model first. docs/MODELING.md.
//
//   cd lite/core
//   dart run bin/model_make.dart <spec.json | folder> [--out <dir>] [--install]
//   dart run bin/model_make.dart --ask <source.txt> --id <id> \
//       [--endpoint http://127.0.0.1:11434] [--model qwen3:8b] [--out <dir>]
//   dart run bin/model_make.dart --eval ../shapes/eval [--endpoint ...] [--model ...]
//
// --eval is the scorecard: for each lite/shapes/eval/<id>/source.txt the
// model fills a fact sheet, and the spec it makes is scored against the
// checked spec lite/shapes/specs/<id>.json (sizes, form, parts by kind and
// count per face). Run it for each model you're choosing between.
//
// A spec is lite/shapes/specs/<id>.json (docs/COLLABORATION.md section 1).
// Each spec is checked, built and the result checked again exactly as the
// app checks a shape (format, solids, sockets, nothing floating). Every
// problem is printed as one sentence; the exit code is 1 when anything
// had one. --install writes good models into lite/shapes/library and their
// painted faces into lite/app/assets/shape_faces (bundle them with
// UPDATE_SHAPES=1 dart test test/shape_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';

Future<void> main(List<String> args) async {
  String? out, ask, id, endpoint, model, eval;
  var install = false;
  final paths = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--out':
        out = args[++i];
      case '--install':
        install = true;
      case '--ask':
        ask = args[++i];
      case '--eval':
        eval = args[++i];
      case '--id':
        id = args[++i];
      case '--endpoint':
        endpoint = args[++i];
      case '--model':
        model = args[++i];
      case '-h' || '--help':
        stdout.writeln('dart run bin/model_make.dart <spec.json | folder> [--out dir] [--install]\n'
            'dart run bin/model_make.dart --ask <source.txt> --id <id> [--endpoint url] [--model name] [--out dir]');
        return;
      default:
        paths.add(args[i]);
    }
  }
  out ??= '${Directory.systemTemp.path}/models';
  var bad = 0;

  if (eval != null) {
    final llm = LocalModel(endpoint: endpoint ?? defaultEndpoint, model: model ?? defaultLocalModel);
    var sum = 0.0, n = 0;
    for (final d in Directory(eval).listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path))) {
      final cid = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final gold = File('../shapes/specs/$cid.json');
      final src = File('${d.path}/source.txt');
      if (!gold.existsSync() || !src.existsSync()) continue;
      final t0 = DateTime.now();
      final res = await specFromText(llm, id: cid, sourceText: src.readAsStringSync());
      final secs = DateTime.now().difference(t0).inSeconds;
      n++;
      if (res.spec == null) {
        stdout.writeln('$cid: 0% (no usable spec after ${res.attempts} tries, ${secs}s): ${res.problems.take(3).join(' ')}');
        continue;
      }
      final sc = scoreSpec(res.spec!, (jsonDecode(gold.readAsStringSync()) as Map).cast<String, Object?>());
      sum += sc.score;
      stdout.writeln('$cid: ${(sc.score * 100).round()}% (${res.attempts} tries, ${secs}s)');
      for (final m in sc.misses) {
        stdout.writeln('  $m');
      }
    }
    stdout.writeln('${llm.model}: ${n == 0 ? 'no cases' : '${(sum / n * 100).round()}% over $n case(s)'}');
    return;
  }
  if (ask != null) {
    if (id == null) {
      stderr.writeln('--ask needs --id <maker-model> for the spec it writes.');
      exitCode = 2;
      return;
    }
    final llm = LocalModel(endpoint: endpoint ?? defaultEndpoint, model: model ?? defaultLocalModel);
    stdout.writeln('Asking ${llm.model} at ${llm.endpoint} for the spec of $id ...');
    final res = await specFromText(llm, id: id, sourceText: File(ask).readAsStringSync(), log: (s) => stdout.writeln('  $s'));
    Directory(out).createSync(recursive: true);
    final specFile = File('$out/$id.spec.json');
    if (res.spec == null) {
      stdout.writeln('No usable spec after ${res.attempts} tries:');
      for (final p in res.problems) {
        stdout.writeln('  $p');
      }
      if (res.draft != null) {
        specFile.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(res.draft));
        stdout.writeln('Last draft: ${specFile.path}');
      }
      exitCode = 1;
      return;
    }
    specFile.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(res.spec));
    stdout.writeln('Spec after ${res.attempts} tries: ${specFile.path}');
    paths.add(specFile.path);
  }

  final files = <File>[
    for (final p in paths)
      if (FileSystemEntity.isDirectorySync(p)) ...Directory(p).listSync().whereType<File>().where((f) => f.path.endsWith('.json')) else File(p),
  ]..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) {
    stderr.writeln('Give a spec file or folder, or --ask. --help for more.');
    exitCode = 2;
    return;
  }
  for (final f in files) {
    final r = makeModel(f.readAsStringSync());
    if (r.problems.isNotEmpty) {
      bad += r.problems.length;
      for (final p in r.problems) {
        stdout.writeln('${f.path}: $p');
      }
      continue;
    }
    final m = r.model!;
    final sid = m.shape['id'] as String;
    final dirShapes = install ? '../shapes/library' : out;
    final dirFaces = install ? '../app/assets/shape_faces' : '$out/faces';
    Directory(dirShapes).createSync(recursive: true);
    Directory(dirFaces).createSync(recursive: true);
    File('$dirShapes/$sid.json').writeAsStringSync('${const JsonEncoder.withIndent(' ').convert(m.shape)}\n');
    for (final e in m.faces.entries) {
      File('$dirFaces/${e.key}.png').writeAsBytesSync(e.value);
      // The same face as panel art, ready for a Monitor folder's panels/.
      final pd = Directory('$out/panels/${e.key}')..createSync(recursive: true);
      File('${pd.path}/panel.png').writeAsBytesSync(e.value);
      File('${pd.path}/panel.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(m.panels[e.key]));
    }
    final size = m.shape['size'] as List;
    stdout.writeln('${f.path}: OK $sid ${size.join(' x ')} mm, ${(m.shape['parts'] as List).length} parts, ${((m.shape['ports'] as List?) ?? const []).length} sockets -> $dirShapes/$sid.json');
    for (final n in m.notes) {
      stdout.writeln('  note: $n');
    }
  }
  if (bad > 0) exitCode = 1;
}
