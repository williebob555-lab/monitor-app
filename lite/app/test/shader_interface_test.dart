import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// On Vulkan a fragment shader's inputs are matched to the vertex shader's
/// outputs by location, and impellerc numbers both in declaration order.
/// GLES matches by name, so a different order looks fine on a computer and
/// breaks every textured draw on a Vulkan phone ("Failed to append draw").
/// Every fragment shader fed by a vertex shader must declare the same
/// varyings in the same order.
List<String> _decls(String file, String keyword) {
  final re = RegExp(r'^\s*(?:flat\s+)?' + keyword + r'\s+(\w+)\s+(\w+)\s*;',
      multiLine: true);
  return [
    for (final m in re.allMatches(File(file).readAsStringSync()))
      if (m.group(2) != 'frag_color') '${m.group(1)} ${m.group(2)}'
  ];
}

void main() {
  const pairs = {
    'shaders/store.vert': [
      'store.frag', 'plain.frag', 'flat.frag', 'id.frag', 'height.frag',
      'probe_uniform.frag',
    ],
    'shaders/quad.vert': ['copy.frag', 'outline.frag'],
  };
  for (final e in pairs.entries) {
    final outs = _decls(e.key, 'out');
    for (final f in e.value) {
      test('$f inputs line up with ${e.key} outputs', () {
        final ins = _decls('shaders/$f', 'in');
        expect(ins, isNotEmpty);
        expect(ins, outs.sublist(0, ins.length),
            reason: '$f must declare the vertex outputs in the same order');
      });
    }
  }
}
