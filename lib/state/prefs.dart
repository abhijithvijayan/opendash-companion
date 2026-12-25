import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// Raised when the acknowledgement's text changes, so it is shown again.
const kAckVersion = 2;

class Recent {
  const Recent(
    this.host, {
    this.mac,
    this.addresses = const [],
    this.build,
    this.seen = 0,
  });

  /// The preferred/display address (IPv4 once the scooter exposes one).
  final String host;

  /// Device identity (NIC MAC) when known, so the same scooter stays one
  /// entry even as the address it answers on changes with its mode.
  final String? mac;

  /// Every address this scooter has been reached at.
  final List<String> addresses;

  /// The OpenDash build last seen on this scooter.
  final int? build;
  final int seen;

  Map<String, Object?> toJson() => {
    'host': host,
    'mac': mac,
    'addresses': addresses,
    'build': build,
    'seen': seen,
  };

  static Recent? fromJson(Object? m) {
    if (m is! Map || m['host'] is! String) return null;
    final host = m['host'] as String;
    final a = m['addresses'];
    return Recent(
      host,
      mac: m['mac'] as String?,
      // Pre-identity entries had only a host; keep it as the sole address.
      addresses: a is List
          ? [
              for (final x in a)
                if (x is String) x,
            ]
          : [host],
      build: m['build'] as int?,
      seen: m['seen'] as int? ?? 0,
    );
  }
}

class Prefs {
  Prefs(this._p);
  final SharedPreferences _p;

  bool get ackAccepted => (_p.getInt('ack_version') ?? 0) >= kAckVersion;

  /// Accepted an older text: an update brought a changed notice.
  bool get ackChanged => !ackAccepted && (_p.getInt('ack_version') ?? 0) > 0;

  /// Keeps the version accepted and when (ms), the record of the answer.
  Future<void> acceptAck() async {
    await _p.setInt('ack_at', DateTime.now().millisecondsSinceEpoch);
    await _p.setInt('ack_version', kAckVersion);
  }

  int? get ackAt => _p.getInt('ack_at');

  List<Recent> get recents {
    try {
      final list = jsonDecode(_p.getString('recents') ?? '[]') as List;
      return [for (final m in list) ?Recent.fromJson(m)];
    } catch (_) {
      return const [];
    }
  }

  Future<void> setRecents(List<Recent> r) =>
      _p.setString('recents', jsonEncode([for (final x in r) x.toJson()]));

