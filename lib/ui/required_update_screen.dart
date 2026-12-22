import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../releases/release.dart';
import '../state/providers.dart';
import 'actions.dart';
import 'release_notes_sheet.dart';
import 'report_actions.dart' show openUrl;

/// All the app shows while a release says this build is too old to go on
/// ([companionUpdateRequiredProvider]): the update, and a way to get it by
/// hand.
class RequiredUpdateScreen extends ConsumerWidget {
  const RequiredUpdateScreen({super.key, required this.release});
  final Release release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            Icon(Icons.system_update_rounded, size: 56, color: cs.primary),
            const SizedBox(height: 20),
            Text('Update OpenDash Companion', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Text(
              'This version is too old to look after your scooter. '
              'Update to ${release.version} to keep going: it takes a minute, and your settings stay.',
              style: t.textTheme.bodyLarge?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              key: const ValueKey('required-update'),
              onPressed: () => updateCompanion(context, ref, release),
              icon: const Icon(Icons.download_rounded),
              label: Text('Update to ${release.version}'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => openUrl(context, ref, releasePage(kCompanionRepo, release: release)),
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(byHandLabel(releasePage(kCompanionRepo, release: release))),
            ),
            if (release.notes.isNotEmpty)
              TextButton(
                onPressed: () => showReleaseNotes(context, release, name: 'OpenDash Companion'),
                child: const Text("What's new"),
              ),
          ],
        ),
      ),
    );
  }
}
