import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';

/// Width from which the bottom bar becomes a left rail (section 8.2).
const double _railBreakpoint = 900;

/// Shell around the four main tabs: bottom bar on phones, rail on Windows.
class AppShell extends ConsumerStatefulWidget {
  /// Creates the shell for the router branch stack.
  const AppShell({super.key, required this.navigationShell});

  /// Router branch container that keeps tab state alive.
  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _tabFade = AnimationController(
    vsync: this,
    duration: Motion.base,
    value: 1,
  );
  late final Animation<double> _tabCurve = CurvedAnimation(
    parent: _tabFade,
    curve: Motion.settle,
  );
  int _lastIndex = 0;

  @override
  void dispose() {
    _tabFade.dispose();
    super.dispose();
  }

  /// Fades and lifts the new tab in; the branch state stays alive.
  void _syncTabAnimation(int index) {
    if (index == _lastIndex) return;
    _lastIndex = index;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tabFade.forward(from: 0.35);
    });
  }

  void _select(int index) => widget.navigationShell.goBranch(
    index,
    initialLocation: index == widget.navigationShell.currentIndex,
  );

  Widget _animatedTab(Widget child) {
    return FadeTransition(
      opacity: _tabCurve,
      child: AnimatedBuilder(
        animation: _tabCurve,
        builder: (context, inner) => Transform.scale(
          scale: 0.985 + 0.015 * _tabCurve.value,
          child: inner,
        ),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hasTrack = ref.watch(
      playbackProvider.select((state) => state.current != null),
    );
    _syncTabAnimation(widget.navigationShell.currentIndex);
    final tabs = <_Tab>[
      _Tab(Icons.rocket_launch_outlined, Icons.rocket_launch, l10n.navMySpace),
      _Tab(Icons.search_outlined, Icons.search, l10n.navSearch),
      _Tab(Icons.library_music_outlined, Icons.library_music, l10n.navLibrary),
      _Tab(Icons.settings_outlined, Icons.settings, l10n.navSettings),
    ];
    final miniPlayer = AnimatedSlide(
      offset: hasTrack ? Offset.zero : const Offset(0, 1),
      duration: Motion.slow,
      curve: Motion.spring,
      child: AnimatedOpacity(
        opacity: hasTrack ? 1.0 : 0.0,
        duration: Motion.base,
        curve: Motion.settle,
        child: const MiniPlayer(),
      ),
    );

    if (MediaQuery.sizeOf(context).width >= _railBreakpoint) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: widget.navigationShell.currentIndex,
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
                    Expanded(child: _animatedTab(widget.navigationShell)),
                  ],
                ),
              ),
              miniPlayer,
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: _animatedTab(widget.navigationShell),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            miniPlayer,
            NavigationBar(
              selectedIndex: widget.navigationShell.currentIndex,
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
