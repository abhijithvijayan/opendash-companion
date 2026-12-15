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
  '0.5.4-beta.13': [
    ReleaseNoteSection('Under the hood', [
      'Groundwork ahead of the 0.6.0 release; nothing changes for you here.',
    ]),
  ],
  '0.5.4-beta.12': [
    ReleaseNoteSection('Themes', [
      'Themes you make are checked for OpenDash 0.6.0-beta.28, where the mode reads SMART PARK during Smart park.',
    ]),
  ],
  '0.5.4-beta.11': [
    ReleaseNoteSection('Firmware updates', [
      'Uninstall OpenDash takes OpenDash\'s firmware block off first, so Ola\'s updates work again on the stock dashboard.',
      'OTA Shield is retired: OpenDash keeps Ola\'s updates off by itself now.',
      'After installing or updating OpenDash, the Companion checks that Ola\'s firmware updates are blocked, and the scooter screen shows it.',
    ]),
  ],
  '0.5.4-beta.10': [
    ReleaseNoteSection('Scooter memory', [
      'When the scooter is low on memory, a card names the apps using most of it, with a button to close them.',
      'Restart OpenDash checks memory first and offers to close the apps using it, so OpenDash does not open to a blank screen.',
    ]),
    ReleaseNoteSection('Updating OpenDash', [
      'Only the newest OpenDash is sent to the scooter; an older build kept from before is let go once a newer one is out.',
      'On the beta channel, a newer release that cannot be read stops the check instead of offering an older one in its place.',
      'Update notices follow the scooter\'s own channel, beta or stable.',
    ]),
  ],
  '0.5.4-beta.9': [
    ReleaseNoteSection('Connecting', [
      'Type the scooter\'s MAC address when your phone\'s hotspot lists it without an IP: the companion finds it on each of the phone\'s networks and remembers it.',
    ]),
    ReleaseNoteSection('Apps', [
      'After an app from your phone is installed on the scooter, the permissions it asks for are listed, and allowed only when you tap Allow. Not now allows nothing; the app can still ask on the scooter.',
    ]),
  ],
  '0.5.4-beta.8': [
    ReleaseNoteSection('Photo themes', [
      'Make a theme is first on the Themes tab.',
      'Photo themes are checked the way OpenDash 0.6.0-beta.22 draws them: labels over the photo stay readable, and red warnings on the lock screen get a solid backing where needed.',
    ]),
    ReleaseNoteSection('Theme ratings', [
      'The rating card says why a theme can\'t be rated, and what to do when linking with the scooter fails.',
    ]),
  ],
  '0.5.4-beta.7': [
    ReleaseNoteSection('Photo themes', [
      'Make one theme from up to eight photos; on the scooter, pick a picture and its colours come with it.',
      'Add photos from your gallery, a zip or folder you downloaded, or a link.',
      'Find pictures lists places with free pictures; they open in your browser.',
      'Day colours stay readable over bright and busy photos, without darkening them.',
      'The lock screen shows the picture you picked.',
    ]),
    ReleaseNoteSection('Theme sources', [
      'The same source written two ways is added only once.',
    ]),
  ],
  '0.5.4-beta.6': [
    ReleaseNoteSection('Wallpaper themes', [
      'The editor finds a readable layout and palette for more photos.',
      'Auto dimming uses only what is needed to keep dashboard readings clear.',
    ]),
  ],
  '0.5.4-beta.5': [
    ReleaseNoteSection('Wallpaper themes', [
      'Photo First layouts keep the speed, mode, battery and Trunk controls clear.',
    ]),
  ],
  '0.5.4-beta.4': [
    ReleaseNoteSection('Wallpaper themes', [
      'Create a separate theme from your photo; Classic and Apex stay untouched.',
      'Choose Balanced or Photo First, set light and dark palettes, and put the photo on the dashboard, lock screen, or both.',
      'Check the crop and contrast before sending. After a successful trial send, view a read-only scooter screen capture that refreshes about every two seconds.',
      'Restore bundled Classic clears legacy wallpaper overrides and preserves saved pictures.',
    ]),
    ReleaseNoteSection('Theme ratings and browsing', [
      'Rate once, then edit the same vote in Companion and OpenDash after pairing.',
      'Preview and install gallery themes as separate themes.',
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
