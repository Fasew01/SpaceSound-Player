import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';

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
  static const Duration _tabDuration = Duration(milliseconds: 200);

  late final AnimationController _tabFade = AnimationController(
    vsync: this,
    duration: _tabDuration,
    value: 1,
  );
  late final Animation<double> _tabCurve = CurvedAnimation(
    parent: _tabFade,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _tabSlide = Tween<Offset>(
    begin: const Offset(0, 0.012),
    end: Offset.zero,
  ).animate(_tabCurve);
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    _loadCollapsed();
  }

  Future<void> _loadCollapsed() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _collapsed =
          prefs.getBool('sidebar.collapsed') ??
          prefs.getBool('sidebarCollapsed') ??
          prefs.getBool('sidebar_collapsed') ??
          false;
    });
  }

  Future<void> _setCollapsed(bool value) async {
    setState(() => _collapsed = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('sidebar.collapsed', value);
    await prefs.setBool('sidebarCollapsed', value);
    await prefs.setBool('sidebar_collapsed', value);
  }

  @override
  void dispose() {
    _tabFade.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.navigationShell.currentIndex !=
        oldWidget.navigationShell.currentIndex) {
      // Reset before this frame paints, so the new tab never flashes at 100%.
      _tabFade.forward(from: 0);
    }
  }

  void _select(int index) => widget.navigationShell.goBranch(
    index,
    initialLocation: index == widget.navigationShell.currentIndex,
  );

  Widget _animatedTab(Widget child) {
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _tabCurve,
        child: SlideTransition(position: _tabSlide, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // `displayTrack` stays non-null while the next track resolves, so the
    // mini player never collapses and remounts during a track change.
    final hasTrack = ref.watch(
      playbackProvider.select((state) => state.displayTrack != null),
    );
    final tabs = <_Tab>[
      _Tab(Icons.rocket_launch_outlined, Icons.rocket_launch, l10n.navMySpace),
      _Tab(Icons.search_outlined, Icons.search, l10n.navSearch),
      _Tab(Icons.library_music_outlined, Icons.library_music, l10n.navLibrary),
      _Tab(Icons.settings_outlined, Icons.settings, l10n.navSettings),
    ];
    final miniPlayer = _MiniPlayerSlot(visible: hasTrack);

    final isWide = MediaQuery.sizeOf(context).width >= _railBreakpoint;
    if (isWide) {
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
                      collapsed: _collapsed,
                      onToggle: () => _setCollapsed(!_collapsed),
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

/// Desktop sidebar that can collapse to a narrow icon rail.
class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.tabs,
    required this.selectedIndex,
    required this.onSelect,
    required this.collapsed,
    required this.onToggle,
  });

  final List<_Tab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      width: collapsed ? 78 : 272,
      color: colors.surfaceContainer,
      padding: EdgeInsets.fromLTRB(
        collapsed ? 10 : 18,
        20,
        collapsed ? 10 : 18,
        16,
      ),
      child: ClipRect(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!collapsed)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 24),
                child: Row(
                  children: [
                    Image.asset(
                      'assets/brand/app_icon_transparent.png',
                      width: 34,
                      height: 34,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'SpaceSound',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Image.asset(
                  'assets/brand/app_icon_transparent.png',
                  width: 32,
                  height: 32,
                ),
              ),
            for (var index = 0; index < tabs.length; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Tooltip(
                  message: collapsed ? tabs[index].label : '',
                  child: _SidebarItem(
                    icon: index == selectedIndex
                        ? tabs[index].selectedIcon
                        : tabs[index].icon,
                    label: tabs[index].label,
                    selected: index == selectedIndex,
                    collapsed: collapsed,
                    onTap: () => onSelect(index),
                  ),
                ),
              ),
            const Spacer(),
            Align(
              alignment: collapsed ? Alignment.center : Alignment.centerRight,
              child: IconButton(
                tooltip: collapsed
                    ? AppLocalizations.of(context).sidebarExpand
                    : AppLocalizations.of(context).sidebarCollapse,
                icon: Icon(
                  collapsed ? Icons.chevron_right : Icons.chevron_left,
                ),
                onPressed: onToggle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.collapsed,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool collapsed;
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
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? 8 : 14,
            vertical: 13,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              SizedBox(
                width: 48,
                child: Center(
                  child: Icon(
                    icon,
                    size: 24,
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                ),
              ),
              if (!collapsed)
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? colors.onPrimaryContainer : null,
                    ),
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
