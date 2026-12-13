import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Start tab: endless recommendation queue with a mood switch (spec 8.3).
class MySpaceScreen extends ConsumerStatefulWidget {
  /// Creates the My Space tab.
  const MySpaceScreen({super.key});

  @override
  ConsumerState<MySpaceScreen> createState() => _MySpaceScreenState();
}

class _MySpaceScreenState extends ConsumerState<MySpaceScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(_loadFirstPage);
  }

  void _loadFirstPage() {
    final state = ref.read(mySpaceProvider);
    if (state.tracks.isEmpty && !state.loading) {
      ref.read(mySpaceProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(mySpaceProvider);
    final notifier = ref.read(mySpaceProvider.notifier);

    return ScreenBody(
      title: l10n.navMySpace,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<Mood>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: Mood.calm, label: Text(l10n.moodCalm)),
                ButtonSegment(value: Mood.energy, label: Text(l10n.moodEnergy)),
                ButtonSegment(value: Mood.focus, label: Text(l10n.moodFocus)),
                ButtonSegment(value: Mood.night, label: Text(l10n.moodNight)),
              ],
              selected: {state.mood},
              onSelectionChanged: (value) => notifier.setMood(value.first),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.metrics.extentAfter < 400) {
                  notifier.loadMore();
                }
                return false;
              },
              child: _Feed(state: state, notifier: notifier),
            ),
          ),
        ],
      ),
    );
  }
}

class _Feed extends ConsumerWidget {
  const _Feed({required this.state, required this.notifier});

  final MySpaceState state;
  final MySpaceController notifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (state.tracks.isEmpty) {
      if (state.loading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (state.error != null) {
        return EmptyState(
          icon: Icons.cloud_off,
          title: l10n.mySpaceEmptyTitle,
          body: state.error!,
        );
      }
      return EmptyState(
        icon: Icons.rocket_launch_outlined,
        title: l10n.mySpaceEmptyTitle,
        body: l10n.mySpaceEmptyBody,
      );
    }

    return ListView.builder(
      itemCount: state.tracks.length + 1,
      itemBuilder: (context, index) {
        if (index == state.tracks.length) {
          return _Footer(state: state, notifier: notifier);
        }
        final track = state.tracks[index];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CoverArt(url: track.artworkUrl, size: 44),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            tooltip: l10n.playerAddToQueue,
            icon: const Icon(Icons.playlist_add),
            onPressed: () => ref.read(playbackProvider.notifier).enqueue(track),
          ),
          onTap: () {
            ref
                .read(playbackProvider.notifier)
                .playAll(state.tracks, index: index);
            context.push('/player');
          },
        );
      },
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.state, required this.notifier});

  final MySpaceState state;
  final MySpaceController notifier;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (state.loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (state.exhausted) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(l10n.mySpaceEnd, textAlign: TextAlign.center),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: FilledButton.tonal(
          onPressed: notifier.loadMore,
          child: Text(l10n.mySpaceLoadMore),
        ),
      ),
    );
  }
}
