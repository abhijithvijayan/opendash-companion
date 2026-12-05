import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../releases/notifications.dart';
import '../releases/update_schedule.dart';
import '../state/providers.dart';
import 'widgets.dart';

/// The scooter has no internet of its own, so this phone is how a rider
/// hears of a new OpenDash: the alerts matter more than in most apps.
const kUpdateAlertsWhy =
    "Your scooter can't check for updates by itself. Let this phone tell you when a new OpenDash or Companion is out.";

/// Whether update alerts reach the rider: Android allows notifications and
/// they are on here. Read again on [refreshUpdateAlerts].
final updateAlertsOnProvider = FutureProvider.autoDispose<bool>((ref) async {
  final on = ref.watch(prefsProvider).notifyUpdates;
  return on && await ref.watch(alertsPlatformProvider).allowed();
});

/// Injected so tests need no plugin.
typedef AlertsPlatform = ({
  Future<bool> Function() allowed,
  /// Android's prompt: whether it was granted, and whether a prompt was
  /// shown at all (Android stops showing it after two refusals).
  Future<({bool granted, bool prompted})> Function() request,
  Future<bool> Function() openSettings,
  Future<void> Function() schedule,
});

final alertsPlatformProvider = Provider<AlertsPlatform>((ref) => (
      allowed: notificationsAllowed,
      request: _request,
      openSettings: openNotificationSettings,
      schedule: scheduleUpdateCheck,
    ));

/// Android doesn't say whether its prompt was shown. A refusal it makes by
/// itself, with the prompt spent, comes back at once; a rider's answer
/// takes longer than this.
const _promptShown = Duration(milliseconds: 400);

Future<({bool granted, bool prompted})> _request() async {
  final clock = Stopwatch()..start();
  final granted = await requestNotificationPermission();
  return (granted: granted, prompted: granted || clock.elapsed > _promptShown);
}

/// Turns update alerts on: Android's prompt while it still shows, its
/// settings once it doesn't. True when they are on afterwards; false when
/// the rider said no or was sent to settings, which
/// [updateAlertsOnProvider] reads again on return.
Future<bool> enableUpdateAlerts(WidgetRef ref) async {
  final p = ref.read(alertsPlatformProvider);
  final prefs = ref.read(prefsProvider);
  await prefs.setNotifyAsked();
  if (!await p.allowed()) {
    final answer = await p.request();
    if (!answer.granted) {
      // A rider who just said no is left alone; settings only once
      // Android no longer asks.
      if (!answer.prompted) await p.openSettings();
      return false;
    }
  }
  try {
    await p.schedule();
  } catch (_) {
    // The app still checks each time it opens.
  }
  await prefs.setNotifyUpdates(true);
  ref.invalidate(updateAlertsOnProvider);
  return true;
}

/// After the first OpenDash install: Android's prompt, once, unasked for.
/// The rider has just seen the app work, the best moment to ask.
Future<void> askForUpdateAlertsOnce(WidgetRef ref) async {
  final prefs = ref.read(prefsProvider);
  if (prefs.notifyAsked) return;
  final p = ref.read(alertsPlatformProvider);
  await prefs.setNotifyAsked();
  try {
    if (await p.allowed() || (await p.request()).granted) {
      try {
        await p.schedule();
      } catch (_) {}
      await prefs.setNotifyUpdates(true);
    }
  } catch (_) {
    // A plugin that fails leaves the card to ask.
  }
  ref.invalidate(updateAlertsOnProvider);
}

/// Shown after each OpenDash install while update alerts are off, and
/// re-read when the rider comes back from Android's settings.
///
/// [afterOptOut]: shown even when the rider turned alerts off in About, as
/// after an install. Elsewhere such a choice is left alone.
class UpdateAlertsCard extends ConsumerStatefulWidget {
  const UpdateAlertsCard({super.key, this.afterOptOut = true});
  final bool afterOptOut;

  @override
  ConsumerState<UpdateAlertsCard> createState() => _UpdateAlertsCardState();
}

class _UpdateAlertsCardState extends ConsumerState<UpdateAlertsCard> {
  late final AppLifecycleListener _lifecycle;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(updateAlertsOnProvider));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(updateAlertsOnProvider).value != false) return const SizedBox.shrink();
    if (!widget.afterOptOut && !ref.read(prefsProvider).notifyUpdates) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Notice(
        key: const ValueKey('update-alerts'),
        icon: Icons.notifications_active_outlined,
        title: 'Get told about updates',
        body: kUpdateAlertsWhy,
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    try {
                      await enableUpdateAlerts(ref);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            child: const Text('Turn on'),
          ),
        ],
      ),
    );
  }
}
