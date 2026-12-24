import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/catalog.dart';
import '../state/notices.dart' show noticeUrlOpenerProvider;
import 'widgets.dart';

/// In place of the app list's apps and themes, in a copy signed with
/// another key ([catalogOffersProvider]).
class UnofficialCompanionCard extends ConsumerWidget {
  const UnofficialCompanionCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doc = CompanionCatalog.current;
    final page = doc.companionPage ?? doc.projectPage;
    final host = page == null ? null : Uri.parse(page).host;
    return Notice(
      key: const ValueKey('unofficial-companion'),
      icon: Icons.info_outline_rounded,
      color: Theme.of(context).colorScheme.tertiary,
      title: "This isn't an official OpenDash Companion, so it can't use OpenDash's app list.",
      body: host == null ? null : 'Get the official one from $host.',
      actions: [
        if (page != null)
          FilledButton(
            key: const ValueKey('unofficial-companion-get'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => ref.read(noticeUrlOpenerProvider)(Uri.parse(page)),
            child: const Text('Get the official app'),
          ),
      ],
    );
  }
}
