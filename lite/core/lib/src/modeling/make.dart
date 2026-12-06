import 'dart:convert';

import '../model_standard.dart';
import '../object_rules.dart';
import '../shape.dart';
import '../solids.dart';
import 'build.dart';
import 'spec.dart';

/// Spec text in, checked model out: the spec is checked, the model built,
/// and the result checked exactly as the app checks any shape (format,
/// solids, sockets on surfaces, nothing floating). Either a model with no
/// problems, or the problems and no model: nothing half-checked leaves.
({BuiltModel? model, List<String> problems}) makeModel(String specText) {
  Object? j;
  try {
    j = jsonDecode(specText);
  } on FormatException catch (e) {
    return (model: null, problems: ['The spec is not JSON (${e.message}).']);
  }
  final (spec, specProblems) = ProductSpec.parse(j);
  if (spec == null) return (model: null, problems: specProblems);
  final BuiltModel m;
  try {
    m = buildModel(spec);
  } catch (e) {
    return (model: null, problems: ['Building failed: $e']);
  }
  return (model: m, problems: checkBuilt(m));
}

/// What the app, the solids reader and the reality rules say about a built
/// model (empty when it passes all three).
List<String> checkBuilt(BuiltModel m) {
  final out = <String>[...validateShape(m.shape)];
  if (out.isNotEmpty) return out.map((p) => 'built shape: $p').toList();
  out.addAll(ShapeSolids.check(m.shape).map((p) => 'built solids: $p'));
  if (out.isNotEmpty) return out;
  final (shapes, problems) = parseShapeSet(m.shape);
  if (problems.isNotEmpty || shapes.isEmpty) return ['built shape: ${problems.join(' ')}'];
  out.addAll(checkShapeReality(shapes.first).map((p) => 'reality (${p.rule}): ${p.text}'));
  out.addAll(checkModelStandard(shapes.first).map((p) => 'standard (${p.rule}): ${p.text}'));
  return out;
}
