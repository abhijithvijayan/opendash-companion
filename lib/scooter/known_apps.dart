/// An app OpenDash offers on its Apps screen.
class KnownApp {
  const KnownApp(this.tile, this.signer, [this.appName]);

  /// What OpenDash's tile calls it ("Android Auto").
  final String tile;

  /// The app's own name, where it differs from [tile] ("Headunit Revived").
  final String? appName;

  /// SHA-256 of the certificate its developer signs releases with.
  final String signer;

  /// What the app calls itself: "Brave", "NewPipe".
  String get name => appName ?? tile;
}

/// Mirrors `appCatalog` in OpenDash's lib/models/app_catalog.dart (name,
/// appName and signer). Android Settings and the stock dashboard are system
/// apps, never listed as installed on top, so they are left out.
const kKnownApps = <String, KnownApp>{
  'com.andrerinas.headunitrevived': KnownApp(
    'Android Auto',
    '615bc3c7a74839918d01517e49397f503a5473f89266af55a26d485c1e86155d',
    'Headunit Revived',
  ),
  'com.shihab.diplay': KnownApp(
    'CarPlay',
    '87b38b12788dcb202a961215f2572e30ec2dc9d8ef4bc070d05f77e49291a363',
    'DiPlay',
  ),
  'com.brave.browser': KnownApp(
    'Browser',
    '9c2db70513515fdbfbbc585b3edf3d7123d4dc67c94ffd306361c1d79bbf18ac',
    'Brave',
  ),
  'com.duckduckgo.mobile.android': KnownApp(
    'Browser',
    'bb7bb31c573c46a1da7fc5c528a6acf432108456feec50810c7f33694eb3d2d4',
    'DuckDuckGo',
  ),
  'app.organicmaps.web': KnownApp(
    'Maps',
    'b9c7ae79a5a90270df08a132e536b9c666f5bef1f59b304fcecf8687865e4b5b',
    'Organic Maps',
  ),
  'org.schabi.newpipe': KnownApp(
    'NewPipe',
    'cb84069bd68116bafae5ee4ee5b08a567aa6d898404e7cb12f9e756df5cf5cab',
  ),
  'org.breezyweather': KnownApp(
    'Weather',
    '29d435f70aa9aec3c1faff7f7ffa6e15785088d87f06ecfcab9c3cc62dc269d8',
    'Breezy Weather',
  ),
  'org.localsend.localsend_app': KnownApp(
    'Send Files',
    '3220c353a73cfbd0c2f3052471c445324cf452bcba26de1c473a52fe5c44e1d6',
    'LocalSend',
  ),
  'me.zhanghai.android.files': KnownApp(
    'File Manager',
    '873b9b60c77cf7f3cd5fae66d0fe112c4a86973e118ee8a29c346c4c673c97f0',
    'Material Files',
  ),
  'com.termux': KnownApp(
    'Terminal',
    'b6da01480eefd5fbf2cd3771b8d1021ec791304bdd6c4bf41d3faabad48ee5e1',
    'Termux',
  ),
  'com.hxmst.otablocker': KnownApp(
    'OTA Shield',
    '4244c54f0d5e847d72d9dbbf0db00252040e1cb60806cc7a1f5cccf74fe05adb',
  ),
};

/// What to call [pkg] to a rider: the app's name, or the package itself.
String appLabel(String pkg) => kKnownApps[pkg]?.name ?? pkg;

/// Whether an app OpenDash offers is signed by its developer.
enum SignerCheck {
  /// Signed with its developer's key.
  genuine,

  /// Signed with another key: a copy under the same package name.
  mismatch,

  /// Its signature couldn't be read.
  unchecked,
}

/// [certs]: the installed app's certificate digests, null when unread.
SignerCheck checkSigner(KnownApp app, List<String>? certs) {
  if (certs == null) return SignerCheck.unchecked;
  return certs.any((c) => c.toLowerCase() == app.signer)
      ? SignerCheck.genuine
      : SignerCheck.mismatch;
}
