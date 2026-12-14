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
    final miniPlayer = _MiniPlayerSlot(visible: hasTrack);

    if (MediaQuery.sizeOf(context).width >= _railBreakpoint) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _DesktopSidebar(
                      tabs: tabs,
                      selectedIndex: widget.navigationShell.currentIndex,
                      onSelect: _select,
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

/// Grows, fades and slides the mini player, so the page never jumps.
class _MiniPlayerSlot extends StatefulWidget {
  const _MiniPlayerSlot({required this.visible});

  final bool visible;

  @override
  State<_MiniPlayerSlot> createState() => _MiniPlayerSlotState();
}

class _MiniPlayerSlotState extends State<_MiniPlayerSlot>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 420);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
    value: widget.visible ? 1 : 0,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(covariant _MiniPlayerSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: _duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: SizeTransition(
        sizeFactor: _curved,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(
          opacity: _curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.4),
              end: Offset.zero,
            ).animate(_curved),
            child: const MiniPlayer(),
          ),
        ),
      ),
    );
  }
}

/// Wide, labelled desktop sidebar in the style of a music service.
class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.tabs,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<_Tab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 220,
      color: colors.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
            child: Row(
              children: [
                Icon(Icons.public, color: colors.primary, size: 28),
                const SizedBox(width: 10),
                Text(
                  'SpaceSound',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          for (var index = 0; index < tabs.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SidebarItem(
                icon: index == selectedIndex
                    ? tabs[index].selectedIcon
                    : tabs[index].icon,
                label: tabs[index].label,
                selected: index == selectedIndex,
                onTap: () => onSelect(index),
              ),
            ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colors.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(
                icon,
                size: 28,
                color: selected ? colors.onPrimaryContainer : colors.onSurface,
              ),
              const SizedBox(width: 14),
              Text(
                label,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 17,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.onPrimaryContainer : null,
                ),
              ),
            ],
          ),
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
