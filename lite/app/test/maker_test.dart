import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/maker.dart';

void main() {
  testWidgets('make a thing: a lamp on a box, dragged wider, coloured, named, owned; it comes back as a valid made shape', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ShapeDef? made;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => TextButton(onPressed: () async => made = await makeThing(context, me: 'test'), child: const Text('go'))),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    // Drag the box 100 px wider: 200 mm.
    await tester.drag(find.byKey(const Key('maker-wide')), const Offset(100, 0));
    await tester.pump();
    // (The first few pixels only start the drag.)
    final wide = find.textContaining(RegExp(r'^Wide  \d+ mm$'));
    final mm = int.parse(RegExp(r'\d+').firstMatch((tester.widget<Text>(wide)).data!)!.group(0)!);
    expect(mm, inInclusiveRange(440, 500));
    await tester.tap(find.byKey(const Key('maker-add-top')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('maker-prim-cylinder')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('maker-colour-amber.3')));
    await tester.tap(find.byKey(const Key('maker-colour-amber.3')));
    await tester.ensureVisible(find.byKey(const Key('maker-name')));
    await tester.enterText(find.byKey(const Key('maker-name')), 'Bedside lamp');
    await tester.ensureVisible(find.byKey(const Key('maker-kind-lamp')));
    await tester.tap(find.byKey(const Key('maker-kind-lamp')));
    await tester.ensureVisible(find.byKey(const Key('maker-owned')));
    await tester.tap(find.byKey(const Key('maker-owned')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('maker-save')));
    await tester.pumpAndSettle();
    final s = made!;
    expect(s.name, 'Bedside lamp');
    expect(s.id, startsWith('made-bedside-lamp'));
    expect(s.kind, 'lamp');
    expect(s.tags, ['made', 'owned']);
    expect(s.parts.map((p) => p.shape), ['box', 'cylinder']);
    expect(s.size, (mm.toDouble(), 300.0, 450.0));
    expect(s.palette.values, contains('amber.3'));
    expect(validateShape(s.toJson()), isEmpty);
    expect(ShapeLibrary.active.shapes[s.id], same(s));
  });
}
