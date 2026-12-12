import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../scooter/catalog.dart';
import '../scooter/operations.dart';
import '../store/catalog_theme_keys.dart';
import '../store/pack_handoff.dart';
import '../store/own_pack.dart';
import '../store/picture.dart';
import '../store/sources.dart';
import '../store/store_book.dart';
import '../store/theme_updates.dart';
import 'providers.dart';

/// The first OpenDash build that reads theme packs and the rider's own
/// picture from this app: 0.6.0-beta.10 (OpenDash's scripts/build-number.sh).
/// An older one is sent to only after the rider is told it may not take them.
const kOpenDashPackBuild = 59960;

final storeBookProvider = Provider<StoreBook>((ref) => StoreBook(ref.read(prefsProvider)));

/// The connected scooter as the store keeps its records: by its MAC when
/// known, else the address dialled.
final scooterKeyProvider = Provider<String?>((ref) {
  final conn = ref.watch(connectionProvider);
  return conn.connected ? ref.read(connectionProvider.notifier).deviceKey(conn.host) : null;
});

/// Why nothing can be sent to the scooter now, or null.
String? sendBlocked(bool connected, ScooterStatus? s) {
  if (!connected || s == null) return 'Connect to the scooter first.';
  if (!s.openDashInstalled) return 'Install OpenDash on the scooter first.';
  if (s.accepts == null) return 'Start OpenDash on the scooter once, then connect again.';
  return null;
}

/// Whether the OpenDash there is known to read what the store sends.
bool takesPacks(ScooterStatus s) => (s.trustedBuild ?? 0) >= kOpenDashPackBuild;

class PreparedGalleryTheme {
  const PreparedGalleryTheme({required this.file, required this.id, required this.version, required this.name, required this.index});

  final PackFile file;
  final String id, name;
  final int version;
  final ({String json, String sig}) index;
}

typedef GalleryThemeResult = ({PreparedGalleryTheme? theme, String? error});

class SourcesState {
  const SourcesState({this.sources = const [], this.errors = const {}, this.refreshing = false});
  final List<StoredSource> sources;

  /// Why the last fetch of a source failed, by [StoredSource.sourceId].
  final Map<String, String> errors;
  final bool refreshing;

  SourcesState copyWith({List<StoredSource>? sources, Map<String, String>? errors, bool? refreshing}) =>
      SourcesState(sources: sources ?? this.sources, errors: errors ?? this.errors, refreshing: refreshing ?? this.refreshing);
}

/// The rider's sources (the built-in gallery first, when this build has
/// one), kept in [StoreBook] with the last verified index of each.
class SourcesNotifier extends Notifier<SourcesState> {
  StoreBook get _book => ref.read(storeBookProvider);

  @override
  SourcesState build() {
    final kept = _book.sources;
    final gallery = builtInGallery();
    return SourcesState(sources: [
      if (gallery != null && !kept.any(isGallery)) gallery,
      ...kept,
    ]);
  }

  Future<void> _save(List<StoredSource> sources) async {
    state = state.copyWith(sources: sources);
    await _book.saveSources(sources);
  }

  /// Refreshes one source and keeps its latest verified index. If the fetch
  /// fails, its last verified copy remains usable.
  Future<(StoredSource, String?)> refreshOne(StoredSource source) async {
    if (frozen(source, CompanionCatalog.themeKeys)) return (source, 'OpenDash has flagged this source.');
    final (fresh, why) = await refreshSource(ref.read(httpProvider), source);
    if (!ref.mounted) return (source, why);
    await _save([for (final s in state.sources) if (s.sourceId != source.sourceId) s, fresh]);
    final errors = {...state.errors}..remove(source.sourceId);
    if (why != null) errors[source.sourceId] = why;
    state = state.copyWith(errors: errors);
    return (fresh, why);
  }

