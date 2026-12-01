import 'package:monitor_core/src/agent/netcheck.dart';
import 'package:test/test.dart';

void main() {
  test('candidates run at once; list order decides; one timeout in total', () async {
    Future<String?> slow(String? v, int ms) => Future.delayed(Duration(milliseconds: ms), () => v);
    final sw = Stopwatch()..start();
    final r = await NetCheck.inOrder([slow(null, 300), slow(null, 300), slow('third', 10)]);
    expect(r, 'third');
    expect(sw.elapsedMilliseconds, lessThan(550)); // not 610
    expect(await NetCheck.inOrder([slow('first', 50), slow('second', 1)]), 'first');
    expect(await NetCheck.inOrder<String>([slow(null, 1)]), isNull);
  });
}
