// Checks shape files the way the app does, and draws them, without the app.
// For anyone authoring shapes by hand or with a model (ChatGPT, Wilson's
// local model): docs/SHAPES.md.
//
//   cd lite/core
//   dart run bin/shape_check.dart <file or folder> ... [--svg <svg folder>] [--out <shape folder>]
//
// A file is a shape (.json), a set ({"set", "name", "shapes": [...]}) or a
// spec list (.csv, docs/SHAPES.md "Equipment sets"). Each good shape prints
// one OK line; each problem prints one sentence naming the field and what
// is allowed. With --svg, each good shape is also drawn from the front left
// and straight on into <out folder>/<id>.svg and <id>-front.svg. Exit code
// 1 when anything had a problem.
import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';

void main(List<String> args) {
  String? svgDir, shapesDir;
  final paths = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--svg' && i + 1 < args.length) {
      svgDir = args[++i];
    } else if (args[i] == '--out' && i + 1 < args.length) {
      shapesDir = args[++i];
    } else if (args[i] == '-h' || args[i] == '--help') {
      stdout.writeln(
          'dart run bin/shape_check.dart <file or folder> ... [--svg <svg folder>] [--out <shape folder>]');
      return;
    } else {
      paths.add(args[i]);
    }
  }
  if (paths.isEmpty) {
    stderr.writeln(
        'Give one or more shape files, sets, spec lists (.csv) or folders. --help for more.');
    exitCode = 2;
    return;
  }
  final files = <File>[
    for (final p in paths)
      if (FileSystemEntity.isDirectorySync(p))
        ...Directory(p)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.json') || f.path.endsWith('.csv'))
      else
        File(p),
  ]..sort((a, b) => a.path.compareTo(b.path));
  var bad = 0, good = 0;
  for (final f in files) {
    if (!f.existsSync()) {
      stdout.writeln('${f.path}: no such file.');
      bad++;
      continue;
    }
    final text = f.readAsStringSync();
    List<ShapeDef> shapes;
    List<String> problems;
    if (f.path.endsWith('.csv')) {
      (shapes, problems) = shapesFromSpecs(text);
    } else {
      Object? j;
      try {
        j = jsonDecode(text);
      } on FormatException catch (e) {
        stdout.writeln(
            '${f.path}: not JSON (${e.message}${e.offset == null ? '' : ' at character ${e.offset}'}).');
        bad++;
        continue;
      }
      if (isEquipmentRecipe(j) || j is Map && j.containsKey('recipe')) {
        problems = [];
        final shape = readAuthoredShape(j, problems);
        shapes = [if (shape != null) shape];
      } else {
        (shapes, problems) = parseShapeSet(j);
      }
    }
    for (final s in shapes) {
      good++;
      stdout.writeln(
          '${f.path}: OK ${s.id} "${s.name}" ${s.size.$1} x ${s.size.$2} x ${s.size.$3} mm, ${s.parts.length} parts, basis ${s.basis}');
      if (shapesDir != null) {
        Directory(shapesDir).createSync(recursive: true);
        File('$shapesDir/${s.id}.json')
            .writeAsStringSync('${prettyShapeJson(s.toJson())}\n');
      }
      if (svgDir != null) {
        Directory(svgDir).createSync(recursive: true);
        File('$svgDir/${s.id}.svg').writeAsStringSync(shapeSvg(s));
        File('$svgDir/${s.id}-front.svg')
            .writeAsStringSync(shapeSvg(s, yaw: 270, pitch: 0));
      }
    }
    for (final p in problems) {
      bad++;
      stdout.writeln('${f.path}: $p');
    }
  }
  stdout.writeln('$good good, $bad problem${bad == 1 ? '' : 's'}.');
  if (bad > 0) exitCode = 1;
}
