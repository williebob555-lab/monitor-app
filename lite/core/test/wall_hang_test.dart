import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  Room room() => Room(id: 'r', name: 'Room', left: 3600, right: 3000);

  test('nothing slides behind the walls', () {
    final r = room();
    final o = RoomObject(id: 'b', kind: 'box', name: 'Box', a: 1000, b: 1000, w: 400, d: 400, h: 400);
    r.objects.add(o);
    moveClear(r, o, -500, 5000);
    expect(o.a, 200);
    expect(o.b, 2800);
  });

  test('the wall under the finger on the corner view, and the floor in front of it', () {
    final r = room();
    final cam = roomViewpoint(r, 800, 600);
    // A point high on the left wall (b = 0) lands on it, along and up.
    final (x, y, _) = cam.project((1500, 0, 1800));
    final w = wallAt(r, cam, x, y)!;
    expect(w.wall, 'left');
    expect(w.along, closeTo(1500, 1));
    expect(w.z, closeTo(1800, 1));
    final (x2, y2, _) = cam.project((0, 1200, 900));
    final w2 = wallAt(r, cam, x2, y2)!;
    expect(w2.wall, 'right');
    expect(w2.along, closeTo(1200, 1));
    // The middle of the floor is not a wall.
    final (fx, fy, _) = cam.project((1800, 1500, 0));
    expect(wallAt(r, cam, fx, fy), isNull);
  });

  test('a speaker hung on a wall stays there, is not floating, and comes back down', () {
    final r = room();
    final o = RoomObject(id: 's', kind: 'speaker', name: 'Speaker', a: 1000, b: 1000, w: 200, d: 250, h: 330);
    r.objects.add(o);
    expect(canHang(o), isTrue);
    hangOn(r, o, 'right', 900, 1600);
    expect((o.a, o.b, o.rot), (125.0, 900.0, 90.0));
    expect(o.z, closeTo(1600 - 165, 10));
    expect(hangs(o), isTrue);
    expect(surfaceUnder(r, o), isNull);
    expect(checkRoomReality(r).where((p) => p.rule == 'supported'), isEmpty);
    settleRoom(r);
    expect(o.z, greaterThan(1000));
    // Saved and read back, it is still on the wall.
    final back = RoomObject.fromJson(o.toJson())!;
    expect(hangs(back), isTrue);
    unhang(o);
    expect((hangs(o), o.z), (false, 0.0));
    // Furniture never goes up.
    expect(canHang(RoomObject(id: 'd', kind: 'desk', name: 'Desk', a: 0, b: 0, w: 1200, d: 600, h: 740)), isFalse);
  });

  test('things saved behind a wall come back inside on load, with what is on them; doors stay in the wall', () {
    final r = room();
    final desk = RoomObject(id: 'desk', kind: 'desk', name: 'Desk', a: -500, b: 1500, w: 1200, d: 600, h: 740);
    final lamp = RoomObject(id: 'lamp', kind: 'lamp', name: 'Lamp', a: -500, b: 1500, w: 200, d: 200, h: 400, on: 'desk');
    final door = RoomObject(id: 'door', kind: 'door', name: 'Door', a: 1000, b: 0, w: 900, d: 60, h: 2000);
    r.objects.addAll([desk, lamp, door]);
    expect(bringInside(r).map((o) => o.id), ['desk']);
    expect(desk.a, 600);
    expect((lamp.a, lamp.b), (desk.a, desk.b));
    expect((door.a, door.b), (1000.0, 0.0));
    expect(bringInside(r), isEmpty);
  });

  test('a door or window left out in the room goes into a wall, beside the openings already there', () {
    final r = room();
    final win1 = RoomObject(id: 'w1', kind: 'window', name: 'Window', a: 20, b: 750, w: 1200, d: 40, h: 1200, rot: 90, z: 900);
    final win2 = RoomObject(id: 'w2', kind: 'window', name: 'Window', a: 1800, b: 1500, w: 1200, d: 40, h: 1200);
    final door = RoomObject(id: 'd', kind: 'door', name: 'Door', a: 1800, b: 1500, w: 850, d: 40, h: 2050);
    // Added three times mid-floor, because nothing showed: one comes in.
    final again = [for (var i = 3; i < 5; i++) RoomObject(id: 'w$i', kind: 'window', name: 'Window', a: 1800, b: 1500, w: 1200, d: 40, h: 1200)];
    r.objects.addAll([win1, win2, door, ...again]);
    expect(bringInside(r).map((o) => o.id), ['w2', 'd']);
    expect(r.objects.map((o) => o.id), ['w1', 'w2', 'd']);
    expect((openingWall(win2), win2.z, win2.b), ('right', 900.0, 2180.0)); // mid the free stretch past the first window
    expect((openingWall(door), door.z, door.a), ('left', 0.0, 1800.0));
    expect(openingOn(r, 'right', 2300, 1500)?.id, 'w2');
    expect(openingOn(r, 'right', 2300, 500), isNull);
  });
}
