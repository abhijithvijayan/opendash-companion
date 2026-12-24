import 'dart:async';

import 'package:http/http.dart' as http;

import '../releases/release.dart';
import 'catalog_format.dart' show versionHeld;

// Mozilla's own archive as an app's releases page
// (`https://archive.mozilla.org/pub/<product>/releases/`): Firefox Focus is
// published there and no longer on GitHub (2024). A plain directory listing,
// one folder per version, and one APK per chip at a fixed path, so a release
// is a version read from the listing and a file name built from it. The
// same reading as OpenDash's `MozillaArchive.kt`; the download is held to
// the catalogue's package and signer as for any app.

final _page = RegExp(r'^https://archive\.mozilla\.org/pub/([a-z-]+)/releases/?$');

/// The chips the archive builds Android APKs for, 64-bit ARM first.
const _abis = ['arm64-v8a', 'armeabi-v7a', 'x86_64'];

/// The product a catalogue `releaseUrl` names on the archive; null when it
/// is not an archive releases page.
String? archiveProduct(String url) => _page.firstMatch(url)?[1];

String archiveListingUrl(String product) => 'https://archive.mozilla.org/pub/$product/releases/';

/// The release versions in a [listing], newest first: numbers and dots
/// only, so no beta (`162.0b3`) and no `latest`.
List<String> archiveVersions(String listing, String product) {
  final re = RegExp('href="/pub/${RegExp.escape(product)}/releases/([0-9]+(?:\\.[0-9]+)*)/"');
  final seen = <String>{};
  final out = [
    for (final m in re.allMatches(listing))
      if (seen.add(m[1]!)) m[1]!,
  ];
  out.sort((a, b) => _compare(b, a));
  return out;
}

/// The APK of [version] whose whole name [wanted] (a regular expression)
/// matches; with none given, the 64-bit ARM one.
String? archiveAsset(String product, String version, String wanted) {
  final names = [for (final abi in _abis) '$product-$version.multi.android-$abi.apk'];
  if (wanted.isEmpty) return names.first;
  final re = RegExp('^(?:$wanted)\$');
  return names.where(re.hasMatch).firstOrNull;
}

String archiveUrl(String product, String version, String asset) {
  final abi = asset.substring(asset.indexOf('.multi.android-') + '.multi.android-'.length).replaceFirst(RegExp(r'\.apk$'), '');
  return '${archiveListingUrl(product)}$version/android/$product-$version-android-$abi/$asset';
}

int _compare(String a, String b) {
  final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < x.length || i < y.length; i++) {
    final c = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (c != 0) return c;
  }
  return 0;
}

/// The newest of the [search] newest versions of [product] not [holds] by
/// the catalogue, with the APK [asset] names, as a [Release] whose local
/// file is `<id>.apk`; its size asked with one HEAD. Null when the archive
/// has none or can't be reached.
Future<Release?> findArchiveRelease(
  http.Client client, {
  required String id,
  required String product,
  required String asset,
  int search = 10,
  Map<String, Object?> holds = const {},
  Duration within = const Duration(seconds: 15),
}) async {
  final String listing;
  try {
    final res = await client.get(Uri.parse(archiveListingUrl(product)), headers: const {'User-Agent': kUserAgent}).timeout(within);
    if (res.statusCode != 200) return null;
    listing = res.body;
  } catch (_) {
    return null;
  }
  for (final version in archiveVersions(listing, product).take(search)) {
    if (holds.isNotEmpty && versionHeld(holds, version)) continue;
    final name = archiveAsset(product, version, asset);
    if (name == null) continue;
    final url = archiveUrl(product, version, name);
    return Release(
      version: version,
      build: 0,
      // The archive publishes no checksum of its APKs: the package and the
      // signer are what the download is held to.
      sha256: '',
      apkUrl: url,
      apkName: '$id.apk',
      url: '${archiveListingUrl(product)}$version/',
      size: await _size(client, url, within),
    );
  }
  return null;
}

Future<int> _size(http.Client client, String url, Duration within) async {
  try {
    final res = await client.head(Uri.parse(url), headers: const {'User-Agent': kUserAgent}).timeout(within);
    final n = res.statusCode == 200 ? int.tryParse(res.headers['content-length'] ?? '') : null;
    return n != null && n > 0 ? n : 0;
  } catch (_) {
    return 0;
  }
}
