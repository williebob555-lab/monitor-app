import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../theme.dart';
import 'session.dart';

/// What the person agreed to: who to sign in as, with which key.
class OpenRequest {
  OpenRequest(this.user, this.signIn);
  final String user;
  final SignInKey signIn;
}

/// The in-app confirm before any session (no biometrics, no PIN: Wilson
/// has none, docs/REMOTE-SCREEN.md): "Open a terminal on wc-alpha?" with
/// the user name, the key it signs in with and, for this device's own key,
/// the one line to add on the computer. Null when cancelled.
Future<OpenRequest?> confirmOpen(BuildContext context, RemoteTarget t, {required RemoteKeys keys, required HostPins pins, bool phone = false, String? title, String? description, String actionLabel = 'Open'}) async {
  final user = TextEditingController(text: pins.userFor(t.id) ?? (phone ? '' : (Platform.environment['USER'] ?? Platform.environment['USERNAME'] ?? '')));
  final pass = TextEditingController();
  SignInKey? shared;
  String? needs;
  if (!phone) {
    try {
      shared = keys.shared();
    } on NeedsPassphrase catch (e) {
      needs = e.path;
    }
  }
  final useOwn = phone || (shared == null && needs == null);
  final own = useOwn ? keys.own() : null;
  if (!context.mounted) return null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title ?? 'Open a terminal on ${t.name}?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: const BoxDecoration(color: C.bg, border: panelBorder),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Tailnet address', style: pixelLabel),
                  const SizedBox(height: 4),
                  SelectableText(
                    t.ip,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      color: C.flow,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              description ?? 'The session closes after ${remoteIdle.inMinutes} minutes without input or when you leave the app.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: user,
              decoration: const InputDecoration(labelText: 'Sign in as'),
            ),
            const SizedBox(height: 8),
            if (shared != null)
              Text('With your shared key, ${shared.source}, read where it is.'),
            if (needs != null) ...[
              Text(
                'With your shared key, $needs. It has a passphrase; it is used for this session and not kept.',
              ),
              TextField(
                controller: pass,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Key passphrase'),
              ),
            ],
            if (own != null) ...[
              const Text(
                'With this device\'s own key. If you haven\'t yet, add this line to ~/.ssh/authorized_keys on the computer (it only works from the tailnet):',
              ),
              const SizedBox(height: 4),
              SelectableText(
                authorizedKeysLine(own.publicLine!, keys.deviceName),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
              TextButton.icon(
                onPressed: () => Clipboard.setData(
                  ClipboardData(
                    text: authorizedKeysLine(own.publicLine!, keys.deviceName),
                  ),
                ),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy the line'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  if (ok != true || user.text.trim().isEmpty) return null;
  pins.setUser(t.id, user.text.trim());
  SignInKey key;
  if (needs != null) {
    try {
      key = keys.shared(passphrase: pass.text)!;
    } catch (_) {
      throw RemoteRefused('That passphrase did not open $needs.');
    } finally {
      pass.clear();
    }
  } else {
    key = shared ?? own!;
  }
  return OpenRequest(user.text.trim(), key);
}
