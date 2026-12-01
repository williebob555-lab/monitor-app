import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_core/src/panelart/palette.dart' show allColours;
import 'package:test/test.dart';

/// A plain 1U switch drawn at 4 px/mm: light chassis, two rows of six
/// RJ45 openings (latch notch outward), one lit green LED.
img.Image switchFront() {
  const k = 4.0;
  final im = img.Image(width: (rackWidthMm * k).round(), height: (unitMm * k).round())..clear(img.ColorRgb8(200, 202, 205));
  void box(double x, double y, double w, double h, img.Color c) =>
      img.fillRect(im, x1: (x * k).round(), y1: (y * k).round(), x2: ((x + w) * k).round() - 1, y2: ((y + h) * k).round() - 1, color: c);
  final black = img.ColorRgb8(15, 15, 15);
  for (var i = 0; i < 6; i++) {
    final x = 150 + i * 14.0;
    box(x, 9, 11.7, 7, black); // top row: notch on top
    box(x + 3.5, 7, 4.7, 2, black);
    box(x, 24, 11.7, 7, black); // bottom row: notch below
    box(x + 3.5, 31, 4.7, 2, black);
  }
  box(60, 20, 3, 3, img.ColorRgb8(40, 230, 60));
  return im;
}

void main() {
  test('a photo becomes a 1 px/mm panel in the shared palette, with its ports and LED found', () {
    final p = renderPanel(img.encodePng(switchFront()), PanelSpec(id: 'sw', wMm: rackWidthMm, hMm: unitMm));
    expect([p.canvas.w, p.canvas.h], [483, 44]);
    final ports = p.features.where((f) => f.kind == 'rj45').toList();
    expect(ports, hasLength(12));
    // Numbered down each column, then across: 1 top-left, 2 below it.
    final one = ports.firstWhere((f) => f.id == 'port1'), two = ports.firstWhere((f) => f.id == 'port2');
    expect(one.mm[0], closeTo(two.mm[0], 1));
    expect(one.mm[1], lessThan(two.mm[1]));
    expect(one.props['flip'], isTrue, reason: 'top-row latch notch is on top');
    expect(two.props['flip'], isNull);
    final leds = p.features.where((f) => f.kind == 'led').toList();
    expect(leds, hasLength(1));
    expect(leds.single.props['color'], 'green');
    expect(leds.single.mm[0], closeTo(60, 1.5));
    final palette = allColours.toSet();
    expect(p.canvas.px.where((c) => c >= 0 && !palette.contains(c)), isEmpty, reason: 'every pixel is a palette colour');
  });

  test('declared parts (source pixels, repeated) replace found ones and keep their ids and binds', () {
    final spec = PanelSpec.fromJson({
      'id': 'sw',
      'u': 1,
      'features': [
        {'id': 'p', 'kind': 'rj45', 'src': [600, 36, 47, 36], 'repeat': {'n': 6, 'dx': 56}, 'label': 'Port #', 'bind': 'net.port#'},
        {'id': 'lcd', 'kind': 'screen', 'mm': [300, 10, 60, 14], 'text': 'HELLO'},
      ],
    });
    final p = renderPanel(img.encodePng(switchFront()), spec);
    final declared = p.features.where((f) => f.src == 'declared').toList();
    expect(declared.map((f) => f.id), [for (var i = 1; i <= 6; i++) 'p$i', 'lcd']);
    expect(declared[2].props['label'], 'Port 3');
    expect(declared[1].mm[0] - declared[0].mm[0], closeTo(14, 0.1));
    // The six declared top-row ports took the place of the found ones.
    expect(p.features.where((f) => f.kind == 'rj45' && f.src == 'detected'), hasLength(6));
    final j = jsonDecode(jsonEncode(p.toJson())) as Map;
    final lcd = (j['features'] as List).firstWhere((f) => f['id'] == 'lcd') as Map;
    expect(lcd['px'], [300, 10, 60, 14]);
    expect(lcd['text'], 'HELLO');
    expect(j['sizePx'], [483, 44]);
  });

  test('corners straighten a photo taken at an angle', () {
    // The same switch, skewed (shot from below and to the side) inside a bigger picture.
    final flat = switchFront();
    final out = img.Image(width: 2400, height: 400)..clear(img.ColorRgb8(90, 60, 40));
    const tl = [100.0, 120.0], tr = [2300.0, 60.0], br = [2300.0, 330.0], bl = [100.0, 390.0];
    for (var y = 0; y < out.height; y++) {
      for (var x = 0; x < out.width; x++) {
        // Inverse bilinear is enough for the test: find u along x, then v
        // between the top and bottom edges at that u.
        final u = (x - tl[0]) / (tr[0] - tl[0]);
        if (u < 0 || u > 1) continue;
        final top = tl[1] + (tr[1] - tl[1]) * u, bottom = bl[1] + (br[1] - bl[1]) * u;
        final v = (y - top) / (bottom - top);
        if (v < 0 || v > 1) continue;
        out.setPixel(x, y, flat.getPixel((u * (flat.width - 1)).round(), (v * (flat.height - 1)).round()));
      }
    }
    final p = renderPanel(img.encodePng(out), PanelSpec(id: 'sw', wMm: rackWidthMm, hMm: unitMm, corners: [tl, tr, br, bl]));
    expect(p.features.where((f) => f.kind == 'rj45'), hasLength(12));
    expect(p.canvas.px.where((c) => c < 0), isEmpty, reason: 'nothing outside the panel was sampled');
  });

  test('product with a confirmed front photo gets panel files once', () async {
    final root = Directory.systemTemp.createTempSync('panelart').path;
    final store = ProductStore(root, 'me');
    store.put(Product(id: 'sw', name: 'Switch', maker: 'Acme', model: 'S1', specs: {'rackUnits': Prop(1)}));
    Directory('$root/model/products/sw').createSync(recursive: true);
    File('$root/model/products/sw/front.jpg').writeAsBytesSync(img.encodeJpg(switchFront(), quality: 92));
    File('$root/model/products/sw/front.json').writeAsStringSync(jsonEncode({'status': 'confirmed'}));
    final first = await updateProductPanels(root, store);
    expect(first.single, startsWith('panel: Switch: drawn'));
    final j = jsonDecode(File('$root/model/products/sw/panel/panel.json').readAsStringSync()) as Map;
    expect(j['sizePx'], [483, 44]);
    expect(File('$root/model/products/sw/panel/panel.png').existsSync(), isTrue);
    expect(await updateProductPanels(root, store), isEmpty, reason: 'up to date');
    Directory(root).deleteSync(recursive: true);
  });
}
