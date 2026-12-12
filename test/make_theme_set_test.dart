import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/store/picture_import.dart';
import 'package:opendash_companion/store/picture_set.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';
import 'package:opendash_companion/ui/add_pictures.dart';
import 'package:opendash_companion/ui/make_theme_screen.dart';
import 'package:opendash_companion/ui/open_pack_screen.dart';

import 'fake_adb.dart';
import 'theme_store_widget_test.dart' show withOpenDash, open, settleIo;
import 'widget_test.dart' show pumpApp;

/// A made photo of two colours, as a PNG file.
Future<Uint8List> photoPng(Color top, Color bottom) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(
    const Rect.fromLTWH(0, 0, 500, 300),
    Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 300), [top, bottom]),
  );
  final img = await rec.endRecording().toImage(500, 300);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

Future<List<FoundPicture>> photos(WidgetTester t, List<String> names) async {
  const colours = [
    (Color(0xFF0A1630), Color(0xFF020306)),
    (Color(0xFF3B2A1E), Color(0xFF120C08)),
    (Color(0xFF16302A), Color(0xFF040A08)),
    (Color(0xFF2A1630), Color(0xFF080308)),
  ];
  return [
    for (final (i, n) in names.indexed)
      (name: n, bytes: (await t.runAsync(() => photoPng(colours[i % 4].$1, colours[i % 4].$2)))!),
  ];
}

Future<FakeAdb> connectedWith(
  WidgetTester t, {
  http.Client? client,
  Future<bool> Function(Uri)? opener,
  List<Override> extra = const [],
}) async {
  final adb = FakeAdb(answers: withOpenDash());
  await pumpApp(t, prefs: {'ack_version': 2}, adb: adb, client: client, opener: opener, extra: extra);
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('tab-themes')));
  await t.pumpAndSettle();
  await t.scrollUntilVisible(
    find.byKey(const ValueKey('theme-store')),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  return adb;
}

/// Lets the checks, which run in real isolates, finish.
Future<void> settleChecks(WidgetTester t) async {
  for (var i = 0; i < 60; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 300));
    if (find.textContaining('Checking').evaluate().isEmpty && i > 3) break;
  }
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

String nameOf(WidgetTester t) =>
    t.widget<TextField>(find.byKey(const ValueKey('picture-name'))).controller!.text;

