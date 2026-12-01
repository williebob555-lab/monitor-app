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
  void box(double x, double y, double w, double h, img.Color c) => img.fillRect(im, x1: (x * k).round(), y1: (y * k).round(), x2: ((x + w) * k).round() - 1, y2: ((y + h) * k).round() - 1, color: c);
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

/// A dark 1U audio interface drawn at 4 px/mm, nothing declared: a metal
/// knob, a 1/4 in jack (dark socket in a ring), a combo jack, an outlined
/// button with lettering and a colourful screen.
img.Image audioFront() {
  const k = 4.0;
  final im = img.Image(width: (rackWidthMm * k).round(), height: (unitMm * k).round())..clear(img.ColorRgb8(52, 54, 58));
  void disc(double cx, double cy, double r, img.Color c) => img.fillCircle(im, x: (cx * k).round(), y: (cy * k).round(), radius: (r * k).round(), color: c);
  disc(80, 15, 7, img.ColorRgb8(190, 192, 196)); // knob
  disc(110, 30, 5, img.ColorRgb8(120, 122, 126)); // jack nut
  disc(110, 30, 3.5, img.ColorRgb8(5, 5, 5)); // socket
  disc(150, 22, 12, img.ColorRgb8(10, 10, 10)); // combo housing
  disc(150, 22, 8.5, img.ColorRgb8(60, 62, 66)); // insert
  disc(150, 22, 2.5, img.ColorRgb8(5, 5, 5));
  // Button: a light rim around a dark face, with a word on it.
  img.fillRect(im, x1: (200 * k).round(), y1: (15 * k).round(), x2: (214 * k).round(), y2: (24 * k).round(), color: img.ColorRgb8(110, 112, 116));
  img.fillRect(im, x1: (200.6 * k).round(), y1: (15.6 * k).round(), x2: (213.4 * k).round(), y2: (23.4 * k).round(), color: img.ColorRgb8(58, 62, 64));
  img.fillRect(im, x1: (203 * k).round(), y1: (18 * k).round(), x2: (211 * k).round(), y2: (21 * k).round(), color: img.ColorRgb8(80, 200, 230));
  // Screen: a black bezel with coloured meters.
  img.fillRect(im, x1: (260 * k).round(), y1: (6 * k).round(), x2: (330 * k).round(), y2: (38 * k).round(), color: img.ColorRgb8(5, 5, 8));
  for (var i = 0; i < 12; i++) {
    final c = i.isEven ? img.ColorRgb8(40, 200, 60) : img.ColorRgb8(230, 180, 30);
    img.fillRect(im, x1: ((264 + i * 5) * k).round(), y1: ((14 + i % 4 * 3) * k).round(), x2: ((267 + i * 5) * k).round(), y2: (34 * k).round(), color: c);
  }
  return im;
}

/// A dark 1U server drawn at 4 px/mm: rack ears with two holes each, and a
/// row of four drive bays, each a grey tray with a perforated grille and an
/// orange latch.
img.Image serverFront() {
  const k = 4.0;
  final im = img.Image(width: (rackWidthMm * k).round(), height: (unitMm * k).round())..clear(img.ColorRgb8(30, 32, 36));
  void rect(double x, double y, double w, double h, img.Color c) =>
      img.fillRect(im, x1: (x * k).round(), y1: (y * k).round(), x2: ((x + w) * k).round() - 1, y2: ((y + h) * k).round() - 1, color: c);
  for (final x in [4.0, 482.6 - 13]) {
    for (final y in [6.0, 33.0]) {
      rect(x, y, 9, 5, img.ColorRgb8(5, 5, 5));
    }
  }
  for (var b = 0; b < 4; b++) {
    final x0 = 60 + b * 90.0;
    rect(x0, 12, 84, 20, img.ColorRgb8(70, 72, 78));
    img.fillCircle(im, x: ((x0 + 7) * k).round(), y: (22 * k).round(), radius: (4 * k).round(), color: img.ColorRgb8(240, 120, 30));
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 14; col++) {
        img.fillCircle(im, x: ((x0 + 22 + col * 4 + row % 2 * 2) * k).round(), y: ((15.5 + row * 4) * k).round(), radius: (1.2 * k).round(), color: img.ColorRgb8(10, 10, 12));
      }
    }
  }
  return im;
}

