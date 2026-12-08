import 'package:http/http.dart' as http;

import 'catalog_theme_keys.dart';
import 'sources.dart';
import 'store_book.dart';

/// Whether [s] is the gallery built into this build.
bool isGallery(StoredSource s) => kGalleryUrl.isNotEmpty && s.url == kGalleryUrl && s.key == normalizeKey(kGalleryKey);

/// The gallery as a source, when this build has one.
StoredSource? builtInGallery() {
  final key = normalizeKey(kGalleryKey);
  if (kGalleryUrl.isEmpty || key == null || !sourceAddress(kGalleryUrl)) return null;
  return StoredSource(url: kGalleryUrl, key: key, name: 'OpenDash gallery');
}

/// A flagged source the rider kept gets nothing new from it until the flag
/// goes: a `remove` flag asks again after 30 days.
const kFlagAskAgain = Duration(days: 30);

/// The flag on [s] the rider has not answered (or must answer again), else null.
FlaggedSource? flagToAsk(StoredSource s, CatalogThemeKeys keys, StoreBook book, DateTime now) {
  final f = keys.flagFor(s.url, s.key);
  if (f == null) return null;
  final kept = book.flagKeptAt(s.sourceId, f.reason);
  if (kept == null) return f;
  if (f.severity == 'remove' && now.difference(DateTime.fromMillisecondsSinceEpoch(kept)) > kFlagAskAgain) return f;
  return null;
}

/// Whether [s] is frozen: flagged, so nothing new is fetched from it.
bool frozen(StoredSource s, CatalogThemeKeys keys) => keys.flagFor(s.url, s.key) != null;

/// The index last taken from [s], if it still reads.
SourceIndex? keptIndex(StoredSource s) => s.indexJson == null ? null : parseIndex(s.indexJson!, Uri.parse(s.url));

/// Fetches [s] again and keeps what verifies; the source as it is now and
/// why not, when not.
Future<(StoredSource, String?)> refreshSource(http.Client client, StoredSource s) async {
  final r = await fetchIndex(client, url: s.url, key: s.key, issuedFloor: s.issued);
  return switch (r) {
    IndexFetched(:final index, :final json, :final sig) => (s.copyWith(issued: index.issued, indexJson: json, indexSig: sig), null),
    IndexRefused(:final why) => (s, why),
  };
}

class PackUpdate {
  const PackUpdate(this.source, this.pack, this.sent);
  final StoredSource source;
  final IndexPack pack;
  final SentPack sent;

  String get announceKey => '${sent.key}@${pack.version}';
}

/// Higher versions, in the sources' kept indexes, of packs sent to [sent]'s
/// scooters; never from a frozen source, never a withdrawn one. One per pack.
List<PackUpdate> updatesFor(Map<String, Map<String, SentPack>> sent, List<StoredSource> sources, CatalogThemeKeys keys) {
  final out = <String, PackUpdate>{};
  for (final s in sources) {
    if (frozen(s, keys)) continue;
    final index = keptIndex(s);
    if (index == null) continue;
    final space = spaceOf(s.key);
    for (final p in index.packs) {
      if (keys.withdrawnEntry(p, space) != null) continue;
      for (final scooter in sent.values) {
        final had = scooter['$space/${p.id}'];
        if (had == null || p.version <= had.version) continue;
        final u = PackUpdate(s, p, had);
        if ((out[u.sent.key]?.sent.version ?? 1 << 30) > had.version) out[u.sent.key] = u;
      }
    }
  }
  return out.values.toList();
}

/// The headless check: fetches every source that is not frozen, keeps what
/// verifies, and tells the rider once of each new version of a pack this app
/// sent. Nothing is sent to a scooter.
Future<void> announceThemeUpdates(StoreBook book, http.Client client, CatalogThemeKeys keys,
    Future<void> Function(String title, String body) notify) async {
  final sources = book.sources;
  if (sources.isEmpty) return;
  final fresh = <StoredSource>[];
  for (final s in sources) {
    fresh.add(frozen(s, keys) ? s : (await refreshSource(client, s)).$1);
  }
  await book.saveSources(fresh);
  final announced = book.announced;
  final news = [for (final u in updatesFor(book.allSent, fresh, keys)) if (!announced.contains(u.announceKey)) u];
  if (news.isEmpty) return;
  await notify(
    news.length == 1 ? 'A new version of ${news.single.pack.name}' : 'New versions of ${news.length} themes',
    'Open the companion to send ${news.length == 1 ? 'it' : 'them'} to your scooter.',
  );
  await book.setAnnounced({...announced, for (final u in news) u.announceKey});
}
