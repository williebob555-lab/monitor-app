import 'dart:convert';
import 'dart:io';

import 'package:monitor_core/monitor_core.dart';
import 'package:test/test.dart';

// A real ed25519 public key line (generated for this test, not anyone's).
const _pub = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl test@example';

void main() {
  test('only tailnet addresses: 100.64.0.0/10 and fd7a:115c:a1e0::/48', () {
    expect(isTailnetAddress('100.64.0.1'), isTrue);
    expect(isTailnetAddress('100.127.255.254'), isTrue);
    expect(isTailnetAddress('100.128.0.1'), isFalse);
    expect(isTailnetAddress('100.63.255.255'), isFalse);
    expect(isTailnetAddress('192.168.1.10'), isFalse);
    expect(isTailnetAddress('8.8.8.8'), isFalse);
    expect(isTailnetAddress('fd7a:115c:a1e0::1'), isTrue);
    expect(isTailnetAddress('fd7a:115c:a1e1::1'), isFalse);
    expect(isTailnetAddress('wc-alpha'), isFalse);
    expect(isTailnetAddress(null), isFalse);
  });

  test('fingerprints are SHA256 of the key blob, unpadded (cross-checked with dartssh2 in the app tests)', () {
    final fp = fingerprintOfPublicKeyLine(_pub)!;
    expect(fp, startsWith('SHA256:'));
    expect(fp.length, 'SHA256:'.length + 43);
    expect(fp, isNot(contains('=')));
    expect(fingerprintOfPublicKeyLine('garbage'), isNull);
  });

  test('host keys are read from the public files only and published as a reading', () {
    final d = Directory.systemTemp.createTempSync('ssh');
    addTearDown(() => d.deleteSync(recursive: true));
    File('${d.path}/ssh_host_ed25519_key.pub').writeAsStringSync(_pub);
    File('${d.path}/ssh_host_ed25519_key').writeAsStringSync('PRIVATE - must never be read');
    File('${d.path}/sshd_config').writeAsStringSync('Port 22');
    final fps = readHostKeyFingerprints(dirs: [d.path, '/nonexistent']);
    expect(fps, [fingerprintOfPublicKeyLine(_pub)]);
    final r = Report(id: 'a', name: 'wc-alpha', kind: 'linux', time: DateTime.utc(2026), readings: [hostKeysReading(fps)!]);
    final back = Report.tryParse(jsonDecode(jsonEncode(r.toJson())))!;
    expect(publishedHostKeys(back), fps);
  });

  test('only the named computers, on the tailnet, are targets', () {
    Report pc(String name, String? ip, {String kind = 'linux'}) => Report(id: name, name: name, kind: kind, time: DateTime.utc(2026), tailscaleIp: ip);
    expect(whyNotRemote(pc('wc-alpha', '100.101.1.2'), defaultRemoteTargets), isNull);
    expect(whyNotRemote(pc('wc-laptop', '100.101.1.3'), defaultRemoteTargets), contains('not one of'));
    expect(whyNotRemote(pc('wc-beta', null), defaultRemoteTargets), contains('tailnet address'));
    expect(whyNotRemote(pc('wc-beta', '192.168.1.4'), defaultRemoteTargets), contains('not on the tailnet'));
    expect(remoteTarget(pc('wc-desktop', '100.101.1.5'), defaultRemoteTargets, up: true)!.ip, '100.101.1.5');
    final root = Directory.systemTemp.createTempSync('remote');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(remoteTargetNames(root.path), defaultRemoteTargets);
    File('${root.path}/model/remote.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"targets": ["wc-beta"]}');
    expect(remoteTargetNames(root.path), ['wc-beta']);
  });

  test('a host key is trusted when published or pinned, asked about the first time, refused when changed', () {
    expect(checkHostKey('SHA256:a', published: ['SHA256:a', 'SHA256:b']), HostKeyVerdict.known);
    expect(checkHostKey('SHA256:x', published: ['SHA256:a']), HostKeyVerdict.changed);
    // Published wins over an old pin.
    expect(checkHostKey('SHA256:x', published: ['SHA256:a'], pinned: 'SHA256:x'), HostKeyVerdict.changed);
    expect(checkHostKey('SHA256:a', published: const []), HostKeyVerdict.firstTime);
    expect(checkHostKey('SHA256:a', published: const [], pinned: 'SHA256:a'), HostKeyVerdict.known);
    expect(checkHostKey('SHA256:b', published: const [], pinned: 'SHA256:a'), HostKeyVerdict.changed);
    expect(changedKeySentence('wc-beta'), contains('not opened'));
  });

  test('the authorized_keys line works only from the tailnet and names the device', () {
    expect(authorizedKeysLine(_pub, 'wc Tablet'), 'from="100.64.0.0/10,fd7a:115c:a1e0::/48" ssh-ed25519 ${_pub.split(' ')[1]} monitor-app:wc-tablet');
  });

  test('desktop: Guacamole on beta\'s tailnet address unless remote.json says otherwise', () {
    expect(guacamoleBase(hostIp: '100.70.1.2').$1.toString(), 'http://100.70.1.2:8085/guacamole/');
    expect(guacamoleBase(hostIp: 'fd7a:115c:a1e0::5').$1!.host, 'fd7a:115c:a1e0::5');
    expect(guacamoleBase(hostIp: null).$2, contains('wc-beta has not published'));
    expect(guacamoleBase(hostIp: '192.168.1.4').$2, contains('not on the tailnet'));
    expect(guacamoleBase(setting: 'http://100.70.1.9:9000/g').$1.toString(), 'http://100.70.1.9:9000/g/');
    expect(guacamoleBase(setting: 'https://guac.example.com/', hostIp: '100.70.1.2').$2, contains('not on the tailnet'));
    expect(guacamoleBase(setting: 'not a url').$2, contains('not a web address'));
  });

  test('desktop: only the named desktops, and the client link Guacamole expects', () {
    final d = Directory.systemTemp.createTempSync('rj');
    addTearDown(() => d.deleteSync(recursive: true));
    expect(desktopNames(d.path), ['wc-desktop']);
    expect(whyNoDesktop('wc-alpha', ['wc-desktop']), contains('wc-alpha has the terminal'));
    expect(whyNoDesktop('wc-desktop', ['wc-desktop']), isNull);
    Directory('${d.path}/model').createSync();
    File('${d.path}/model/remote.json').writeAsStringSync('{"desktops": ["wc-desktop", "wc-laptop-f"], "guacamole": "http://100.70.1.9:8085/guacamole/"}');
    expect(desktopNames(d.path), ['wc-desktop', 'wc-laptop-f']);
    expect(guacamoleSetting(d.path), 'http://100.70.1.9:8085/guacamole/');
    final u = guacamoleClientUrl(Uri.parse('http://100.70.1.2:8085/guacamole/'), 'wc-desktop');
    expect(u.toString(), startsWith('http://100.70.1.2:8085/guacamole/#/client/'));
    expect(utf8.decode(base64.decode(u.fragment.substring('/client/'.length))), 'wc-desktop\u0000c\u0000default');
  });
}
