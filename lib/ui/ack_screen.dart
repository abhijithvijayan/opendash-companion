import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../state/terms.dart';
import 'update_alerts.dart';

const _points = [
  (Icons.build_circle_outlined, 'This installs software on a scooter you own, over adb. It may affect your warranty.'),
  (Icons.local_parking_rounded, 'Install and uninstall only while the scooter is parked — the dashboard restarts.'),
  (Icons.info_outline_rounded, 'OpenDash and this app are not made by Ola.'),
  (Icons.gpp_maybe_outlined,
      'Both come as is, with no warranty, and you use them at your own risk. Their authors are not liable for any damage to your scooter, injury, loss or fine.'),
  (Icons.verified_user_outlined,
      "This app checks every OpenDash download against its release key. It can't vouch for other apps on your scooter; you can remove them here."),
];

/// The one-time acknowledgement: a summary, then the terms in full. It can
/// be accepted only once scrolled to the end. With [readOnly] it is shown
/// again from About.
class AckScreen extends ConsumerStatefulWidget {
  const AckScreen({super.key, this.readOnly = false});
  final bool readOnly;

  @override
  ConsumerState<AckScreen> createState() => _AckScreenState();
}

class _AckScreenState extends ConsumerState<AckScreen> {
  bool _owner = false;
  bool _accepting = false;

  /// Android's notification prompt comes first, while this screen is up: a
  /// rider who leaves before installing can then be told OpenDash is ready.
  Future<void> _accept() async {
    setState(() => _accepting = true);
    try {
      await askForUpdateAlertsOnce(ref);
    } finally {
      if (mounted) await ref.read(ackProvider.notifier).accept();
    }
  }
  bool _read = false;

  bool _check(ScrollMetrics m) {
    // Metrics arrive during layout too: the change waits for the frame.
    if (!_read && m.pixels >= m.maxScrollExtent - 24) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_read) setState(() => _read = true);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final body = t.textTheme.bodyLarge?.copyWith(height: 1.4);
    return Scaffold(
      appBar: widget.readOnly ? AppBar(title: const Text('Acknowledgement')) : null,
      body: SafeArea(
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) => _check(n.metrics),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) => _check(n.metrics),
            child: ListView(
              key: const ValueKey('ack-list'),
              padding: const EdgeInsets.fromLTRB(20, 32, 20, 24),
              children: [
                if (!widget.readOnly) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(color: t.colorScheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)),
                      child: Icon(Icons.speed_rounded, color: t.colorScheme.primary, size: 30),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text('OpenDash Companion', style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                ],
                Text('Before you start', style: t.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                if (!widget.readOnly && ref.read(prefsProvider).ackChanged) ...[
                  const SizedBox(height: 8),
                  Text('This notice has changed since you last accepted it.',
                      key: const ValueKey('ack-changed'),
                      style: t.textTheme.bodyLarge?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: 24),
                for (final (icon, text) in _points)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Icon(icon, color: t.colorScheme.primary),
                          const SizedBox(width: 14),
                          Expanded(child: Text(text, style: body)),
                        ]),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(termsTitle, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                for (final p in termsText)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(p, style: body),
                  ),
                if (!widget.readOnly) ...[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: _owner,
                    onChanged: _read ? (v) => setState(() => _owner = v ?? false) : null,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: const Text("I own this scooter, or have its owner's permission, and accept these terms."),
                    subtitle: _read ? null : const Text('Read to the end to accept.'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _read && _owner && !_accepting ? _accept : null,
                    child: const Text('I understand'),
                  ),
                  if (!ref.read(prefsProvider).notifyAsked && ref.watch(updateAlertsOnProvider).value == false) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Next, Android asks to allow notifications: your scooter has no internet of its own, '
                      'so this phone tells you when OpenDash is ready or has an update.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
