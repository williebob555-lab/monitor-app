import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

void main() {
  RoomObject thing(String id, String kind, double a, double b, {String? on, String? observes}) =>
      RoomObject(id: id, kind: kind, name: id, a: a, b: b, w: 400, d: 400, h: 400, on: on, observes: observes);

  test('places: home first; a laptop and the phone on it move to the dorm room together, onto its free floor', () {
    final home = Room(id: 'room', name: 'My room', left: 3600, right: 3600)
      ..objects.addAll([thing('desk', 'desk', 800, 800), thing('lap', 'laptop', 800, 800, on: 'desk', observes: 'l1'), thing('pixel', 'phone', 800, 800, on: 'lap', observes: 'p1')]);
    final dorm = Room(id: 'dorm-room', name: 'Dorm room', place: 'dorm', left: 3000, right: 2400)
      ..objects.addAll([thing('bed', 'bed', 1500, 1200), thing('pixel', 'plant', 200, 200)]);
    final store = Room(id: 'store', name: 'Store', layout: 'closed', place: 'dorm');
    expect(placesOf([dorm, home]), ['home', 'dorm']);
    expect(placeName('my-dorm'), 'My dorm');
    expect(placeId('  My Dorm! '), 'my-dorm');
    expect(mainRoomOf([store, dorm], 'dorm')!.id, 'dorm-room');
    expect(placeOfDevice([home, dorm], 'p1'), 'home');

    final moved = moveToRoom(home, home.object('lap')!, dorm);
    expect(moved.map((x) => x.observes), ['l1', 'p1']);
    expect(home.objects.map((x) => x.id), ['desk']);
    final lap = dorm.objects.firstWhere((x) => x.observes == 'l1');
    final phone = dorm.objects.firstWhere((x) => x.observes == 'p1');
    expect(lap.on, isNull, reason: 'it stands on the floor there');
    expect(phone.id, isNot('pixel'), reason: 'the dorm already has a thing called pixel');
    expect(phone.on, lap.id);
    expect((phone.a, phone.b), (lap.a, lap.b));
    expect(collisions(dorm, lap), isEmpty);
    expect(placeOfDevice([home, dorm], 'p1'), 'dorm');
  });
}
