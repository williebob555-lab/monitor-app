import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  test('a made thing: a cabinet with a drawer box beside it and a lamp on top saves as a valid shape that stands things on its top', () {
    final d = ShapeDraft();
    d.resize(300, 100, 400); // 600 x 400 x 700 cabinet
    d.add('box', Snap.right);
    expect(d.part.at, (450.0, 0.0, 0.0));
    d.picked = 0;
    d.add('cylinder', Snap.top);
    expect(d.part.at.$3, 700);
    d.part.colour = 'amber.3';
    // Growing the cabinet keeps the lamp on its top and the side box against it.
    d.picked = 0;
    d.resize(100, 0, 50);
    expect(d.parts[2].at.$3, 750);
    expect(d.parts[1].at.$1, 500);
    final s = d.toShape(id: madeShapeId('My cabinet', {}), name: 'My cabinet', own: 'owned');
    expect(s.id, 'made-my-cabinet');
    expect(validateShape(s.toJson()), isEmpty);
    expect(s.tags, ['made', 'owned']);
    expect(s.size.$3, 750 + 350);
    // Centred: the box around the parts runs from -w/2 to w/2.
    final xs = [for (final p in s.parts) p.at.$1 - p.size.$1 / 2];
    expect(xs.reduce((a, b) => a < b ? a : b), closeTo(-s.size.$1 / 2, .1));
    expect(s.snaps.single.at.$3, 750 + 350, reason: 'the lamp top is the highest flat top');
    expect(s.palette.values.toSet(), {'grey.6', 'amber.3'});
    // It reads back the same, and a draft of it gives the same shape.
    expect(ShapeDef.parse(s.toJson())!.toJson(), s.toJson());
    expect(ShapeDraft.of(s).toShape(id: s.id, name: s.name, own: 'owned').toJson(), s.toJson());
  });

  test('removing a part brings down what stood on it; nothing goes below the floor or under 5 mm', () {
    final d = ShapeDraft();
    d.add('box', Snap.top);
    d.add('box', Snap.top);
    d.picked = 1;
    d.remove();
    expect(d.parts[1].at.$3, 300);
    d.move(0, 0, -5000);
    expect(d.part.at.$3, 0);
    d.resize(-9999, 0, 0);
    expect(d.part.size.$1, ShapeDraft.minMm);
    d.remove();
    d.remove();
    expect(d.parts, hasLength(1));
    expect(madeShapeId('!!', {'made-thing'}), 'made-thing-2');
  });
}
