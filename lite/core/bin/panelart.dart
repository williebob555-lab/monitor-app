import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:monitor_core/src/panelart/kit.dart';
import 'package:monitor_core/src/panelart/panelart.dart';

/// Rack panel pixel art from the command line.
///
///   dart run bin/panelart.dart <spec.panel.json> [out-dir] [--compare sheet.png]
///   dart run bin/panelart.dart kit ../style
///   dart run bin/panelart.dart <image> --u 2 [--width-mm 482.6] [out-dir] [--compare sheet.png]
///
/// With an image and a size only, parts are found automatically; write a
/// spec (lite/FORMAT.md "Panel art") to name, add or correct them.
void main(List<String> args) {
  if (args.isNotEmpty && args[0] == 'kit') {
    // The app-wide style kit: palette, fonts, parts, UI pieces.
    writeStyleKit(args.length > 1 ? args[1] : '../style');
    stdout.writeln('style kit written');
    return;
  }
  String? compare, out;
  double? u, widthMm, heightMm;
  final rest = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--compare':
        compare = args[++i];
      case '--u':
        u = double.parse(args[++i]);
      case '--width-mm':
        widthMm = double.parse(args[++i]);
      case '--height-mm':
        heightMm = double.parse(args[++i]);
      default:
        rest.add(args[i]);
    }
  }
  if (rest.isEmpty) {
    stderr.writeln('usage: panelart <spec.panel.json | image --u N> [out-dir] [--compare sheet.png]');
    exit(64);
  }
  final input = rest[0];
  final Panel p;
  final String imagePath;
  if (input.endsWith('.json')) {
    out = rest.length > 1 ? rest[1] : input.replaceAll(RegExp(r'(\.panel)?\.json$'), '');
    p = renderSpecFile(input, out);
    final spec = p.spec;
    imagePath = spec.image!.startsWith('/') ? spec.image! : '${File(input).parent.path}/${spec.image}';
  } else {
    imagePath = input;
    final name = input.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    out = rest.length > 1 ? rest[1] : name;
    final spec = PanelSpec.fromJson({'id': name, 'image': input, if (u != null) 'u': u, if (widthMm != null) 'widthMm': widthMm, if (heightMm != null) 'sizeMm': [widthMm ?? rackWidthMm, heightMm]});
    p = renderPanel(File(input).readAsBytesSync(), spec);
    writePanel(p, out);
  }
  final kinds = <String, int>{};
  for (final f in p.features) {
    kinds['${f.kind} (${f.src})'] = (kinds['${f.kind} (${f.src})'] ?? 0) + 1;
  }
  stdout.writeln('${p.spec.id}: ${p.canvas.w} x ${p.canvas.h} px -> $out; ${kinds.entries.map((e) => '${e.value} ${e.key}').join(', ')}');
  if (compare != null) {
    // Before above, after below, same width, for a quick look.
    final before = img.decodeImage(File(imagePath).readAsBytesSync())!;
    final after = img.decodePng(File('$out/preview.png').readAsBytesSync())!;
    final w = after.width;
    final b = img.copyResize(before, width: w, interpolation: img.Interpolation.average);
    final sheet = img.Image(width: w, height: b.height + after.height + 12, numChannels: 4);
    img.fill(sheet, color: img.ColorRgba8(40, 42, 46, 255));
    img.compositeImage(sheet, b, dstX: 0, dstY: 0);
    img.compositeImage(sheet, after, dstX: 0, dstY: b.height + 12);
    File(compare).writeAsBytesSync(img.encodePng(sheet));
  }
}
