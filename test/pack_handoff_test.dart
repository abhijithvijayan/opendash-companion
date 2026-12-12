import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/store/pack_handoff.dart';
import 'package:opendash_companion/theme_pack/core_data.dart';

import 'fake_adb.dart';

const inbox = kOpenDashInbox;

String sha(List<int> b) => sha256.convert(b).toString();

/// The pushes and moves, in order, without the temp file names.
List<String> steps(FakeAdb adb) => [
  for (final l in adb.log)
    if (l.startsWith('push ')) 'push ${l.split(' ').last}' else l,
];

void main() {
  final a = Uint8List.fromList(utf8.encode('{"pack":"a"}'));
  final b = Uint8List.fromList(utf8.encode('{"pack":"b"}'));

  test('packs go first, each written aside and moved, the pending file last, then OpenDash is asked to look', () async {
    final adb = FakeAdb();
    final request = await packHandoff(adb, [
      PackFile(a, space: 'local', sourceName: 'Yours'),
      PackFile(b, space: '0123456789abcdef', sourceName: 'Dusk Themes'),
    ], tryIt: sha(b));
    expect(steps(adb), [
      'mkdir -p $inbox/theme-packs',
      'push $inbox/theme-packs/${sha(a)}.odtheme.part',
      'mv $inbox/theme-packs/${sha(a)}.odtheme.part $inbox/theme-packs/${sha(a)}.odtheme',
      'push $inbox/theme-packs/${sha(b)}.odtheme.part',
      'mv $inbox/theme-packs/${sha(b)}.odtheme.part $inbox/theme-packs/${sha(b)}.odtheme',
      'pull $inbox/theme-pack-pending.json',
      'push $inbox/theme-pack-pending.json.part',
      'mv $inbox/theme-pack-pending.json.part $inbox/theme-pack-pending.json',
      'timeout 4 am broadcast -a $kLookInboxAction -n $kOpenDashQueryReceiver',
    ]);
    expect(adb.pushedBytes['$inbox/theme-packs/${sha(a)}.odtheme.part'], a);
    expect(
      jsonDecode(
        utf8.decode(adb.pushedBytes['$inbox/theme-pack-pending.json.part']!),
      ),
      {
        'v': 1,
        'request': request,
        'packs': [
          {'sha256': sha(a), 'space': 'local', 'sourceName': 'Yours'},
          {
            'sha256': sha(b),
            'space': '0123456789abcdef',
            'sourceName': 'Dusk Themes',
          },
        ],
        'try': sha(b),
      },
    );
    expect(request, matches(RegExp(r'^[0-9a-f]{32}$')));
  });

  test('a pending file OpenDash has not read yet is kept, the new send first and its try', () async {
    final old = Uint8List.fromList(utf8.encode('{"pack":"old"}'));
    final adb = FakeAdb()
      ..files['$inbox/theme-pack-pending.json'] = jsonEncode({
        'v': 1,
        'packs': [
          {'sha256': sha(old), 'space': 'local', 'sourceName': 'Yours'},
          {'sha256': sha(a), 'space': 'local', 'sourceName': 'Yours'},
        ],
        'try': sha(old),
      });
    final request = await packHandoff(adb, [
      PackFile(a, space: 'local', sourceName: 'Yours'),
    ]);
    final sent = jsonDecode(
      utf8.decode(adb.pushedBytes['$inbox/theme-pack-pending.json.part']!),
    );
    expect(sent['request'], request);
    expect([for (final p in sent['packs']) p['sha256']], [sha(a), sha(old)]);
    expect(sent['try'], sha(old));
  });

  test('an unreadable pending file there is replaced', () async {
    final adb = FakeAdb()..files['$inbox/theme-pack-pending.json'] = 'nope';
    final request = await packHandoff(adb, [
      PackFile(a, space: 'local', sourceName: 'Yours'),
    ], tryIt: sha(a));
    final sent = jsonDecode(
      utf8.decode(adb.pushedBytes['$inbox/theme-pack-pending.json.part']!),
    );
    expect(sent, {
      'v': 1,
      'request': request,
      'packs': [
        {'sha256': sha(a), 'space': 'local', 'sourceName': 'Yours'},
      ],
      'try': sha(a),
    });
  });

  test('a source name is cut to 24 characters and cleaned of hidden ones', () {
    expect(
      PackFile(
        a,
        space: 'local',
        sourceName: 'A\u202Every long source name that goes on',
      ).sourceName,
      'Avery long source name t',
    );
  });

  test('what OpenDash would refuse is never sent', () async {
    final adb = FakeAdb();
    expect(() => packHandoff(adb, []), throwsArgumentError);
    expect(
      () => packHandoff(adb, [
        for (var i = 0; i < 13; i++)
          PackFile(Uint8List.fromList([i]), space: 'local', sourceName: ''),
      ]),
      throwsArgumentError,
    );
    expect(
      () => packHandoff(adb, [PackFile(a, space: 'Local', sourceName: '')]),
      throwsArgumentError,
    );
    expect(
      () => packHandoff(adb, [
        PackFile(
          Uint8List(PackCore.maxBytes + 1),
          space: 'local',
          sourceName: '',
        ),
      ]),
      throwsArgumentError,
    );
    expect(
      () => packHandoff(adb, [
        PackFile(a, space: 'local', sourceName: ''),
      ], tryIt: sha(b)),
      throwsArgumentError,
    );
    expect(adb.log, isEmpty);
  });

  test('a pack as big as OpenDash takes goes: the cap here is its 4 MB', () async {
    expect(PackCore.maxBytes, 4 * 1024 * 1024);
    final adb = FakeAdb();
    await packHandoff(adb, [
      PackFile(Uint8List(PackCore.maxBytes), space: 'local', sourceName: ''),
    ]);
    expect(adb.pushedBytes.keys.where((k) => k.endsWith('.odtheme.part')), hasLength(1));
  });

  test(
    'a move the scooter refuses fails the send and leaves no pending file',
    () async {
      final adb = FakeAdb(
        onShell: (c) =>
            c.startsWith('mv ') ? ShellReply(output: '', exitCode: 1) : null,
      );
      await expectLater(
        packHandoff(adb, [PackFile(a, space: 'local', sourceName: 'Yours')]),
        throwsA(anything),
      );
      expect(
        adb.log.where((l) => l.contains('theme-pack-pending.json.part')),
        isEmpty,
      );
    },
  );

  group('own picture', () {
    final dash = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4, 5]);
    final lock = Uint8List.fromList([0xFF, 0xD8, 0xFF, 9, 9]);

    test('the pictures go first, the pending file last, then OpenDash is asked to look', () async {
      final adb = FakeAdb();
      final request = await ownPictureHandoff(
        adb,
        theme: 'apex',
        dash: dash,
        lock: lock,
        extra: 0.15,
        side: 'light',
      );
      expect(steps(adb), [
        'mkdir -p $inbox/own-picture',
        'push $inbox/own-picture/${sha(dash)}.img.part',
        'mv $inbox/own-picture/${sha(dash)}.img.part $inbox/own-picture/${sha(dash)}.img',
        'push $inbox/own-picture/${sha(lock)}.img.part',
        'mv $inbox/own-picture/${sha(lock)}.img.part $inbox/own-picture/${sha(lock)}.img',
        'push $inbox/own-picture-pending.json.part',
        'mv $inbox/own-picture-pending.json.part $inbox/own-picture-pending.json',
        'timeout 4 am broadcast -a $kLookInboxAction -n $kOpenDashQueryReceiver',
      ]);
      expect(
        jsonDecode(
          utf8.decode(adb.pushedBytes['$inbox/own-picture-pending.json.part']!),
        ),
        {
          'v': 1,
          'request': request,
          'theme': 'apex',
          'dash': sha(dash),
          'lock': sha(lock),
          'remove': [],
          'extra': 0.15,
          'side': 'light',
        },
      );
    });

    test('only the dash', () async {
      final adb = FakeAdb();
      final request = await ownPictureHandoff(
        adb,
        theme: 'classic',
        dash: dash,
      );
      expect(
        jsonDecode(
          utf8.decode(adb.pushedBytes['$inbox/own-picture-pending.json.part']!),
        ),
        {
          'v': 1,
          'request': request,
          'theme': 'classic',
          'dash': sha(dash),
          'lock': null,
          'remove': [],
          'extra': 0.0,
          'side': 'both',
        },
      );
    });

    test('what OpenDash would refuse is never sent', () {
      final adb = FakeAdb();
      expect(
        () => ownPictureHandoff(adb, theme: 'classic'),
        throwsArgumentError,
      );
      expect(
        () => ownPictureHandoff(adb, theme: 'pulse', dash: dash),
        throwsArgumentError,
      );
      expect(
        () => ownPictureHandoff(adb, theme: 'classic', dash: dash, extra: 0.41),
        throwsArgumentError,
      );
      expect(
        () =>
            ownPictureHandoff(adb, theme: 'classic', dash: dash, side: 'grey'),
        throwsArgumentError,
      );
      expect(
        () => ownPictureHandoff(
          adb,
          theme: 'classic',
          dash: Uint8List(8 * 1024 * 1024 + 1),
        ),
        throwsArgumentError,
      );
      expect(adb.log, isEmpty);
    });
  });

  test("a gallery pack goes with the gallery's index and signature, before the pending file", () async {
    final adb = FakeAdb();
    await packHandoff(
      adb,
      [PackFile(a, space: '0123456789abcdef', sourceName: 'OpenDash gallery')],
      tryIt: sha(a),
      galleryIndex: (json: '{"format":1}', sig: 'c2ln'),
    );
    final s = steps(adb);
    expect(
      s.indexOf('push $inbox/theme-packs/index.json.part'),
      greaterThan(s.indexOf('push $inbox/theme-packs/${sha(a)}.odtheme.part')),
    );
    expect(
      s.indexOf('push $inbox/theme-packs/index.json.sig.part'),
      lessThan(s.indexOf('push $inbox/theme-pack-pending.json.part')),
    );
    expect(
      utf8.decode(adb.pushedBytes['$inbox/theme-packs/index.json.part']!),
      '{"format":1}',
    );
    expect(
      utf8.decode(adb.pushedBytes['$inbox/theme-packs/index.json.sig.part']!),
      'c2ln',
    );
    expect(
      () => packHandoff(
        adb,
        [PackFile(a, space: 'local', sourceName: 'Yours')],
        galleryIndex: (json: 'x' * (kGalleryIndexMaxBytes + 1), sig: ''),
      ),
      throwsArgumentError,
    );
  });
}
