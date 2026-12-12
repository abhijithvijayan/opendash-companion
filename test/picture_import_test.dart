import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/store/picture_import.dart';

final png = base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(40, 7)]);

Uint8List zipOf(List<ArchiveFile> files) {
  final a = Archive();
  for (final f in files) {
    a.add(f);
  }
  return ZipEncoder().encodeBytes(a);
}

void main() {
  group('a zip', () {
    test('lists its pictures by their own names, and nothing else', () {
      final link = ArchiveFile.symlink('wallpapers/link.png', '/etc/passwd');
      final zip = zipOf([
        ArchiveFile.bytes('wallpapers/Coast.JPG', jpeg),
        ArchiveFile.bytes('wallpapers/deep/forest.png', png),
        ArchiveFile.bytes('readme.txt', utf8.encode('hello')),
        ArchiveFile.bytes('__MACOSX/wallpapers/._Coast.JPG', jpeg),
        ArchiveFile.bytes('.hidden.png', png),
        ArchiveFile.bytes('../escape.png', png),
        ArchiveFile.bytes('/abs.png', png),
        ArchiveFile.bytes('C:/windows.png', png),
        ArchiveFile.bytes('fake.png', utf8.encode('<html>not a picture</html>')),
        link,
      ]);
      final l = picturesInZip(zip);
      expect(l.pictures.map((p) => p.name), ['Coast.JPG', 'forest.png']);
      expect(l.pictures.first.bytes, jpeg);
    });

    test('with more files than it may hold is not read at all', () {
      final zip = zipOf([
        for (var i = 0; i <= kImportMaxEntries; i++) ArchiveFile.bytes('p$i.png', png),
      ]);
      final l = picturesInZip(zip);
      expect(l.pictures, isEmpty);
      expect(l.note, contains('more than $kImportMaxEntries files'));
    });

    test('a picture over the limit is left out, by the size the zip gives', () {
      final zip = zipOf([
        ArchiveFile.bytes('huge.png', Uint8List(kPickedPictureMax + 1)..setAll(0, png)),
        ArchiveFile.bytes('small.png', png),
      ]);
      // A run of zeros packs small: the zip itself is tiny.
      expect(zip.length, lessThan(1024 * 1024));
      final l = picturesInZip(zip);
      expect(l.pictures.map((p) => p.name), ['small.png']);
      expect(l.note, contains('over 30 MB'));
    });

    test('an entry that unpacks past the size it gives is never read past it', () {
      final zip = zipOf([ArchiveFile.bytes('bomb.png', Uint8List(4 * 1024 * 1024)..setAll(0, png))]);
      // Make the central directory say the entry is 100 bytes.
      final b = ByteData.sublistView(zip);
      var at = -1;
      for (var i = zip.length - 22; i >= 0; i--) {
        if (b.getUint32(i, Endian.little) == 0x02014b50) {
          at = i;
          break;
        }
      }
      expect(at, isNonNegative);
      b.setUint32(at + 24, 100, Endian.little);
      final l = picturesInZip(zip);
      expect(l.pictures.every((p) => p.bytes.length <= 100), isTrue);
    });

    test('only so many are listed', () {
      final zip = zipOf([
        for (var i = 0; i < kImportMaxPictures + 5; i++) ArchiveFile.bytes('p$i.png', png),
      ]);
      final l = picturesInZip(zip);
      expect(l.pictures, hasLength(kImportMaxPictures));
      expect(l.note, contains('Only the first $kImportMaxPictures'));
    });

    test('a file that is no zip says so', () {
      expect(picturesInZip(Uint8List.fromList(utf8.encode('just some text, long enough to look'))).note, contains('not a zip'));
      expect(picturesInZip(Uint8List(3)).pictures, isEmpty);
    });
  });

  group('a folder', () {
    late Directory dir, outside;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('pictures');
      outside = Directory.systemTemp.createTempSync('outside');
    });
    tearDown(() {
      dir.deleteSync(recursive: true);
      outside.deleteSync(recursive: true);
    });

    test('lists its pictures and those of the folders in it, never through a link', () async {
      File('${dir.path}/sunset.jpg').writeAsBytesSync(jpeg);
      Directory('${dir.path}/more').createSync();
      File('${dir.path}/more/river.png').writeAsBytesSync(png);
      File('${dir.path}/.thumb.png').writeAsBytesSync(png);
      File('${dir.path}/notes.txt').writeAsStringSync('x');
      File('${outside.path}/secret.png').writeAsBytesSync(png);
      Link('${dir.path}/linked.png').createSync('${outside.path}/secret.png');
      Link('${dir.path}/linked-folder').createSync(outside.path);
      final l = await picturesInFolder(dir.path);
      expect(l.pictures.map((p) => p.name).toSet(), {'sunset.jpg', 'river.png'});
    });

    test('one the phone will not open says what to do instead', () async {
      final l = await picturesInFolder('${dir.path}/missing');
      expect(l.pictures, isEmpty);
      expect(l.note, contains('Choose photos'));
    });
  });

  group('a link', () {
    Future<({FoundPicture? picture, String? error})> get(
      String url,
      Future<http.StreamedResponse> Function(http.BaseRequest) answer, {
      Duration timeout = const Duration(seconds: 30),
    }) =>
        fetchPictureFromLink(MockClient.streaming((r, _) => answer(r)), url, timeout: timeout);

    http.StreamedResponse picture(List<int> bytes, {String type = 'image/png', int status = 200, Map<String, String> headers = const {}}) =>
        http.StreamedResponse(Stream.value(bytes), status, headers: {'content-type': type, ...headers}, contentLength: bytes.length);

    test('gives the picture and its file name', () async {
      final r = await get('https://example.org/walls/Blue%20Hour.png?size=large', (_) async => picture(png));
      expect(r.error, isNull);
      expect(r.picture!.name, 'Blue Hour.png');
      expect(r.picture!.bytes, png);
    });

    test('must be https, from the start and through every redirect', () async {
      var asked = 0;
      Future<http.StreamedResponse> answer(http.BaseRequest r) async {
        asked++;
        return picture(png);
      }

      expect((await get('http://example.org/a.png', answer)).error, contains('https://'));
      expect((await get('file:///sdcard/a.png', answer)).error, contains('https://'));
      expect((await get('not a link', answer)).error, contains('https://'));
      expect(asked, 0);

      final r = await get('https://example.org/a.png', (req) async {
        expect(req.followRedirects, isFalse);
        return http.StreamedResponse(const Stream.empty(), 302, headers: {'location': 'http://example.org/b.png'});
      });
      expect(r.error, contains('not secure'));

      final hops = <String>[];
      final ok = await get('https://example.org/a.png', (req) async {
        hops.add(req.url.toString());
        return req.url.path == '/a.png'
            ? http.StreamedResponse(const Stream.empty(), 301, headers: {'location': '/final.png'})
            : picture(png);
      });
      expect(ok.picture!.name, 'final.png');
      expect(hops, ['https://example.org/a.png', 'https://example.org/final.png']);
    });

    test('a page, an unknown file or something too big is refused', () async {
      expect(
        (await get('https://example.org/page', (_) async => picture(utf8.encode('<html></html>'), type: 'text/html'))).error,
        contains('opens a page'),
      );
      expect(
        (await get('https://example.org/x.png', (_) async => picture(utf8.encode('GIF89a not ours'), type: 'image/png'))).error,
        contains('JPEG, PNG or WebP'),
      );
      expect(
        (await get('https://example.org/x.png', (_) async => http.StreamedResponse(
              const Stream.empty(),
              200,
              headers: {'content-type': 'image/png'},
              contentLength: kPickedPictureMax + 1,
            ))).error,
        contains('over 30 MB'),
      );
      // A server that does not say how big, then sends too much.
      final chunk = Uint8List(1024 * 1024)..setAll(0, png);
      expect(
        (await get('https://example.org/x.png', (_) async => http.StreamedResponse(
              Stream.fromIterable(List.filled(31, chunk)),
              200,
              headers: {'content-type': 'image/png'},
            ))).error,
        contains('over 30 MB'),
      );
      expect((await get('https://example.org/x.png', (_) async => picture(png, status: 404))).error, contains('404'));
    });

    test('a site that does not answer is given up on', () async {
      final r = await get(
        'https://example.org/slow.png',
        (_) => Completer<http.StreamedResponse>().future,
        timeout: const Duration(milliseconds: 50),
      );
      expect(r.error, contains('too long'));
    });
  });
}