void main() {
  testWidgets('several photos become one picture set: named, reordered, one removed, each checked', (t) async {
    final adb = await connectedWith(t);
    final pictures = await photos(t, ['1-harbour.png', 'IMG_2041.png', 'old_fern.png', 'ember.png']);
    await open(t, MakeThemeScreen(initialPictures: pictures));
    await settleChecks(t);

    for (var i = 0; i < 4; i++) {
      expect(find.byKey(ValueKey('photo-$i')), findsOneWidget);
    }
    expect(nameOf(t), 'Harbour');

    await tap(t, find.byKey(const ValueKey('photo-1')));
    expect(nameOf(t), 'IMG 2041');
    await t.enterText(find.byKey(const ValueKey('picture-name')), 'Night street long');
    await t.pump();
    expect(nameOf(t).runes.length, kPictureNameMax);
    await t.enterText(find.byKey(const ValueKey('picture-name')), 'Street');
    await t.pump();

    // Fern goes first; Ember is taken out.
    await tap(t, find.byKey(const ValueKey('photo-2')));
    await tap(t, find.byKey(const ValueKey('picture-left')));
    await tap(t, find.byKey(const ValueKey('picture-left')));
    expect(nameOf(t), 'Old fern');
    await tap(t, find.byKey(const ValueKey('photo-3')));
    await tap(t, find.byKey(const ValueKey('picture-remove')));
    expect(find.byKey(const ValueKey('photo-3')), findsNothing);
    await settleChecks(t);

    await tap(t, find.byKey(const ValueKey('send-own')));
    // A set offers the dashboard, or the dashboard and its first picture on the lock screen.
    final lockOnly = find.descendant(
      of: find.byType(SegmentedButton<MakeParts>),
      matching: find.text('Lock screen'),
    );
    expect(lockOnly, findsOneWidget);
    await t.tap(lockOnly, warnIfMissed: false);
    await t.pumpAndSettle();
    expect(
      t.widget<SegmentedButton<MakeParts>>(find.byType(SegmentedButton<MakeParts>)).selected,
      isNot(contains(MakeParts.lock)),
    );

    await t.ensureVisible(find.byKey(const ValueKey('theme-name')));
    await t.enterText(find.byKey(const ValueKey('theme-name')), 'Three Rides');
    await settleChecks(t);
    expect(find.textContaining('on all 3 pictures'), findsWidgets);
    await tap(t, find.byKey(const ValueKey('send-own')));
    expect(find.textContaining('3 pictures, each with its own colours'), findsOneWidget);

    // The preview goes to the next picture when tapped.
    await tap(t, find.byKey(const ValueKey('photo-0')));
    final shown = find.byKey(const ValueKey('crop-0'));
    expect(shown, findsOneWidget);
    await tap(t, shown);
    expect(find.byKey(const ValueKey('crop-1')), findsOneWidget);

    await t.ensureVisible(find.byKey(const ValueKey('send-own')));
    await t.tap(find.byKey(const ValueKey('send-own')));
    await settleIo(
      t,
      () => adb.pushedBytes.containsKey('$kOpenDashInbox/theme-pack-pending.json.part'),
      tries: 400,
    );
    final pending = jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/theme-pack-pending.json.part']!)) as Map;
    final sha = pending['packs'][0]['sha256'] as String;
    final pack = parsePack(adb.pushedBytes['$kOpenDashInbox/theme-packs/$sha.odtheme.part']!).pack!;
    expect(pack.id, matches(RegExp(r'^three-rides-[0-9a-f]{4}$')));
    expect(pack.backgrounds.map((b) => b.name), ['Old fern', 'Harbour', 'Street']);
    expect(pack.backgrounds.every((b) => b.paired), isTrue);
    expect(pack.assets.values.every((a) => a.type == 'image/jpeg'), isTrue);
    expect(isEditablePictureSet(pack), isTrue);
  }, timeout: const Timeout(Duration(minutes: 4)));

  testWidgets('a saved set opens again with its pictures and their names', (t) async {
    await connectedWith(t);
    final pictures = await photos(t, ['a', 'b']);
    final bytes = (await t.runAsync(() => pictureSetBytes(
          id: 'two-set',
          version: 3,
          name: 'Two',
          side: 'both',
          photoFirst: false,
          lock: false,
          pictures: [
            (name: 'Dawn', bytes: pictures[0].bytes, type: 'image/png', group: 0),
            (name: 'Dusk', bytes: pictures[1].bytes, type: 'image/png', group: 1),
          ],
          groupHues: [30, 220],
        )))!;
    final pack = parsePack(bytes).pack!;
    // A saved set opened as a file offers to be edited.
    Navigator.of(t.element(find.byKey(const ValueKey('theme-store')))).push(
      MaterialPageRoute<void>(builder: (_) => OpenPackScreen(initial: bytes)),
    );
    await t.pump(const Duration(milliseconds: 500));
    await settleIo(t, () => find.byKey(const ValueKey('send-pack')).evaluate().isNotEmpty, tries: 300);
    await t.scrollUntilVisible(find.byKey(const ValueKey('edit-own-pack')), 200, scrollable: find.byType(Scrollable).last);
    expect(find.byKey(const ValueKey('edit-own-pack')), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await open(t, MakeThemeScreen(editing: pack));
    await settleChecks(t);
    expect(nameOf(t), 'Dawn');
    await tap(t, find.byKey(const ValueKey('photo-1')));
    expect(nameOf(t), 'Dusk');
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('photos come from the gallery, a zip, a folder or a link, up to eight', (t) async {
    final pics = await photos(t, ['p0', 'p1', 'p2', 'p3']);
    final a = Archive()
      ..add(ArchiveFile.bytes('pack/blue-hour.png', pics[1].bytes))
      ..add(ArchiveFile.bytes('pack/red-sky.png', pics[2].bytes))
      ..add(ArchiveFile.bytes('pack/readme.txt', utf8.encode('hi')));
    final zip = ZipEncoder().encodeBytes(a);
    final client = MockClient((r) async => r.url.path == '/far.png'
        ? http.Response.bytes(pics[3].bytes, 200, headers: {'content-type': 'image/png'})
        : http.Response('<html></html>', 200, headers: {'content-type': 'text/html'}));
    final sources = PictureSources(
      gallery: (count) async => (
        files: [
          for (var i = 0; i < 9; i++) (bytes: pics[0].bytes, name: 'gallery-$i.png', tooBig: false, error: null),
        ].take(count).toList(),
        over: 9 > count ? 9 - count : 0,
      ),
      zip: () async => (bytes: zip, name: 'walls.zip', tooBig: false, error: null),
      folder: () async => '/somewhere',
      inFolder: (_) async => (pictures: [(name: 'folder-one.png', bytes: pics[2].bytes)], note: null),
    );
    await connectedWith(t, client: client, extra: [pictureSourcesProvider.overrideWithValue(sources)]);
    await open(t, const MakeThemeScreen());
    expect(find.byKey(const ValueKey('find-pictures')), findsOneWidget);

    Future<void> addFrom(String from) async {
      final add = find.byKey(const ValueKey('photo-add'));
      await tap(t, add.evaluate().isEmpty ? find.byKey(const ValueKey('more-ways')) : add);
      await t.tap(find.byKey(ValueKey('add-$from')));
      // A spinner may show while a zip or a folder is read.
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<int> count() async {
      await settleChecks(t);
      return find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('photo-') && (w.key as ValueKey).value != 'photo-add' && (w.key as ValueKey).value != 'photo-strip').evaluate().length;
    }

    // The zip: only its pictures are offered.
    await addFrom('zip');
    await settleIo(t, () => find.byKey(const ValueKey('choose-1')).evaluate().isNotEmpty, tries: 200);
    expect(find.text('blue-hour.png'), findsOneWidget);
    expect(find.text('readme.txt'), findsNothing);
    await t.tap(find.byKey(const ValueKey('choose-1')));
    await t.tap(find.byKey(const ValueKey('choose-0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('choose-add')));
    await t.pumpAndSettle();
    expect(await count(), 2);
    expect(nameOf(t), 'Red sky');

    await addFrom('folder');
    await settleIo(t, () => find.byKey(const ValueKey('choose-0')).evaluate().isNotEmpty, tries: 200);
    await t.tap(find.byKey(const ValueKey('choose-0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('choose-add')));
    await t.pumpAndSettle();
    expect(await count(), 3);

    // A link to a page is refused in the dialog; one to a picture is added.
    await addFrom('link');
    await t.enterText(find.byKey(const ValueKey('link-field')), 'https://example.org/page');
    await t.tap(find.byKey(const ValueKey('link-get')));
    await settleIo(t, () => find.textContaining('opens a page').evaluate().isNotEmpty);
    expect(find.textContaining('opens a page'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('link-field')), 'https://example.org/far.png');
    await t.tap(find.byKey(const ValueKey('link-get')));
    await settleIo(t, () => find.byKey(const ValueKey('link-field')).evaluate().isEmpty);
    await t.pumpAndSettle();
    expect(await count(), 4);
    expect(nameOf(t), 'Far');

    // The gallery fills the set to eight, and says what was left out.
    await addFrom('gallery');
    expect(await count(), kSetMaxPictures);
    expect(find.textContaining('5 were left out'), findsOneWidget);
    expect(find.byKey(const ValueKey('photo-add')), findsNothing);
  }, timeout: const Timeout(Duration(minutes: 4)));

  testWidgets('Find pictures opens each page in the browser, nothing else', (t) async {
    final opened = <Uri>[];
    await connectedWith(t, opener: (u) async {
      opened.add(u);
      return true;
    });
    await open(t, const MakeThemeScreen());
    expect(find.text('Pictures you download are yours to use on your own scooter.'), findsOneWidget);
    for (var i = 0; i < kFindPictures.length; i++) {
      await tap(t, find.byKey(ValueKey('find-$i')));
    }
    expect(opened.map((u) => u.toString()), [
      'https://images.nasa.gov',
      'https://commons.wikimedia.org',
      'https://www.rockstargames.com/VI/media/artwork-wallpapers',
    ]);
    expect(find.text('Public domain'), findsOneWidget);
    expect(find.text("Free licences: check each picture's page"), findsOneWidget);
    expect(find.text('For personal use'), findsOneWidget);
  });
}
