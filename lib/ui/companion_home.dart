import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../flows.dart';
import '../state/apps.dart';
import '../state/notices.dart';
import '../state/providers.dart';
import 'apps_screen.dart';
import 'connect_screen.dart';
import 'manual_key_screen.dart';
import 'sealed_screen.dart';
import 'scooter_screen.dart';
import 'themes_screen.dart';

/// The main jobs stay one tap away, including while the scooter is
/// connected. Scooter management takes the place of Connect in the first tab.
class CompanionHome extends ConsumerStatefulWidget {
  const CompanionHome({super.key});

  @override
  ConsumerState<CompanionHome> createState() => _CompanionHomeState();
}

/// The tabs, in order.
const kScooterTab = 0, kAppsTab = 1, kThemesTab = 2;

/// The named routes over the tabs that a first connection leaves in place:
/// the flow that opened them goes on once connected.
const _keptOnConnect = {'theme-connect', 'editor-connect', 'editor-scooter-controls', 'apps-connect'};

class _CompanionHomeState extends ConsumerState<CompanionHome> {
  int _tab = kScooterTab;
  bool _hasConnectedScooter = false;

  Future<void> _connectFromThemes() async {
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'theme-connect'),
        builder: (routeContext) => ConnectScreen(
          onConnected: () =>
              Navigator.of(routeContext).popUntil((route) => route.isFirst),
        ),
      ),
    );
  }

  Future<void> _connectFromEditor() async {
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'editor-connect'),
        builder: (routeContext) => ConnectScreen(
          onConnected: () =>
              Navigator.of(routeContext)
                  .popUntil(
                    (route) =>
                        route.settings.name == 'make-theme' || route.isFirst,
                  ),
        ),
      ),
    );
  }

  Future<void> _manageFromEditor() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'editor-scooter-controls'),
        builder: (_) => const ScooterScreen(asRoute: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connection = ref.watch(connectionProvider);
    ref.listen(connectionProvider, (prev, next) {
      if (next.connected || next.status != null) _hasConnectedScooter = true;
      if (next.host == null && !next.busy) _hasConnectedScooter = false;
      // A status refresh keeps the old status while busy. Only the initial
      // connection from a screen above the tabs should pop that route; a
      // refresh can happen underneath a progress screen or confirmation.
      if (next.connected &&
          !next.busy &&
          next.status != null &&
          prev?.busy == true &&
          prev?.status == null &&
          Navigator.of(context).canPop()) {
        if (_tab == kScooterTab) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        } else {
          Navigator.of(context).popUntil((route) => route.isFirst || _keptOnConnect.contains(route.settings.name));
        }
      }
      if (next.outcome != ConnectOutcome.unauthorized ||
          prev?.outcome == ConnectOutcome.unauthorized ||
          next.provision == null) {
        return;
      }
      final navigator = Navigator.of(context);
      // Replace previous setup attempts. Keep a theme flow's named connection
      // route, with its gallery or editor below it.
      if (_tab == kScooterTab) {
        navigator.popUntil((route) => route.isFirst);
      } else {
        navigator.popUntil((route) => route.isFirst || _keptOnConnect.contains(route.settings.name));
      }
      final host = next.host!;
      navigator.push(MaterialPageRoute<void>(
        builder: (_) => accessFallbackFor(next.provision) == AccessFallback.sealed
            ? SealedScreen(host: host)
            : ManualKeyScreen(host: host),
      ));
    });
    // The scooter screen's Apps card, a notice's Review: the Apps tab, with
    // whatever was above the tabs closed.
    void showApps() {
      Navigator.of(context).popUntil((route) => route.isFirst);
      if (_tab != kAppsTab) setState(() => _tab = kAppsTab);
    }

    ref.listen(appsTabRequestProvider, (_, _) => showApps());
    ref.listen(reviewFocusProvider, (_, next) {
      if (next != null && !next.scrolled) showApps();
    });
    final navigationBar = NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (index) => setState(() => _tab = index),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.cable_rounded),
          selectedIcon: Icon(Icons.electric_scooter_rounded),
          label: 'Scooter',
        ),
        NavigationDestination(
          key: ValueKey('tab-apps'),
          icon: Icon(Icons.apps_outlined),
          selectedIcon: Icon(Icons.apps_rounded),
          label: 'Apps',
        ),
        NavigationDestination(
          key: ValueKey('tab-themes'),
          icon: Icon(Icons.palette_outlined),
          selectedIcon: Icon(Icons.palette_rounded),
          label: 'Themes',
        ),
      ],
    );
    if (_tab == kScooterTab) {
      return _hasConnectedScooter || connection.connected
          ? ScooterScreen(
              bottomNavigationBar: navigationBar,
              onOpenThemes: () => setState(() => _tab = kThemesTab),
            )
          : ConnectScreen(bottomNavigationBar: navigationBar);
    }
    if (_tab == kAppsTab) {
      return AppsScreen(
        bottomNavigationBar: navigationBar,
        onOpenScooter: () => setState(() => _tab = kScooterTab),
      );
    }
    return ThemesScreen(
      onConnect: _connectFromThemes,
      onConnectForEdit: _connectFromEditor,
      onManageForEdit: _manageFromEditor,
      onManageScooter: () => setState(() => _tab = kScooterTab),
      bottomNavigationBar: navigationBar,
    );
  }
}
