import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';

/// Width from which the bottom bar becomes a left rail (section 8.2).
const double _railBreakpoint = 900;

/// Shell around the four main tabs: bottom bar on phones, rail on Windows.
class AppShell extends StatelessWidget {
  /// Creates the shell for the router branch stack.
  const AppShell({super.key, required this.navigationShell});

  /// Router branch container that keeps tab state alive.
  final StatefulNavigationShell navigationShell;

  void _select(int index) => navigationShell.goBranch(
    index,
    initialLocation: index == navigationShell.currentIndex,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tabs = <_Tab>[
      _Tab(Icons.rocket_launch_outlined, Icons.rocket_launch, l10n.navMySpace),
      _Tab(Icons.search_outlined, Icons.search, l10n.navSearch),
      _Tab(Icons.library_music_outlined, Icons.library_music, l10n.navLibrary),
      _Tab(Icons.settings_outlined, Icons.settings, l10n.navSettings),
    ];

    if (MediaQuery.sizeOf(context).width >= _railBreakpoint) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: navigationShell.currentIndex,
                      onDestinationSelected: _select,
                      destinations: [
                        for (final tab in tabs)
                          NavigationRailDestination(
                            icon: Icon(tab.icon),
                            selectedIcon: Icon(tab.selectedIcon),
                            label: Text(tab.label),
                          ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: navigationShell),
                  ],
                ),
              ),
              const MiniPlayer(),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MiniPlayer(),
            NavigationBar(
              selectedIndex: navigationShell.currentIndex,
              onDestinationSelected: _select,
              destinations: [
                for (final tab in tabs)
                  NavigationDestination(
                    icon: Icon(tab.icon),
                    selectedIcon: Icon(tab.selectedIcon),
                    label: tab.label,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _Tab {
  const _Tab(this.icon, this.selectedIcon, this.label);

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}
