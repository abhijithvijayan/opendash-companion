import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notify.dart';

const _channelId = 'updates';
const _channelName = 'Updates';

final _plugin = FlutterLocalNotificationsPlugin();

/// Sets up the plugin and the single Android channel. Safe to call from the
/// background isolate too.
Future<void> initNotifications() async {
  await _plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    onDidReceiveNotificationResponse: (r) {
      final id = noticeIdOf(r.payload);
      if (id != null) _noticeTaps.add(id);
    },
  );
  await _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: 'New OpenDash and Companion releases',
          importance: Importance.defaultImportance,
        ),
      );
  await _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(
        const AndroidNotificationChannel(
          _noticesId,
          _noticesName,
          description: 'News and warnings from the OpenDash project',
          importance: Importance.defaultImportance,
        ),
      );
}

const _noticesId = 'notices';
const _noticesName = 'OpenDash news';
const _noticePayload = 'notice:';

/// The notice id a notification's payload names, else null.
String? noticeIdOf(String? payload) =>
    payload != null && payload.startsWith(_noticePayload) ? payload.substring(_noticePayload.length) : null;

final _noticeTaps = StreamController<String>.broadcast();

/// Completed once the app has set up the plugin, or failed to.
final notificationsReady = Completer<void>();

/// Notice notifications the rider tapped while the app was running.
Stream<String> get noticeTaps => _noticeTaps.stream;

/// The notice whose notification started the app, if one did.
Future<String?> noticeThatLaunched() async {
  try {
    final d = await _plugin.getNotificationAppLaunchDetails();
    return d?.didNotificationLaunchApp == true ? noticeIdOf(d!.notificationResponse?.payload) : null;
  } catch (_) {
    return null;
  }
}

/// A catalogue notice, once: its title and its text, nothing else.
Future<void> showNoticeNotification(String id, String title, String body) {
  return _plugin.show(
    id: ('notice:$id').hashCode & 0x7fffffff,
    title: title,
    body: body,
    payload: '$_noticePayload$id',
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        _noticesId,
        _noticesName,
        importance: Importance.defaultImportance,
        styleInformation: BigTextStyleInformation(body),
      ),
    ),
  );
}

/// Reading Android's current setting never prompts the rider.
Future<bool> notificationsAllowed() async =>
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.areNotificationsEnabled() ?? false;

/// Android's prompt: shown at most twice, then this answers false at once.
Future<bool> requestNotificationPermission() async {
  return await _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission() ?? false;
}

int _updateNoteId(UpdateNote kind) => kind.index + 1;

/// An OpenDash or Companion update has one notification, which the next one
/// about it replaces; anything else (news, a theme's update) keeps its own.
Future<void> showUpdateNotification(String title, String body) async {
  final kind = updateNoteOf(title);
  if (kind != null) await clearUpdateNotifications(kind);
  return _plugin.show(
    id: kind == null ? title.hashCode & 0x7fffffff : _updateNoteId(kind),
    title: title,
    body: body,
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(_channelId, _channelName, importance: Importance.defaultImportance),
    ),
  );
}

/// Takes the notifications about [kind] out of the shade, whichever version
/// of this app posted them. Never throws.
Future<void> clearUpdateNotifications(UpdateNote kind) async {
  try {
    await _plugin.cancel(id: _updateNoteId(kind));
    for (final n in await _plugin.getActiveNotifications()) {
      final id = n.id;
      if (id != null && updateNoteOf(n.title) == kind) await _plugin.cancel(id: id);
    }
  } catch (_) {}
}

const _settings = MethodChannel('opendash/settings');

/// This app's notification settings in Android, for once the prompt is spent.
Future<bool> openNotificationSettings() async {
  try {
    return await _settings.invokeMethod<bool>('openNotificationSettings') ?? false;
  } catch (_) {
    return false;
  }
}
