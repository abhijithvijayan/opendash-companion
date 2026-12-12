import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../flows.dart';
import '../state/providers.dart';
import 'connect_screen.dart';
import 'manual_key_screen.dart';
import 'sealed_screen.dart';
import 'scooter_screen.dart';
import 'themes_screen.dart';

/// The two main jobs stay one tap away, including while the scooter is
/// connected. Scooter management takes the place of Connect in the first tab.
class CompanionHome extends ConsumerStatefulWidget {
  const CompanionHome({super.key});

  @override
  ConsumerState<CompanionHome> createState() => _CompanionHomeState();
}

class _CompanionHomeState extends ConsumerState<CompanionHome> {
  int _tab = 0;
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
        if (_tab == 0) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        } else {
          Navigator.of(context).popUntil((route) =>
              route.isFirst ||
              route.settings.name == 'theme-connect' ||
              route.settings.name == 'editor-connect' ||
              route.settings.name == 'editor-scooter-controls');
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
      if (_tab == 0) {
        navigator.popUntil((route) => route.isFirst);
      } else {
        navigator.popUntil((route) =>
            route.isFirst ||
            route.settings.name == 'theme-connect' ||
            route.settings.name == 'editor-connect' ||
            route.settings.name == 'editor-scooter-controls');
      }
      final host = next.host!;
      navigator.push(MaterialPageRoute<void>(
        builder: (_) => accessFallbackFor(next.provision) == AccessFallback.sealed
            ? SealedScreen(host: host)
            : ManualKeyScreen(host: host),
      ));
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
          key: ValueKey('tab-themes'),
          icon: Icon(Icons.palette_outlined),
          selectedIcon: Icon(Icons.palette_rounded),
          label: 'Themes',
        ),
      ],
    );
    if (_tab == 0) {
      return _hasConnectedScooter || connection.connected
          ? ScooterScreen(
              bottomNavigationBar: navigationBar,
              onOpenThemes: () => setState(() => _tab = 1),
            )
          : ConnectScreen(bottomNavigationBar: navigationBar);
    }
    return ThemesScreen(
      onConnect: _connectFromThemes,
      onConnectForEdit: _connectFromEditor,
      onManageForEdit: _manageFromEditor,
      onManageScooter: () => setState(() => _tab = 0),
      bottomNavigationBar: navigationBar,
    );
  }
}
