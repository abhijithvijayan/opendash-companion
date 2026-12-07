import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../scooter/catalog.dart';
import '../state/prefs.dart';

const kUserAgent = 'OpenDashCompanion';
const _notesCap = 8000;

class Release {
  const Release({
    required this.version,
    required this.build,
    required this.sha256,
    required this.apkUrl,
    required this.apkName,
    this.apiAssetUrl,
    this.minBuild = 0,
    this.notes = '',
    this.published = '',
    this.url = '',
    this.prerelease = false,
  });

  final String version;
  final int build;
  final String sha256;
  final String apkUrl;
  final String apkName;
  final String? apiAssetUrl;

  /// The oldest build this release still lets go on working (`min_build` in
  /// its json): an app older than that must update before anything else.
  final int minBuild;
  final String notes;

  /// `YYYY-MM-DD`.
  final String published;
  final String url;

  /// Marked a pre-release on GitHub: offered on the beta channel only.
  final bool prerelease;
}

/// Prefer the release being installed. Without a known release, the list also
/// includes pre-releases for riders on the beta channel.
String releasePage(String repo, {Release? release, bool beta = false}) {
  if (release != null && release.url.isNotEmpty) return release.url;
  return 'https://github.com/$repo/releases${(release?.prerelease ?? beta) ? '' : '/latest'}';
}

sealed class ReleaseCheck {
  const ReleaseCheck();
}

class ReleaseFound extends ReleaseCheck {
  const ReleaseFound(this.release);
  final Release release;
}

/// There is no usable release (none published, or its assets are missing).
class ReleaseMissing extends ReleaseCheck {
  const ReleaseMissing();
}

class CheckFailed extends ReleaseCheck {
  const CheckFailed(this.why);
  final String why;
}

const _headers = {'User-Agent': kUserAgent, 'Accept': 'application/vnd.github+json'};

/// How many of the newest releases the beta channel looks at. GitHub lists
/// them newest first, so a full release newer than every beta is among them.
const kBetaListSize = 5;

const _github = 'https://api.github.com';

/// The project's mirror of GitHub's release API (`server/mirror` in OpenDash),
/// for networks where GitHub does not answer. Its asset URLs point at itself.
const kMirrorBase = String.fromEnvironment('UPDATE_MIRROR', defaultValue: 'https://opendash-releases.abhijithvijayan.workers.dev/gh');

/// Where releases are looked up, in order, unless the signed catalogue names
/// others (`updateSources`).
const kBuiltInSources = [_github, kMirrorBase];

/// [lastGood] first when it is still listed, then the rest in list order.
List<String> sourceOrder(List<String> sources, String? lastGood) => [
      if (lastGood != null && sources.contains(lastGood)) lastGood,
      for (final s in sources)
        if (s != lastGood) s,
    ];

/// [checkRelease] with the catalogue's sources and the source that last
/// answered, kept in [prefs]. [log] gets which source answered, by its place
/// in the list, never its address.
Future<ReleaseCheck> checkRelease(Prefs prefs, http.Client client,
    {required String repo, required String jsonAsset, bool beta = false, void Function(String line)? log}) async {
  final fromCatalogue = CompanionCatalog.current.updateSources;
  final sources = fromCatalogue ?? kBuiltInSources;
  int? answered;
  final check = await fetchLatest(client,
      repo: repo, jsonAsset: jsonAsset, beta: beta, sources: sources, lastGood: prefs.lastUpdateSource(sources), answered: (i) => answered = i);
  final i = answered;
  if (i != null) {
    await prefs.setLastUpdateSource(sources, sources[i]);
    log?.call('release check: answered by source $i (${fromCatalogue == null ? 'built-in' : 'catalogue'})');
  } else {
    log?.call('release check: no source answered (${fromCatalogue == null ? 'built-in' : 'catalogue'})');
  }
  return check;
}

/// The release to offer. Stable: the newest full release. [beta]: the
/// highest build among the [kBetaListSize] newest releases, pre-releases
/// included, so a stable newer than every beta still wins.
///
/// Each of [sources] (GitHub's REST API or one that speaks it) is asked in
/// [sourceOrder] until one answers; one that does not answer, refuses (403,
/// 429, 5xx) or has nothing (404) passes the check to the next. [answered]
/// gets the index of the one that answered.
Future<ReleaseCheck> fetchLatest(http.Client client,
    {required String repo,
    required String jsonAsset,
    bool beta = false,
    List<String> sources = kBuiltInSources,
    String? lastGood,
    void Function(int index)? answered}) async {
  var anyAnswered = false, all404 = true;
  CheckFailed? failure;
  for (final base in sourceOrder(sources, lastGood)) {
    final (status, check) = await _fromSource(client, base, repo, jsonAsset, beta);
    if (status == 200 && check is! CheckFailed) {
      answered?.call(sources.indexOf(base));
      if (check is ReleaseFound) return check;
      return _fallback(client, repo, jsonAsset, beta, check);
    }
    if (status != 0) anyAnswered = true;
    if (status != 0 && status != 404) all404 = false;
    if (check is CheckFailed) failure ??= check;
  }
  final primary = anyAnswered && all404 ? const ReleaseMissing() : failure ?? const CheckFailed('GitHub did not answer in time.');
  return _fallback(client, repo, jsonAsset, beta, primary);
}

