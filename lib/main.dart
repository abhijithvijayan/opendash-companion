import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'adb/adb_api.g.dart';
import 'licenses.dart';
import 'adb/adb.dart';
import 'discovery/mdns.dart';
import 'flows.dart';
import 'releases/background.dart';
import 'releases/lan_offer.dart';
import 'releases/notifications.dart';
import 'releases/notify.dart';
import 'releases/release.dart';
import 'releases/update_schedule.dart';
import 'releases/update_worker.dart';
import 'report/app_log.dart';
import 'scooter/catalog.dart';
import 'state/auto_send.dart';
import 'state/notices.dart';
import 'state/official_build.dart';
import 'state/prefs.dart';
import 'state/providers.dart';
import 'ui/ack_screen.dart';
import 'ui/companion_home.dart';
import 'ui/required_update_screen.dart';
import 'ui/theme.dart';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    final prefs = Prefs(await SharedPreferences.getInstance());
    _debugCatalog();
    await initNotifications();
    if (!prefs.notifyUpdates || !await notificationsAllowed()) return true;
    final client = http.Client();
    // WorkManager stops a run at ten minutes; the delivery ends before that.
    final deadline = DateTime.now().add(const Duration(minutes: 9));
    try {
      final api = AdbHostApi();
      final files = await api.filesDir();
      final log = AppLog(File('$files/logs/companion.log'));
      final standing = await OfficialBuild.settle(pinned: kCompanionCertSha256, readOwn: api.ownCertSha256);
      return await runUpdateCheck(
        prefs: prefs,
        client: client,
        catalogOffers: standing.allowed,
        notify: showUpdateNotification,
        notifyNotice: showNoticeNotification,
        deliver: (latest) => deliverInBackground(
          prefs: prefs,
          client: client,
          latest: latest,
          notify: showUpdateNotification,
          deadline: deadline,
          platform: (
            adb: PigeonAdb(api: api),
            network: api.networkState,
            appInForeground: api.appInForeground,
            inspect: api.inspectApk,
            dir: Directory('$files/opendash-held'),
            discover: mdnsScan,
            offer: LanOffer.start,
            log: log.add,
          ),
        ),
      );
    } finally {
      client.close();
    }
  });
}

void _debugCatalog() {
  if (kDebugMode && const String.fromEnvironment('COMPANION_DEBUG_CATALOG').isNotEmpty) {
    CompanionCatalog.debugUseBundled(utf8.decode(base64.decode(const String.fromEnvironment('COMPANION_DEBUG_CATALOG'))));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerLicenses();
  final prefs = Prefs(await SharedPreferences.getInstance());
  // A debug build may carry a catalogue of its own, to try notices on an
  // emulator (`--dart-define=COMPANION_DEBUG_CATALOG=<base64 of the JSON>`).
  // kDebugMode is a constant false in a release, which compiles none of it.
  _debugCatalog();
  // The app list OpenDash reads, so apps are named and checked as it has
  // them. Fetching the newest never holds up launch.
  await CompanionCatalog.load(prefs);
  final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
  unawaited(
    CompanionCatalog.refresh(prefs, http.Client()).then((_) => CompanionCatalog.seedSeen(prefs, beta: beta)),
  );
  // The log lives with the app's files: the temp directory is wiped on every update.
  final log = AppLog(File('${await AdbHostApi().filesDir()}/logs/companion.log'));
  // A copy signed with another key is told to bring its own app list.
  await OfficialBuild.settle(pinned: kCompanionCertSha256, readOwn: AdbHostApi().ownCertSha256, log: log.add);
  runApp(ProviderScope(
    overrides: [prefsProvider.overrideWithValue(prefs), appLogProvider.overrideWithValue(log)],
    child: const CompanionApp(),
  ));
  unawaited(_startUpdateNotifications(prefs));
  unawaited(sweepStaleTemp(Directory.systemTemp).then((n) {
    if (n > 0) log.add('temp: swept $n left by an unfinished step');
  }));
}

Future<void> _scheduleIfAllowed(Prefs prefs) async {
  try {
    if (prefs.notifyUpdates && await notificationsAllowed()) await scheduleUpdateCheck();
  } catch (_) {}
}

Future<void> _startUpdateNotifications(Prefs prefs) async {
  try {
    await initNotifications();
    if (!notificationsReady.isCompleted) notificationsReady.complete();
    final spent = spentUpdateNotes(
      openDashBuild: CompanionCatalog.openDashBuild(prefs),
      lastNotifiedOpenDash: prefs.lastNotifiedOpenDash,
      companionBuild: kCompanionBuild,
      lastNotifiedCompanion: prefs.lastNotifiedCompanion,
    );
    for (final note in spent) {
      await clearUpdateNotifications(note);
    }
    await Workmanager().initialize(callbackDispatcher);
    if (await notificationsAllowed() && prefs.notifyUpdates) await scheduleUpdateCheck();
  } catch (_) {
    // The app can still check for releases in the foreground.
  }
  if (!notificationsReady.isCompleted) notificationsReady.complete();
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

  StreamSubscription<String>? _taps;
  final _lan = ForegroundOffer(network: () => AdbHostApi().networkState());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A notice's notification tapped: handled, and its card stays up.
    _taps = noticeTaps.listen((id) => ref.read(phoneNoticesProvider.notifier).tapped(id));
    unawaited(notificationsReady.future.then((_) => noticeThatLaunched()).then((id) {
      if (id != null && mounted) ref.read(phoneNoticesProvider.notifier).tapped(id);
    }));
    unawaited(_lan.resume(ref.read(prefsProvider)));
  }

  @override
  void dispose() {
    _taps?.cancel();
    unawaited(_lan.pause());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt ??= DateTime.now();
      unawaited(_lan.pause());
    }
    if (state != AppLifecycleState.resumed) return;
    unawaited(_lan.resume(ref.read(prefsProvider)));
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
              : const CompanionHome(),
    );
  }
}