  /// Fetches and checks the official gallery pack named [id] for this
  /// scooter. OpenDash checks it again when it receives the file.
  Future<GalleryThemeResult> prepareGalleryTheme(String id, {required int? scooterBuild, required bool beta}) async {
    var source = state.sources.where(isGallery).firstOrNull;
    if (source == null) return (theme: null, error: 'The OpenDash gallery is unavailable in this build.');
    if (frozen(source, CompanionCatalog.themeKeys)) return (theme: null, error: 'OpenDash has flagged the gallery source.');

    final (fresh, fetchError) = await refreshOne(source);
    source = fresh;
    final index = keptIndex(source);
    final json = source.indexJson, sig = source.indexSig;
    if (index == null || json == null || sig == null) {
      return (theme: null, error: fetchError ?? 'The OpenDash gallery has no verified theme list yet.');
    }
    final pack = index.packs.where((p) => p.id == id).firstOrNull;
    if (pack == null) return (theme: null, error: 'That theme is no longer in the OpenDash gallery.');
    final space = spaceOf(source.key);
    if (CompanionCatalog.themeKeys.withdrawnEntry(pack, space) != null) {
      return (theme: null, error: 'OpenDash has withdrawn that theme.');
    }
    if (pack.beta && !beta) return (theme: null, error: 'That theme is only available on the Beta channel.');
    if (pack.minOpenDash case final min? when scooterBuild != null && scooterBuild < min) {
      return (theme: null, error: 'That theme needs a newer OpenDash on the scooter.');
    }

    final bytes = await fetchPack(ref.read(httpProvider), pack);
    if (bytes == null) return (theme: null, error: "${pack.name} didn't arrive whole, or isn't the file the gallery lists. Try again later.");
    final checked = await checkPackBytes(bytes, scooterBuild: scooterBuild, fromGallery: true);
    final parsed = checked.pack;
    if (parsed == null || parsed.id != id || parsed.version != pack.version || checked.refusals.isNotEmpty) {
      final why = checked.refusals.isEmpty ? 'The gallery file does not match its list.' : plainRefusal(checked.refusals.first);
      return (theme: null, error: why);
    }
    return (
      theme: PreparedGalleryTheme(
        file: PackFile(bytes, space: space, sourceName: source.name),
        id: parsed.id,
        version: parsed.version,
        name: parsed.name,
        index: (json: json, sig: sig),
      ),
      error: null,
    );
  }

  /// Fetches every source not frozen by a flag; keeps what verifies.
  Future<void> refreshAll() async {
    if (state.refreshing) return;
    state = state.copyWith(refreshing: true);
    final client = ref.read(httpProvider);
    final keys = CompanionCatalog.themeKeys;
    final errors = <String, String>{};
    final out = <StoredSource>[];
    for (final s in state.sources) {
      if (frozen(s, keys)) {
        out.add(s);
        continue;
      }
      final (fresh, why) = await refreshSource(client, s);
      if (why != null) errors[s.sourceId] = why;
      out.add(fresh);
    }
    if (!ref.mounted) return;
    state = state.copyWith(errors: errors, refreshing: false);
    await _save(out);
  }

  /// Adds the source [link] names once its index verifies; why not, else.
  /// One address with one key is one source, however the address is
  /// written ([normalizeSourceUrl]). One key at two addresses is allowed: a
  /// publisher may serve the same signed list from a mirror, as the gallery
  /// itself is served.
  Future<String?> add(SourceLink link) async {
    final url = normalizeSourceUrl(link.url);
    if (url == null) return "That isn't a source's address.";
    if (state.sources.any((s) => s.isAt(url, link.key))) return 'That source is already here.';
    final r = await fetchIndex(ref.read(httpProvider), url: url, key: link.key);
    if (r is IndexRefused) return r.why;
    // A second tap may have added it while this one waited for the list.
    if (state.sources.any((s) => s.isAt(url, link.key))) return 'That source is already here.';
    final f = r as IndexFetched;
    final name = link.name ?? (f.index.name.isNotEmpty ? f.index.name : Uri.parse(url).host);
    final s = StoredSource(
        url: url,
        key: link.key,
        name: cleanSourceName(name),
        issued: f.index.issued,
        indexJson: f.json,
        indexSig: f.sig,
        addedAt: DateTime.now().millisecondsSinceEpoch);
    await _save([...state.sources, s]);
    return null;
  }

  /// Takes [s] off this phone; with [forgetThemes], also what this app
  /// remembers sending from it. What is on the scooter stays there.
  Future<void> remove(StoredSource s, {required bool forgetThemes}) async {
    await _save([for (final x in state.sources) if (x.sourceId != s.sourceId) x]);
    if (forgetThemes) await _book.forgetSpace(spaceOf(s.key));
  }

  Future<void> keepFlagged(StoredSource s, FlaggedSource f) async {
    await _book.keepFlagged(s.sourceId, f.reason, DateTime.now().millisecondsSinceEpoch);
    state = state.copyWith();
  }
}

final sourcesProvider = NotifierProvider<SourcesNotifier, SourcesState>(SourcesNotifier.new);

/// Updates of packs this app sent: to the connected scooter, else to any.
final themeUpdatesProvider = Provider<List<PackUpdate>>((ref) {
  final sources = ref.watch(sourcesProvider).sources;
  final book = ref.read(storeBookProvider);
  final scooter = ref.watch(scooterKeyProvider);
  final sent = scooter == null ? book.allSent : {scooter: book.sentTo(scooter)};
  return updatesFor(sent, sources, CompanionCatalog.themeKeys);
});

/// A source's preview picture, fetched once, when it is one and small.
final previewProvider = FutureProvider.family<Uint8List?, String>((ref, url) async {
  final bytes = await getCapped(ref.read(httpProvider), url, kPreviewMaxBytes);
  return bytes != null && knownPicture(bytes) ? bytes : null;
});