// Release assets and the public Atom feed are served outside the REST API.
Future<ReleaseCheck> _fallback(http.Client client, String repo, String jsonAsset, bool beta, ReleaseCheck primary) async {
  final fallback = beta
      ? await _checked(() => _fromFeed(client, repo, jsonAsset))
      : await _describe(client, repo, jsonAsset);
  if (fallback is ReleaseMissing && primary is CheckFailed) return primary;
  return fallback;
}

/// What [base] said (0: no answer) and what came of it.
Future<(int, ReleaseCheck)> _fromSource(http.Client client, String base, String repo, String jsonAsset, bool beta) async {
  final http.Response res;
  try {
    final path = beta ? 'releases?per_page=$kBetaListSize' : 'releases/latest';
    res = await client.get(Uri.parse('$base/repos/$repo/$path'), headers: _headers).timeout(const Duration(seconds: 20));
  } on TimeoutException {
    return (0, const CheckFailed('GitHub did not answer in time.'));
  } on IOException {
    return (0, const CheckFailed('No internet connection.'));
  } on http.ClientException {
    return (0, const CheckFailed('No internet connection.'));
  }
  if (res.statusCode == 404) return (404, const ReleaseMissing());
  if (res.statusCode != 200) return (res.statusCode, CheckFailed('GitHub answered ${res.statusCode}.'));
  return (
    200,
    await _checked(() async {
      final gh = jsonDecode(res.body);
      final api = base == _github;
      if (!beta && gh is Map) return _describe(client, repo, jsonAsset, gh: gh, api: api);
      if (beta && gh is List) {
        return _highest([
          for (final r in gh)
            if (r is Map && r['draft'] != true) _describe(client, repo, jsonAsset, gh: r, api: api),
        ]);
      }
      return const CheckFailed('GitHub sent something unexpected.');
    }),
  );
}

Future<ReleaseCheck> _highest(List<Future<ReleaseCheck>> candidates) async {
  final checks = await Future.wait(candidates);
  Release? best;
  for (final c in checks) {
    if (c is ReleaseFound && (best == null || c.release.build > best.build)) best = c.release;
  }
  if (best != null) return ReleaseFound(best);
  return checks.whereType<CheckFailed>().firstOrNull ?? const ReleaseMissing();
}

Future<ReleaseCheck> _fromFeed(http.Client client, String repo, String jsonAsset) async {
  final res = await _get(client, 'https://github.com/$repo/releases.atom');
  if (res.statusCode == 404) return const ReleaseMissing();
  if (res.statusCode != 200) return CheckFailed('The release list could not be downloaded (${res.statusCode}).');
  final feed = XmlDocument.parse(res.body).childElements.firstOrNull;
  if (feed == null || feed.name.local != 'feed') return const CheckFailed('GitHub sent something unexpected.');
  final tagPrefix = 'https://github.com/$repo/releases/tag/';
  final tags = <String>{};
  for (final entry in feed.findElements('entry').take(kBetaListSize)) {
    final link = entry.findElements('link').where((l) => l.getAttribute('rel') == 'alternate').firstOrNull?.getAttribute('href');
    if (link != null && link.startsWith(tagPrefix)) {
      final tag = link.substring(tagPrefix.length);
      if (tag.startsWith('v') && _version.hasMatch(tag.substring(1))) tags.add(tag);
    }
  }
  return _highest([for (final tag in tags) _describe(client, repo, jsonAsset, tag: tag)]);
}

Future<http.Response> _get(http.Client client, String url) =>
    client.get(Uri.parse(url), headers: {'User-Agent': kUserAgent}).timeout(const Duration(seconds: 20));

// Both release workflows publish tag v<version> and a versioned APK.
final _version = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?$');
final _apkName = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*\.apk$');

