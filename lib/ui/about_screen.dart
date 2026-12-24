import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../releases/update_schedule.dart';
import '../report/report.dart' show issuesHome;
import '../scooter/catalog.dart';
import '../scooter/catalog_format.dart';
import '../state/providers.dart';
import 'ack_screen.dart';
import 'update_alerts.dart';
import 'actions.dart' show hostApiProvider;
import 'manual_key_screen.dart' show publicKeyProvider;
import 'report_actions.dart';
import 'widgets.dart';

const kAuthorUrl = 'https://abhijithvijayan.in';

/// 'v0.1.0 · build 42' on a release, 'Development build' otherwise.
String versionLabel({String version = kCompanionVersion, int build = kCompanionBuild}) {
  if (build == 0) return 'Development build';
  return version.isEmpty ? 'Build $build' : 'v$version · build $build';
}

final _importedKeyProvider = FutureProvider.autoDispose<bool>((ref) => ref.watch(hostApiProvider).hasImportedPrivateKey());

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final muted = t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant);

    Widget link(IconData icon, String title, String subtitle, String url, {Key? key}) => ListTile(
      key: key,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
      onTap: () {
        // Found here: the card after an install has no more to say.
        if (key == const ValueKey('about-follow-$kCommunityLink')) ref.read(prefsProvider).setCommunityOpened();
        openUrl(context, ref, url);
      },
    );

    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text('OpenDash Companion', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(versionLabel(), key: const ValueKey('about-version'), style: muted),
          const SizedBox(height: 12),
          Text('Installs, updates and removes OpenDash on an Ola S1 scooter, from your phone.', style: t.textTheme.bodyLarge),
          const SizedBox(height: 20),
          const Notice(
            icon: Icons.shield_outlined,
            title: 'Privacy',
            body:
                "This app talks to your scooter and to GitHub, or to the project's own mirror of GitHub's releases when GitHub doesn't answer. "
                'After installing OpenDash it also sends one anonymous install report: '
                'the same version and scooter model details OpenDash sends itself, with no identifier. '
                'Turn off "Count this install" in OpenDash to stop it. '
                'While it holds a new OpenDash it offers it to scooters on the same Wi-Fi, naming only that build.',
          ),
          const SectionLabel('Notifications'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _NotifyToggle(),
                const Divider(indent: 56),
                const _SendToggle(),
                const Divider(indent: 56),
                const _LinkToggle(),
              ],
            ),
          ),
          const SectionLabel('Project'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                if (CompanionCatalog.current.projectPage case final page?) ...[
                  link(
                    Icons.public_rounded,
                    'Get the apps',
                    page.replaceFirst('https://', ''),
                    page,
                    key: const ValueKey('about-project-page'),
                  ),
                  const Divider(indent: 56),
                  ListTile(
                    key: const ValueKey('about-share-project'),
                    leading: const Icon(Icons.share_outlined),
                    title: const Text('Share OpenDash'),
                    subtitle: const Text('Send the link to a friend'),
                    onTap: () => shareProject(context, ref),
                  ),
                  const Divider(indent: 56),
                ],
                link(
                  Icons.code_rounded,
                  'Source and releases',
                  'github.com/$kCompanionRepo',
                  'https://github.com/$kCompanionRepo',
                  key: const ValueKey('about-repo'),
                ),
                const Divider(indent: 56),
                link(
                  Icons.bug_report_outlined,
                  'Report a problem with this app',
                  'Installing, connecting, updating',
                  issuesHome(kCompanionRepo, CompanionCatalog.current.issuesPage),
                  key: const ValueKey('about-issues-companion'),
                ),
                const Divider(indent: 56),
                ListTile(
                  key: const ValueKey('about-share-logs'),
                  leading: const Icon(Icons.ios_share_rounded),
                  title: const Text('Share logs'),
                  subtitle: const Text("This app's log, and OpenDash's when connected"),
                  onTap: () => shareLogs(context, ref),
                ),
              ],
            ),
          ),
          const SectionLabel('Community'),
          Card(
            key: const ValueKey('about-community'),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, MapEntry(key: name, value: url)) in followLinks(CompanionCatalog.current.links).entries.indexed) ...[
                  if (i > 0) const Divider(indent: 56),
                  // The community first and marked out; the feeds as plain rows.
                  // A Material, so the row's ripple shows over the wash.
                  Material(
                    // A pale wash of the app's green: the row's own text and
                    // icon keep their colours, and stay readable on it.
                    color: name == kCommunityLink ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
                    child: link(
                      followIcon(name),
                      followTitle(name),
                      followSubtitle(name),
                      url,
                      key: ValueKey('about-follow-$name'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SectionLabel('OpenDash'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                link(
                  Icons.speed_rounded,
                  'OpenDash',
                  'The dashboard this app installs',
                  'https://github.com/$kOpenDashRepo',
                  key: const ValueKey('about-opendash'),
                ),
                const Divider(indent: 56),
                link(
                  Icons.bug_report_outlined,
                  'Report a problem with OpenDash',
                  'Something wrong on the dashboard itself',
                  issuesHome(kOpenDashRepo, CompanionCatalog.current.issuesPage),
                  key: const ValueKey('about-issues-opendash'),
                ),
              ],
            ),
          ),
          if (ref.watch(_importedKeyProvider).value == true) ...[
            const SectionLabel('ADB access'),
            Card(
              child: ListTile(
                leading: const Icon(Icons.key_rounded),
                title: const Text('Use this phone’s generated key'),
                subtitle: const Text('Removes the imported ADB key from this phone.'),
                enabled: !ref.watch(connectionProvider).busy && !ref.watch(connectionProvider).connected,
                onTap: () async {
                  try {
                    await ref.read(hostApiProvider).setPrivateKey(null);
                    if (!context.mounted) return;
                    ref.invalidate(_importedKeyProvider);
                    ref.invalidate(publicKeyProvider);
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Using this phone’s generated key again.')));
                  } catch (_) {
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not restore this phone’s generated key.')));
                  }
                },
              ),
            ),
          ],
          const SectionLabel('Credits'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                link(Icons.terminal_rounded, 'Kadb', 'adb in Kotlin, by flyfishxu. Apache 2.0', 'https://github.com/flyfishxu/Kadb'),
                const Divider(indent: 56),
                link(
                  Icons.cast_rounded,
                  'scrcpy',
                  "The live view's screen server, by Genymobile. Apache 2.0",
                  'https://github.com/Genymobile/scrcpy',
                ),
                const Divider(indent: 56),
                link(
                  Icons.text_fields_rounded,
                  'Archivo',
                  'The typeface, by Omnibus-Type. SIL Open Font License',
                  'https://fonts.google.com/specimen/Archivo',
                ),
                const Divider(indent: 56),
                link(Icons.widgets_outlined, 'Flutter', 'The UI toolkit, by Google. BSD 3-Clause', 'https://flutter.dev'),
              ],
            ),
          ),
          const SectionLabel('Legal'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('Acknowledgement'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AckScreen(readOnly: true))),
                ),
                const Divider(indent: 56),
                ListTile(
                  key: const ValueKey('about-licenses'),
                  leading: const Icon(Icons.gavel_rounded),
                  title: const Text('Open source licences'),
                  subtitle: const Text('This app: GNU General Public License v3.0'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'OpenDash Companion',
                    applicationVersion: versionLabel(),
                    applicationLegalese: 'Copyright © Abhijith Vijayan. Free software under the GNU GPL, version 3 or later.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          Text(
            'Copyright © Abhijith Vijayan. Free software under the GNU GPL, version 3 or later, with no warranty. '
            'Not made by or affiliated with Ola Electric.',
            style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Center(
            child: InkWell(
              key: const ValueKey('about-author'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => openUrl(context, ref, kAuthorUrl),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Built by ', style: muted),
                    Text('abhijithvijayan', style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(width: 6),
                    Icon(Icons.favorite_rounded, size: 16, color: cs.error),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The background send (`deliverInBackground`): on by default, and only
/// ever to an OpenDash whose own automatic updates are on.
class _SendToggle extends ConsumerStatefulWidget {
  const _SendToggle();

  @override
  ConsumerState<_SendToggle> createState() => _SendToggleState();
}

class _SendToggleState extends ConsumerState<_SendToggle> {
  late bool _on = ref.read(prefsProvider).sendInBackground;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const ValueKey('about-send-in-background'),
      secondary: const Icon(Icons.system_update_alt_rounded),
      title: const Text('Send updates to my scooter'),
      subtitle: const Text(
          "From the background, when OpenDash's automatic updates are on; you install it on the dashboard"),
      value: _on,
      onChanged: (v) {
        setState(() => _on = v);
        ref.read(prefsProvider).setSendInBackground(v);
      },
    );
  }
}

/// Over-the-air updates: lets the scooter pull OpenDash updates over its own
/// mobile data when it isn't on Wi-Fi. On by default, used only as a fallback
/// to the usual Wi-Fi/hotspot path, and plainly shown here so the rider can
/// turn it off.
class _LinkToggle extends ConsumerStatefulWidget {
  const _LinkToggle();

  @override
  ConsumerState<_LinkToggle> createState() => _LinkToggleState();
}

class _LinkToggleState extends ConsumerState<_LinkToggle> {
  late bool _on = ref.read(prefsProvider).linkForUpdates;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const ValueKey('about-link-for-updates'),
      secondary: const Icon(Icons.cloud_sync_outlined),
      title: const Text('Over-the-air updates'),
      subtitle: const Text(
          "A second route to OpenDash updates where the usual one is blocked. Installs OpenDash Link on the scooter and allows its VPN, which carries only updates. The scooter's own SIM does not carry updates: they still need Wi-Fi, a hotspot or this app"),
      value: _on,
      onChanged: (v) {
        setState(() => _on = v);
        ref.read(prefsProvider).setLinkForUpdates(v);
      },
    );
  }
}

class _NotifyToggle extends ConsumerStatefulWidget {
  @override
  ConsumerState<_NotifyToggle> createState() => _NotifyToggleState();
}

class _NotifyToggleState extends ConsumerState<_NotifyToggle> {
  bool _saving = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(updateAlertsOnProvider));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _set(bool enable) async {
    final prefs = ref.read(prefsProvider);
    setState(() => _saving = true);
    try {
      if (enable) {
        if (!await enableUpdateAlerts(ref) && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Turn on notifications for this app, then come back.')));
        }
      } else {
        await prefs.setNotifyUpdates(false);
        await cancelUpdateCheck();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't change update notifications. Try again.")));
      }
    } finally {
      if (mounted) {
        ref.invalidate(updateAlertsOnProvider);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(updateAlertsOnProvider);
    return SwitchListTile(
      key: const ValueKey('about-notify-updates'),
      secondary: const Icon(Icons.notifications_outlined),
      title: const Text('Notify me about updates'),
      subtitle: const Text("Your scooter can't check by itself, so this phone tells you"),
      value: on.value == true,
      onChanged: _saving || on.isLoading ? null : _set,
    );
  }
}

/// Where the project is found, for About: the list's places, or the build's
/// own two when the list names none. The community (Telegram) only ever
/// comes from the list, and comes first.
Map<String, String> followLinks(Map<String, String> listed) => listed.isEmpty ? kDefaultFollowLinks : listed;

IconData followIcon(String name) => switch (name) {
      'telegram' => Icons.forum_outlined,
      'youtube' => Icons.smart_display_outlined,
      'instagram' => Icons.photo_camera_outlined,
      _ => Icons.link_rounded,
    };

String followTitle(String name) => switch (name) {
      'telegram' => 'Join the community',
      'youtube' => 'YouTube',
      'instagram' => 'Instagram',
      _ => name,
    };

String followSubtitle(String name) => switch (name) {
      'telegram' => 'Telegram: help, themes, beta builds and news',
      'youtube' => 'Ride videos and walkthroughs',
      'instagram' => 'Short clips and what is next',
      _ => '',
    };
