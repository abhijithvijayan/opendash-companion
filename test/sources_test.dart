import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as c;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/store/sources.dart';
import 'package:opendash_companion/theme_pack/core_data.dart';

const index = 'https://themes.example.org/v1/index.json';

Future<(String key, Future<String> Function(List<int>) sign)> keys() async {
  final pair = await Ed25519().newKeyPair();
  final pub = await pair.extractPublicKey();
  return (
    base64.encode(pub.bytes),
    (List<int> b) async => base64.encode((await Ed25519().sign(b, keyPair: pair)).bytes),
  );
}

Map<String, Object?> entry({String id = 'dusk', int version = 3, Uint8List? file, String url = 'dusk-3.odtheme'}) {
  final f = file ?? Uint8List.fromList(utf8.encode('{"pack":1}'));
  return {
    'id': id,
    'version': version,
    'name': 'Dusk',
    'blurb': 'Soft rings',
    'sha256': c.sha256.convert(f).toString(),
    'bytes': f.length,
    'url': url,
    'preview': 'dusk.png',
    'minOpenDash': 60000,
  };
}

void main() {
  group('a source link', () {
    const key = 'ScWXCRct9cQ/jSX+j3wihxKxsMzxtMcyZkIURuHXmBA=';

    test('in its own form', () {
      final l = parseSourceLink(sourceLinkOf(url: index, key: key, name: 'Dusk Themes'));
      expect(l, (url: index, key: key, name: 'Dusk Themes'));
    });

    test('as the https address with the key after #, URL-safe and unpadded', () {
      final l = parseSourceLink('$index#key=ScWXCRct9cQ_jSX-j3wihxKxsMzxtMcyZkIURuHXmBA&name=Dusk');
      expect(l, (url: index, key: key, name: 'Dusk'));
    });

    test('as the address and the key pasted apart', () {
      expect(parseSourceLink(' $index ', key: ' $key '), (url: index, key: key, name: null));
    });

    test('refused: no key, a short key, not https, a password in it', () {
      expect(parseSourceLink(index), isNull);
      expect(parseSourceLink(index, key: 'AAAA'), isNull);
      expect(parseSourceLink('http://themes.example.org/index.json', key: key), isNull);
      expect(parseSourceLink('https://me:pw@themes.example.org/index.json', key: key), isNull);
      expect(parseSourceLink('opendash-source:?url=ftp://x/index.json&key=$key'), isNull);
    });

    test("a source's space is the first 16 hex of the SHA-256 of its key", () {
      expect(spaceOf(key), c.sha256.convert(base64.decode(key)).toString().substring(0, 16));
    });
  });

  group('an index', () {
    test('reads, with addresses taken from where it is', () {
      final i = parseIndex(jsonEncode({'format': 1, 'name': 'Dusk Themes', 'issued': 12, 'packs': [entry()]}), Uri.parse(index))!;
      expect([i.name, i.issued], ['Dusk Themes', 12]);
      final p = i.packs.single;
      expect([p.id, p.version, p.url, p.preview, p.minOpenDash], ['dusk', 3, 'https://themes.example.org/v1/dusk-3.odtheme', 'https://themes.example.org/v1/dusk.png', 60000]);
    });

    test('a beta entry is marked; one of an unknown channel is left out', () {
      final i = parseIndex(jsonEncode({'format': 1, 'name': 'g', 'issued': 1, 'packs': [
        {...entry(), 'channel': 'beta'},
        {...entry(), 'id': 'odd', 'channel': 'nightly'},
      ]}), Uri.parse(index))!;
      expect(i.packs.single.id, 'dusk');
      expect(i.packs.single.beta, isTrue);
    });

    test('an entry that does not read is left out on its own; of one id the higher version stays', () {
      final i = parseIndex(jsonEncode({
        'format': 1,
        'name': 'x',
        'issued': 1,
        'packs': [
          entry(),
          entry(id: 'dusk', version: 5),
          {...entry(id: 'bad-sha'), 'sha256': 'abc'},
          {...entry(id: 'too-big'), 'bytes': PackCore.maxBytes + 1},
          entry(id: 'plain', url: 'http://elsewhere.example.org/p.odtheme'),
          entry(id: 'Caps'),
          {...entry(id: 'no-name'), 'name': 5},
          'junk',
        ],
      }), Uri.parse(index))!;
      expect([for (final p in i.packs) '${p.id}@${p.version}'], ['dusk@5']);
    });

    test('hosted and linked entries read alike; paid and unknown kinds are skipped, not an error', () {
      final i = parseIndex(jsonEncode({
        'format': 1,
        'name': 'OpenDash gallery',
        'issued': 2,
        'packs': [
          {...entry(id: 'hosted'), 'kind': 'hosted'},
          {...entry(id: 'linked'), 'kind': 'linked'},
          {...entry(id: 'paid'), 'kind': 'paid'},
          {...entry(id: 'later'), 'kind': 'something-new'},
          entry(id: 'nokind'),
        ],
      }), Uri.parse(index))!;
      expect([for (final p in i.packs) p.id], ['hosted', 'linked', 'nokind']);
    });

    test('a newer format, or not an index, is refused', () {
      expect(parseIndex(jsonEncode({'format': 2, 'name': 'x', 'issued': 1, 'packs': []}), Uri.parse(index)), isNull);
      expect(parseIndex('[]', Uri.parse(index)), isNull);
      expect(parseIndex('{', Uri.parse(index)), isNull);
    });
  });

  group('fetching', () {
    test('a signed index is taken; a bad signature or an older one is not', () async {
      final (key, sign) = await keys();
      final body = utf8.encode(jsonEncode({'format': 1, 'name': 'Dusk', 'issued': 12, 'packs': [entry()]}));
      var sig = await sign(body);
      final client = MockClient((r) async => r.url.toString() == index
          ? http.Response.bytes(body, 200)
          : r.url.toString() == '$index.sig'
              ? http.Response(sig, 200)
              : http.Response('', 404));
      expect(await fetchIndex(client, url: index, key: key), isA<IndexFetched>());
      expect(await fetchIndex(client, url: index, key: key, issuedFloor: 12), isA<IndexFetched>());
      expect(((await fetchIndex(client, url: index, key: key, issuedFloor: 13)) as IndexRefused).why, contains('older'));
      sig = await sign(utf8.encode('something else'));
      expect(((await fetchIndex(client, url: index, key: key)) as IndexRefused).why, contains('not signed'));
    });

    test('a source that does not answer', () async {
      final (key, _) = await keys();
      final r = await fetchIndex(MockClient((_) async => http.Response('', 500)), url: index, key: key);
      expect(r, isA<IndexRefused>());
    });

    test('a pack is taken only whole and as the index says', () async {
      final file = Uint8List.fromList(utf8.encode('{"pack":1}'));
      final p = parseIndex(jsonEncode({'format': 1, 'name': 'x', 'issued': 1, 'packs': [entry(file: file)]}), Uri.parse(index))!.packs.single;
      expect(await fetchPack(MockClient((_) async => http.Response.bytes(file, 200)), p), file);
      expect(await fetchPack(MockClient((_) async => http.Response.bytes(utf8.encode('{"pack":2}'), 200)), p), isNull);
      expect(await fetchPack(MockClient((_) async => http.Response.bytes([...file, 32], 200)), p), isNull);
    });

    test('a preview must be a picture, and small', () async {
      final p = parseIndex(jsonEncode({'format': 1, 'name': 'x', 'issued': 1, 'packs': [entry()]}), Uri.parse(index))!.packs.single;
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0, 0, 0]);
      expect(await fetchPreview(MockClient((_) async => http.Response.bytes(png, 200)), p), png);
      expect(await fetchPreview(MockClient((_) async => http.Response('<html>', 200)), p), isNull);
      expect(await fetchPreview(MockClient((_) async => http.Response.bytes([...png, ...Uint8List(kPreviewMaxBytes)], 200)), p), isNull);
    });
  });

  // The gallery had one host. Read for a takedown, 2026-12-22.
  group('the gallery on the mirror', () {
    const pages = 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/';
    const mirror = 'https://opendash-releases.abhijithvijayan.workers.dev/themes/v1/';

    test('a file of the official gallery has a place on the mirror, and no other address has', () {
      expect(galleryMirror('${pages}index.json'), '${mirror}index.json');
      expect(galleryMirror('${pages}index.json.sig'), '${mirror}index.json.sig');
      expect(galleryMirror('${pages}packs/paper-3.odtheme'), '${mirror}packs/paper-3.odtheme');
      expect(galleryMirror('https://example.org/themes/v1/index.json'), isNull);
      expect(galleryMirror('${mirror}index.json'), isNull);
    });

    test('GitHub Pages gone: the file comes from the mirror; answering, the mirror is not asked', () async {
      final asked = <String>[];
      var gone = true;
      final client = MockClient((r) async {
        asked.add('${r.url}');
        if ('${r.url}'.startsWith(pages)) return gone ? http.Response('Not Found', 404) : http.Response('pages', 200);
        return http.Response('mirror', 200);
      });
      expect(utf8.decode((await getCapped(client, '${pages}index.json', 100))!), 'mirror');
      expect(asked, ['${pages}index.json', '${mirror}index.json']);
      asked.clear();
      gone = false;
      expect(utf8.decode((await getCapped(client, '${pages}index.json', 100))!), 'pages');
      expect(asked, ['${pages}index.json']);
      asked.clear();
      gone = true;
      expect(await getCapped(client, 'https://example.org/x.json', 100), isNotNull, reason: 'another source is asked once, as before');
      expect(asked, ['https://example.org/x.json']);
    });
  });
}
