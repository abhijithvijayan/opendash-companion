import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'adb/adb_api.g.dart';
import 'licenses.dart';
import 'releases/notifications.dart';
import 'releases/release.dart';
import 'releases/update_schedule.dart';
import 'releases/update_worker.dart';
import 'report/app_log.dart';
import 'scooter/catalog.dart';
import 'state/auto_send.dart';
import 'state/prefs.dart';
import 'state/providers.dart';
import 'ui/ack_screen.dart';
import 'ui/connect_screen.dart';
import 'ui/required_update_screen.dart';
import 'ui/theme.dart';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    final prefs = Prefs(await SharedPreferences.getInstance());
    await initNotifications();
    if (!prefs.notifyUpdates || !await notificationsAllowed()) return true;
    final client = http.Client();
    try {
      return await runUpdateCheck(prefs: prefs, client: client, notify: showUpdateNotification);
    } finally {
      client.close();
    }
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerLicenses();
  final prefs = Prefs(await SharedPreferences.getInstance());
  // The app list OpenDash reads, so apps are named and checked as it has
  // them. Fetching the newest never holds up launch.
  await CompanionCatalog.load(prefs);
  final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
  unawaited(
    CompanionCatalog.refresh(prefs, http.Client()).then((_) => CompanionCatalog.seedSeen(prefs, beta: beta)),
  );
  // The log lives with the app's files: the temp directory is wiped on every update.
  final log = AppLog(File('${await AdbHostApi().filesDir()}/logs/companion.log'));
  runApp(ProviderScope(
    overrides: [prefsProvider.overrideWithValue(prefs), appLogProvider.overrideWithValue(log)],
    child: const CompanionApp(),
  ));
  unawaited(_startUpdateNotifications(prefs));
}

Future<void> _scheduleIfAllowed(Prefs prefs) async {
  try {
    if (prefs.notifyUpdates && await notificationsAllowed()) await scheduleUpdateCheck();
  } catch (_) {}
}

Future<void> _startUpdateNotifications(Prefs prefs) async {
  try {
    await initNotifications();
    await Workmanager().initialize(callbackDispatcher);
    if (await notificationsAllowed() && prefs.notifyUpdates) await scheduleUpdateCheck();
  } catch (_) {
    // The app can still check for releases in the foreground.
  }
}

class CompanionApp extends ConsumerStatefulWidget {
  const CompanionApp({super.key});

  @override
  ConsumerState<CompanionApp> createState() => _CompanionAppState();
}

class _CompanionAppState extends ConsumerState<CompanionApp> with WidgetsBindingObserver {
  DateTime? _pausedAt;
  final _navigator = GlobalKey<NavigatorState>();
  Release? _gate;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _pausedAt ??= DateTime.now();
    if (state != AppLifecycleState.resumed) return;
    // Notifications turned on in Android's settings: the background check
    // starts now, not at the next launch. Scheduling again keeps the one
    // there.
    unawaited(_scheduleIfAllowed(ref.read(prefsProvider)));
    final pausedAt = _pausedAt;
    _pausedAt = null;
    // A quick trip to the browser, APK picker or permission dialog should
    // leave the release the rider is working with in place.
    if (pausedAt == null || DateTime.now().difference(pausedAt) < const Duration(minutes: 5)) return;
    ref.invalidate(openDashReleaseProvider);
    ref.invalidate(companionReleaseProvider);
  }

  @override
  Widget build(BuildContext context) {
    final accepted = ref.watch(ackProvider);
    if (accepted) ref.listen(autoSendProvider, (_, _) {});
    // Held while an operation runs, so an install is never cut off; once
    // shown it stays, its own update running included. The screens over
    // Connect go when it is shown.
    final required = ref.watch(companionUpdateRequiredProvider);
    final running = ref.watch(operationProvider.select((o) => o?.running ?? false));
    final shownBefore = _gate != null;
    _gate = required == null || (running && !shownBefore) ? null : required;
    if (_gate != null && !shownBefore) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _navigator.currentState?.popUntil((r) => r.isFirst));
    }
    return MaterialApp(
      navigatorKey: _navigator,
      title: 'OpenDash Companion',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      home: !accepted
          ? const AckScreen()
          : _gate != null
              ? RequiredUpdateScreen(release: _gate!)
              : const ConnectScreen(),
    );
  }
}
