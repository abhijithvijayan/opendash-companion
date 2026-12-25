import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../discovery/device.dart';
import '../discovery/mdns.dart';
import '../discovery/scan.dart';
import '../scooter/catalog.dart';
import '../state/providers.dart';
import 'about_screen.dart';
import 'report_actions.dart' show shareLogs, shareProject;
import 'notice_cards.dart';
import 'scooter_screen.dart' show BetaUpdatesTile;
import 'tab_header.dart';
import 'update_notices.dart';
import 'widgets.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key, this.onConnected, this.bottomNavigationBar});

  /// Used when this screen was opened from a theme edit. The edit stays
  /// underneath the connection flow and can be sent as soon as we return.
  final VoidCallback? onConnected;

  final Widget? bottomNavigationBar;

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _address = TextEditingController();
  StreamSubscription<DiscoveredDevice>? _scan;
  StreamSubscription<DiscoveredDevice>? _mdns;
  final _found = <DiscoveredDevice>[];
  bool _scanning = false;
  bool _reportedConnection = false;

  /// The last scan ended with nothing found: say what to check.
  bool _scannedEmpty = false;
  int _activeScans = 0;

  @override
  void dispose() {
    _scan?.cancel();
    _mdns?.cancel();
    _address.dispose();
    super.dispose();
  }

  void _connect(String host, {String? mac, bool manual = false}) {
    if (host.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    _address.text = host;
    ref.read(connectionProvider.notifier).connect(host, mac: mac, manual: manual);
  }

  void _toggleScan() {
    if (_scanning) {
      _scan?.cancel();
      _mdns?.cancel();
      setState(() {
        _scanning = false;
        _activeScans = 0;
      });
      return;
    }
    setState(() {
      _found.clear();
      _scanning = true;
      _scannedEmpty = false;
      _activeScans = 2;
    });
    final log = ref.read(appLogProvider);
    var mdnsFound = 0;
    void onDone() {
      if (--_activeScans <= 0 && mounted) {
        setState(() {
          _scanning = false;
          _scannedEmpty = _found.isEmpty;
        });
      }
    }

    // mDNS is the reliable primary; the ping6/subnet sweep is the fallback.
    // Results merge by device identity in [groupDevices].
    _mdns = mdnsScan().listen((d) {
      mdnsFound++;
      setState(() => _found.add(d));
    }, onDone: () {
      log.add('scan mdns: $mdnsFound found');
      onDone();
    });
    final recent = [
      for (final r in ref.read(recentsProvider)) ...[r.host, ...r.addresses],
    ];
    _scan = scan(first: recent, onReport: (r) => log.add('scan $r'))
        .map(deviceFromHost)
        .listen((d) => setState(() => _found.add(d)), onDone: onDone);
  }

  @override
  Widget build(BuildContext context) {
    // Successful connection is reflected by the main tabs. When opened over
    // a wallpaper edit, return there once the scooter status has loaded.
    ref.listen(connectionProvider, (prev, next) {
      if (next.connected && !(prev?.connected ?? false)) {
        _scan?.cancel();
        _mdns?.cancel();
      }
      if (next.connected && !next.busy && next.status != null && widget.onConnected != null && !_reportedConnection) {
        _reportedConnection = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onConnected!.call();
        });
      }
    });
    final conn = ref.watch(connectionProvider);
    // One scooter answers on several addresses (its IPv4 and its IPv6
    // link-local); group them into a single row by device identity.
    final devices = groupDevices(_found);
    final recents = ref.watch(recentsProvider);
    final known = ref.watch(knownBuildProvider);
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final failed = conn.outcome == ConnectOutcome.unreachable && !conn.busy;
    final notReady = conn.outcome == ConnectOutcome.busy && !conn.busy;

    return Scaffold(
      // Opened from another tab to connect, it has a way back instead of the
      // chip: it is the connection.
      appBar: TabHeader(
        title: 'Scooter',
        chip: widget.bottomNavigationBar == null ? null : const ConnectionChip(),
        actions: [
          if (CompanionCatalog.current.projectPage != null)
            IconButton(
              key: const ValueKey('connect-share-project'),
              tooltip: 'Share OpenDash',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => shareProject(context, ref),
            ),
          IconButton(
            tooltip: 'About',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AboutScreen())),
          ),
        ],
      ),
      bottomNavigationBar: widget.bottomNavigationBar,
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(openDashReleaseProvider);
          ref.invalidate(companionReleaseProvider);
          await ref.read(openDashReleaseProvider.future);
        },
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            widget.bottomNavigationBar == null ? 32 : 112,
          ),
          children: [
            const NoticeCards(),
            Text('Connect to your scooter', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4)),
            const SizedBox(height: 6),
            Text("Put this phone on the scooter's hotspot or the same Wi-Fi, then tap Find my scooter.",
                style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.4)),
            const SizedBox(height: 16),
            // Scanning first: most riders don't know the scooter's address,
            // and shouldn't have to. Typing one stays, further down.
            // At least 56 high, taller when large text wraps its label.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: _scanning
                  ? FilledButton.tonalIcon(
                      key: const ValueKey('scan'),
                      onPressed: _toggleScan,
                      icon: const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                      label: const Text('Looking for your scooter… Stop'),
                    )
                  : FilledButton.icon(
                      key: const ValueKey('scan'),
                      onPressed: conn.busy ? null : _toggleScan,
                      icon: const Icon(Icons.radar_rounded),
                      label: Text(_found.isEmpty && !_scannedEmpty ? 'Find my scooter' : 'Look again'),
                    ),
            ),
            if (conn.busy) ...[
              const SizedBox(height: 14),
              Row(children: [
                SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: cs.primary)),
                const SizedBox(width: 12),
                Expanded(child: Text(conn.note ?? 'Connecting to ${conn.host}…', style: t.textTheme.bodyMedium)),
              ]),
            ],
            if (failed) ...[
              const SizedBox(height: 12),
              Notice(
                icon: Icons.wifi_off_rounded,
                color: cs.error,
                title: "Couldn't reach ${conn.host}",
                body: '${conn.error ?? 'Check the address, and that the phone and the scooter are on the same network.'}'
                    '${conn.error == null ? '' : ' Check that the phone and the scooter are on the same Wi-Fi or hotspot.'}',
                actions: [
                  FilledButton(
                    key: const ValueKey('connect-retry'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: () => _connect(conn.host!),
                    child: const Text('Try again'),
                  ),
                  TextButton(
                    key: const ValueKey('connect-share-logs'),
                    onPressed: () => shareLogs(context, ref),
                    child: const Text('Share logs'),
                  ),
                ],
              ),
            ],
            if (notReady) ...[
              const SizedBox(height: 12),
              Notice(
                icon: Icons.hourglass_top_rounded,
                color: cs.tertiary,
                title: "${conn.host} isn't ready yet",
                body: conn.error,
                actions: [
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: () => _connect(conn.host!),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ],
            if (devices.isNotEmpty) ...[
              const SectionLabel('Found'),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (final (i, d) in devices.indexed) ...[
                    if (i > 0) const Divider(indent: 56),
                    ListTile(
                      leading: Icon(d.diagnostics ? Icons.electric_scooter_rounded : Icons.devices_other_rounded,
                          color: d.diagnostics ? cs.primary : cs.onSurfaceVariant),
                      title: Text(d.diagnostics ? 'Ola scooter' : 'Other device'),
                      subtitle: Text(d.preferred.host),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: conn.busy ? null : () => _connect(d.preferred.host, mac: d.mac),
                    ),
                  ],
                ]),
              ),
            ] else if (_scannedEmpty && !_scanning) ...[
              const SizedBox(height: 12),
              Notice(
                key: const ValueKey('scan-empty'),
                icon: Icons.search_off_rounded,
                color: cs.tertiary,
                title: 'No scooter found',
                body: "Check that the phone is on the scooter's hotspot or the same Wi-Fi. "
                    'If Android says this Wi-Fi has no internet, choose to stay connected, or turn off mobile data for a moment, then look again. '
                    "You can also type the scooter's address below, or its MAC address from your hotspot's list of connected devices.",
                actions: [
                  TextButton(
                    onPressed: () => showHowToConnect(context),
                    child: const Text('How do I connect?'),
                  ),
                  TextButton(
                    key: const ValueKey('scan-share-logs'),
                    onPressed: () => shareLogs(context, ref),
                    child: const Text('Share logs'),
                  ),
                ],
              ),
            ] else if (!_scanning) ...[
              Center(
                child: TextButton.icon(
                  key: const ValueKey('how-to-connect'),
                  onPressed: () => showHowToConnect(context),
                  icon: const Icon(Icons.help_outline_rounded, size: 18),
                  label: const Text('How do I connect?'),
                ),
              ),
            ],
            if (recents.isNotEmpty) ...[
              const SectionLabel('Recent'),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (final (i, r) in recents.indexed) ...[
                    if (i > 0) const Divider(indent: 56),
                    ListTile(
                      leading: Icon(Icons.history_rounded, color: cs.onSurfaceVariant),
                      title: Text(r.host),
                      subtitle: Text(switch (r.build) { null => 'Not connected yet', 0 => 'No OpenDash', final b => 'OpenDash build $b' }),
                      trailing: IconButton(
                        tooltip: 'Forget',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => ref.read(recentsProvider.notifier).forget(r.host),
                      ),
                      onTap: conn.busy ? null : () => _connect(r.host, mac: r.mac),
                    ),
                  ],
                ]),
              ),
            ],
            const SectionLabel('Or type its IP or MAC address'),
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.go,
              onSubmitted: _connect,
              decoration: const InputDecoration(hintText: 'e.g. 192.168.1.42, or a MAC address', prefixIcon: Icon(Icons.lan_outlined)),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: conn.busy ? null : () => _connect(_address.text, manual: true),
              child: const Text('Connect'),
            ),
            // Before connecting, so the first install already comes from the
            // chosen channel. Optional updates stay below the connection controls.
            const SizedBox(height: 20),
            const BetaUpdatesTile(handsOver: false),
            if (known != null) OpenDashUpdateNotice(installedBuild: known),
            const CompanionUpdateNotice(),
            // Riders who can't connect are the ones who need to send a log,
            // and About is not where they look.
            const SizedBox(height: 16),
            Center(
              child: TextButton.icon(
                key: const ValueKey('home-share-logs'),
                onPressed: () => shareLogs(context, ref),
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: const Text('Having trouble? Share logs'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The steps for a rider who has never put a phone on the scooter's network.
Future<void> showHowToConnect(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _HowToConnect(),
    );

class _HowToConnect extends StatelessWidget {
  const _HowToConnect();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodyLarge?.copyWith(color: t.colorScheme.onSurfaceVariant, height: 1.4);
    const steps = [
      'Park the scooter and switch it on.',
      "Put the phone on the scooter's network: join the scooter's hotspot from the phone's Wi-Fi settings, "
          "or turn on the phone's hotspot and join it from the scooter, or use a Wi-Fi both are on.",
      'If Android says the Wi-Fi has no internet, choose to stay connected.',
      'Come back here and tap Find my scooter, then tap your scooter.',
      'The first time, the app sets up its access to the scooter by itself. OpenDash goes on only when you tap Install.',
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('How do I connect?', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 28, child: Text('${i + 1}.', style: muted?.copyWith(fontWeight: FontWeight.w700))),
                Expanded(child: Text(step, style: muted)),
              ]),
            ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Got it')),
          ),
        ]),
      ),
    );
  }
}
