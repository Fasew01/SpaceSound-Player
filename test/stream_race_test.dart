import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/stream_resolution.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

import 'fakes.dart';

final class _ScriptedSource implements MusicSource {
  _ScriptedSource(this.handler, {this.tracks = const <SourceTrack>[]});

  final Future<Uri> Function(TrackRef ref) handler;
  final List<SourceTrack> tracks;
  int calls = 0;
  final List<TrackRef> requests = <TrackRef>[];
  final List<String> queries = <String>[];

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    return tracks.skip(offset).take(limit).toList();
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) {
    calls++;
    requests.add(ref);
    return handler(ref);
  }
}

/// Fake InnerTube + audio CDN: succeeds after [playerDelay].
final class _OkPlayerAdapter implements HttpClientAdapter {
  _OkPlayerAdapter({this.playerDelay = Duration.zero});

  final Duration playerDelay;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.host.contains('audio.example')) {
      return ResponseBody.fromString(
        '',
        206,
        headers: {
          Headers.contentTypeHeader: ['audio/mp4'],
        },
      );
    }
    if (playerDelay > Duration.zero) await Future<void>.delayed(playerDelay);
    return ResponseBody.fromString(
      '{"playabilityStatus":{"status":"OK"},"streamingData":{"adaptiveFormats":['
      '{"url":"https://audio.example/yt.m4a?expire=9999999999",'
      '"mimeType":"audio/mp4; codecs=\\"mp4a.40.2\\"","bitrate":128000}]}}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Fake InnerTube/network that never answers (simulates DPI tarpits).
final class _HangingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => Completer<ResponseBody>().future;

  @override
  void close({bool force = false}) {}
}

/// Fake InnerTube that always reports a blocked video.
final class _BlockedPlayerAdapter implements HttpClientAdapter {
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString(
      '{"playabilityStatus":{"status":"LOGIN_REQUIRED"}}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<SettingsRepository> _settings() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  return SettingsRepository(prefs: prefs);
}

void main() {
  group('Sourced stream race', () {
    test(
      'YouTube Music gets a head start and wins before backups start',
      () async {
        final settings = await _settings();
        final adapter = _OkPlayerAdapter(
          playerDelay: const Duration(milliseconds: 120),
        );
        final yt = YouTubeMusicSource(dio: Dio()..httpClientAdapter = adapter);
        final fastBackup = _ScriptedSource(
          (ref) async => Uri.parse('https://backup.example/fast.mp3'),
        );
        final piped = _ScriptedSource(
          (ref) async => Uri.parse('https://backup.example/piped.mp3'),
        );
        final invidious = _ScriptedSource(
          (ref) async => Uri.parse('https://backup.example/inv.mp3'),
        );

        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            youtubeMusicSourceProvider.overrideWithValue(yt),
            pipedSourceProvider.overrideWith((ref) async => piped),
            invidiousSourceProvider.overrideWith((ref) async => invidious),
            soundCloudSourceProvider.overrideWith((ref) async => fastBackup),
            rusMp3SourceProvider.overrideWith((ref) async => fastBackup),
            audiusSourceProvider.overrideWith((ref) async => fastBackup),
          ],
        );
        addTearDown(container.dispose);

        final resolved = await container.read(sourcedPlaybackResolverProvider)(
          const TrackRef(source: 'youtube', sourceId: 'yt1'),
        );
        expect(resolved.source, 'youtube');
        expect(resolved.uri.host, 'audio.example');
        // The primary finished inside the 350 ms head start, so no backup
        // source was even launched.
        expect(piped.calls, 0);
        expect(invidious.calls, 0);
        expect(fastBackup.calls, 0);
      },
    );

    test(
      'when YouTube is blocked, every source is tried until RusMp3 answers',
      () async {
        final settings = await _settings();
        final blocked = _BlockedPlayerAdapter();
        final yt = YouTubeMusicSource(dio: Dio()..httpClientAdapter = blocked);
        final piped = _ScriptedSource(
          (ref) async => throw StateError('piped down'),
        );
        final invidious = _ScriptedSource(
          (ref) async => throw StateError('invidious down'),
        );
        // SoundCloud match: no tracks in catalogue -> no match.
        final soundCloud = _ScriptedSource(
          (ref) async => Uri.parse('https://sc.example/${ref.sourceId}'),
        );
        final rusMp3 = _ScriptedSource((ref) async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return Uri.parse('https://rus.example/hit.mp3');
        });
        final audius = _ScriptedSource(
          (ref) async => throw StateError('audius down'),
        );

        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            youtubeMusicSourceProvider.overrideWithValue(yt),
            pipedSourceProvider.overrideWith((ref) async => piped),
            invidiousSourceProvider.overrideWith((ref) async => invidious),
            soundCloudSourceProvider.overrideWith((ref) async => soundCloud),
            rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
            audiusSourceProvider.overrideWith((ref) async => audius),
          ],
        );
        addTearDown(container.dispose);

