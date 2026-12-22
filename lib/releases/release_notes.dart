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
  '0.5.5-beta.5': [
    ReleaseNoteSection('Connecting', [
      'A scooter that cannot be set up from the phone still offers Share logs.',
      'Setting up access again is no longer called a restart of the scooter.',
      'When the scooter stops answering during a status read, the log says which step it was.',
    ]),
    ReleaseNoteSection('Themes', [
      'A theme\'s numbers are checked at their widest, as OpenDash 0.6.0-beta.41 draws them: a figure keeps one width for each count of digits.',
    ]),
  ],
  '0.5.5-beta.4': [
    ReleaseNoteSection('Updates', [
      'An update\'s notification goes away once the build has been sent to the scooter, or the scooter already runs it.',
    ]),
    ReleaseNoteSection('Apps on the scooter', [
      'An app is checked by the signing key the scooter\'s Android actually reads. Google Maps was shown as signed by someone else on Android 10 scooters; it is not.',
    ]),
    ReleaseNoteSection('Theme ratings', [
      'Linking for ratings waits for a locked or moving scooter instead of giving up, and takes an answer that comes late. With OpenDash 0.6.0-beta.40 a locked scooter answers at once.',
    ]),
  ],
  '0.5.5-beta.3': [
    ReleaseNoteSection('Community', [
      'After an install, the community is one tap away: Telegram, YouTube and Instagram under "All done". It goes away once you have opened it.',
    ]),
    ReleaseNoteSection('Themes', [
      'A theme may have a picture that stays the same day and night, like a night sky. On the scooter it needs OpenDash 0.6.0-beta.39.',
    ]),
  ],
  '0.5.5-beta.2': [
    ReleaseNoteSection('Community', [
      'About has a Community section: where to find the project, with its Telegram community first once it is announced.',
    ]),
    ReleaseNoteSection('Over-the-air updates', [
      'Said as it is: a second route to OpenDash updates where the usual one is blocked. On the scooters tested so far the SIM alone does not carry updates; they still need Wi-Fi, a hotspot or this app.',
    ]),
  ],
  '0.5.5-beta.1': [
    ReleaseNoteSection('Make a theme from your photos', [
      'A theme made from your photos now shows the trip, the odometer and what is playing, with a mode picker, its rows evenly spaced.',
      'Over a picture every reading keeps its backing, so it stays clear. That part needs OpenDash 0.6.0-beta.36 or later on the scooter.',
    ]),
  ],
  // What changed since 0.5.3. A beta's entry goes when its stable is made.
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
