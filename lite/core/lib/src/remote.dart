import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'report.dart';

/// Remote screen (docs/REMOTE-SCREEN.md, roadmap 31d): the rules a session
/// must pass before the app opens one. Pure checks, so they are tested
/// here; the app wraps dartssh2 + xterm.dart (terminal) and Guacamole on
/// wc-beta (desktop) and only connects when these say yes.
///
/// * Only to a tailnet address the computer published itself (`ts.ip`):
///   100.64.0.0/10 or fd7a:115c:a1e0::/48. Nothing else, ever.
/// * Only to the computers Wilson named (2026-12-01): wc-alpha, wc-beta,
///   wc-desktop, or `model/remote.json` `{"targets": [names]}`.
/// * Host keys pinned: the key offered must be one the computer published
///   (`ssh.hostKeys` reading, public fingerprints only), or one this device
///   pinned before. A first key with nothing published is shown to the
///   person to accept; a changed key is refused with a plain sentence.
/// * Keys, passwords and session data never go into the shared folder.

const defaultRemoteTargets = ['wc-alpha', 'wc-beta', 'wc-desktop'];

/// Idle sessions close after this long without input.
const remoteIdle = Duration(minutes: 10);

/// True for a Tailscale/Headscale address.
bool isTailnetAddress(String? ip) {
  if (ip == null) return false;
  final a = InternetAddress.tryParse(ip.trim());
  if (a == null) return false;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) return b[0] == 100 && (b[1] & 0xC0) == 64;
  return b.length == 16 && b[0] == 0xfd && b[1] == 0x7a && b[2] == 0x11 && b[3] == 0x5c && b[4] == 0xa1 && b[5] == 0xe0;
}

/// OpenSSH SHA256 fingerprint (`SHA256:<base64, no padding>`) of a public
/// key blob, as `ssh-keygen -l` prints it.
String sshFingerprint(List<int> keyBlob) => 'SHA256:${base64.encode(sha256.convert(keyBlob).bytes).replaceAll('=', '')}';

/// The fingerprint of one `ssh-ed25519 AAAA... comment` line, or null.
String? fingerprintOfPublicKeyLine(String line) {
  final parts = line.trim().split(RegExp(r'\s+'));
  if (parts.length < 2) return null;
  try {
    return sshFingerprint(base64.decode(parts[1]));
  } catch (_) {
    return null;
  }
}

/// The fingerprints of this computer's SSH host keys, read from the public
/// key files (the host's own `/etc/ssh`, or `/host/etc/ssh` in Docker when
/// mounted read-only). Public keys only; never the private files.
List<String> readHostKeyFingerprints({List<String> dirs = const ['/etc/ssh', '/host/etc/ssh']}) {
  final out = <String>{};
  for (final d in dirs) {
    final dir = Directory(d);
    if (!dir.existsSync()) continue;
    try {
      for (final f in dir.listSync().whereType<File>()) {
        final n = f.uri.pathSegments.last;
        if (!RegExp(r'^ssh_host_[a-z0-9]+_key\.pub$').hasMatch(n)) continue;
        final fp = fingerprintOfPublicKeyLine(f.readAsStringSync());
        if (fp != null) out.add(fp);
      }
    } catch (_) {}
  }
  return out.toList()..sort();
}

/// The reading a computer publishes with its host key fingerprints.
Reading? hostKeysReading(List<String> fingerprints) => fingerprints.isEmpty
    ? null
    : Reading(key: 'ssh.hostKeys', label: 'SSH host keys', value: fingerprints.join(','), group: 'Remote', src: 'measured');

/// The fingerprints [r] published.
List<String> publishedHostKeys(Report r) {
  for (final x in r.readings) {
    if (x.key == 'ssh.hostKeys' && x.value is String) {
      return [for (final s in (x.value as String).split(',')) if (s.trim().startsWith('SHA256:')) s.trim()];
    }
  }
  return const [];
}

/// A computer a session may open to.
class RemoteTarget {
  RemoteTarget({required this.id, required this.name, required this.ip, required this.hostKeys, required this.up});
  final String id, name, ip;
  final List<String> hostKeys;

  /// Reporting now (a session to a computer that is off would only time out).
  final bool up;
}

/// Names allowed as targets: `model/remote.json` `targets`, else
/// [defaultRemoteTargets].
List<String> remoteTargetNames(String? root) {
  if (root != null) {
    try {
      final j = jsonDecode(File('$root/model/remote.json').readAsStringSync());
      if (j is Map && j['targets'] is List) return [for (final t in j['targets'] as List) if (t is String) t];
    } catch (_) {}
  }
  return defaultRemoteTargets;
}

/// Why [r] can't be a session target, or null when it can.
String? whyNotRemote(Report r, List<String> allowed) {
  if (!allowed.contains(r.name)) return '${r.name} is not one of the computers sessions may open to (${allowed.join(', ')}).';
  if (r.kind == 'android' || r.isThing) return 'Sessions only open to computers.';
  if (r.tailscaleIp == null) return '${r.name} has not published a tailnet address.';
  if (!isTailnetAddress(r.tailscaleIp)) return '${r.name}\'s address ${r.tailscaleIp} is not on the tailnet, so no session is opened.';
  return null;
}

