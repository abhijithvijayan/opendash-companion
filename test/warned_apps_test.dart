import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

const _service = 'in.abhijithvijayan.opendash.helper/in.abhijithvijayan.opendash.helper.HelperService';
const _get = 'settings get secure enabled_accessibility_services';
const _flag = {'id': 'm', 'name': 'Mods', 'reason': 'Switches the scooter to service mode.', 'packagePrefixes': ['com.mods.']};

void main() {
  tearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

  void flag() {
    final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
    CompanionCatalog.useBundledForTest(jsonEncode({...doc, 'flagged': [_flag]}));
  }

  group('standing', () {
    test('warned, OpenDash\'s, listed, or not checked', () {
      flag();
      expect(const OtherApp('com.mods.home', '1', isOpenDash: false, flag: _flag).standing, AppStanding.warned);
      expect(const OtherApp(kOpenDashPackage, '1', isOpenDash: true).standing, AppStanding.openDash);
      expect(const OtherApp(kHelperPackage, '1', isOpenDash: false, isHelper: true).standing, AppStanding.openDash);
      expect(knownApps.containsKey('com.brave.browser'), isTrue);
      expect(const OtherApp('com.brave.browser', '1', isOpenDash: false).standing, AppStanding.listed);
      expect(const OtherApp('org.example.notes', '1', isOpenDash: false).standing, AppStanding.unchecked);
      expect(
        const OtherApp('in.abhijithvijayan.maps', '1', isOpenDash: false, signer: SignerCheck.mismatch).standing,
        AppStanding.unchecked,
        reason: "named like OpenDash's apps, not signed by its key",
      );
      expect(const OtherApp('in.abhijithvijayan.maps', '1', isOpenDash: false, signer: SignerCheck.genuine).standing, AppStanding.openDash);
    });

    test('warned first, whatever else is true', () {
      expect(AppStanding.values.first, AppStanding.warned);
      expect(const OtherApp('com.brave.browser', '1', isOpenDash: false, flag: _flag).standing, AppStanding.warned);
    });
  });

  group('clean up', () {
    ShellReply? Function(String) settings(String initial) {
      var value = initial;
      return (cmd) {
        if (cmd == _get) return ShellReply(output: '$value\n', exitCode: 0);
        final put = RegExp(r"^settings put secure enabled_accessibility_services '(.*)'$").firstMatch(cmd);
        if (put != null) value = put.group(1)!;
        if (cmd.startsWith('pm uninstall')) return ShellReply(output: 'Success', exitCode: 0);
        return null;
      };
    }

    test('removes each app, then adds the helper after the services that are on', () async {
      final adb = FakeAdb(onShell: settings('com.other/.Svc'));
      final op = cleanUpWarnedOps(adb, ['com.mods.home', 'com.mods.ball'], helper: true);
      await op.run().last;
      expect(op.failed, isFalse);
      expect(adb.log, [
        'pm uninstall com.mods.home',
        'pm uninstall com.mods.ball',
        _get,
        "settings put secure enabled_accessibility_services 'com.other/.Svc:$_service'",
        'settings put secure accessibility_enabled 1',
        _get,
      ]);
    });

    test('a helper already on is left as it is, and service mode is never touched', () async {
      final adb = FakeAdb(onShell: settings(_service));
      await cleanUpWarnedOps(adb, ['com.mods.home'], helper: true).run().last;
      expect(adb.log.where((c) => c.startsWith('settings put')), isEmpty);
      expect(adb.log.where((c) => c.contains('scootermode') || c.contains('setprop')), isEmpty);
    });

    test('without the helper, only the apps', () async {
      final adb = FakeAdb(onShell: settings(''));
      await cleanUpWarnedOps(adb, ['com.mods.home'], helper: false).run().last;
      expect(adb.log, ['pm uninstall com.mods.home']);
    });

    test('never OpenDash, its helper or the stock software', () {
      for (final p in [kOpenDashPackage, kHelperPackage, 'com.olaelectric.hmiclient']) {
        expect(() => cleanUpWarnedOps(FakeAdb(), [p], helper: true), throwsArgumentError, reason: p);
      }
    });
  });

  testWidgets('the Apps tab: the warned app in Needs you in red with Remove, an unknown one marked not checked', (t) async {
    flag();
    await pumpApp(t,
        prefs: {'ack_version': kAckVersion},
        adb: FakeAdb(answers: {
          'pm path com.olaelectric.hmiclient': 'package:/x.apk',
          'pm list packages -3': 'package:org.example.notes\npackage:com.brave.browser\npackage:com.mods.home\n',
          'dumpsys package': '    versionName=1.0\n',
        }));
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('open-apps')), 200);
    expect(find.textContaining('1 not trusted', findRichText: true), findsOneWidget, reason: "the scooter screen's Apps card");
    await t.tap(find.byKey(const ValueKey('open-apps')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('other-app-org.example.notes')), 200);
    expect(find.byKey(const ValueKey('warned-com.mods.home')), findsOneWidget);
    expect(find.textContaining('Not trusted', findRichText: true), findsOneWidget);
    expect(find.textContaining('Mods'), findsNothing, reason: 'the flagged list names no mod to riders');
    expect(find.textContaining('Switches the scooter to service mode.'), findsOneWidget, reason: 'the reason once, in the card');
    expect(find.byKey(const ValueKey('unchecked-org.example.notes')), findsOneWidget);
    expect(find.text('Not checked by OpenDash'), findsOneWidget, reason: 'Brave is one OpenDash offers');
    final warned = t.getTopLeft(find.byKey(const ValueKey('other-app-com.mods.home'))).dy;
    expect(warned, lessThan(t.getTopLeft(find.byKey(const ValueKey('other-app-com.brave.browser'))).dy));
    expect(warned, lessThan(t.getTopLeft(find.byKey(const ValueKey('other-app-org.example.notes'))).dy));
    expect(find.descendant(of: find.byKey(const ValueKey('other-app-com.mods.home')), matching: find.byType(FilledButton)), findsOneWidget);
    expect(find.text('Clean up'), findsOneWidget);

    await t.ensureVisible(find.text('Clean up'));
    await t.pumpAndSettle();
    expect(find.text('Clean up').hitTestable(), findsOneWidget);
    await t.tap(find.text('Clean up'));
    await t.pumpAndSettle();
    expect(find.textContaining('uninstalls com.mods.home'), findsOneWidget);
    expect(find.textContaining('stays in service mode'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
  });
}