        final resolved = await container.read(sourcedPlaybackResolverProvider)(
          const TrackRef(
            source: 'youtube',
            sourceId: 'blocked',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        );
        expect(resolved.source, 'rusmp3');
        expect(resolved.uri.toString(), 'https://rus.example/hit.mp3');
        expect(blocked.calls, greaterThan(0));
        expect(piped.calls, 1);
        expect(invidious.calls, 1);
        expect(soundCloud.queries, isNotEmpty);
        expect(rusMp3.calls, 1);
        expect(audius.queries, isNotEmpty);
      },
    );

    test(
      'hanging YouTube mirrors give way to fast RusMp3 within 3 seconds',
      () async {
        final settings = await _settings();
        final hanging = _ScriptedSource((ref) => Completer<Uri>().future);
        final slowYt = YouTubeMusicSource(
          dio: Dio()..httpClientAdapter = _HangingAdapter(),
        );
        final rusMp3 = _ScriptedSource((ref) async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          return Uri.parse('https://rus.example/live.mp3');
        });
        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            youtubeMusicSourceProvider.overrideWithValue(slowYt),
            pipedSourceProvider.overrideWith((ref) async => hanging),
            invidiousSourceProvider.overrideWith((ref) async => hanging),
            soundCloudSourceProvider.overrideWith((ref) async => hanging),
            rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
            audiusSourceProvider.overrideWith((ref) async => hanging),
          ],
        );
        addTearDown(container.dispose);
        final stopwatch = Stopwatch()..start();
        final resolved = await container
            .read(sourcedPlaybackResolverProvider)(
              const TrackRef(
                source: 'youtube',
                sourceId: 'slow',
                title: 'Get Lucky',
                artist: 'Daft Punk',
                duration: Duration(seconds: 248),
              ),
            )
            .timeout(const Duration(seconds: 3));
        stopwatch.stop();
        expect(resolved.source, 'rusmp3');
        expect(resolved.uri.host, 'rus.example');
        expect(stopwatch.elapsedMilliseconds, lessThan(1500));
      },
    );

    test('excluded sources are skipped on a retry', () async {
      final settings = await _settings();
      final rusMp3 = _ScriptedSource(
        (ref) async => Uri.parse('https://rus.example/hit.mp3'),
      );
      final audius = _ScriptedSource(
        (ref) async => Uri.parse('https://aud.example/hit.mp3'),
        tracks: const [
          SourceTrack(
            source: 'audius',
            id: 'a1',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          youtubeMusicSourceProvider.overrideWithValue(
            YouTubeMusicSource(
              dio: Dio()..httpClientAdapter = _BlockedPlayerAdapter(),
            ),
          ),
          pipedSourceProvider.overrideWith(
            (ref) async =>
                _ScriptedSource((ref) async => throw StateError('piped down')),
          ),
          invidiousSourceProvider.overrideWith(
            (ref) async => _ScriptedSource(
              (ref) async => throw StateError('invidious down'),
            ),
          ),
          soundCloudSourceProvider.overrideWith(
            (ref) async =>
                _ScriptedSource((ref) async => throw StateError('no match')),
          ),
          rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
          audiusSourceProvider.overrideWith((ref) async => audius),
        ],
      );
      addTearDown(container.dispose);

      final resolved = await container.read(sourcedPlaybackResolverProvider)(
        const TrackRef(
          source: 'youtube',
          sourceId: 'blocked',
          title: 'Get Lucky',
          artist: 'Daft Punk',
          duration: Duration(seconds: 248),
        ),
        exclude: const {'rusmp3', 'piped', 'invidious', 'soundcloud-match'},
      );
      expect(resolved.source, 'audius');
      expect(rusMp3.calls, 0);
    });

    test('fails when every source fails', () async {
      final settings = await _settings();
      final failing = _ScriptedSource((ref) async => throw StateError('down'));
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          youtubeMusicSourceProvider.overrideWithValue(
            YouTubeMusicSource(
              dio: Dio()..httpClientAdapter = _BlockedPlayerAdapter(),
            ),
          ),
          pipedSourceProvider.overrideWith((ref) async => failing),
          invidiousSourceProvider.overrideWith((ref) async => failing),
          soundCloudSourceProvider.overrideWith((ref) async => failing),
          rusMp3SourceProvider.overrideWith((ref) async => failing),
          audiusSourceProvider.overrideWith((ref) async => failing),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(sourcedPlaybackResolverProvider)(
          const TrackRef(source: 'youtube', sourceId: 'dead'),
        ),
        throwsA(isA<Object>()),
      );
    });
  });

  group('Playback source fallback', () {
    late FakeAudioEngine engine;
    late AppDatabase db;

    setUp(() {
      engine = FakeAudioEngine();
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'a dead source is swapped for the next source before skipping',
      () async {
        var calls = 0;
        Future<ResolvedStream> resolver(
          TrackRef track, {
          Set<String> exclude = const <String>{},
        }) async {
          calls++;
          final source = exclude.contains('youtube') ? 'rusmp3' : 'youtube';
          return ResolvedStream(
            uri: Uri.parse('https://$source.example/${track.sourceId}.mp3'),
            source: source,
          );
        }

        engine.failUris.add('https://youtube.example/1.mp3');
        final container = ProviderContainer(
          overrides: [
            audioEngineProvider.overrideWithValue(engine),
            databaseProvider.overrideWithValue(db),
            sourcedStreamResolverProvider.overrideWithValue(resolver),
            streamResolverProvider.overrideWith(
              (ref) =>
                  (track) async => Uri.parse('https://youtube.example/1.mp3'),
            ),
          ],
        );
        addTearDown(container.dispose);
        final controller = container.read(playbackProvider.notifier);
        await controller.playAll(const [
          SourceTrack(source: 'youtube', id: '1', title: 'First', artist: 'A'),
          SourceTrack(source: 'youtube', id: '2', title: 'Second', artist: 'B'),
        ]);

        final state = container.read(playbackProvider);
        expect(state.current?.id, '1');
        expect(state.playing, isTrue);
        expect(
          engine.loadedUris.last.toString(),
          'https://rusmp3.example/1.mp3',
        );
        expect(calls, greaterThanOrEqualTo(2));
      },
    );

    test(
      'three failed tracks in a row pause playback with a clear state',
      () async {
        Future<ResolvedStream> resolver(
          TrackRef track, {
          Set<String> exclude = const <String>{},
        }) async => throw StateError('all sources down');
        final container = ProviderContainer(
          overrides: [
            audioEngineProvider.overrideWithValue(engine),
            databaseProvider.overrideWithValue(db),
            sourcedStreamResolverProvider.overrideWithValue(resolver),
          ],
        );
        addTearDown(container.dispose);
        final controller = container.read(playbackProvider.notifier);
        await controller.playAll(const [
          SourceTrack(source: 'youtube', id: '1', title: 'T1', artist: 'A'),
          SourceTrack(source: 'youtube', id: '2', title: 'T2', artist: 'A'),
          SourceTrack(source: 'youtube', id: '3', title: 'T3', artist: 'A'),
          SourceTrack(source: 'youtube', id: '4', title: 'T4', artist: 'A'),
        ]);

        final state = container.read(playbackProvider);
        expect(state.connectionLost, isTrue);
        expect(state.playing, isFalse);
        // The fourth track is not touched: playback stops on the third one.
        expect(state.current?.id, '3');
      },
    );
  });
}
