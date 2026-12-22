import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import 'actions.dart' show hostApiProvider;
import 'manual_key_screen.dart' show publicKeyProvider;
import 'report_actions.dart' show shareLogs;
import '../state/providers.dart';
import 'widgets.dart';

/// The scooter refused to be set up over the network; copying a key can't help either.
class SealedScreen extends ConsumerStatefulWidget {
  const SealedScreen({super.key, required this.host});
  final String host;

  @override
  ConsumerState<SealedScreen> createState() => _SealedScreenState();
}

class _SealedScreenState extends ConsumerState<SealedScreen> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _tryImportedKey() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(hostApiProvider).setPrivateKey(_key.text);
      if (!mounted) return;
      ref.invalidate(publicKeyProvider);
      await ref.read(connectionProvider.notifier).connect(widget.host, skipProvision: true);
      if (!mounted) return;
      final conn = ref.read(connectionProvider);
      setState(() => _message = switch (conn.outcome) {
        ConnectOutcome.unauthorized => 'That key was not accepted. Check the PEM and whether its public key is trusted by this scooter.',
        ConnectOutcome.busy => conn.error ?? 'The scooter is still starting. Try again in a moment.',
        ConnectOutcome.unreachable => "Couldn’t reach the scooter. Check its address and Wi-Fi connection, then try again.",
        _ => null,
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not use that key. Paste an unencrypted RSA PKCS#8 PEM private key.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _usePhoneKey() async {
    try {
      await ref.read(hostApiProvider).setPrivateKey(null);
      if (!mounted) return;
      ref.invalidate(publicKeyProvider);
      setState(() => _message = 'Using this phone’s generated key again.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not restore this phone’s generated key.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Set up access')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Notice(
            icon: Icons.lock_outline_rounded,
            color: cs.error,
            title: "${widget.host} can't be set up from here",
            body:
                "This scooter's diagnostics service doesn't allow this phone to be set up over the network, "
                'so OpenDash Companion cannot grant itself access.',
          ),
          const SizedBox(height: 16),
          Text(
            'If you don’t have an authorized ADB key for this scooter, see "Before You Install" in the OpenDash README for manual installation.',
            style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          // A rider stopped here was asked for logs and had no way to send
          // them from this screen (issue #4): what the scooter answered is
          // in this app's log.
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('sealed-share-logs'),
              onPressed: () => shareLogs(context, ref),
              child: const Text('Share logs'),
            ),
          ),
          const SizedBox(height: 16),
          const SectionLabel('Try another ADB key'),
          Text('If you already have an authorized key for this scooter, paste its unencrypted RSA PKCS#8 PEM here. The key stays in this app’s private storage and is used only for ADB authentication.',
              style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            onChanged: (_) => setState(() {}),
            minLines: 4,
            maxLines: 8,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: const InputDecoration(border: OutlineInputBorder(), hintText: '-----BEGIN PRIVATE KEY-----'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy || _key.text.trim().isEmpty ? null : _tryImportedKey,
            child: Text(_busy ? 'Trying…' : 'Save key and try'),
          ),
          TextButton(onPressed: _busy ? null : _usePhoneKey, child: const Text('Use this phone’s generated key')),
          if (_message != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_message!, style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}
