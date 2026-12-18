import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/search/presentation/search_providers.dart';
import 'package:spacesound/features/search/presentation/search_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _official = SourceTrack(
  source: 'youtube',
  id: 'yt-1',
  title: 'One More Time',
  artist: 'Daft Punk',
  album: 'Discovery',
  duration: Duration(seconds: 320),
  artworkUrl: 'https://img.example/daft.jpg',
  playCount: 500000,
  isOfficial: true,
);

const _reupload = SourceTrack(
  source: 'soundcloud',
  id: 'sc-1',
  title: 'One More Time (Slowed + Reverb)',
  artist: 'Daft Punk Tribute',
  playCount: 9000000,
);

const _other = SourceTrack(
  source: 'soundcloud',
  id: 'sc-2',
  title: 'One More Time',
  artist: 'Some Cover Band',
  playCount: 20,
);

void main() {
  test(
    'ranking puts official matching-artist tracks first, reuploads last',
    () {
      final ranked = rankSearchTracks('Daft Punk', const [
        _reupload,
        _other,
        _official,
      ]);
      expect(ranked.first.id, 'yt-1');
      expect(ranked.map((track) => track.id), contains('sc-2'));
      expect(ranked.last.id, 'sc-1');
    },
  );

  test('ranking deduplicates fingerprints preferring the official upload', () {
    const unofficial = SourceTrack(
      source: 'soundcloud',
      id: 'sc-dup',
      title: 'One More Time',
      artist: 'Daft Punk',
      playCount: 100000000,
    );
    final ranked = rankSearchTracks('Daft Punk', const [unofficial, _official]);
    expect(ranked, hasLength(1));
    expect(ranked.single.id, 'yt-1');
  });

  test('search merges both sources and survives one failing source', () async {
    final container = ProviderContainer(
      overrides: [
        searchYoutubeSourceProvider.overrideWithValue(
          FakeMusicSource(const [_official]),
        ),
        soundCloudSourceProvider.overrideWith(
          (ref) async => throw StateError('SoundCloud is offline'),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(searchResultsProvider, (_, _) {});
    addTearDown(sub.close);
    container.read(searchQueryProvider.notifier).setQuery('Daft Punk');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final results = await container.read(searchResultsProvider.future);
    expect(results.tracks.map((track) => track.id), ['yt-1']);
    expect(results.artist?.name, 'Daft Punk');
    expect(results.albums.single.title, 'Discovery');
  });

  testWidgets('search shows filters, artist card and merges both sources', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        searchYoutubeSourceProvider.overrideWithValue(
          FakeMusicSource(const [_official]),
        ),
        soundCloudSourceProvider.overrideWith(
          (ref) async => FakeMusicSource(const [_reupload, _other]),
        ),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/search',
      routes: [
        GoRoute(
          path: '/search',
          builder: (context, state) => const Scaffold(body: SearchScreen()),
        ),
        GoRoute(
          path: '/player',
          builder: (context, state) =>
              const Scaffold(body: Text('FULL PLAYER')),
        ),
        GoRoute(
          path: '/artist/:name',
          builder: (context, state) =>
              Scaffold(body: Text('ARTIST ${state.pathParameters['name']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Daft Punk');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('search_filter_all')), findsOneWidget);
    expect(find.byKey(const ValueKey('search_filter_tracks')), findsOneWidget);
    expect(find.byKey(const ValueKey('search_filter_artists')), findsOneWidget);
    expect(find.byKey(const ValueKey('search_filter_albums')), findsOneWidget);
    // The artist card is on top and the track list is still visible.
    expect(find.byKey(const ValueKey('search_artist_card')), findsOneWidget);
    expect(find.text('Some Cover Band'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search_filter_artists')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('search_artist_Some Cover Band')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('search_filter_albums')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('search_album_Discovery')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('search_filter_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search_artist_card')));
    await tester.pumpAndSettle();
    expect(find.text('ARTIST Daft Punk'), findsOneWidget);
  });
}