RemoteTarget? remoteTarget(Report r, List<String> allowed, {required bool up}) =>
    whyNotRemote(r, allowed) != null ? null : RemoteTarget(id: r.id, name: r.name, ip: r.tailscaleIp!, hostKeys: publishedHostKeys(r), up: up);

enum HostKeyVerdict {
  /// Published by the computer, or pinned here before.
  known,

  /// Nothing published or pinned yet: show it and ask.
  firstTime,

  /// Not the key the computer published or this device pinned: refuse.
  changed,
}

HostKeyVerdict checkHostKey(String offered, {required List<String> published, String? pinned}) {
  if (published.isNotEmpty) return published.contains(offered) ? HostKeyVerdict.known : HostKeyVerdict.changed;
  if (pinned == null) return HostKeyVerdict.firstTime;
  return pinned == offered ? HostKeyVerdict.known : HostKeyVerdict.changed;
}

/// The plain sentence for a refused key.
String changedKeySentence(String name) =>
    '$name answered with a different key than it published or than this device saw before. The session was not opened. If $name was reinstalled, its new key appears after its next report.';

/// The one line to add to `~/.ssh/authorized_keys` on a computer for this
/// device's own key: usable only from the tailnet, named after the device.
String authorizedKeysLine(String publicKeyLine, String deviceName) {
  final parts = publicKeyLine.trim().split(RegExp(r'\s+'));
  final who = deviceName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9._-]+'), '-');
  return 'from="100.64.0.0/10,fd7a:115c:a1e0::/48" ${parts[0]} ${parts[1]} monitor-app:$who';
}

// ---- Desktop sessions through Guacamole on wc-beta ----

/// Computers whose graphical desktop can be opened (Fedora KDE with KRdp),
/// unless `model/remote.json` names others under `desktops`.
const defaultDesktops = ['wc-desktop'];

/// The computer that runs Guacamole, and its port on that computer's
/// tailnet address (lite/packaging/guacamole/compose.yaml).
const guacamoleHost = 'wc-beta', guacamolePort = 8085;

Map? _remoteJson(String? root) {
  if (root == null) return null;
  try {
    final j = jsonDecode(File('$root/model/remote.json').readAsStringSync());
    return j is Map ? j : null;
  } catch (_) {
    return null;
  }
}

/// Names whose desktop can be opened: `model/remote.json` `desktops`, else
/// [defaultDesktops].
List<String> desktopNames(String? root) {
  final d = _remoteJson(root)?['desktops'];
  return d is List ? [for (final n in d) if (n is String) n] : defaultDesktops;
}

/// `model/remote.json` `guacamole`, when set (a URL on a tailnet address).
String? guacamoleSetting(String? root) {
  final g = _remoteJson(root)?['guacamole'];
  return g is String && g.trim().isNotEmpty ? g.trim() : null;
}

/// Where Guacamole is, or why there is none. Without a setting it is
/// `http://<wc-beta's tailnet address>:8085/guacamole/`, so nothing needs
/// writing once Guacamole runs. Only tailnet addresses (http is fine there:
/// the tailnet itself is encrypted).
(Uri?, String?) guacamoleBase({String? setting, String? hostIp}) {
  if (setting != null) {
    final u = Uri.tryParse(setting);
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) {
      return (null, 'model/remote.json "guacamole" is not a web address ($setting).');
    }
    if (!isTailnetAddress(u.host)) return (null, 'model/remote.json "guacamole" is not on the tailnet (${u.host}), so it is not opened.');
    return (u.path.endsWith('/') ? u : u.replace(path: '${u.path}/'), null);
  }
  if (hostIp == null) return (null, '$guacamoleHost has not published a tailnet address, so its Guacamole can\'t be reached.');
  if (!isTailnetAddress(hostIp)) return (null, '$guacamoleHost\'s address $hostIp is not on the tailnet, so its Guacamole is not opened.');
  final host = hostIp.contains(':') ? '[$hostIp]' : hostIp;
  return (Uri.parse('http://$host:$guacamolePort/guacamole/'), null);
}

/// Why [name]'s desktop can't be opened (before asking Guacamole), or null.
String? whyNoDesktop(String name, List<String> desktops) =>
    desktops.contains(name) ? null : 'Only ${desktops.join(', ')} ${desktops.length == 1 ? 'has' : 'have'} a desktop to open; $name has the terminal.';

/// Guacamole's page for one connection (named like the computer in
/// user-mapping.xml): `#/client/` + base64("<name>\0c\0default").
Uri guacamoleClientUrl(Uri base, String connection) =>
    base.replace(fragment: '/client/${base64.encode(utf8.encode('$connection\u0000c\u0000default'))}');

/// The sentence shown while Guacamole isn't running (Wilson 2026-12-01: not
/// set up soon; the button waits for it).
String desktopNotSetUp(String hostPort) =>
    'The desktop isn\'t set up yet: nothing answers at $hostPort, where Guacamole on $guacamoleHost will run. Steps: lite/packaging/guacamole/README.md. The terminal works meanwhile.';
