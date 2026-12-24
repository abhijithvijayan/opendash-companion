import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' hide ConnectionState, StepState;
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/projection_setup.dart';
import 'package:opendash_companion/state/official_build.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/projection.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/progress_screen.dart';
import 'package:opendash_companion/ui/projection_setup_screen.dart';
import 'package:opendash_companion/ui/theme.dart';
import 'package:opendash_companion/ui/update_alerts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Shown extends ConnectionNotifier {
  _Shown(this.shown);
  final ConnectionState shown;
  @override
  ConnectionState build() => shown;
}

class _Op extends OperationNotifier {
  _Op(this.op);
  final OperationState op;
  @override
  OperationState? build() => op;
}

class _Found extends ProjectionReleases {
  _Found(this.found);
  final Map<String, Release>? found;
  @override
  Map<String, Release>? build() => found;
}

ProjectionApp _app(String id, String name) =>
    ProjectionApp(id: id, name: name, package: 'in.abhijithvijayan.opendash.${id == kOpenAutoId ? 'auto' : 'play'}', repo: 'x/$id', signer: 'a' * 64);
Release _release(String id) => Release(version: '1.0.0', build: 0, sha256: '', apkUrl: 'https://dl/$id.apk', apkName: '$id.apk');

ProjectionOffer _offer({List<OldCopy> old = const []}) => ProjectionOffer(
  apps: [(app: _app(kOpenAutoId, 'OpenAuto'), release: _release(kOpenAutoId)), (app: _app(kOpenPlayId, 'OpenPlay'), release: _release(kOpenPlayId))],
  old: old,
);

const _headunit = OldCopy(package: 'com.andrerinas.headunitrevived', name: 'Headunit Revived', forApp: kOpenAutoId);

/// The app's own font, so the screen is measured as a phone draws it.
Future<void> _loadFont() async {
  final bytes = File('assets/fonts/Archivo-Variable.ttf').readAsBytesSync();
  await (FontLoader('Archivo')..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)))).load();
}

void main() {
  setUpAll(_loadFont);
  late Prefs prefs;
  late Directory tmp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = Prefs(await SharedPreferences.getInstance());
    tmp = Directory.systemTemp.createTempSync('projection-screen');
  });

  Future<void> show(WidgetTester t, Widget home, {Brightness brightness = Brightness.light, List overrides = const []}) async {
    t.view.physicalSize = const Size(360, 640) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/c.log'))),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        theme: lightTheme,
        darkTheme: darkTheme,
        themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        home: home,
      ),
    ));
    await t.pumpAndSettle();
  }

  bool selected(WidgetTester t, String key) => t.any(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byIcon(Icons.radio_button_checked_rounded)));

  for (final brightness in Brightness.values) {
    testWidgets('one question on one screen, Android picked (${brightness.name})', (t) async {
      await show(t, ProjectionSetupScreen(offer: _offer(old: const [_headunit])), brightness: brightness);
      expect(Theme.of(t.element(find.byType(ProjectionSetupScreen))).brightness, brightness);
      expect(find.text("Your phone on the scooter's screen"), findsOneWidget);
      expect(find.text('Maps, music and calls from an Android phone.'), findsOneWidget);
      expect(find.text('Maps, music and calls from an iPhone.'), findsOneWidget);
      for (final c in ProjectionChoice.values) {
        expect(find.byKey(ValueKey('projection-${c.name}')), findsOneWidget);
      }
      expect(selected(t, 'projection-android'), isTrue);
      expect(selected(t, 'projection-iphone'), isFalse);
      expect(find.text(kAddLater), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Install'), findsOneWidget);
      // The old copy is named, and its box is left unticked.
      expect(find.text('Remove Headunit Revived'), findsOneWidget);
      expect(find.text('OpenAuto replaces it on the scooter.'), findsOneWidget);
      expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      // Fits a phone without scrolling.
      final scroll = t.state<ScrollableState>(find.byType(Scrollable).first);
      expect(scroll.position.maxScrollExtent, 0);
    });
  }

  testWidgets('the replacement goes with its app, and is ticked only by the rider', (t) async {
    await show(t, ProjectionSetupScreen(offer: _offer(old: const [_headunit])));
    await t.tap(find.byKey(const ValueKey('projection-iphone')));
    await t.pump();
    expect(find.text('Remove Headunit Revived'), findsNothing);
    await t.tap(find.byKey(const ValueKey('projection-both')));
    await t.pump();
    expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await t.tap(find.text('Remove Headunit Revived'));
    await t.pump();
    expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
  });

  testWidgets('Not now says Continue, is remembered, and leaves the screen', (t) async {
    await show(t, Builder(builder: (c) => Scaffold(body: Center(child: TextButton(
      onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => ProjectionSetupScreen(offer: _offer()))),
      child: const Text('open'),
    )))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('projection-notNow')));
    await t.pump();
    expect(find.widgetWithText(FilledButton, 'Continue'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('projection-go')));
    await t.pumpAndSettle();
    expect(find.byType(ProjectionSetupScreen), findsNothing);
    expect(prefs.projectionAsked, isTrue);
  });

  group('after OpenDash is installed, Done', () {
    setUp(() => CompanionCatalog.useBundledForTest(kBundledCatalogJson));
    tearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

    final installed = OperationState(
      'Installing OpenDash 1.0.0',
      [OpStep('install', 'Install OpenDash')..state = StepState.done],
      running: false,
      remindsOfUpdates: true,
    );

    Future<void> done(WidgetTester t, {Map<String, Release>? found, OperationState? op, bool offers = true}) async {
      await show(t, Builder(builder: (c) => Scaffold(body: Center(child: TextButton(
        onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const ProgressScreen())),
        child: const Text('open'),
      )))), overrides: [
        operationProvider.overrideWith(() => _Op(op ?? installed)),
        catalogOffersProvider.overrideWithValue(offers),
        projectionReleasesProvider.overrideWith(() => _Found(found)),
        connectionProvider.overrideWith(() => _Shown(const ConnectionState())),
        httpProvider.overrideWithValue(MockClient((_) async => http.Response('', 404))),
        openDashReleaseProvider.overrideWith((ref) async => const ReleaseMissing()),
        companionReleaseProvider.overrideWith((ref) async => const ReleaseMissing()),
        alertsPlatformProvider.overrideWithValue((
          allowed: () async => true,
          request: () async => (granted: true, prompted: true),
          openSettings: () async => true,
          schedule: () async {},
        )),
      ]);
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Done'));
      await t.pumpAndSettle();
    }

    testWidgets('goes on to the phone step when a release was found', (t) async {
      await done(t, found: {kOpenAutoId: _release(kOpenAutoId)});
      expect(find.byType(ProjectionSetupScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('projection-both')), findsNothing);
    });

    testWidgets('steps back as before when none was, or after an answer', (t) async {
      await done(t, found: const {});
      expect(find.byType(ProjectionSetupScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('not after a send to the inbox', (t) async {
      await done(
        t,
        found: {kOpenAutoId: _release(kOpenAutoId)},
        op: OperationState('Sending', [OpStep('send', 'Send it')..state = StepState.done], running: false, remindsOfUpdates: true),
      );
      expect(find.byType(ProjectionSetupScreen), findsNothing);
    });

    testWidgets('not from an unofficial build, which may not offer the list\'s apps', (t) async {
      await done(t, found: {kOpenAutoId: _release(kOpenAutoId)}, offers: false);
      expect(find.byType(ProjectionSetupScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });
  });
}
