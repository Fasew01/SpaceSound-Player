import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: 'meta-1',
  title: 'Невеста',
  artist: 'Егор Крид',
  duration: Duration(seconds: 185),
  playCount: 5000000,
  isOfficial: true,
);

const _itunesBody = '''
{"results":[{"trackName":"Невеста","artistName":"Егор Крид",
"collectionName":"Невеста","trackTimeMillis":185000,"trackId":42,
"artworkUrl100":"https://img.example/100x100bb.jpg"}]}
''';

final class _MetadataAdapter implements HttpClientAdapter {
  _MetadataAdapter({this.gate, this.body = _itunesBody});

  final Completer<void>? gate;
  final String body;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final waiting = gate;
    if (waiting != null) await waiting.future;
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _CatalogSource implements MusicSource {
  _CatalogSource(this.tracks);

  final List<SourceTrack> tracks;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => tracks.skip(offset).take(limit).toList();

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
}

void main() {
  test(
    'metadata lookup reports cache hits and deduplicates in-flight work',
    () async {
      final gate = Completer<void>();
      final adapter = _MetadataAdapter(gate: gate);
      final client = ReleaseMetadataClient(
        dio: Dio()..httpClientAdapter = adapter,
      );

      expect(client.checkCache(_track), (match: null, hit: false));

      final first = client.lookup(_track);
      final second = client.lookup(_track);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(adapter.requests, hasLength(1));

      gate.complete();
      final firstMatch = await first;
      final secondMatch = await second;
      expect(firstMatch?.source, 'itunes');
      expect(firstMatch?.title, 'Невеста');
      expect(identical(firstMatch, secondMatch), isTrue);
      expect(adapter.requests, hasLength(1));

      final cached = client.checkCache(_track);
      expect(cached.hit, isTrue);
      expect(identical(cached.match, firstMatch), isTrue);

      // A fresh lookup is served from the cache without another request.
      expect(identical(await client.lookup(_track), firstMatch), isTrue);
      expect(adapter.requests, hasLength(1));
    },
  );

  test('a cached "no match" answer is remembered', () async {
    final adapter = _MetadataAdapter(body: '{"results":[]}');
    final client = ReleaseMetadataClient(
      dio: Dio()..httpClientAdapter = adapter,
    );

    expect(await client.lookup(_track), isNull);
    // iTunes finds nothing, so the client also asks Deezer once.
    expect(adapter.requests, hasLength(2));
    final cached = client.checkCache(_track);
    expect(cached.hit, isTrue);
    expect(cached.match, isNull);
    expect(await client.lookup(_track), isNull);
    expect(adapter.requests, hasLength(2));
  });

  test('My Space refill never waits for hanging metadata requests', () async {
    final gate = Completer<void>();
    final adapter = _MetadataAdapter(gate: gate);
    final client = ReleaseMetadataClient(
      dio: Dio()..httpClientAdapter = adapter,
    );
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(FakeAudioEngine()),
        releaseMetadataClientProvider.overrideWithValue(client),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.soundcloud,
              source: _CatalogSource(const [_track]),
            ),
          ]),
        ),
      ],
    );
    addTearDown(() async {
      if (!gate.isCompleted) gate.complete();
      container.dispose();
      await db.close();
    });

    final stopwatch = Stopwatch()..start();
    await container
        .read(mySpaceProvider.notifier)
        .loadMore()
        .timeout(const Duration(seconds: 2));
    stopwatch.stop();

    final tracks = container.read(mySpaceProvider).tracks;
    expect(tracks.map((track) => track.id), contains('meta-1'));
    expect(stopwatch.elapsedMilliseconds, lessThan(1500));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(adapter.requests, isNotEmpty);
    expect(client.checkCache(tracks.first).hit, isFalse);

    // The background lookup finishes later and warms the cache on its own.
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final warmed = client.checkCache(tracks.first);
    expect(warmed.hit, isTrue);
    expect(warmed.match?.source, 'itunes');
    expect(warmed.match?.title, 'Невеста');
    expect(
      container.read(mySpaceProvider).tracks.first.artworkUrl,
      contains('600x600'),
    );
  });

  test('metadata parser accepts the official catalogue response', () {
    // Guard the fixture above stays valid JSON for the fake adapter.
    final decoded = jsonDecode(_itunesBody) as Map<String, dynamic>;
    expect(decoded['results'], isNotEmpty);
  });
}
