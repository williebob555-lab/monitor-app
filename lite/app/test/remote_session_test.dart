// The terminal's SSH path against a real SSH server. Skipped unless
// REMOTE_SSH_TEST is set to "<port>:<authorized_keys file>:<host pub file>"
// of a server on 127.0.0.1 that lets user "wilson" in with the keys in
// that file and echoes lines back as "echo: <line>":
//
//   python3 -m venv /tmp/v && /tmp/v/bin/pip install paramiko
//   touch /tmp/auth && /tmp/v/bin/python test/tools/ssh_test_server.py 2222 /tmp/auth /tmp/host.pub &
//   REMOTE_SSH_TEST=2222:/tmp/auth:/tmp/host.pub flutter test test/remote_session_test.dart test/remote_terminal_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:monitor_lite/src/remote/session.dart';

void main() {
  final env = Platform.environment['REMOTE_SSH_TEST']?.split(':');
  late Directory state;
  setUp(() => state = Directory.systemTemp.createTempSync('remote-state'));
  tearDown(() => state.deleteSync(recursive: true));

  RemoteTarget target({List<String> keys = const []}) => RemoteTarget(id: 'beta', name: 'wc-beta', ip: '127.0.0.1', hostKeys: keys, up: true);

  test('this device\'s own key: made once, kept private, signs in, the shell answers', () async {
    final (port, auth, hostPub) = (int.parse(env![0]), env[1], env[2]);
    final keys = RemoteKeys(state.path, 'wc tablet', home: '/nonexistent');
    final own = keys.own();
    expect(keys.own().publicLine, own.publicLine); // same key next time
    if (!Platform.isWindows) expect(File('${state.path}/remote/id_ed25519').statSync().modeString(), 'rw-------');
    File(auth).writeAsStringSync('${authorizedKeysLine(own.publicLine!, 'wc tablet')}\n');
    final published = fingerprintOfPublicKeyLine(File(hostPub).readAsStringSync())!;
    final client = await connectRemote(target(keys: [published]), user: 'wilson', key: own, pins: HostPins(state.path), confirmNewKey: (_) async => fail('published key must not be asked about'), port: port, allowAnyAddressForTests: true);
    final s = await client.shell();
    final out = StringBuffer();
    final got = Completer<void>();
    s.stdout.cast<List<int>>().transform(utf8.decoder).listen((d) {
      out.write(d);
      if (out.toString().contains('echo: uptime') && !got.isCompleted) got.complete();
    });
    s.write(utf8.encode('uptime\n'));
    await got.future.timeout(const Duration(seconds: 10));
    client.close();
  }, skip: env == null);

  test('first time: the fingerprint shown is the server\'s real one (core and dartssh2 agree), then pinned', () async {
    final (port, auth, hostPub) = (int.parse(env![0]), env[1], env[2]);
    final own = RemoteKeys(state.path, 'wc tablet', home: '/nonexistent').own();
    File(auth).writeAsStringSync('${own.publicLine}\n');
    final pins = HostPins(state.path);
    String? shown;
    final c = await connectRemote(target(), user: 'wilson', key: own, pins: pins, confirmNewKey: (fp) async {
      shown = fp;
      return true;
    }, port: port, allowAnyAddressForTests: true);
    c.close();
    expect(shown, fingerprintOfPublicKeyLine(File(hostPub).readAsStringSync()));
    expect(pins['beta'], shown);
    // Next time it is known: not asked again.
    final c2 = await connectRemote(target(), user: 'wilson', key: own, pins: pins, confirmNewKey: (_) async => fail('pinned key asked again'), port: port, allowAnyAddressForTests: true);
    c2.close();
  }, skip: env == null);

  test('a changed key is refused with a sentence; a declined first key does not connect', () async {
    final (port, auth, _) = (int.parse(env![0]), env[1], env[2]);
    final own = RemoteKeys(state.path, 'wc tablet', home: '/nonexistent').own();
    File(auth).writeAsStringSync('${own.publicLine}\n');
    final pins = HostPins(state.path)..pin('beta', 'SHA256:someoneelse');
    await expectLater(
      connectRemote(target(), user: 'wilson', key: own, pins: pins, confirmNewKey: (_) async => true, port: port, allowAnyAddressForTests: true),
      throwsA(isA<RemoteRefused>().having((e) => e.message, 'message', contains('different key'))),
    );
    await expectLater(
      connectRemote(target(keys: ['SHA256:notthisone']), user: 'wilson', key: own, pins: HostPins(state.path), confirmNewKey: (_) async => true, port: port, allowAnyAddressForTests: true),
      throwsA(isA<RemoteRefused>()),
    );
    final fresh = Directory('${state.path}/fresh')..createSync();
    await expectLater(
      connectRemote(target(), user: 'wilson', key: own, pins: HostPins(fresh.path), confirmNewKey: (_) async => false, port: port, allowAnyAddressForTests: true),
      throwsA(isA<RemoteRefused>().having((e) => e.message, 'message', contains('not accepted'))),
    );
    expect(HostPins(fresh.path)['beta'], isNull);
  }, skip: env == null);

  test('a key the computer does not know is refused, with the line to add', () async {
    final (port, auth, hostPub) = (int.parse(env![0]), env[1], env[2]);
    File(auth).writeAsStringSync('');
    final own = RemoteKeys(state.path, 'wc tablet', home: '/nonexistent').own();
    await expectLater(
      connectRemote(target(keys: [fingerprintOfPublicKeyLine(File(hostPub).readAsStringSync())!]), user: 'wilson', key: own, pins: HostPins(state.path), confirmNewKey: (_) async => true, port: port, allowAnyAddressForTests: true),
      throwsA(isA<RemoteRefused>().having((e) => e.message, 'message', contains('authorized_keys'))),
    );
  }, skip: env == null);

  test('never to an address off the tailnet, whatever the target says', () async {
    final own = RemoteKeys(state.path, 'x', home: '/nonexistent').own();
    await expectLater(
      connectRemote(target(), user: 'wilson', key: own, pins: HostPins(state.path), confirmNewKey: (_) async => true),
      throwsA(isA<RemoteRefused>().having((e) => e.message, 'message', contains('not on the tailnet'))),
    );
  });

  test('the shared key on a computer is read in place, and nothing new is made', () {
    final home = Directory('${state.path}/home/.ssh')..createSync(recursive: true);
    final keys = RemoteKeys(state.path, 'laptop', home: '${state.path}/home');
    expect(keys.shared(), isNull);
    // Any valid OpenSSH private key will do: this device's own, copied.
    final own = RemoteKeys('${state.path}/other', 'x').own();
    File('${home.path}/id_ed25519').writeAsStringSync(File('${state.path}/other/remote/id_ed25519').readAsStringSync());
    final shared = keys.shared()!;
    expect(shared.source, '~/.ssh/id_ed25519');
    expect(shared.publicLine, isNull);
    expect(own.pairs, hasLength(1));
    expect(keys.hasOwn, isFalse); // reading the shared key made nothing new
  });
}
