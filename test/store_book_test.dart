import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/store/store_book.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StoreBook book;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    book = StoreBook(Prefs(await SharedPreferences.getInstance()));
  });

  test("the rider's own pack goes out one version above the last", () async {
    expect(book.nextOwnVersion('dusk'), 1);
    await book.recordOwnVersion('dusk', 1);
    expect(book.nextOwnVersion('dusk'), 2);
    await book.recordOwnVersion('dusk', 1);
    expect(book.nextOwnVersion('dusk'), 2);
    expect(book.nextOwnVersion('dawn'), 1);
  });

  test('the same refused bytes are not offered again to the same OpenDash', () async {
    expect(book.refusedAgain(['a'], 59970), isNull);
    await book.setLastRefused('a', 'the picture covers the speed.', 59970);
    expect(book.refusedAgain(['a', 'b'], 59970), 'the picture covers the speed.');
    expect(book.refusedAgain(['b'], 59970), isNull);
    expect(book.refusedAgain(['a'], 59971), isNull);
    expect(book.refusedAgain(['a'], null), isNull);
  });

  test('what was sent is kept per scooter, the newest per pack, and a source forgotten', () async {
    const a = SentPack(space: '0123456789abcdef', id: 'dusk', version: 1, sha256: 'x', name: 'Dusk');
    const b = SentPack(space: '0123456789abcdef', id: 'dusk', version: 2, sha256: 'y', name: 'Dusk');
    const own = SentPack(space: 'local', id: 'mine', version: 1, sha256: 'z', name: 'Mine');
    await book.recordSent('aa:bb', [a, own]);
    await book.recordSent('aa:bb', [b]);
    await book.recordSent('10.0.0.2', [a]);
    expect(book.sentTo('aa:bb')['0123456789abcdef/dusk']!.version, 2);
    expect(book.allSent.keys, {'aa:bb', '10.0.0.2'});
    await book.forgetSpace('0123456789abcdef');
    expect(book.sentTo('aa:bb').keys, ['local/mine']);
    expect(book.sentTo('10.0.0.2'), isEmpty);
  });

  test('sources, the one warning, kept flags and announced updates', () async {
    await book.saveSources([const StoredSource(url: 'https://a.example/index.json', key: 'k', name: 'A', issued: 3, indexJson: '{}')]);
    expect(book.sources.single.issued, 3);
    expect(book.sources.single.sourceId, 'k https://a.example/index.json');
    expect(book.trustWarned, isFalse);
    await book.setTrustWarned();
    expect(book.trustWarned, isTrue);
    await book.keepFlagged('k u', 'bad', 5);
    expect(book.flagKeptAt('k u', 'bad'), 5);
    expect(book.flagKeptAt('k u', 'worse'), isNull);
    await book.setAnnounced({'s/dusk@3'});
    expect(book.announced, {'s/dusk@3'});
  });
}
