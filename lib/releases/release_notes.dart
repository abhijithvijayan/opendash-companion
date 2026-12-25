/// Rider-facing Companion release notes, kept as versioned Dart data.
///
/// `scripts/release_notes.dart` renders the matching entry to Markdown for the
/// GitHub release. The Markdown file is a build artifact, never a source file.
class ReleaseNoteSection {
  const ReleaseNoteSection(this.heading, this.bullets);

  final String heading;
  final List<String> bullets;
}

const companionReleaseNotes = <String, List<ReleaseNoteSection>>{
  // What changed since 0.5.9.
  '0.5.10': [
    ReleaseNoteSection('Connecting', [
      'Connecting to the scooter is quicker: it no longer waits for every app to be checked, and it shows which step it is on.',
      'Apps on the scooter are checked in the background. Until then they say Not checked yet.',
    ]),
    ReleaseNoteSection('Share logs', [
      'Logs come over from the scooter compressed, which is much faster, with how much is done and a Cancel button.',
      'Share logs can add the logs of OpenAuto and OpenPlay, to help when a phone does not connect.',
    ]),
    ReleaseNoteSection('Apps', [
      "A new Apps tab: browse OpenDash's apps and the catalogue, install, update and remove, and connect only when you do.",
    ]),
    ReleaseNoteSection('After installing OpenDash', [
      'The OpenAuto and OpenPlay step installs the newest versions, and no longer fails right after OpenDash is installed.',
    ]),
  ],
  // What changed since 0.5.8.
  '0.5.9': [
    ReleaseNoteSection('Scooter screen', [
      'Live shows the scooter\'s screen as it is, while the scooter is parked. It is view only: nothing on the scooter can be tapped from the phone.',
    ]),
    ReleaseNoteSection('After installing OpenDash', [
      'One more step offers OpenAuto for an Android phone and OpenPlay for an iPhone, to bring maps, music and calls to the scooter\'s screen. Not now skips it.',
      'An older app that does the same job can be removed too, only if you tick it, and only after its replacement is in.',
    ]),
    ReleaseNoteSection('Sharing', [
      'Share OpenDash, in About and on the home screen, sends a friend the link to OpenDash\'s page.',
    ]),
  ],
  // What changed since 0.5.7.
  '0.5.8': [
    ReleaseNoteSection('Installing OpenDash', [
      'A copy of OpenDash made by someone else is shown by its own name, and its leftover helper no longer stops OpenDash from installing.',
    ]),
    ReleaseNoteSection('Themes', [
      'Photo themes are checked about three times faster.',
    ]),
  ],
  // What changed since 0.5.6.
  '0.5.7': [
    ReleaseNoteSection('Installing apps', [
      'Install an app takes OpenDash Link from a file, for a scooter that cannot fetch it itself.',
    ]),
  ],
  // What changed since 0.5.5.
  '0.5.6': [
    ReleaseNoteSection('Getting the apps', [
      'About has Get the apps: one page with this app, OpenDash and OpenDash Link, at apps.opendash.abhijithvijayan.in.',
      'Report a problem keeps your versions filled in wherever reports are taken.',
    ]),
  ],
  // What changed since 0.5.4. A beta's entry goes when its stable is made.
  '0.5.5': [
    ReleaseNoteSection('Updates', [
      'An update\'s banner is tidier: Install now and Send to scooter, then What\'s new, Later and Skip.',
      'Later puts an update away for three days. Skip hides that version, and Show it again brings it back.',
      'An update\'s notification goes away once the build has been sent to the scooter, or the scooter already runs it.',
      'Pulling down to refresh on the scooter screen also looks for this app\'s own update.',
    ]),
    ReleaseNoteSection('Connecting', [
      'A scooter that cannot be set up from the phone still offers Share logs.',
      'Setting up access again is no longer called a restart of the scooter.',
      'Linking for theme ratings waits for a locked or moving scooter instead of giving up.',
    ]),
    ReleaseNoteSection('Apps on the scooter', [
      'An app is checked by the signing key the scooter\'s Android actually reads. Google Maps was shown as signed by someone else on Android 10 scooters; it is not.',
    ]),
    ReleaseNoteSection('Themes', [
      'A theme made from your photos shows the trip, the odometer and what is playing, with a mode picker.',
      'A theme may have a picture that stays the same day and night, like a night sky.',
      'Over a picture every reading keeps its backing, and a theme\'s numbers are checked at their widest. These need OpenDash 0.6.0 on the scooter.',
    ]),
    ReleaseNoteSection('Community', [
      'About has a Community section, and after an install the community is one tap away.',
    ]),
  ],
  // What changed since 0.5.3.
  '0.5.4': [
    ReleaseNoteSection('Over-the-air updates', [
      'A second route for your scooter to reach OpenDash updates, for networks where the usual one is blocked. It needs OpenDash 0.6.0-beta.31 or later; with an older OpenDash nothing changes. On the scooters tested so far the SIM alone does not carry updates: they still need Wi-Fi, a hotspot or this app.',
      'With it on (About, Over-the-air updates; on by default), installing or updating such an OpenDash from here also installs OpenDash Link on the scooter, the small part that carries those updates, and allows its VPN. The VPN carries only update traffic.',
      'You can turn it off here in About, or on the scooter in Settings, Updates.',
    ]),
    ReleaseNoteSection('Ready for OpenDash 0.6.0', [
      'Update OpenDash from this app and your theme comes along. The newest version is always the one sent.',
      'After an install or update, the Companion checks that Ola\'s firmware updates are blocked, where your scooter allows it, and shows it on the scooter screen.',
      'After an install, the Companion says when it is waiting for OpenDash to block Ola\'s firmware updates, and tells you if the connection to the scooter drops.',
      'Uninstall OpenDash takes that block off first, so Ola\'s updates work again on the stock dashboard.',
    ]),
    ReleaseNoteSection('Make a theme from your photos', [
      'One theme from up to eight photos, from your gallery, a zip, a folder or a link. On the scooter, each picture brings its own colours.',
      'It is checked before it is sent: the layout, the palette and the dimming that keep every reading clear are found for you.',
      'It is a theme of its own. Classic and the others stay as they are.',
    ]),
    ReleaseNoteSection('Themes', [
      'Browse, send and rate gallery themes in one place. Link with the scooter, and your rating is the same on both.',
    ]),
    ReleaseNoteSection('Connecting and your scooter', [
      'When your phone\'s hotspot lists the scooter without an IP, type its MAC address: the Companion finds it and remembers it.',
      'Low on memory? A card names the apps using most of it, with a button to close them.',
      'After you install an app from your phone, its permissions are listed, and allowed only when you tap Allow.',
    ]),
  ],
};

/// Formats the in-code notes and verified signing certificate for a release.
String renderCompanionReleaseNotes(String version, String certificate) {
  final sections = companionReleaseNotes[version];
  if (sections == null) {
    throw FormatException(
      'No Companion release notes are defined for $version.',
    );
  }

  final hex = certificate.replaceAll(':', '').toUpperCase();
  if (!RegExp(r'^[0-9A-F]{64}$').hasMatch(hex)) {
    throw const FormatException(
      'The certificate fingerprint must be 64 hex digits.',
    );
  }
  final fingerprint = [
    for (var i = 0; i < hex.length; i += 2) hex.substring(i, i + 2),
  ].join(':');

  final lines = <String>[];
  for (final section in sections) {
    lines
      ..add('### ${section.heading}')
      ..add('')
      ..addAll(section.bullets.map((bullet) => '- $bullet'))
      ..add('');
  }
  lines
    ..add('---')
    ..add('')
    ..add('Signed by the release key. SHA-256 of its certificate:')
    ..add('')
    ..add('```')
    ..add(fingerprint)
    ..add('```');
  return '${lines.join('\n')}\n';
}
