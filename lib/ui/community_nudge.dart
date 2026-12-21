import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/catalog.dart';
import '../scooter/catalog_format.dart';
import '../state/prefs.dart';
import '../state/providers.dart';
import 'about_screen.dart' show followIcon, followLinks, followTitle;
import 'report_actions.dart' show openUrl;

/// After OpenDash is on the scooter: where the riders are, each one tap
/// away. The moment a rider is glad it worked, and never a dialog: a card
/// under the steps, on a screen they are about to leave anyway. Shown after
/// at most [Prefs.communityNudgeLimit] installs, and not again once the
/// community link has been opened here or in About.
class CommunityNudge extends ConsumerStatefulWidget {
  const CommunityNudge({super.key});

  @override
  ConsumerState<CommunityNudge> createState() => _CommunityNudgeState();
}

class _CommunityNudgeState extends ConsumerState<CommunityNudge> {
  late final bool _show;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    _show = prefs.communityNudgeDue;
    // Counted once for this screen, whatever rebuilds it.
    if (_show) {
      prefs.countCommunityNudge();
      ref.read(appLogProvider).add('community card shown ${prefs.communityNudges + 1} of ${Prefs.communityNudgeLimit}');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final links = followLinks(CompanionCatalog.current.links);
    final community = links[kCommunityLink];
    final feeds = [
      for (final name in kFollowLinkNames)
        if (name != kCommunityLink && links[name] != null) (name, links[name]!),
    ];
    if (community == null && feeds.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final cs = t.colorScheme;
    void open(String name, String url) {
      ref.read(appLogProvider).add('community card opened $name');
      if (name == kCommunityLink) ref.read(prefsProvider).setCommunityOpened();
      openUrl(context, ref, url);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Container(
        key: const ValueKey('community-nudge'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              community == null ? 'Follow OpenDash' : 'Ride with the others',
              style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              community == null
                  ? 'New features, fixes and ride videos are posted here.'
                  : 'Riders and the people who build OpenDash are on Telegram: help, themes, beta builds and news.',
              style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (community != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                key: const ValueKey('community-nudge-telegram'),
                icon: Icon(followIcon(kCommunityLink)),
                label: Text(followTitle(kCommunityLink)),
                onPressed: () => open(kCommunityLink, community),
              ),
            ],
            if (feeds.isNotEmpty)
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final (name, url) in feeds)
                    TextButton.icon(
                      key: ValueKey('community-nudge-$name'),
                      icon: Icon(followIcon(name), size: 20),
                      label: Text(followTitle(name)),
                      onPressed: () => open(name, url),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
