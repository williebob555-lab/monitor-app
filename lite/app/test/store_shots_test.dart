// First-person pictures of the music store, for reviewing the look (not a
// check). Skipped unless STORE_SHOTS is set to an output folder:
//
//   STORE_SHOTS=/tmp/store flutter test test/store_shots_test.dart
//
// STORE_SHOTS_SIZE=WxH (logical px, default 412x915) and STORE_SHOTS_DPR.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/room/pixels.dart';
import 'package:monitor_lite/src/room/scene.dart';
import 'package:monitor_lite/src/room/shapes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['STORE_SHOTS'];
  final sz = (Platform.environment['STORE_SHOTS_SIZE'] ?? '412x915').split('x').map(double.parse).toList();
  final dpr = double.parse(Platform.environment['STORE_SHOTS_DPR'] ?? '2');

  test('store first-person pictures', () async {
    await Textures.loadAll();
    await loadShapes(null, 'shots');
    final room = musicStore(ShapeLibrary.active);
    // ignore: avoid_print
    print("objects: ${room.objects.length} shapes: ${ShapeLibrary.active.shapes.length}");
    Directory(out!).createSync(recursive: true);
    final size = ui.Size(sz[0], sz[1]);
    final views = storeViews(room);
    for (final (name, eye, yaw, pitch) in views) {
      final cam = RoomCamera.firstPerson(eye: eye, yaw: yaw, pitch: pitch, height: size.height);
      final painter = RoomPainter(room: room, cam: cam, live: RoomLive(level: (_) => null, value: (_, _) => null, name: (_) => null), panels: const {}, dpr: dpr, pixel: RoomPainter.pixelFor(size));
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec)..scale(dpr);
      painter.paint(c, size);
      final img = await rec.endRecording().toImage((size.width * dpr).round(), (size.height * dpr).round());
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
  }, skip: out == null ? 'set STORE_SHOTS to an output folder' : false);
}
