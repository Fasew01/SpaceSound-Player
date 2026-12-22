import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/cache/cover_cache.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Settings tab. Only the real controls are shown; the rest arrives later.
class SettingsScreen extends ConsumerWidget {
  /// Creates the settings tab.
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return ScreenBody(
      title: l10n.navSettings,
      showBackButton: false,
      // Full-width scrolling list with a centered content column.
      child: ListView(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.settingsAppearance,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.contrast),
                    title: Text(l10n.settingsOled),
                    subtitle: Text(l10n.settingsOledSubtitle),
                    value: settings.oled,
                    onChanged: notifier.setOled,
                  ),
                  if (ref.watch(isMobileDeviceProvider))
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.data_saver_on_outlined),
                      title: Text(l10n.settingsMobileDataSaver),
                      subtitle: Text(l10n.settingsMobileDataSaverSubtitle),
                      value: settings.mobileDataSaver,
                      onChanged: notifier.setMobileDataSaver,
                    )
                  else
                    SwitchListTile(
                      key: const ValueKey('settings_minimize_to_tray'),
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.minimize_outlined),
                      title: Text(l10n.settingsMinimizeToTray),
                      subtitle: Text(l10n.settingsMinimizeToTraySubtitle),
                      value: settings.minimizeToTrayOnClose,
                      onChanged: notifier.setMinimizeToTrayOnClose,
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.translate),
                    title: Text(l10n.settingsLanguage),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _SettingsSegments(
                        child: SegmentedButton<AppLanguage>(
                          showSelectedIcon: false,
                          style: _segmentStyle,
                          segments: [
                            ButtonSegment(
                              value: AppLanguage.system,
                              label: _SegmentLabel(l10n.languageSystem),
                            ),
                            ButtonSegment(
                              value: AppLanguage.ru,
                              label: _SegmentLabel(l10n.languageRu),
                            ),
                            ButtonSegment(
                              value: AppLanguage.en,
                              label: _SegmentLabel(l10n.languageEn),
                            ),
                          ],
                          selected: {settings.language},
                          onSelectionChanged: (value) =>
                              notifier.setLanguage(value.first),
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.zoom_in_rounded),
                    title: Text(l10n.settingsUiScale),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _SettingsSegments(
                        child: SegmentedButton<AppUiScale>(
                          key: const ValueKey('settings_ui_scale'),
                          showSelectedIcon: false,
                          style: _segmentStyle,
                          segments: [
                            ButtonSegment(
                              value: AppUiScale.auto,
                              label: _SegmentLabel(l10n.uiScaleAuto),
                            ),
                            ButtonSegment(
                              value: AppUiScale.percent100,
                              label: _SegmentLabel(l10n.uiScale100),
                            ),
                            ButtonSegment(
                              value: AppUiScale.percent115,
                              label: _SegmentLabel(l10n.uiScale115),
                            ),
                            ButtonSegment(
                              value: AppUiScale.percent130,
                              label: _SegmentLabel(l10n.uiScale130),
                            ),
                          ],
                          selected: {settings.uiScale},
                          onSelectionChanged: (value) =>
                              notifier.setUiScale(value.first),
                        ),
                      ),
                    ),
                  ),
                  const Divider(),
                  Text(
                    l10n.settingsPreferences,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  const _PreferencesSection(),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.hub_outlined),
                    title: Text(l10n.settingsSource),
                    subtitle: Text(l10n.settingsSourceSoon),
                    trailing: Text(l10n.settingsSourceAuto),
                  ),
                  const Divider(),
                  Text(
                    l10n.settingsCovers,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.photo_library_outlined),
                    title: Text(l10n.settingsCoverCache),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _SettingsSegments(
                        child: SegmentedButton<int>(
                          showSelectedIcon: false,
                          style: _segmentStyle,
                          segments: [
                            ButtonSegment(
                              value: 50,
                              label: _SegmentLabel(
                                '50 ${l10n.settingsMegabytesShort}',
                              ),
                            ),
                            ButtonSegment(
                              value: 100,
                              label: _SegmentLabel(
                                '100 ${l10n.settingsMegabytesShort}',
                              ),
                            ),
                            ButtonSegment(
                              value: 200,
                              label: _SegmentLabel(
                                '200 ${l10n.settingsMegabytesShort}',
                              ),
                            ),
                            ButtonSegment(
                              value: 500,
                              label: _SegmentLabel(
                                '500 ${l10n.settingsMegabytesShort}',
                              ),
                            ),
                          ],
                          selected: {settings.coverCacheLimitMb},
                          onSelectionChanged: (value) =>
                              notifier.setCoverCacheLimit(value.first),
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.delete_sweep_outlined),
                    title: Text(l10n.settingsClearCoverCache),
                    onTap: () async {
                      await CoverCache.cleanup(0);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(l10n.settingsCoverCacheCleared),
                          ),
                        );
                      }
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.import_export),
                    title: Text(l10n.backupTitle),
                    onTap: () => context.push('/backup'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.interests_outlined),
                    title: Text(l10n.settingsFavoriteArtists),
                    onTap: () {
                      ref
                          .read(settingsProvider.notifier)
                          .setOnboardingDone(false);
                      context.push('/onboarding');
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.monitor_heart_outlined),
                    title: Text(l10n.settingsDiagnostics),
                    subtitle: Text(l10n.settingsDiagnosticsSoon),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/settings/diagnostics'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Horizontal wrapper for segmented controls: never wraps or clips labels on
