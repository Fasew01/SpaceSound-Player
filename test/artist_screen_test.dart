import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/router/app_router.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/features/artist/presentation/artist_screen.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';

import 'fakes.dart';

const _track1 = SourceTrack(
  source: 'youtube',
  id: 'yt-1',
  title: 'One More Time',
  artist: 'Daft Punk',
  album: 'Discovery',
  duration: Duration(seconds: 320),
  artworkUrl: 'https://img.example/daft.jpg',
);

const _track2 = SourceTrack(
  source: 'youtube',
  id: 'yt-2',
  title: 'Digital Love',
  artist: 'Daft Punk',
  album: 'Discovery',
  duration: Duration(seconds: 301),
);

const _other = SourceTrack(
  source: 'youtube',
  id: 'yt-3',
  title: 'Not This Artist',
  artist: 'Someone Else',
  duration: Duration(seconds: 200),
);

final class _AlbumAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final isLookup = options.uri.path.contains('/lookup');
    final lookupId = options.uri.queryParameters['id'];
    final isAlbumSearch = options.uri.queryParameters['entity'] == 'album';
    final Object body;
    if (isLookup && lookupId == '42') {
      body = {
        'results': [
          {
            'wrapperType': 'track',
            'trackId': 101,
            'trackName': 'One More Time',
            'artistName': 'Daft Punk',
            'collectionName': 'Discovery',
            'trackNumber': 1,
            'trackTimeMillis': 320000,
            'artworkUrl100': 'https://img.example/100x100bb.jpg',
          },
          {
            'wrapperType': 'track',
            'trackId': 102,
            'trackName': 'Digital Love',
            'artistName': 'Daft Punk',
            'collectionName': 'Discovery',
            'trackNumber': 2,
            'trackTimeMillis': 301000,
            'artworkUrl100': 'https://img.example/100x100bb.jpg',
          },
        ],
      };
    } else if (isAlbumSearch) {
      body = {
        'results': [
          {
            'collectionName': 'Discovery',
            'artistName': 'Daft Punk',
            'artworkUrl100': 'https://img.example/100x100bb.jpg',
            'releaseDate': '2001-03-12T08:00:00Z',
            'collectionId': 42,
          },
        ],
      };
    } else {
      body = {'results': <Object>[], 'data': <Object>[]};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<ProviderContainer> _pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final db = AppDatabase(NativeDatabase.memory());
  final yt = FakeMusicSource(const [_track1, _track2, _other]);
  final sc = FakeMusicSource(const []);
  final dio = Dio()..httpClientAdapter = _AlbumAdapter();
  final container = ProviderContainer(
    overrides: [
      settingsRepositoryProvider.overrideWithValue(
        SettingsRepository(prefs: prefs),
      ),
      databaseProvider.overrideWithValue(db),
      audioEngineProvider.overrideWithValue(FakeAudioEngine()),
      soundCloudSourceProvider.overrideWith((ref) async => sc),
      artistYoutubeSourceProvider.overrideWithValue(yt),
      releaseMetadataClientProvider.overrideWithValue(
        ReleaseMetadataClient(dio: dio),
      ),
      recommendationSourcesProvider.overrideWith(
        (ref) async => RecommendationSources([
          RecommendationSourceEntry(
            kind: RecommendationSourceKind.soundcloud,
            source: sc,
          ),
        ]),
      ),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const SpaceSoundApp(locale: Locale('ru')),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('artist link opens the artist page with wave and releases', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = await _pumpApp(tester);
    await container.read(playbackProvider.notifier).playAll(const [_track1]);
    await _pumpFrames(tester);

    // The mini player shows the artist as a clickable link.
    expect(find.byType(ArtistLink), findsWidgets);
    await tester.tap(find.byType(ArtistLink).first);
    await _pumpFrames(tester);

    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('artist_wave_button')), findsOneWidget);
    expect(find.text('One More Time'), findsOneWidget);
    expect(find.text('Digital Love'), findsOneWidget);
    expect(find.text('Not This Artist'), findsNothing);

    // A release opens the track list of that album.
    expect(
      find.byKey(const ValueKey('artist_release_Discovery')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('artist_release_Discovery')));
    await _pumpFrames(tester);
    expect(find.byType(AlbumTracksScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlbumTracksScreen),
        matching: find.text('One More Time'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlbumTracksScreen),
        matching: find.text('Digital Love'),
      ),
      findsOneWidget,
    );

    // Go back to the artist page and start the artist wave.
    container.read(routerProvider).pop();
    await _pumpFrames(tester);
    expect(find.byType(ArtistScreen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('artist_wave_button')));
    await _pumpFrames(tester);

    final playback = container.read(playbackProvider);
    expect(playback.queue, hasLength(2));
    expect(
      playback.queue.map((track) => track.artist),
      everyElement('Daft Punk'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('mini player artist link wins over opening the full player', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = await _pumpApp(tester);
    await container.read(playbackProvider.notifier).playAll(const [_track1]);
    await _pumpFrames(tester);
    expect(find.byType(MiniPlayer), findsOneWidget);

    // The artist name opens the artist page, not the full-screen player.
    await tester.tap(
      find
          .descendant(
            of: find.byType(MiniPlayer),
            matching: find.byType(ArtistLink),
          )
          .first,
    );
    await _pumpFrames(tester);
    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets('mini player track title opens the full player', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = await _pumpApp(tester);
    await container.read(playbackProvider.notifier).playAll(const [_track1]);
    await _pumpFrames(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('One More Time'),
      ),
    );
    await _pumpFrames(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('single tap on mini player artist link opens the artist page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = await _pumpApp(tester);
    await container.read(playbackProvider.notifier).playAll(const [_track1]);
    await _pumpFrames(tester);

    final link = find
        .descendant(
          of: find.byType(MiniPlayer),
          matching: find.byType(ArtistLink),
        )
        .first;
    final rect = tester.getRect(link);
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    // Rebuild the mini player while the gesture is down (progress tick).
    await tester.pump(const Duration(seconds: 1));
    await gesture.up();
    await _pumpFrames(tester);

    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets('artist route handles names with percent characters', (
    tester,
  ) async {
    final container = await _pumpApp(tester);
    container
        .read(routerProvider)
        .go('/artist/${Uri.encodeComponent('100% Pure & Co')}');
    await _pumpFrames(tester);
    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(find.text('100% Pure & Co'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
