/// The OpenDash this app installs, and the key its releases must be signed
/// with ([kOpenDashCertSha256]). They go together: a fork of both apps sets
/// both (repository variables OPENDASH_REPO and OPENDASH_CERT_SHA256);
/// otherwise this project's OpenDash.
const kOpenDashRepo = String.fromEnvironment(
  'OPENDASH_REPO',
  defaultValue: 'abhijithvijayan/opendash',
);

/// This app's own releases, which it updates itself from and links to. The
/// release workflow passes the repository it runs in (`COMPANION_REPO`), so
/// a fork's app follows the fork's releases; any other build follows these.
const kCompanionRepo = String.fromEnvironment(
  'COMPANION_REPO',
  defaultValue: 'abhijithvijayan/opendash-companion',
);

/// Set by scripts/release.sh. 0 on a dev build, which never offers itself an update.
const kCompanionBuild = int.fromEnvironment('COMPANION_BUILD');
const kCompanionVersion = String.fromEnvironment('COMPANION_VERSION');

/// Set in the release environment. Empty builds never send usage reports.
const kUsagePingUrl = String.fromEnvironment('USAGE_PING_URL');

/// Control-plane URL and build-injected shared key for the over-the-air update
/// link. Empty on a build without them, which turns the link off entirely — so
/// the key never lives in the repo, only in the release build environment.
const kLinkBase = String.fromEnvironment('LINK_BASE');
const kLinkKey = String.fromEnvironment('LINK_KEY');

/// Ratings share the usage worker but are independent of install-count consent.
Uri? themeRatingsEndpoint(String endpoint) {
  if (!const {
    'ratings',
    'rating',
    'my-ratings',
    'rating/pair',
  }.contains(endpoint)) {
    return null;
  }
  final ping = Uri.tryParse(kUsagePingUrl);
  const suffix = '/v1/ping';
  if (ping == null ||
      ping.scheme != 'https' ||
      ping.host.isEmpty ||
      !ping.path.endsWith(suffix)) {
    return null;
  }
  final prefix = ping.path.substring(0, ping.path.length - suffix.length);
  return ping.replace(path: '$prefix/v1/$endpoint', query: '', fragment: '');
}

/// The first OpenDash build that reads a theme or an update channel this app
/// leaves in its inbox: 0.4.0-beta.1 (OpenDash's scripts/build-number.sh).
/// An older one ignores both, so this app neither offers nor sends them.
const kOpenDashHandoffBuild = 39951;

/// Whether OpenDash build [build] takes a theme or channel from this app.
bool takesHandoffs(int? build) =>
    build != null && build >= kOpenDashHandoffBuild;

const kOpenDashPackage = 'in.abhijithvijayan.opendash';
const kOpenDashActivity = 'in.abhijithvijayan.opendash/.MainActivity';

/// Where this app asks OpenDash, over adb, whether the scooter may restart
/// (OpenDash's `CompanionQuery.kt`). Answered in the broadcast's result, so
/// nothing is written on the scooter.
const kOpenDashQueryReceiver = '$kOpenDashPackage/.CompanionQueryReceiver';
const kRestartCheckAction = '$kOpenDashPackage.RESTART_CHECK';

/// Tells OpenDash a send to its inbox has finished, so it looks now rather
/// than at its next look, up to 30 s later.
const kLookInboxAction = '$kOpenDashPackage.LOOK_INBOX';

/// Tells OpenDash this app is about to stop it and install over it, so its
/// own screen says so first.
const kUpdatingAction = '$kOpenDashPackage.UPDATING';

/// On OpenDash's start: the inbox files this app writes just after it
/// (`terms,channel,theme`), so OpenDash waits for them instead of showing
/// the terms and Classic meanwhile.
const kHandoffExtra = 'opendash.handoff';
const kStockPackage = 'com.olaelectric.hmiclient';
const kStockActivity = 'com.olaelectric.hmiclient/.MainActivity';

/// OpenDash Helper, part of OpenDash: its own small app (bundled in OpenDash's
/// APK) that keeps a way back over other apps and stands in while OpenDash is
/// gone. Never force-stopped: that switches its accessibility service off.
const kHelperPackage = 'in.abhijithvijayan.opendash.helper';
const kHelperService = '$kHelperPackage/$kHelperPackage.HelperService';
const kHelperReceiver = '$kHelperPackage/.UpdateReceiver';
const kHelperUpdating = '$kHelperPackage.UPDATING';

/// OpenDash Link, part of OpenDash: its own small app that carries the
/// over-the-air update link (a VPN for OpenDash's updates). Closed source;
/// its signed APKs are the releases of [kLinkReleasesRepo], and it is signed
/// with OpenDash's key ([kOpenDashCertSha256]), as the two bind each other by
/// signature. See `link_engine.dart`.
const kLinkEnginePackage = 'in.abhijithvijayan.opendash.link';
const kLinkReleasesRepo = String.fromEnvironment(
  'LINK_RELEASES_REPO',
  defaultValue: 'abhijithvijayan/opendash-link-releases',
);
const kCompanionPackage = 'in.abhijithvijayan.opendash.companion';
const kAdbPort = 5555;

/// The folder OpenDash shares with this app: its answer in `accepts.json`,
/// updates sent to it in `incoming/`.
const kOpenDashInbox =
    '/sdcard/Android/data/in.abhijithvijayan.opendash/files/companion';
const kDiagnosticsPort = 50005;

/// OpenDash's own log. It masks VIN, serials, phone and network names before
/// writing, so it can be shared.
const kOpenDashLogDir =
    '/sdcard/Android/data/$kOpenDashPackage/files/analytics';

/// SHA-256 of the certificate every official OpenDash release is signed with.
const kOpenDashCertSha256 = String.fromEnvironment(
  'OPENDASH_CERT_SHA256',
  defaultValue:
      '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee',
);

/// The scooter's own software, never offered for removal. Most of it is
/// system apps that `pm list packages -3` leaves out anyway; this guards the
/// builds where one is installed as an ordinary app.
bool isStockPackage(String pkg) =>
    pkg == kStockPackage ||
    pkg == 'com.android.hmiserverapp' ||
    pkg.startsWith('com.olaelectric.') ||
    pkg.startsWith('com.ola.') ||
    pkg.startsWith('com.quectel.');

/// The package prefix of OpenDash's developer (`in.abhijithvijayan.`), from
/// [kOpenDashPackage] so a fork's is its own.
final kOpenDashDeveloperPrefix =
    '${kOpenDashPackage.substring(0, kOpenDashPackage.lastIndexOf('.'))}.';

/// Named under OpenDash's developer's domain. A name alone proves nothing:
/// only OpenDash's release key on it does.
bool byOpenDashDeveloper(String pkg) =>
    pkg.startsWith(kOpenDashDeveloperPrefix) && pkg != kCompanionPackage;
