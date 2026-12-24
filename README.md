<p align="center">
  <img src="assets/icon.svg" width="96" height="96" alt="OpenDash Companion icon" />
</p>
<h1 align="center">OpenDash Companion</h1>
<p align="center">Install, update and remove OpenDash on an Ola S1 scooter from your phone</p>
<div align="center">
  <a href="https://github.com/abhijithvijayan/opendash-companion/blob/main/license">
    <img src="https://img.shields.io/github/license/abhijithvijayan/opendash-companion.svg" alt="LICENSE" />
  </a>
  <a href="https://github.com/abhijithvijayan/opendash-companion/releases/latest">
    <img src="https://img.shields.io/github/v/release/abhijithvijayan/opendash-companion.svg" alt="RELEASE" />
  </a>
  <a href="https://github.com/abhijithvijayan/opendash-companion/actions/workflows/ci.yml">
    <img src="https://github.com/abhijithvijayan/opendash-companion/actions/workflows/ci.yml/badge.svg" alt="CI" />
  </a>
  <a href="https://twitter.com/intent/tweet?text=Check%20out%20OpenDash%20Companion%21%20by%20%40_abhijithv%0A%0AInstall%20OpenDash%20on%20your%20Ola%20S1%20from%20your%20phone%0Ahttps%3A%2F%2Fgithub.com%2Fabhijithvijayan%2Fopendash-companion%0A%0A%23OlaS1Pro%20%23EV%20%23Flutter">
     <img src="https://img.shields.io/twitter/url/http/shields.io.svg?style=social" alt="TWEET" />
  </a>
</div>
<h3 align="center">Made by <a href="https://twitter.com/_abhijithv">@abhijithvijayan</a></h3>
<p align="center">
  Donate:
  <a href="https://www.paypal.me/iamabhijithvijayan" target='_blank'><i><b>PayPal</b></i></a>,
  <a href="https://www.patreon.com/abhijithvijayan" target='_blank'><i><b>Patreon</b></i></a>
</p>
<p align="center">
  <a href='https://www.buymeacoffee.com/abhijithvijayan' target='_blank'>
    <img height='36' style='border:0px;height:36px;' src='https://bmc-cdn.nyc3.digitaloceanspaces.com/BMC-button-images/custom_images/orange_img.png' border='0' alt='Buy Me a Coffee' />
  </a>
</p>
<hr />

<p align="center">
  <img src="screenshots/scooter.png" width="260" alt="The scooter screen: OpenDash 0.5.0 not installed yet, with the dashboard theme to pick" />
  <img src="screenshots/installing.png" width="260" alt="Installing OpenDash 0.5.0: checking the release and installing it on the scooter" />
  <img src="screenshots/installed.png" width="260" alt="OpenDash 0.5.0 installed and set as the home screen" />
</p>

