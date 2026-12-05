// Reality check of a Monitor folder's rooms and the whole shape catalog
// (docs/OBJECT-RULES.md):
//
//   dart run tool/reality.dart [path/to/Monitor]
//
// Prints every problem in plain words; exits 1 when there are any.
import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';

void main(List<String> args) {
  final lib = ShapeLibrary({...builtinShapes});
  final sets = ['../app/assets/shapes/equipment.json', '../app/assets/shapes/library.json'];
  for (final f in sets) {
    for (final s in parseShapeSet(jsonDecode(File(f).readAsStringSync())).$1) {
      lib.addAll([s]);
    }
  }
  var count = 0;
  final byRule = <String, int>{};
  void say(RealityProblem p) {
    count++;
    byRule[p.rule] = (byRule[p.rule] ?? 0) + 1;
    print('  ${p.text}');
  }

  if (args.isNotEmpty) {
    final root = args.first;
    final folder = SyncFolder(root);
    final reports = folder.readReports().values.toList();
    final store = RoomStore(root, 'reality');
    final shapes = ShapeStore(root, 'reality');
    for (final s in shapes.list()) {
      lib.addAll([s]);
    }
    for (final room in store.list()) {
      room.shapes = lib;
      print('Room "${room.name}":');
      checkRoomReality(room, reports: reports).forEach(say);
    }
  }
  print('Catalog (${lib.shapes.length} models):');
  for (final s in lib.shapes.values) {
    checkShapeReality(s).forEach(say);
    checkModelStandard(s).forEach(say);
  }
  print('\n$count problems: ${byRule.entries.map((e) => '${e.value} ${e.key}').join(', ')}');
  exit(count == 0 ? 0 : 1);
}