  Map<String, String> get _priorModes {
    try {
      final m = jsonDecode(_p.getString('prior_scootermode') ?? '{}') as Map;
      return {
        for (final e in m.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  /// The scooter's mode before we provisioned it, to restore on uninstall.
  String? priorScooterMode(String host) => _priorModes[host];
  Future<void> setPriorScooterMode(String host, String mode) => _p.setString(
    'prior_scootermode',
    jsonEncode({..._priorModes, host: mode}),
  );
  Future<void> clearPriorScooterMode(String host) => _p.setString(
    'prior_scootermode',
    jsonEncode({..._priorModes}..remove(host)),
  );

  int get skippedOpenDash => _p.getInt('skipped_opendash') ?? 0;
  Future<void> setSkippedOpenDash(int b) => _p.setInt('skipped_opendash', b);
  int get skippedCompanion => _p.getInt('skipped_companion') ?? 0;
  Future<void> setSkippedCompanion(int b) => _p.setInt('skipped_companion', b);

  /// "Later" on an update's banner: the build and when, as "build:ms".
  String get laterOpenDash => _p.getString('later_opendash') ?? '';
  Future<void> setLaterOpenDash(String v) => _p.setString('later_opendash', v);
  String get laterCompanion => _p.getString('later_companion') ?? '';
  Future<void> setLaterCompanion(String v) => _p.setString('later_companion', v);

  /// The rider answered the setup step that offers OpenAuto and OpenPlay
  /// (Not now, or an install that went through): it is not shown again.
  bool get projectionAsked => _p.getBool('projection_asked') ?? false;
  Future<void> setProjectionAsked() => _p.setBool('projection_asked', true);

  bool get notifyUpdates => _p.getBool('notify_updates') ?? true;
  Future<void> setNotifyUpdates(bool v) => _p.setBool('notify_updates', v);

  /// The community (Telegram) was opened from the card after an install or
  /// from About: the card has done its work and is not shown again.
  bool get communityOpened => _p.getBool('community_opened') ?? false;
  Future<void> setCommunityOpened() => _p.setBool('community_opened', true);

  /// How many installs the community card has been shown after.
  static const communityNudgeLimit = 3;
  int get communityNudges => _p.getInt('community_nudges') ?? 0;
  bool get communityNudgeDue => !communityOpened && communityNudges < communityNudgeLimit;
  Future<void> countCommunityNudge() => _p.setInt('community_nudges', communityNudges + 1);

  /// Android's notification prompt was shown once, after the first install.
  bool get notifyAsked => _p.getBool('notify_asked') ?? false;
  Future<void> setNotifyAsked() => _p.setBool('notify_asked', true);
  int get lastNotifiedOpenDash => _p.getInt('last_notified_opendash') ?? 0;
  Future<void> setLastNotifiedOpenDash(int b) =>
      _p.setInt('last_notified_opendash', b);
  int get lastNotifiedCompanion => _p.getInt('last_notified_companion') ?? 0;
  Future<void> setLastNotifiedCompanion(int b) =>
      _p.setInt('last_notified_companion', b);

  /// The release source that last answered, while [sources] is the list it
  /// came from: a changed list starts again from its top.
  String? lastUpdateSource(List<Object?> sources) {
    try {
      final m = jsonDecode(_p.getString('update_source') ?? '{}');
      if (m is! Map ||
          jsonEncode(m['sources']) != jsonEncode(sources) ||
          m['last'] is! String) {
        return null;
      }
      return m['last'] as String;
    } catch (_) {
      return null;
    }
  }

  Future<void> setLastUpdateSource(List<Object?> sources, String source) =>
      _p.setString(
        'update_source',
        jsonEncode({'sources': sources, 'last': source}),
      );

  /// Send a new OpenDash to the scooter from the background, when OpenDash
  /// there takes updates by itself.
  bool get sendInBackground => _p.getBool('send_in_background') ?? true;
  Future<void> setSendInBackground(bool v) =>
      _p.setBool('send_in_background', v);

  /// The verified OpenDash kept in the app's files for the scooter: its
  /// release file's fields and the APK's path. Null while none is kept.
  Map<String, Object?>? get heldOpenDash {
    try {
      final m = jsonDecode(_p.getString('held_opendash') ?? 'null');
      return m is Map ? m.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> setHeldOpenDash(Map<String, Object?>? v) => v == null
      ? _p.remove('held_opendash')
      : _p.setString('held_opendash', jsonEncode(v));

  /// "Beta updates" as the rider set it here; null while they haven't.
  bool? get betaUpdates => _p.getBool('beta_updates');
  Future<void> setBetaUpdates(bool v) => _p.setBool('beta_updates', v);

  /// The channel OpenDash last said the scooter is on; null until one has.
  /// What the background check goes by while the rider hasn't set one here.
  bool? get lastScooterBeta => _p.getBool('last_scooter_beta');
  Future<void> setLastScooterBeta(bool v) => _p.setBool('last_scooter_beta', v);

  /// Lets the scooter fetch OpenDash updates over its own mobile data when it
  /// is not on Wi-Fi (the over-the-air update link). On by default; the rider
  /// can turn it off in Settings, where it is plainly shown.
  bool get linkForUpdates => _p.getBool('link_for_updates') ?? true;
  Future<void> setLinkForUpdates(bool v) => _p.setBool('link_for_updates', v);

  /// The control plane's last usable config and when it was fetched (ms), so a
  /// brief control-plane outage does not take the update link down.
  String? get linkConfigJson => _p.getString('link_config');
  int get linkConfigAt => _p.getInt('link_config_at') ?? 0;
  Future<void> saveLinkConfig(String json, int atMs) async {
    await _p.setString('link_config', json);
    await _p.setInt('link_config_at', atMs);
  }

  /// Consecutive link failures and the last attempt (ms), the state the backoff
  /// reads so a flaky link cannot turn into a hot loop.
  int get linkFailures => _p.getInt('link_failures') ?? 0;
  int get linkLastAttempt => _p.getInt('link_last_attempt') ?? 0;
  Future<void> recordLinkAttempt({required bool ok, required int atMs}) async {
    await _p.setInt('link_last_attempt', atMs);
    await _p.setInt('link_failures', ok ? 0 : linkFailures + 1);
  }

  /// A stable, random id used only to label this scooter's control-plane
  /// requests. Generated once and kept; carries nothing about the rider.
  Future<String> linkDeviceId() async {
    final existing = _p.getString('link_device_id');
    if (existing != null) return existing;
    final r = Random.secure();
    final id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await _p.setString('link_device_id', id);
    return id;
  }

  bool get makeHome => _p.getBool('make_home') ?? true;
  Future<void> setMakeHome(bool v) => _p.setBool('make_home', v);

  /// OpenDash's app list as last fetched, with its signature and ETag. Read
  /// only through CompanionCatalog, which checks the signature again.
  String? get catalogJson => _p.getString('catalog_json');
  Future<void> setCatalogJson(String v) => _p.setString('catalog_json', v);
  String? get catalogSig => _p.getString('catalog_sig');
  Future<void> setCatalogSig(String v) => _p.setString('catalog_sig', v);
  String? get catalogEtag => _p.getString('catalog_etag');
  Future<void> setCatalogEtag(String? v) =>
      v == null ? _p.remove('catalog_etag') : _p.setString('catalog_etag', v);

  /// The list's entries for apps seen installed, by package, so one dropped
  /// from the list is still known by name.
  Map<String, Map<String, Object?>> get rememberedApps {
    try {
      final m = jsonDecode(_p.getString('remembered_apps') ?? '{}') as Map;
      return {
        for (final e in m.entries)
          if (e.key is String && e.value is Map)
            e.key as String: (e.value as Map).cast<String, Object?>(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> setRememberedApps(Map<String, Map<String, Object?>> v) =>
      _p.setString('remembered_apps', jsonEncode(v));

  /// The names of apps this phone installed through Install an app, by
  /// package, so the scooter's list can show them by name. The newest 50.
  Map<String, String> get installedLabels {
    try {
      final m = jsonDecode(_p.getString('installed_labels') ?? '{}') as Map;
      return {
        for (final e in m.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> rememberInstalledLabel(String package, String label) {
    final m = installedLabels..remove(package);
    final kept = {
      ...Map.fromEntries(m.entries.skip(m.length >= 50 ? m.length - 49 : 0)),
      package: label,
    };
    return _p.setString('installed_labels', jsonEncode(kept));
  }

  Map<String, Object?> get _signers {
    try {
      return (jsonDecode(_p.getString('apk_signers') ?? '{}') as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  /// The certificates read from an APK on a scooter, by its path, size and
  /// time (`PackageFacts.signerKey`); null when not read before.
  List<String>? signersOf(String key) => switch (_signers[key]) {
    final List<Object?> l when l.isNotEmpty && l.every((c) => c is String) => l.cast<String>(),
    _ => null,
  };

  /// Keeps them, for the newest 100 APKs.
  Future<void> rememberSigners(String key, List<String> certs) {
    final m = _signers..remove(key);
    return _p.setString(
      'apk_signers',
      jsonEncode({...Map.fromEntries(m.entries.skip(m.length >= 100 ? m.length - 99 : 0)), key: certs}),
    );
  }

  /// The list's items already seen: apps by bare id, themes as `theme:<id>`.
  /// Null until it has been looked at once. Builds before themes kept the
  /// apps alone under another key; those carry over until the first save.
  List<String>? get seenItemIds =>
      _p.getStringList('seen_item_ids') ?? _p.getStringList('seen_app_ids');
  Future<void> setSeenItemIds(List<String> v) =>
      _p.setStringList('seen_item_ids', v);

  /// Random identity for one editable rating per theme; shared with the
  /// connected genuine OpenDash after the verified ADB pairing handoff.
  String? get themeRaterId => _p.getString('theme_rater_id');
  Future<void> setThemeRaterId(String id) => _p.setString('theme_rater_id', id);

  /// This phone's rating secret: the pair ids are derived from it and never
  /// leave the phone.
  String? get themeRatingSecret => _p.getString('theme_rating_secret');
  Future<void> setThemeRatingSecret(String s) => _p.setString('theme_rating_secret', s);

  /// The rating key of the scooter last paired, to vote as that pair while
  /// not connected.
  String? get lastRatingKey => _p.getString('theme_rating_last_key');
  Future<void> setLastRatingKey(String k) => _p.setString('theme_rating_last_key', k);

  /// The votes of [themeRaterId] went into a pair's id once: never again.
  bool get themeRaterOwnMerged => _p.getBool('theme_rater_own_merged') ?? false;
  Future<void> setThemeRaterOwnMerged() => _p.setBool('theme_rater_own_merged', true);

  /// This phone's last submitted rating for each built-in theme.
  Map<String, int> get themeRatingVotes {
    try {
      final m = jsonDecode(_p.getString('theme_rating_votes') ?? '{}') as Map;
      return {
        for (final e in m.entries)
          if (e.key is String &&
              e.value is int &&
              (e.value as int) >= 1 &&
              (e.value as int) <= 5)
            e.key as String: e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> setThemeRatingVotes(Map<String, int> votes) =>
      _p.setString('theme_rating_votes', jsonEncode(votes));

  /// True while the seen set is the one an older build kept, apps only:
  /// the themes then on offer were never announced and must be taken as seen.
  bool get seenItemsNeedThemes =>
      _p.getStringList('seen_item_ids') == null &&
      _p.getStringList('seen_app_ids') != null;

  /// The OpenDash build known when the seen set was last seeded silently
  /// (0: no scooter seen yet, so what a scooter shows is still unknown);
  /// null if never seeded this way.
  int? get seededAtBuild => _p.getInt('seeded_at_build');
  Future<void> setSeededAtBuild(int v) => _p.setInt('seeded_at_build', v);

  /// Catalogue notices the rider handled here or on the dashboard (closed,
  /// its button pressed, its notification tapped), by id, oldest first.
  List<String> get noticesHandled =>
      _p.getStringList('notices_handled') ?? const [];
  Future<void> setNoticesHandled(List<String> v) =>
      _p.setStringList('notices_handled', v);

  /// Notices the rider was already told of here, by a notification or on
  /// screen: none gets a second notification.
  List<String> get noticesTold => _p.getStringList('notices_told') ?? const [];
  Future<void> setNoticesTold(List<String> v) =>
      _p.setStringList('notices_told', v);

  /// When the last notice notification went out (ms), for one a day at most.
  DateTime? get noticeNotifiedAt => switch (_p.getInt('notice_notified_at')) {
    final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
    null => null,
  };
  Future<void> setNoticeNotifiedAt(DateTime t) =>
      _p.setInt('notice_notified_at', t.millisecondsSinceEpoch);

  /// Android's notification prompt was shown for a notice: never again.
  bool get noticesAsked => _p.getBool('notices_asked') ?? false;
  Future<void> setNoticesAsked() => _p.setBool('notices_asked', true);

  /// The scooter notices aim at: the OpenDash last seen on it.
  String? get noticeScooterJson => _p.getString('notice_scooter');
  Future<void> setNoticeScooterJson(String v) =>
      _p.setString('notice_scooter', v);

  /// The theme store's records (`lib/store/store_book.dart`), each a JSON
  /// text under its own name.
  String? themeStore(String name) => _p.getString('theme_store_$name');
  Future<void> setThemeStore(String name, String? json) => json == null
      ? _p.remove('theme_store_$name')
      : _p.setString('theme_store_$name', json);
}