> **OpenDash Companion is an independent community project. It is not made, endorsed or supported by Ola Electric.** Read the [disclaimer](#disclaimer) before you use it.

## Table of Contents

- [What This Is](#what-this-is)
- [Features](#features)
- [Screenshots](#screenshots)
- [Before You Start](#before-you-start)
- [Installing](#installing)
- [Updating](#updating)
- [Apps on the Scooter](#apps-on-the-scooter)
- [Privacy](#privacy)
- [Building from Source](#building-from-source)
- [Releasing](#releasing)
- [Related Projects](#related-projects)
- [Issues](#issues)
- [Disclaimer](#disclaimer)
- [Trademarks](#trademarks)
- [License](#license)

## What This Is

[OpenDash](https://github.com/abhijithvijayan/opendash) is an open-source replacement dashboard for Ola S1 scooters. Installing it from a computer means adb and a terminal. OpenDash Companion is an Android phone app that does the same job over the scooter's own network: no laptop, no command line.

## Features

- **Finds the scooter** on your Wi-Fi, on the scooter's hotspot, or on your phone's hotspot. You can also type its address.
- **Installs or updates OpenDash** from its GitHub releases. Every download is checked against the release's checksum and OpenDash's release signing key before it goes anywhere near the scooter. It installs and switches on OpenDash Helper first, the small app carried inside OpenDash that keeps a way back to the dashboard over other apps and says "Updating the dashboard" while OpenDash is replaced. It then makes OpenDash the home screen (optional) and starts it. It leaves the scooter's display density alone.
- **Tells you about updates** each time you open it and with Android notifications, since the scooter can't check by itself, with the release notes. You can skip a version. When OpenDash's automatic updates are on, it brings a new build to the scooter from the background, ready to install from the dashboard. It also lets you know when OpenDash offers a new app or theme on your release channel.
- **Picks the dashboard theme** OpenDash starts with, from Classic, Apex and the themes riders made, each shown as it looks on the scooter. Theme tiles show community ratings; you can rate the theme a connected, verified OpenDash is using. Only themes the OpenDash going on the scooter can draw are offered. See OpenDash's [Themes](https://github.com/abhijithvijayan/opendash#themes) for every theme and palette.
- **Installs from a file** too, for builds you made yourself. It warns you when an APK isn't signed with the release key.
- **Installs an app from your phone** onto the scooter: an APK, or a split app bundle (`.apks`, `.apkm`, `.xapk`). Apps OpenDash flags as unsafe are refused.
- **Uninstalls OpenDash** and OpenDash Helper, giving the home screen back to the stock dashboard.
- **Shows the other apps** installed on the scooter on top of the stock software, and lets you remove any you don't trust. It reads the same signed app list OpenDash does, so it tells you when an app is no longer offered, has been revoked, is on a version OpenDash holds back (OpenDash on the scooter then offers the way back), or is one OpenDash warns about. It also says when the OpenDash installed isn't the official one.
- **Notices when the scooter is low on memory**: one card names the apps you installed that are using the most (each using 150 MB or more), with one button to close them all, and **Restart OpenDash** offers closing them first, since OpenDash started while memory is short can come up blank. OpenDash, OpenDash Helper, the stock software and Android's own apps are never closed. The log keeps the numbers, never an app's name.
- **Refuses anything that isn't an Ola head unit**, so it can't change the wrong device.
- **Updates itself** from this repository's releases, through Android's own installer.
- **Helps you report problems and manage logs**: **Share logs** lets you choose this app's log, OpenDash's log and CAN bus recordings for a zip to attach to a report. While connected, the zip also holds Android's own record of the scooter's system crashes and restarts from the last day, with network addresses, serial numbers and the VIN masked. **Clear logs from scooter** removes OpenDash and CAN bus log files; raw recordings stay unless you choose to delete them too.

## Screenshots

Drawn by the app's own code against a demo scooter (see [Making the Screenshots](#making-the-screenshots) to make them again).

| | | |
|:---:|:---:|:---:|
| <img src="screenshots/before-you-start.png" width="240" alt="Before you start: what the app does, the warranty notice, and the terms of use below" /><br />Before you start | <img src="screenshots/terms-accept.png" width="240" alt="The end of the terms of use, with the owner checkbox ticked and I understand" /><br />The terms, accepted once read | <img src="screenshots/connect.png" width="240" alt="Connect: Find my scooter, typing the address below it, and Having trouble? Share logs at the bottom" /><br />Find the scooter |
| <img src="screenshots/scooter.png" width="240" alt="The scooter screen with OpenDash 0.5.0 ready to install and its dashboard theme to pick" /><br />Your scooter, and its theme | <img src="screenshots/release-channel.png" width="240" alt="Release channel set to Stable, and Make OpenDash the home screen switched on" /><br />Stable or Beta | <img src="screenshots/done.png" width="240" alt="OpenDash 0.5.0 installation completed, every step checked" /><br />Every install step, checked |
| <img src="screenshots/installed.png" width="240" alt="OpenDash 0.5.0 installed as the home screen, with Start, Restart, Reinstall and Install from a file" /><br />Installed, ready to update or remove | <img src="screenshots/set-up-access.png" width="240" alt="Set up access: the scooter doesn't accept this phone yet, with this phone's adb key to copy" /><br />Copy this phone’s public key | <img src="screenshots/authorized-adb-key.png" width="240" alt="Set up access with an empty field for an ADB key the scooter already trusts" /><br />Use an already authorized key |
| <img src="screenshots/about-share-logs.png" width="240" alt="About screen with privacy, update notifications, Share logs and report links" /><br />About: privacy, alerts and logs | <img src="screenshots/problem-actions.png" width="240" alt="Connected scooter screen with Share logs, Report a problem and Clear logs actions" /><br />Report and manage logs | <img src="screenshots/share-logs.png" width="240" alt="Choose the app, OpenDash, CAN bus logs and the scooter's crash records to share" /><br />Choose logs for a report |
| <img src="screenshots/clear-logs.png" width="240" alt="Confirm which scooter logs to clear, with raw recordings kept by default" /><br />Clear logs, keep raw recordings | <img src="screenshots/install-update-alerts.png" width="240" alt="Installation done, with a card asking to turn on update notifications and a card with the community one tap away" /><br />Asked for update alerts after an install | <img src="screenshots/update-alerts.png" width="240" alt="The scooter screen with a card to turn on update notifications" /><br />Update alerts, still off |
| <img src="screenshots/update-offered.png" width="240" alt="OpenDash 0.5.0 is out: Install now or Send to scooter" /><br />An update: install now or later | <img src="screenshots/update-countdown.png" width="240" alt="Sending it to the scooter in 10 s, with Install now, Send now and Don't send" /><br />Sent by itself, after 10 s | <img src="screenshots/update-sending.png" width="240" alt="Sending OpenDash 0.5.0 to the scooter, 42%, with Install now instead and Stop sending" /><br />Sending, or install now instead |
| <img src="screenshots/update-staged.png" width="240" alt="OpenDash 0.5.0 is waiting on the dashboard, with Install now" /><br />Waiting on the dashboard | <img src="screenshots/phone-notice.png" width="240" alt="A notice from the OpenDash project at the top of Connect: OpenDash 0.6.0-beta.7 is out, with Close and Read more" /><br />News from the OpenDash project | <img src="screenshots/connect-trouble.png" width="240" alt="Couldn't reach 192.168.1.42, with Share logs on the card and at the bottom" /><br />Help, even before connecting |
| <img src="screenshots/flagged-apps.png" width="240" alt="Other apps on the scooter: a warning about two flagged apps with Clean up, each with Uninstall, and OpenDash Helper needed by OpenDash" /><br />Apps to remove, and OpenDash Helper | <img src="screenshots/unofficial-opendash.png" width="240" alt="A warning that the OpenDash installed isn't signed with OpenDash's release key, with Install official OpenDash and Remove OpenDash" /><br />An OpenDash that isn't official | <img src="screenshots/required-update.png" width="240" alt="Update OpenDash Companion: this version is too old, with Update and Download from GitHub" /><br />An update this app needs |
| <img src="screenshots/install-app.png" width="240" alt="Install an app: Trail Notes, its package, version, signer and the version on the scooter, not checked by OpenDash, with Cancel and Install" /><br />Install an app, after one look | <img src="screenshots/install-app-refused.png" width="240" alt="Can't install this app: Sample Mod is on OpenDash's list of unsafe apps, with the reason" /><br />An unsafe app, refused | |
| <img src="screenshots/community-notice.png" width="240" alt="A notice at the top of Connect: Join the OpenDash community, with Close and Open Telegram" /><br />The community, one tap away | <img src="screenshots/about-community.png" width="240" alt="About, Community: Join the community on Telegram, YouTube and Instagram" /><br />And always in About |

## Before You Start

- **The app sets up access for you, the first time.** If the scooter doesn't yet trust this phone, the app adds the phone's adb key over the scooter's own diagnostics service and sets the scooter to `mfg` mode, which opens its diagnostics ports (the documented mechanism). The keys already on the scooter stay, so your other adb tools keep working. No laptop and no copying keys by hand. It isn't guaranteed on every scooter: on some MoveOS 4 builds the diagnostics service doesn't allow it, and the app says so.
- **If automatic setup fails**, the setup screen may offer **Try another ADB key**. This is for owners whose scooter already trusts their own ADB key. Companion stores the imported key in its private app storage and keeps using it until you select **Use this phone’s generated key** on the setup screen or under **About → ADB access** after disconnecting. For manual installation, see [Before You Install](https://github.com/abhijithvijayan/opendash#before-you-install) in the OpenDash README.
- **You accept the terms of use first.** The first screen carries OpenDash's terms in full; read them to the end and accept them. They are the same terms OpenDash shows, so after an install from this app OpenDash does not ask again. If the terms change in an update, both apps ask again.
- **Allow notifications when asked.** The scooter has no internet of its own, so this phone is how you hear that OpenDash is ready to install or has an update. Android asks once you accept the terms; if you say no, the app asks again after each install, and opens Android's settings once Android stops asking.
- **Install and uninstall only while the scooter is parked.** The dashboard restarts.
- **This may affect your warranty.** See the [disclaimer](#disclaimer).

## Installing

1. **Get the app, once.** It isn't on the Play Store: on an Android phone (Android 10 or later), download `opendash-companion-<version>.apk` from the [latest release](https://github.com/abhijithvijayan/opendash-companion/releases/latest) and open it. Android asks once to allow installs from your browser. From then on the app updates itself.
2. Put the phone on the same Wi-Fi as the scooter, on the scooter's hotspot, or share the phone's hotspot with the scooter.
3. Open the app, tap **Find my scooter** and tap your scooter when it shows. If it isn't found, you can type its address instead.
4. With the scooter parked, tap **Install OpenDash**. Companion checks the release and installs it. If GitHub’s release lookup fails, Companion automatically tries the published release manifest.

You can also tap **Install from a file** at any time on the connected scooter screen. If the APK is already on your phone, tap **Choose APK**. If you need it, tap **Download from GitHub**, download the OpenDash APK under **Assets**, then return to Companion and choose it from **Downloads**.

Every release is signed with the same key. You can check a download with `apksigner verify --print-certs opendash-companion-<version>.apk`; the certificate's SHA-256 is given in each release's notes.

## Updating

Companion checks for OpenDash and Companion releases when you open it, and a few times a day in the background, and notifies you of a new release; with OpenDash not installed yet, it reminds you once per release that it is ready. Returning from a short trip to the browser or file picker keeps the current release. You can pull to refresh at any time. Alerts can be turned off under **About → Notify me about updates**. Updating itself goes through Android's installer, and it only accepts an APK signed with its own release key.

A new OpenDash shows as one card on the scooter screen: **Install now** installs it with the scooter parked (the dashboard restarts), and **Send to scooter** leaves it on the scooter to install from the dashboard's Settings, Updates, when it suits you: the dashboard says it has arrived at the next stop in Park, with Install now and Later. If OpenDash's own automatic updates are on, the app sends it by itself after a 10-second countdown on the card, which you can skip with **Send now**, stop with **Don't send**, or replace with **Install now**; a send under way can still give way to Install now. To stop the app sending by itself, turn off automatic updates on the scooter, in Settings, Updates.

The app also does this without being opened. When the background check finds a new OpenDash and the phone is on a network that doesn't count against a data plan, it downloads it, checks it exactly as an install does, and keeps that one build. Then, if the phone is near a scooter that already allows this phone's key (the last address it used, then a look on the network for up to 6 seconds), and OpenDash's automatic updates are on there, it leaves the build on the scooter as **Send to scooter** does and tells you: "OpenDash 0.x is on your scooter". It never installs, restarts or removes anything this way, never makes the scooter ask to allow the phone (a scooter that would have to is left alone), and gives up after 4 minutes. Turn it off under **About → Send updates to my scooter**.

While the phone holds that build and is on Wi-Fi (yours, or the scooter's hotspot), it also offers it on the local network for a dashboard that can fetch it: for 4 minutes after a background check, and while the app is open. A newer OpenDash looks for it and checks it like any other update before offering it to install. The offer names only that build, its checksum and size, and serves nothing but that file and its release notes.

If GitHub doesn't answer (some networks block it), the app asks the project's own mirror of GitHub's releases instead, and fetches the release files and OpenDash's list of apps from it. Either way every download is checked against the release's checksum and the release signing key, and the list against its signature, so a moved source can't change what gets installed.

With updates for both, the scooter screen offers OpenDash's first; once it is installed, this app's own update is offered on the same screen. A release can also say that older copies of this app must update before anything else (`min_build` in `companion-release.json`): those show only the update until it is installed.

Pick the **Release channel** on the scooter screen: **Stable** for tested releases only, or **Beta** to install test builds of OpenDash, and get those of this app, as soon as they are out. Betas may have bugs. On Beta you still get every stable release that is newer than your beta, and going back to Stable never puts an older build on the scooter: you stay on the beta until a newer stable release comes out. The screen says which channel the scooter is on now. The choice goes to OpenDash with the next install or update, and OpenDash's own updates then follow it too (Settings, Updates, Beta updates on the scooter is the same switch). Until you change it here, the app follows the setting OpenDash already has.

Updating from 0.2.0, the app shows its first screen again once, because the notice now carries the full terms of use.

## Apps on the Scooter

The scooter screen lists the apps installed on top of the stock software, with a way to remove each.

- **OpenDash Helper** comes with OpenDash and looks after the scooter while OpenDash updates. It is shown as needed by OpenDash and is removed with OpenDash, not on its own.
- **OpenDash Link** also comes with OpenDash: the small app that carries **over-the-air updates**, so the scooter can fetch OpenDash's updates over its own mobile data. With **Over-the-air updates** on (About; on by default), every install or update of OpenDash from here also installs or updates OpenDash Link, and allows its VPN on the scooter so the scooter never has to ask (`appops set … ACTIVATE_VPN allow`, the same switch Android's own dialog sets). The VPN carries only update traffic. It is downloaded from its own releases, checked against the release's checksum and OpenDash's signing key before it is installed, and removed with OpenDash, not on its own. Its source is not public; its releases are signed APKs only. Turn **Over-the-air updates** off and none of this happens.
- **Apps OpenDash offers** are checked against their developer's signing key; a copy signed by anyone else is flagged.
- **Apps OpenDash warns about** come from the `flagged` list in OpenDash's signed app list, matched by signing key or package name, with the reason shown beside the app.
- **OpenDash itself** is checked against its release key. One that doesn't carry it didn't come from OpenDash's releases and can't be updated from here, and the app says so. Its version is then not trusted for updates, and **Install official OpenDash** replaces it after you confirm: it is removed first, with its settings, and the official build installed. Installing over a copy signed by a different key, from GitHub or from a file, asks the same way.

**Install an app**, under the list, puts an app file from your phone on the scooter: an APK, or a split app bundle (`.apks`, `.apkm`, `.xapk`; game data in an `.xapk` is left out). OpenDash doesn't offer or check these apps. Before installing, one sheet shows the app's name, package, version and who signed it. It refuses, with the reason:

- an app on OpenDash's `flagged` list, by signing key or package name, using the newest signed app list the companion has;
- the scooter's own software, and anything the scooter has as a system app;
- OpenDash, OpenDash Helper, OpenDash Link and this app, which have their own install and update buttons;
- a copy of an app the scooter already has from someone else (a different signing key);
- a bundle without its main APK, or whose pieces name different apps or signers, and any file that isn't an app.

When the scooter already has the app, the sheet shows its version there, and says so when the file is older; the button then reads **Install older version**. Apps installed this way are listed under their name afterwards. The app's log keeps the package, version code, number of pieces and the outcome, never the file's name or the app's name.

## Privacy

The app talks to your scooter and to GitHub (`api.github.com`, the release downloads of OpenDash, this app and OpenDash Link, and OpenDash's list of apps on `abhijithvijayan.github.io`), or, when GitHub doesn't answer, to the project's mirror of the same files (`opendash-releases.abhijithvijayan.workers.dev`, which keeps no addresses or analytics), or a source the signed list of apps names. Those requests carry nothing about you or the scooter. With **Over-the-air updates** on, a build that has it configured also asks the project's link service (`opendash-link-control.abhijithvijayan.workers.dev`) for the link's settings before an install, signed with a random ID made once for this app installation; it sends nothing about you or the scooter either. While it holds a downloaded OpenDash on Wi-Fi it announces that build on the local network (`_opendash-update._tcp`: the build number, checksum and size) and serves only that file.

When theme ratings are configured for a release, the Themes screen fetches public averages and counts. If you submit a rating, the app sends the theme ID, your 1–5 star score, and a random ID created for this app installation. The ratings service stores a theme-specific hash of that ID with your score so the same app can update its rating without adding another vote; it does not store the raw ID, VIN, serial, MAC address or scooter details. The service uses the request IP for an in-memory rate limit and does not write it to the database. Voting is available for the theme reported active by a connected, verified OpenDash. This is separate from **Count this install** and does not send an install report.

When OpenDash's **Count this install** setting is on, the companion can send OpenDash's anonymous install-count message from the phone's connection after installing OpenDash. It sends the same limited scooter/version details OpenDash would send itself, including the name of the dashboard theme in use (from OpenDash's own list, the same for everyone on that theme); it sends no VIN, serial, MAC address or other per-unit ID. Turn that setting off in OpenDash to stop the install-count message. The companion has no account or crash reporting. Its log stays on the phone; it leaves only when you share it.

## Building from Source

OpenDash Companion is a Flutter app with a small Kotlin layer for adb.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The adb layer is generated from `pigeons/adb_api.dart`:

```bash
dart run pigeon --input pigeons/adb_api.dart
```

A debug build can't update itself (it isn't signed with the release key) and can't be installed over a release build, or the reverse. Uninstall first when switching between them.

### Making the Screenshots

The screenshots in this README are drawn by the app against a fake scooter at `192.168.1.42`, in a 1080×2340 phone, with no phone or scooter needed. They show the OpenDash version in `SHOT_OPENDASH` (0.5.0 unless set), and need [OpenDash](https://github.com/abhijithvijayan/opendash) checked out next to this repository for its build number:

```bash
flutter test tool/screenshots/render_test.dart \
  --dart-define=COMPANION_VERSION=<version> --dart-define=COMPANION_BUILD=<build>
for f in build/screenshots/*.png; do magick "$f" -resize 554x1200 "screenshots/$(basename "$f")"; done
```

## Notices from the catalogue

OpenDash's signed `catalog/catalog.json` can carry `notices` (written and checked in the OpenDash repository). This app shows the ones with `"show": "phone"` or `"show": "both"`; the dashboard shows `"dash"` (the default) and `"both"`.

- A card at the top of the main screen until the rider closes it or uses its button. A `link` button opens its https address in the browser as written; nothing is added to it. A `review` button (with `"ifFlagged": "<flagged id>"`) scrolls to that app in the scooter's list, where Uninstall still asks first.
- At most one notification per notice ever, and one a day across all of them; the others wait as cards. Android's notification prompt is shown once, the first time a notice wants one, and never again after a no.
- Handled (closed, button, notification tapped) is by `id`: a new `issued`, edited text or a new signature never brings it back. A notice is gone everywhere after its `until`.
- `"ifFlagged"`: only while connected to a scooter that has an app matching that `flagged` entry, and handled only while it stays; removed and installed again, it is shown once more.
- A `phone` notice's `minVersion`/`maxVersion` are OpenDash versions, ignored here (they keep it off dashboards too old to read `show`). A `both` notice is judged against the scooter's OpenDash when known, else shown only when it has no OpenDash, generation or MoveOS targeting.
- Connected, the two share handled ids for `both` notices: this app reads OpenDash's `companion/notices-handled.json` and leaves its own in `companion/notices-pending.json`. Only ids.

## Releasing

1. Bring in OpenDash's app list and its format as they are now: `dart run tool/catalog_sync.dart <path-to-opendash>`. The app fetches the newest signed list, but starts from this copy until it has one. Commit what it changes.
2. Set `version:` in `pubspec.yaml`, commit and push to `main`.
3. Tag it: `git tag v0.1.0 && git push origin v0.1.0`, or run the Release workflow by hand on `main`.
4. The [Release workflow](.github/workflows/release.yml) runs the tests, then [`scripts/release.sh`](scripts/release.sh) with the signing key from the `release` environment. Set `USAGE_PING_URL` in that environment to the OpenDash usage worker URL ending in `/v1/ping` to enable the phone-side install-count bridge and theme ratings. The scooter's **Count this install** setting controls only install-count messages. Leave the URL unset to build without either network feature. The script refuses to build when the APK's certificate isn't the `RELEASE_CERT_SHA256` on record. The workflow leaves a **draft** release with the APK and `companion-release.json`.
5. Read the draft, edit its notes, publish. Installed copies see the update only once it is published. A version like `0.2.0-beta.1` is drafted as a pre-release and reaches only people who turned on **Beta updates**; publish it as a pre-release. Build numbers come from the commit count, so a later release, beta or stable, always has a higher one.

The same script builds a release locally, with the key in `android/key.properties`.

## Related Projects

- [**OpenDash**](https://github.com/abhijithvijayan/opendash): the dashboard this app installs
- [**ola-s1-pro-gen1**](https://github.com/abhijithvijayan/ola-s1-pro-gen1): research notes and access tools for the Gen 1 head unit
- [**OlaMate**](https://github.com/abhijithvijayan/olamate): battery health and ride telemetry logger

## Issues

_Looking to contribute? Look for the [Good First Issue](https://github.com/abhijithvijayan/opendash-companion/issues?q=is%3Aissue+is%3Aopen+sort%3Aupdated-desc+label%3A%22good+first+issue%22) label._

### 🐛 Bugs

In the app, **Report a problem** (on the scooter screen) opens a new issue with the versions filled in, on this repository or on [OpenDash](https://github.com/abhijithvijayan/opendash/issues)'s, and **Share logs** gives you a zip to attach. Both are also in **About**, for when the app can't connect at all.

Or file an issue [here](https://github.com/abhijithvijayan/opendash-companion/issues/new) for bugs, missing documentation, or unexpected behavior. Say which phone and Android version you have, the app's version (in About), and which scooter.

[**See Bugs**](https://github.com/abhijithvijayan/opendash-companion/issues?q=is%3Aissue+is%3Aopen+sort%3Aupdated-desc+label%3Abug)

## Disclaimer

OpenDash Companion is provided **as is**, without warranty of any kind, and you use it **entirely at your own risk**.

- It is an independent, free and open-source community project. It is not made, endorsed, sponsored or supported by Ola Electric Mobility Ltd. or any of its affiliates.
- It needs adb access to your scooter's head unit, which the manufacturer does not offer. Getting that access, or installing a third-party dashboard, may void your warranty, and the manufacturer or its service centres may refuse support while it is installed.
- Use it only on a scooter you own, or with the owner's permission, and only while the scooter is parked.
- The authors and contributors are not liable for any damage to your scooter, injury, loss, fine, or any other consequence of using it.

It contains no code, firmware, images or fonts from Ola Electric. The font used is [Archivo](https://fonts.google.com/specimen/Archivo), under the SIL Open Font License. The live view bundles [scrcpy](https://github.com/Genymobile/scrcpy)'s server unchanged, under the Apache License 2.0.

## Trademarks

Ola, Ola Electric, S1 and S1 Pro are trademarks of their respective owners. They are used here only to say which scooters this app works with. That use does not imply any affiliation with or endorsement by them.

Android and Flutter are trademarks of Google LLC.

## License

Copyright © Abhijith Vijayan

OpenDash Companion is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

OpenDash Companion is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the [GNU General Public License](license) for more details.
