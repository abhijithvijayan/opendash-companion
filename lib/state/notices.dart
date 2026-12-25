import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../adb/adb.dart';
import '../scooter/catalog.dart';
import '../scooter/catalog_format.dart';
import '../scooter/inbox_handoff.dart';
import '../scooter/notices.dart';
import '../scooter/operations.dart';
import 'prefs.dart';
import 'providers.dart';

/// The phone's clock for notices. Tests set their own.
final noticeClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// The catalogue's notices, read once per copy; the ones that do not read
/// are logged by id and reason, never their text.
List<CatalogNotice> catalogNotices(void Function(String line) log) {
  final doc = CompanionCatalog.current;
  if (!identical(doc, _readFrom)) {
    final r = readNotices(doc.notices);
    for (final (id, reason) in r.dropped) {
      log('notice ${id ?? '-'} phone dropped ($reason)');
    }
    _readFrom = doc;
    _read = r.notices;
  }
  return _read;
}

CatalogDoc? _readFrom;
List<CatalogNotice> _read = const [];

/// The scooter notices aim at: the one connected now, else the OpenDash
/// last seen (kept in [Prefs.noticeScooterJson]).
NoticeScooter? noticeScooter(Prefs prefs, ScooterStatus? status) {
  if (status != null && status.isOlaHeadUnit) {
    return NoticeScooter.fromStatus(build: status.openDashBuild ?? 0, payload: _payload(status), beta: status.accepts?.beta);
  }
  final kept = prefs.noticeScooterJson;
  if (kept == null) return null;
  try {
    return NoticeScooter.fromJson(jsonDecode(kept));
  } on FormatException {
    return null;
  }
}

Map<String, Object?>? _payload(ScooterStatus s) {
  final p = s.accepts?.usage?['payload'];
  return p is Map ? p.cast<String, Object?>() : null;
}

/// The handled notice ids and those opened from a notification in this
/// run, which stay on screen until closed although handled.
class PhoneNoticesState {
  const PhoneNoticesState({this.handled = const [], this.opened = const {}});
  final List<String> handled;
  final Set<String> opened;
}

final phoneNoticesProvider = NotifierProvider<PhoneNotices, PhoneNoticesState>(PhoneNotices.new);

class PhoneNotices extends Notifier<PhoneNoticesState> {
  @override
  PhoneNoticesState build() => PhoneNoticesState(handled: ref.read(prefsProvider).noticesHandled);

  void _log(String line) => ref.read(appLogProvider).add(line);

  Future<void> _handle(String id, {Set<String>? opened}) async {
    final handled = [...state.handled.where((h) => h != id), id];
    final kept = handled.length > kNoticesKept ? handled.sublist(handled.length - kNoticesKept) : handled;
    state = PhoneNoticesState(handled: kept, opened: opened ?? state.opened);
    await ref.read(prefsProvider).setNoticesHandled(kept);
  }

  Future<void> close(CatalogNotice n) async {
    _log('notice ${n.id} phone closed');
    await _handle(n.id, opened: {...state.opened}..remove(n.id));
  }

  /// Its button: an https address in the browser as the catalogue wrote
  /// it, nothing added; Review, the scooter's app list on that app
  /// ([reviewFocusProvider]), where Uninstall still asks first.
  Future<void> act(CatalogNotice n) async {
    final a = n.action;
    if (a == null) return;
    _log('notice ${n.id} phone acted (${a.type})');
    await _handle(n.id, opened: {...state.opened}..remove(n.id));
    switch (a.type) {
      case 'link':
        final u = Uri.parse(a.url!);
        if (u.scheme == 'https') await ref.read(noticeUrlOpenerProvider)(u);
      case 'review':
        ref.read(reviewFocusProvider.notifier).focus(n.ifFlagged!);
      case 'update':
        ref.invalidate(openDashReleaseProvider);
    }
  }

  /// The rider tapped its notification: handled, and shown in this run
  /// until closed, so its button is still there.
  Future<void> tapped(String id) async {
    _log('notice $id phone acted (notification)');
    await _handle(id, opened: {...state.opened, id});
  }

  /// Takes what a connection to the scooter says: the dashboard's handled
  /// ids, the scooter's facts for targeting, `ifFlagged` notices whose app
  /// has gone are forgotten; and leaves the dashboard the ids it has not
  /// got, for an OpenDash that reads them.
  Future<void> sync(ScooterStatus status, Adb adb) async {
    // A warning is forgotten when its app is gone, not when it is unread.
    if (!status.isOlaHeadUnit || !status.appsChecked) return;
    final prefs = ref.read(prefsProvider);
    final scooter = noticeScooter(prefs, status);
    if (scooter != null && status.openDashInstalled) await prefs.setNoticeScooterJson(jsonEncode(scooter.toJson()));
    final r = syncHandledNotices(
      all: catalogNotices(_log),
      handled: state.handled,
      fromScooter: status.noticesHandled,
      flagged: status.flaggedIds,
    );
    for (final id in r.forgotten) {
      _log('notice $id phone forgotten (app gone)');
    }
    if (r.handled.join(',') != state.handled.join(',')) {
      state = PhoneNoticesState(handled: r.handled, opened: state.opened);
      await prefs.setNoticesHandled(r.handled);
    }
    if (r.send.isEmpty || (status.openDashBuild ?? 0) < kOpenDashNoticesBuild || status.accepts == null) return;
    try {
      await stageInboxFile(adb, kCompanionNoticesFile, handledNoticesPayload({...?status.noticesHandled, ...r.send}));
      await askOpenDashToLook(adb);
      _log('notices phone sent ${r.send.length}');
    } catch (e) {
      _log('notices phone send failed: ${e.runtimeType}');
    }
  }
}

/// Opens an https address in the browser. Tests set their own.
final noticeUrlOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => (u) => launchUrl(u, mode: LaunchMode.externalApplication).catchError((_) => false),
);

/// The flagged id a notice's Review asked the scooter screen to show, and
/// whether it has been scrolled to.
final reviewFocusProvider = NotifierProvider<ReviewFocus, ({String id, bool scrolled})?>(ReviewFocus.new);

class ReviewFocus extends Notifier<({String id, bool scrolled})?> {
  @override
  ({String id, bool scrolled})? build() => null;

  void focus(String id) => state = (id: id, scrolled: false);
  void scrolled() {
    final s = state;
    if (s != null && !s.scrolled) state = (id: s.id, scrolled: true);
  }

  void clear() => state = null;
}

/// The notices to show as cards now: those for this phone and its scooter
/// not handled yet, then any opened from a notification in this run.
final phoneNoticeQueueProvider = Provider<List<CatalogNotice>>((ref) {
  final prefs = ref.read(prefsProvider);
  final state = ref.watch(phoneNoticesProvider);
  final conn = ref.watch(connectionProvider);
  final status = conn.connected ? conn.status : null;
  final scooter = noticeScooter(prefs, status);
  final beta = ref.watch(betaChannelProvider);
  final now = ref.read(noticeClockProvider)();
  final all = catalogNotices(ref.read(appLogProvider).add);
  bool applies(CatalogNotice n) => phoneNoticeApplies(
        n,
        now: now,
        scooter: scooter,
        // Unknown until every app is checked.
        flagged: status?.isOlaHeadUnit == true && status!.appsChecked ? status.flaggedIds : null,
        beta: beta,
      );
  final handled = {...state.handled}..removeAll(state.opened);
  return phoneNoticeQueue(all, applies: applies, handled: handled);
});
