import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/catalog_format.dart';
import '../state/notices.dart';
import '../state/providers.dart';
import 'update_alerts.dart';
import 'widgets.dart';

/// The OpenDash project's notices for this phone ([phoneNoticeQueueProvider]),
/// at the top of the screen, each until the rider closes it or uses its
/// button. The first time one is waiting while Android does not allow
/// notifications, its prompt is shown once, and a no is kept.
class NoticeCards extends ConsumerStatefulWidget {
  const NoticeCards({super.key});

  @override
  ConsumerState<NoticeCards> createState() => _NoticeCardsState();
}

/// Ids logged as shown in this run, so a rebuild does not log again.
final _shownThisRun = <String>{};

class _NoticeCardsState extends ConsumerState<NoticeCards> {
  static bool _asking = false;

  Future<void> _askOnce() async {
    final prefs = ref.read(prefsProvider);
    // Asked after the first install, or for a notice before: never again.
    if (_asking || prefs.noticesAsked || prefs.notifyAsked) return;
    _asking = true;
    try {
      final p = ref.read(alertsPlatformProvider);
      if (await p.allowed()) return;
      await prefs.setNoticesAsked();
      ref.read(appLogProvider).add('notices phone asked for notifications');
      if ((await p.request()).granted) {
        try {
          await p.schedule();
        } catch (_) {}
        await prefs.setNotifyUpdates(true);
        ref.invalidate(updateAlertsOnProvider);
      }
    } catch (_) {
      // A plugin that fails asks nothing.
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(phoneNoticeQueueProvider);
    if (queue.isEmpty) return const SizedBox.shrink();
    final log = ref.read(appLogProvider);
    for (final n in queue) {
      if (_shownThisRun.add(n.id)) log.add('notice ${n.id} phone shown');
    }
    final told = ref.read(prefsProvider).noticesTold.toSet();
    if (queue.any((n) => !told.contains(n.id))) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_askOnce()));
    }
    return Column(children: [
      for (final n in queue) Padding(padding: const EdgeInsets.only(bottom: 12), child: PhoneNoticeCard(notice: n)),
    ]);
  }
}

/// One notice: who it is from and how much it matters, its words as plain
/// text, Close, and its button.
class PhoneNoticeCard extends ConsumerWidget {
  const PhoneNoticeCard({super.key, required this.notice});
  final CatalogNotice notice;

  static String kindLabel(String kind) => switch (kind) {
        'critical' => 'Important',
        'update' => 'Update',
        'warning' => 'Heads up',
        'support' => 'Support OpenDash',
        _ => 'News',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final n = notice;
    final notices = ref.read(phoneNoticesProvider.notifier);
    // On the phone a code to scan is just its address, opened here.
    final action = n.action ?? (n.qr == null ? null : NoticeAction(type: 'link', label: 'Open', url: n.qr!.url));
    final color = switch (n.kind) {
      'critical' || 'warning' => cs.error,
      'support' => cs.tertiary,
      _ => cs.primary,
    };
    return Notice(
      key: ValueKey('notice-${n.id}'),
      icon: switch (n.kind) {
        'critical' || 'warning' => Icons.warning_amber_rounded,
        'update' => Icons.system_update_rounded,
        'support' => Icons.favorite_outline_rounded,
        _ => Icons.campaign_outlined,
      },
      color: color,
      title: n.title,
      body: n.body,
      extra: Text('From the OpenDash project · ${kindLabel(n.kind)}', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      actions: [
        TextButton(
          key: ValueKey('notice-close-${n.id}'),
          onPressed: () => notices.close(n),
          child: Text(action == null ? 'Got it' : 'Close'),
        ),
        if (action != null)
          FilledButton(
            key: ValueKey('notice-action-${n.id}'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => notices.act(n.action == null ? _withAction(n, action) : n),
            child: Text(action.label),
          ),
      ],
    );
  }

  static CatalogNotice _withAction(CatalogNotice n, NoticeAction a) => CatalogNotice(
        id: n.id,
        kind: n.kind,
        title: n.title,
        body: n.body,
        order: n.order,
        action: a,
        show: n.show,
        ifFlagged: n.ifFlagged,
      );
}
