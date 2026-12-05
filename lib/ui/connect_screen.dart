import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../discovery/device.dart';
import '../discovery/mdns.dart';
import '../discovery/scan.dart';
import '../flows.dart';
import '../state/providers.dart';
import 'about_screen.dart';
import 'manual_key_screen.dart';
import 'scooter_screen.dart';
import 'sealed_screen.dart';
import 'update_notices.dart';
import 'widgets.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _address = TextEditingController();
  StreamSubscription<DiscoveredDevice>? _scan;
  StreamSubscription<DiscoveredDevice>? _mdns;
  final _found = <DiscoveredDevice>[];
  bool _scanning = false;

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
    // The only place that moves between Connect, Set up access and the
    // scooter: one owner, so no two screens pop each other's routes.
    ref.listen(connectionProvider, (prev, next) {
      final nav = Navigator.of(context);
      if (next.connected && !(prev?.connected ?? false)) {
        _scan?.cancel();
        _mdns?.cancel();
        setState(() {
          _scanning = false;
          _activeScans = 0;
        });
        nav.popUntil((r) => r.isFirst);
        nav.push(MaterialPageRoute(builder: (_) => const ScooterScreen()));
      } else if (next.outcome == ConnectOutcome.unauthorized &&
          prev?.outcome != ConnectOutcome.unauthorized &&
          // A normal refused connection has a provisioning result, including
          // Reconnect from the scooter screen. A key trial skips provisioning
          // and reports the refusal in the form that started it.
          next.provision != null) {
        nav.popUntil((r) => r.isFirst);
        final host = next.host!;
        nav.push(MaterialPageRoute(
          builder: (_) => accessFallbackFor(next.provision) == AccessFallback.sealed
              ? SealedScreen(host: host)
              : ManualKeyScreen(host: host),
        ));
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
      appBar: AppBar(
        title: const Text('OpenDash Companion'),
        actions: [
          IconButton(
            tooltip: 'About',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AboutScreen())),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(openDashReleaseProvider);
          ref.invalidate(companionReleaseProvider);
          await ref.read(openDashReleaseProvider.future);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text('Connect to your scooter', style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4)),
            const SizedBox(height: 6),
            Text("Put the phone on the same Wi-Fi as the scooter, or on the scooter's hotspot, or share the phone's hotspot with it.",
                style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.4)),
            const SizedBox(height: 20),
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.go,
              onSubmitted: _connect,
              decoration: const InputDecoration(hintText: 'Scooter address, e.g. 192.168.1.42', prefixIcon: Icon(Icons.lan_outlined)),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: conn.busy ? null : () => _connect(_address.text, manual: true),
              child: conn.busy
                  ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: cs.onSurfaceVariant)),
                      const SizedBox(width: 12),
                      Flexible(child: Text(conn.note ?? 'Connecting to ${conn.host}…')),
                    ])
                  : const Text('Connect'),
            ),
            if (failed) ...[
              const SizedBox(height: 12),
              Notice(
                icon: Icons.wifi_off_rounded,
                color: cs.error,
                title: "Couldn't reach ${conn.host}",
                body: conn.error ?? 'Check the address, and that the phone and the scooter are on the same network.',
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
            SectionLabel(
              'Nearby',
              trailing: TextButton.icon(
                onPressed: conn.busy ? null : _toggleScan,
                icon: _scanning
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.radar_rounded, size: 20),
                label: Text(_scanning ? 'Stop' : 'Scan'),
              ),
            ),
            if (devices.isEmpty && _scannedEmpty && !_scanning)
              Notice(
                key: const ValueKey('scan-empty'),
                icon: Icons.search_off_rounded,
                color: cs.tertiary,
                title: 'No scooter found',
                body: "Check that the phone is on the scooter's hotspot or the same Wi-Fi. "
                    'If Android says this Wi-Fi has no internet, choose to stay connected, or turn off mobile data for a moment, then scan again. '
                    "You can also type the scooter's address above.",
                actions: [
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: conn.busy ? null : _toggleScan,
                    child: const Text('Scan again'),
                  ),
                ],
              )
            else if (devices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  _scanning ? 'Looking for devices with adb open…' : 'Scan looks for devices on your networks that accept adb.',
                  style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (final (i, d) in devices.indexed) ...[
                    if (i > 0) const Divider(indent: 56),
                    ListTile(
                      leading: Icon(d.diagnostics ? Icons.electric_scooter_rounded : Icons.devices_other_rounded,
                          color: d.diagnostics ? cs.primary : cs.onSurfaceVariant),
                      title: Text(d.preferred.host),
                      subtitle: Text(d.diagnostics ? 'Ola head unit' : 'adb device'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: conn.busy ? null : () => _connect(d.preferred.host, mac: d.mac),
                    ),
                  ],
                ]),
              ),
            // Before connecting, so the first install already comes from the
            // chosen channel. Optional updates stay below the connection controls.
            const SizedBox(height: 20),
            const BetaUpdatesTile(handsOver: false),
            if (known != null) OpenDashUpdateNotice(installedBuild: known),
            const CompanionUpdateNotice(),
          ],
        ),
      ),
    );
  }
}
