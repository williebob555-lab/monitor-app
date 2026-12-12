import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

import '../state.dart';
import '../theme.dart';
import 'pixels.dart' hide Pattern;
import 'up_close.dart';

/// The alerts about a thing, on its readout up close (Wilson 2026-12-11:
/// "alerts you can manage in the room": rules on or off, quiet, and
/// acknowledge, right on the readout). One line per rule that can be
/// about it: its name, ON / OFF, and QUIET 1 H (lit while quiet, with
/// the time it ends; pressing it again lifts it). "Got it" beside Back
/// acknowledges what fired. Turning a rule on asks first, as the rules
/// page does; quiet and off need no asking (nothing is sent anywhere).
/// Writes `rules/<id>.json` in the Monitor folder, so every device
/// agrees.
class AlertControls extends StatefulWidget {
  const AlertControls(this.st, this.r, {super.key});
  final AppState st;
  final Report r;

  @override
  State<AlertControls> createState() => _AlertControlsState();
}

class _AlertControlsState extends State<AlertControls> {
  RuleSet? _set;
  DateTime _read = DateTime.fromMillisecondsSinceEpoch(0);
  String? _error;

  /// The rules file read at most every 30 s: the panel rebuilds with the
  /// room's animation.
  RuleSet _rules() {
    final now = DateTime.now();
    if (_set == null || now.difference(_read) > const Duration(seconds: 30)) {
      try {
        _set = RuleSet.load(widget.st.folder.root);
      } catch (_) {
        _set = RuleSet(const [], const {});
      }
      _read = now;
    }
    return _set!;
  }

  void _save(Rule latest) {
    try {
      RuleSet.save(widget.st.folder.root, latest);
      _error = null;
    } catch (e) {
      _error = 'Could not save ${latest.name}: $e';
    }
    setState(() => _set = null);
  }

  /// The rule as it is on disk now, so a change made elsewhere meanwhile
  /// is not overwritten with an old copy.
  Rule? _fresh(String id) => RuleSet.load(widget.st.folder.root).rules.where((x) => x.id == id).firstOrNull;

  Future<void> _toggle(Rule rule) async {
    if (!rule.enabled) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Turn on "${rule.name}"?'),
          content: Text(rule.then.any((a) => a['type'] == 'notify')
              ? 'It notifies on your devices when it fires. Every device sees the change.'
              : 'Every device sees the change.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Turn on')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final latest = _fresh(rule.id);
    if (latest != null) _save(latest.copyWith(enabled: !rule.enabled));
  }

  void _quiet(Rule rule) {
    final latest = _fresh(rule.id);
    if (latest == null) return;
    final now = DateTime.now().toUtc();
    _save(latest.quietAt(now) ? latest.copyWith(clearQuiet: true) : latest.copyWith(quietUntil: now.add(const Duration(hours: 1))));
  }

  @override
  Widget build(BuildContext context) {
    final rules = rulesFor(_rules(), widget.r);
    if (rules.isEmpty) return const SizedBox.shrink();
    final now = DateTime.now().toUtc();
    String hm(DateTime t) {
      final l = t.toLocal();
      return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 6),
      Text('ALERTS', style: pixelLabel.copyWith(color: px('grey', 9), fontSize: 10)),
      for (final rule in rules)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 4, children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(rule.name.toUpperCase(),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: pixelLabel.copyWith(color: rule.enabled ? px('grey', 11) : px('grey', 7))),
            ),
            PxButton(rule.enabled ? 'ON' : 'OFF', key: ValueKey('rule-${rule.id}'), on: rule.enabled, onPressed: () => _toggle(rule)),
            if (rule.enabled && rule.then.any((a) => a['type'] == 'notify'))
              PxButton(rule.quietAt(now) ? 'QUIET TO ${hm(rule.quietUntil!)}' : 'QUIET 1 H',
                  key: ValueKey('quiet-${rule.id}'), on: rule.quietAt(now), onPressed: () => _quiet(rule)),
          ]),
        ),
      if (_error != null) Text(_error!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.fault, fontSize: 12)),
    ]);
  }
}