/// narrow phones; the row can scroll sideways if a system font is huge.
class _SettingsSegments extends StatelessWidget {
  const _SettingsSegments({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: child,
      ),
    );
  }
}

const ButtonStyle _segmentStyle = ButtonStyle(
  visualDensity: VisualDensity(horizontal: -2, vertical: -2),
  padding: WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  ),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// Single-line label for a settings segment: no wrapping, no ellipsis.
class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.visible,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );
  }
}

/// Compact preferences block: liked artists and disliked tracks / artists.
class _PreferencesSection extends ConsumerStatefulWidget {
  const _PreferencesSection();

  @override
  ConsumerState<_PreferencesSection> createState() =>
      _PreferencesSectionState();
}

class _PreferencesSectionState extends ConsumerState<_PreferencesSection> {
  bool _showLikes = true;

  Future<void> _removeLikedArtist(LikedArtist row) async {
    await ref.read(likedArtistsRepositoryProvider).remove(row.name);
    ref.invalidate(likedArtistsProvider);
    try {
      await ref
          .read(mySpaceProvider.notifier)
          .handleArtistLike(row.name, liked: false);
    } catch (_) {
      // Recommendations may be unavailable in isolated tests.
    }
  }

  Future<void> _removeDislikedTrack(Dislike row) async {
    final track = SourceTrack(
      source: row.source,
      id: row.sourceId,
      title: row.title,
      artist: row.artist,
      artworkUrl: row.artworkUrl,
    );
    await ref.read(dislikesRepositoryProvider).remove(track);
    ref.invalidate(dislikesProvider);
    try {
      await ref.read(mySpaceProvider.notifier).handleDislikeRemoved(track);
    } catch (_) {
      // Recommendations may be unavailable in isolated tests.
    }
  }

  Future<void> _removeDislikedArtist(DislikedArtist row) async {
    await ref.read(dislikedArtistsRepositoryProvider).remove(row.name);
    ref.invalidate(dislikedArtistsProvider);
    try {
      await ref
          .read(mySpaceProvider.notifier)
          .handleArtistDislike(row.name, disliked: false);
    } catch (_) {
      // Recommendations may be unavailable in isolated tests.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final liked =
        ref.watch(likedArtistsProvider).value ?? const <LikedArtist>[];
    final dislikes = ref.watch(dislikesProvider).value ?? const <Dislike>[];
    final dislikedArtists =
        ref.watch(dislikedArtistsProvider).value ?? const <DislikedArtist>[];
    final dislikeCount = dislikes.length + dislikedArtists.length;
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: true,
                  label: Text('${l10n.settingsLikedArtists} (${liked.length})'),
                ),
                ButtonSegment(
                  value: false,
                  label: Text('${l10n.settingsDislikes} ($dislikeCount)'),
                ),
              ],
              selected: {_showLikes},
              onSelectionChanged: (value) =>
                  setState(() => _showLikes = value.first),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 230,
              child: _showLikes
                  ? _buildLiked(liked, l10n, colors)
                  : _buildDisliked(dislikes, dislikedArtists, l10n, colors),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiked(
    List<LikedArtist> liked,
    AppLocalizations l10n,
    ColorScheme colors,
  ) {
    if (liked.isEmpty) {
      return Center(
        child: Text(
          l10n.settingsNoLikedArtists,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: liked.length,
      itemBuilder: (context, index) {
        final row = liked[index];
        return ListTile(
          key: ValueKey('liked_artist_${row.key}'),
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(Icons.favorite_rounded, size: 18, color: colors.error),
          title: Text(row.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: IconButton(
            tooltip: l10n.settingsRemove,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () => _removeLikedArtist(row),
          ),
          onTap: () => context.push('/artist/${Uri.encodeComponent(row.name)}'),
        );
      },
    );
  }

  Widget _buildDisliked(
    List<Dislike> dislikes,
    List<DislikedArtist> dislikedArtists,
    AppLocalizations l10n,
    ColorScheme colors,
  ) {
    if (dislikes.isEmpty && dislikedArtists.isEmpty) {
      return Center(
        child: Text(
          l10n.settingsNoDislikes,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
      );
    }
    final headerStyle = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w700);
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (dislikes.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
            child: Text(l10n.settingsDislikedTracks, style: headerStyle),
          ),
          for (final row in dislikes)
            ListTile(
              key: ValueKey('disliked_track_${row.source}_${row.sourceId}'),
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Icon(
                Icons.thumb_down_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
              title: Text(
                row.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                row.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: l10n.settingsRemove,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => _removeDislikedTrack(row),
              ),
            ),
        ],
        if (dislikedArtists.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: Text(l10n.settingsDislikedArtists, style: headerStyle),
          ),
          for (final row in dislikedArtists)
            ListTile(
              key: ValueKey('disliked_artist_${row.key}'),
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Icon(
                Icons.person_off_outlined,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
              title: Text(
                row.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: l10n.settingsRemove,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => _removeDislikedArtist(row),
              ),
              onTap: () =>
                  context.push('/artist/${Uri.encodeComponent(row.name)}'),
            ),
        ],
      ],
    );
  }
}