void main() {
  test('a photo becomes a 2 px/mm panel in the shared palette, with its ports and LED found', () {
    final p = renderPanel(img.encodePng(switchFront()), PanelSpec(id: 'sw', wMm: rackWidthMm, hMm: unitMm));
    expect([p.canvas.w, p.canvas.h], [965, 89]);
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
        {
          'id': 'p',
          'kind': 'rj45',
          'src': [600, 36, 47, 36],
          'repeat': {'n': 6, 'dx': 56},
          'label': 'Port #',
          'bind': 'net.port#'
        },
        {
          'id': 'lcd',
          'kind': 'screen',
          'mm': [300, 10, 60, 14],
          'text': 'HELLO'
        },
      ],
    });
    final p = renderPanel(img.encodePng(switchFront()), spec);
    final declared = p.features.where((f) => f.src == 'declared').toList();
    expect(declared.map((f) => f.id), [for (var i = 1; i <= 6; i++) 'p$i', 'lcd']);
    expect(declared[2].props['label'], 'Port 3');
    expect(declared[1].mm[0] - declared[0].mm[0], closeTo(14, 0.6));
    // The six declared top-row ports took the place of the found ones.
    expect(p.features.where((f) => f.kind == 'rj45' && f.src == 'detected'), hasLength(6));
    final j = jsonDecode(jsonEncode(p.toJson())) as Map;
    final lcd = (j['features'] as List).firstWhere((f) => f['id'] == 'lcd') as Map;
    expect(lcd['px'], [600, 20, 120, 28]);
    expect(lcd['text'], 'HELLO');
    expect(j['sizePx'], [965, 89]);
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
    expect(j['sizePx'], [965, 89]);
    expect(File('$root/model/products/sw/panel/panel.png').existsSync(), isTrue);
    expect(await updateProductPanels(root, store), isEmpty, reason: 'up to date');
    Directory(root).deleteSync(recursive: true);
  });

  test('every part of a kind is the same size; ears get the standard hole', () {
    final im = switchFront();
    // Rack ears with two slots each, and ports drawn slightly different sizes.
    img.fillRect(im, x1: 20, y1: 30, x2: 52, y2: 50, color: img.ColorRgb8(15, 15, 15));
    img.fillRect(im, x1: 20, y1: 130, x2: 50, y2: 148, color: img.ColorRgb8(15, 15, 15));
    final p = renderPanel(img.encodePng(im), PanelSpec(id: 'sw', wMm: rackWidthMm, hMm: unitMm));
    final sizes = p.features.where((f) => f.kind == 'rj45').map((f) => '${f.px(2)[2]}x${f.px(2)[3]}').toSet();
    expect(sizes, {'24x20'});
    final holes = p.features.where((f) => f.kind == 'hole').toList();
    expect(holes, hasLength(2));
    expect(holes.map((f) => '${f.mm[2]}x${f.mm[3]}').toSet(), {'9.0x5.0'});
    expect(p.features.where((f) => f.kind == 'ear'), hasLength(1));
  });

  test('a logo is cut from the image in two colours, not retyped', () {
    final im = switchFront();
    // A white "L" on the chassis at 40..50 mm, 30..40 mm (4 px/mm).
    img.fillRect(im, x1: 160, y1: 120, x2: 166, y2: 159, color: img.ColorRgb8(250, 250, 250));
    img.fillRect(im, x1: 160, y1: 154, x2: 199, y2: 159, color: img.ColorRgb8(250, 250, 250));
    final p = renderPanel(
        img.encodePng(im),
        PanelSpec.fromJson({
          'id': 'sw',
          'u': 1,
          'features': [
            {
              'id': 'logo',
              'kind': 'logo',
              'mm': [39, 29, 12, 12]
            }
          ],
        }));
    // Top of the L's stem is ink; the empty top-right of its box is not.
    final c = p.canvas;
    expect(c.get(80, 62), isNot(c.get(98, 62)));
    expect(c.get(80, 62), c.get(96, 78), reason: 'stem and foot share the ink colour');
  });

  test('parts on a dark chassis are understood with no spec: knob, jack, combo, button, screen', () {
    final p = renderPanel(img.encodePng(audioFront()), PanelSpec(id: 'audio', wMm: rackWidthMm, hMm: unitMm));
    Feature at(double x, double y) =>
        p.features.firstWhere((f) => !const {'ear', 'plate', 'recess', 'logo', 'hole'}.contains(f.kind) && x >= f.mm[0] && x <= f.mm[0] + f.mm[2] && y >= f.mm[1] && y <= f.mm[1] + f.mm[3],
            orElse: () => Feature('none', 'none', [0, 0, 0, 0], 'none'));
    expect(at(80, 15).kind, 'knob');
    expect(at(110, 30).kind, 'trs');
    expect(at(150, 22).kind, 'combo');
    expect(at(207, 19.5).kind, 'button');
    expect(at(295, 22).kind, 'screen');
    expect(at(295, 22).props['trace'], isTrue);
    // The word on the button is traced from the picture, in its own colour.
    expect(p.features.where((f) => f.kind == 'logo' && f.props['on'] == at(207, 19.5).id), hasLength(1));
  });

  test('a picture dropped in panels/inbox is drawn with no spec, sized from its shape', () async {
    final root = Directory.systemTemp.createTempSync('inbox');
    addTearDown(() => root.deleteSync(recursive: true));
    final inbox = Directory('${root.path}/panels/inbox')..createSync(recursive: true);
    final pic = File('${inbox.path}/My Interface.png')..writeAsBytesSync(img.encodePng(audioFront()));
    pic.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 1)));
    final log = await updatePanelInbox(root.path);
    expect(log.single, startsWith('panel: My Interface: drawn'));
    final j = jsonDecode(File('${root.path}/panels/my-interface/panel.json').readAsStringSync()) as Map;
    expect(j['sizePx'], [965, 89], reason: 'a 1U picture is a 1U panel');
    expect((j['features'] as List).map((f) => (f as Map)['kind']), containsAll(['knob', 'combo', 'screen']));
    expect(await updatePanelInbox(root.path), isEmpty, reason: 'drawn once until the picture changes');
  });

  test('a row of grilles at a steady pitch is a row of drive bays, latch colour and all', () {
    final p = renderPanel(img.encodePng(serverFront()), PanelSpec(id: 'srv', wMm: rackWidthMm, hMm: unitMm));
    final bays = p.features.where((f) => f.kind == 'bay').toList();
    expect(bays, hasLength(4));
    expect(bays.first.mm[0] + bays.first.mm[2] / 2, closeTo(102, 6));
    expect('${bays.first.props['latch']}', startsWith('orange'));
  });

  test('the width comes from the picture: 19 in with ears, half-rack from parts at their real size', () {
    final server = renderAuto(img.encodePng(serverFront()), {'id': 'srv'});
    expect(server.spec.wMm, rackWidthMm, reason: 'ears with two holes at each end');
    expect(server.spec.hMm, closeTo(unitMm, 0.01));
    // The audio face cropped to half its width is a half-rack box: its
    // jacks and combo measure right only at 222 mm.
    final half = img.copyCrop(audioFront(), x: (60 * 4), y: 0, width: (222 * 4), height: (unitMm * 4).round());
    final p = renderAuto(img.encodePng(half), {'id': 'half'});
    expect(p.spec.wMm, 222);
    expect(p.features.map((f) => f.kind), containsAll(['combo', 'trs', 'knob']));
  });
}
