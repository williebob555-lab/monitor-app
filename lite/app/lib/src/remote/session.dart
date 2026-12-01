import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:monitor_core/monitor_core.dart';
import 'package:pinenacl/ed25519.dart' as ed;

/// The terminal side of the remote screen (docs/REMOTE-SCREEN.md): keys,
/// pinned host keys and the SSH connection, wrapping dartssh2. Nothing here
/// writes to the shared folder; everything private stays in this install's
/// own state folder (`LocalHost.stateDir`).

/// A key to sign in with, and where it came from.
class SignInKey {
  SignInKey(this.pairs, this.source, {this.publicLine});
  final List<SSHKeyPair> pairs;

  /// "~/.ssh/id_ed25519" (the shared key, read in place) or "this device's
  /// own key".
  final String source;

  /// For this device's own key: the public line to add on the computers.
  final String? publicLine;
}

/// Thrown when the shared key needs its passphrase.
class NeedsPassphrase implements Exception {
  NeedsPassphrase(this.path);
  final String path;
}

class RemoteKeys {
  RemoteKeys(this.stateDir, this.deviceName, {String? home}) : home = home ?? Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  final String stateDir, deviceName;
  final String? home;

  static const sharedNames = ['id_ed25519', 'id_ecdsa', 'id_rsa'];

  /// The shared key already on this computer (Wilson: "I already have
  /// shared keys between the systems"), read where it is, never copied.
  /// Null when there is none. A passphrase is asked for, used, and not kept.
  SignInKey? shared({String? passphrase}) {
    if (home == null) return null;
    for (final n in sharedNames) {
      final f = File('$home${Platform.pathSeparator}.ssh${Platform.pathSeparator}$n');
      if (!f.existsSync()) continue;
      final pem = f.readAsStringSync();
      try {
        if (SSHKeyPair.isEncryptedPem(pem) && passphrase == null) throw NeedsPassphrase(f.path);
        return SignInKey(SSHKeyPair.fromPem(pem, passphrase), '~/.ssh/$n');
      } on NeedsPassphrase {
        rethrow;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  File get _ownFile => File('$stateDir${Platform.pathSeparator}remote${Platform.pathSeparator}id_ed25519');

  /// This device's own key, made the first time (phones and tablets by
  /// default: a lost tablet is cut off by deleting its one line).
  SignInKey own() {
    final f = _ownFile;
    OpenSSHEd25519KeyPair pair;
    if (f.existsSync()) {
      pair = SSHKeyPair.fromPem(f.readAsStringSync()).single as OpenSSHEd25519KeyPair;
    } else {
      final sk = ed.SigningKey.generate();
      final pub = Uint8List.fromList(sk.verifyKey.asTypedList);
      final priv = Uint8List.fromList([...sk.seed.asTypedList, ...pub]);
      pair = OpenSSHEd25519KeyPair(pub, priv, 'monitor-app:${deviceName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')}');
      f.parent.createSync(recursive: true);
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(pair.toPem());
      if (!Platform.isWindows) Process.runSync('chmod', ['600', tmp.path]);
      tmp.renameSync(f.path);
    }
    final line = 'ssh-ed25519 ${base64.encode(pair.toPublicKey().encode())} ${pair.comment}';
    return SignInKey([pair], 'this device\'s own key', publicLine: line);
  }

  bool get hasOwn => _ownFile.existsSync();
}

/// Host keys this device has accepted, by device id (fingerprints only),
/// in its own state folder.
class HostPins {
  HostPins(this.stateDir);
  final String stateDir;
  File get _file => File('$stateDir${Platform.pathSeparator}remote${Platform.pathSeparator}pins.json');

  Map<String, String> _read() {
    try {
      return (jsonDecode(_file.readAsStringSync()) as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  String? operator [](String id) => _read()[id];

  void pin(String id, String fingerprint) {
    final m = _read()..[id] = fingerprint;
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(jsonEncode(m));
  }

  /// The user name remembered for a computer.
  String? userFor(String id) => _read()['user:$id'];
  void setUser(String id, String user) {
    final m = _read()..['user:$id'] = user;
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(jsonEncode(m));
  }
}

/// Why a session didn't open, in a sentence for the glass.
class RemoteRefused implements Exception {
  RemoteRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Opens an SSH connection to [target] as [user] with [key], only if the
/// target passes the tailnet rule and its host key checks out. A key seen
/// for the first time is put to [confirmNewKey] (shown to the person with
/// its fingerprint); accepted, it is pinned.
Future<SSHClient> connectRemote(
  RemoteTarget target, {
  required String user,
  required SignInKey key,
  required HostPins pins,
  required Future<bool> Function(String fingerprint) confirmNewKey,
  int port = 22,
  Duration timeout = const Duration(seconds: 12),
  bool allowAnyAddressForTests = false,
}) async {
  if (!allowAnyAddressForTests && !isTailnetAddress(target.ip)) {
    throw RemoteRefused('${target.name}\'s address ${target.ip} is not on the tailnet, so no session is opened.');
  }
  SSHSocket socket;
  try {
    socket = await SSHSocket.connect(target.ip, port, timeout: timeout);
  } catch (e) {
    throw RemoteRefused('${target.name} did not answer on ${target.ip}:$port ($e).');
  }
  String? refused;
  final client = SSHClient(
    socket,
    username: user,
    identities: key.pairs,
    onVerifyHostKey: (type, fp) async {
      final offered = utf8.decode(fp);
      switch (checkHostKey(offered, published: target.hostKeys, pinned: pins[target.id])) {
        case HostKeyVerdict.known:
          return true;
        case HostKeyVerdict.changed:
          refused = changedKeySentence(target.name);
          return false;
        case HostKeyVerdict.firstTime:
          final ok = await confirmNewKey(offered);
          if (ok) {
            pins.pin(target.id, offered);
          } else {
            refused = 'Not connected: the key of ${target.name} was not accepted.';
          }
          return ok;
      }
    },
  );
  try {
    await client.authenticated.timeout(timeout);
  } on SSHAuthError {
    client.close();
    throw RemoteRefused(refused ??
        '${target.name} did not accept ${key.source} for $user.${key.publicLine == null ? '' : ' Add this device\'s line to ~/.ssh/authorized_keys there first.'}');
  } catch (e) {
    client.close();
    throw RemoteRefused(refused ?? 'Could not open a session to ${target.name}: $e');
  }
  return client;
}