Future<ReleaseCheck> _describe(http.Client client, String repo, String jsonAsset, {Map? gh, String? tag, bool api = true}) =>
    _checked(() async {
  final base = 'https://github.com/$repo/releases';
  final assets = <String, ({String url, int? id})>{};
  if (gh != null) {
    final list = gh['assets'];
    if (list is! List) return const ReleaseMissing();
    for (final a in list) {
      if (a case {'name': String name, 'browser_download_url': String url}) {
        assets[name] = (url: url, id: a['id'] is int ? a['id'] as int : null);
      }
    }
  }
  final jsonUrl = switch ((gh, tag)) {
    (Map(), _) => assets[jsonAsset]?.url,
    (_, final String t) => '$base/download/$t/$jsonAsset',
    _ => '$base/latest/download/$jsonAsset',
  };
  if (jsonUrl == null) return const ReleaseMissing();
  final res = await _get(client, jsonUrl);
  if (res.statusCode == 404) return const ReleaseMissing();
  if (res.statusCode != 200) return CheckFailed('The release description could not be downloaded (${res.statusCode}).');
  final j = jsonDecode(res.body);
  if (j case {'build': int build, 'apk': String apk, 'sha256': String sha}) {
    if (!_apkName.hasMatch(apk)) return const ReleaseMissing();
    final version = j['version'] is String ? j['version'] as String : '$build';
    final releaseTag = 'v$version';
    if (gh == null) {
      if (!_version.hasMatch(version) || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(sha)) return const ReleaseMissing();
      if (tag != null && tag != releaseTag) return const ReleaseMissing();
    }
    final apkUrl = gh == null ? '$base/download/$releaseTag/$apk' : assets[apk]?.url;
    if (apkUrl == null) return const ReleaseMissing();
    final body = gh?['body'] is String ? (gh!['body'] as String).replaceAll('\r\n', '\n') : '';
    final published = gh?['published_at'] is String ? gh!['published_at'] as String : '';
    return ReleaseFound(Release(
      version: version,
      build: build,
      sha256: sha.toLowerCase(),
      apkUrl: apkUrl,
      apkName: apk,
      minBuild: j['min_build'] is int ? j['min_build'] as int : 0,
      // Only GitHub's own API serves an asset by its ID.
      apiAssetUrl: switch (assets[apk]?.id) {
        final int id when api => '$_github/repos/$repo/releases/assets/$id',
        _ => null,
      },
      notes: body.length > _notesCap ? body.substring(0, _notesCap) : body,
      published: published.length >= 10 ? published.substring(0, 10) : published,
      url: switch (gh) {
        null => '$base/tag/$releaseTag',
        {'html_url': String url} => url,
        _ => '',
      },
      prerelease: gh == null ? tag != null && version.contains('-') : gh['prerelease'] == true,
    ));
  }
  return const ReleaseMissing();
});

Future<ReleaseCheck> _checked(Future<ReleaseCheck> Function() lookup) async {
  try {
    return await lookup();
  } on TimeoutException {
    return const CheckFailed('GitHub did not answer in time.');
  } on IOException {
    return const CheckFailed('No internet connection.');
  } on http.ClientException {
    return const CheckFailed('No internet connection.');
  } on FormatException {
    return const CheckFailed('GitHub sent something unexpected.');
  }
}

/// [min_build] is ignored: it bounds OpenDash's own updater, not an adb install.
/// Whether an app at [installedBuild] is too old for [r] to let it go on:
/// never a dev build (0).
bool updateRequired(Release r, {required int installedBuild}) =>
    installedBuild > 0 && installedBuild < r.minBuild && r.build > installedBuild;

bool offerUpdate(Release r, {required int? installedBuild, int skippedBuild = 0}) {
  if (installedBuild == null) return true;
  return r.build > installedBuild && r.build != skippedBuild;
}

/// Thrown by [download] when the rider cancels mid-transfer.
class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// Retries a failed transfer once when GitHub supplied an asset ID. Opening the
/// file again truncates a partial transfer before the usual checksum check.
Future<String> download(http.Client client, Release r, Directory dir, void Function(int sent, int total) onProgress,
    {Duration idleTimeout = const Duration(seconds: 30), bool Function()? isCancelled}) async {
  await dir.create(recursive: true);
  final file = File('${dir.path}/${r.apkName.replaceAll('/', '_')}');
  Future<String> fetch(String url) {
    if (isCancelled?.call() ?? false) throw const DownloadCancelled();
    final req = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = kUserAgent
      ..headers['Accept'] = 'application/octet-stream';
    return _downloadToFile(client, req, file, onProgress, idleTimeout, isCancelled);
  }

  try {
    return await fetch(r.apkUrl);
  } catch (e) {
    final transferFailed = e is HttpException || e is SocketException || e is http.ClientException || e is TimeoutException;
    if (!transferFailed || r.apiAssetUrl == null) rethrow;
    onProgress(0, 0);
    return fetch(r.apiAssetUrl!);
  }
}

Future<String> _downloadToFile(http.Client client, http.Request req, File file, void Function(int, int) onProgress,
    Duration idleTimeout, bool Function()? isCancelled) async {
  final res = await client.send(req).timeout(idleTimeout);
  if (res.statusCode != 200) {
    await res.stream.listen(null).cancel();
    throw HttpException('Download failed (${res.statusCode}).');
  }
  final total = res.contentLength ?? 0;
  final sink = file.openWrite();
  var sent = 0;
  try {
    await for (final chunk in res.stream.timeout(idleTimeout)) {
      if (isCancelled?.call() ?? false) throw const DownloadCancelled();
      sink.add(chunk);
      sent += chunk.length;
      onProgress(sent, total);
    }
  } finally {
    await sink.close();
  }
  return file.path;
}
