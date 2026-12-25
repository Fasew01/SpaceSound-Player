import 'dart:async';
import 'dart:convert';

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
import 'package:spacesound/core/sources/ru_mp3/rus_mp3_source.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

import 'fakes.dart';

final class _PreviewSource implements MusicSource, PreviewAwareStreamSource {
  _PreviewSource(this.uri);

  final Uri uri;

  /// Every resolve of this fake reports a short preview.
  bool get isPreview => true;
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async => uri;

  @override
  Future<({Uri uri, bool isPreview})> resolveStreamInfo(TrackRef ref) async {
    calls++;
    return (uri: uri, isPreview: isPreview);
  }
}

/// Fake SoundCloud that answers with an HLS bridge (or a progressive file)
/// after [delay].
final class _HlsSource implements MusicSource, DetailedStreamSource {
  _HlsSource({
    this.delay = Duration.zero,
    this.isHls = true,
    this.uri = 'http://127.0.0.1:9/bridge.m3u8',
  });

  final Duration delay;
  final bool isHls;
  final String uri;
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async => Uri.parse(uri);

  @override
  Future<({Uri uri, bool isPreview, bool isHls})> resolveStreamDetails(
    TrackRef ref,
  ) async {
    calls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return (uri: Uri.parse(uri), isPreview: false, isHls: isHls);
  }
}

/// Fake Russian MP3 mirror with one clean hit of "Get Lucky".
final class _CleanAdapter implements HttpClientAdapter {
  _CleanAdapter({required this.duration});

  /// Duration of the listed hit, for example `4:08` for an exact match.
  final String duration;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.host == 'cdn.example') {
      return ResponseBody.fromString(
        '',
        206,
        headers: {
          Headers.contentTypeHeader: ['audio/mpeg'],
        },
      );
    }
    return ResponseBody.fromString(
      '<a href="/track/1" data-mp3="https://cdn.example/clean.mp3" '
      'data-artist="Daft Punk" data-song="Get Lucky" '
      'data-duration="$duration">Daft Punk - Get Lucky</a>',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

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

/// Fake Russian MP3 mirror that only lists a remix of "Get Lucky".
final class _RemixAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.host == 'cdn.example') {
      return ResponseBody.fromString(
        '',
        206,
        headers: {
          Headers.contentTypeHeader: ['audio/mpeg'],
        },
      );
    }
    return ResponseBody.fromString(
      '<a href="/track/1" data-mp3="https://cdn.example/remix.mp3" '
      'data-artist="Daft Punk" data-song="Get Lucky (Remix)" '
      'data-duration="4:00">Daft Punk - Get Lucky (Remix)</a>',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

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
  final settings = SettingsRepository(prefs: prefs);
  // A warm scorer snapshot keeps the normal priority head start. Without it
  // the race starts every source at once (the real cold start at launch).
  await settings.saveAdaptiveScorer(
    jsonEncode(<String, dynamic>{
      'lastChecked': DateTime.now().toIso8601String(),
      'statuses': <String, dynamic>{},
    }),
  );
  return settings;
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

    test(
      'an exact RusMp3 level 1 hit beats a fast SoundCloud HLS bridge',
      () async {
        final settings = await _settings();
        final hls = _HlsSource(delay: const Duration(milliseconds: 10));
        final rusMp3 = RusMp3Source(
          dio: Dio()..httpClientAdapter = _CleanAdapter(duration: '4:08'),
          mirrors: [Uri.parse('https://hitmotop.com')],
          timeout: const Duration(seconds: 2),
        );
        final failing = _ScriptedSource(
          (ref) async => throw StateError('down'),
        );
        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            soundCloudSourceProvider.overrideWith((ref) async => hls),
            rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
            audiusSourceProvider.overrideWith((ref) async => failing),
          ],
        );
        addTearDown(container.dispose);

        final resolved = await container.read(sourcedPlaybackResolverProvider)(
          const TrackRef(
            source: 'soundcloud',
            sourceId: '1936920611',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        );

        expect(hls.calls, 1);
        expect(resolved.source, 'rusmp3');
        expect(resolved.isHls, isFalse);
        expect(resolved.uri.toString(), 'https://cdn.example/clean.mp3');
      },
    );

    test(
      'a non-exact RusMp3 level 2 hit loses to the SoundCloud HLS bridge',
      () async {
        final settings = await _settings();
        final hls = _HlsSource(delay: const Duration(milliseconds: 10));
        final rusMp3 = RusMp3Source(
          dio: Dio()..httpClientAdapter = _CleanAdapter(duration: '3:00'),
          mirrors: [Uri.parse('https://hitmotop.com')],
          timeout: const Duration(seconds: 2),
        );
        final failing = _ScriptedSource(
          (ref) async => throw StateError('down'),
        );
        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            soundCloudSourceProvider.overrideWith((ref) async => hls),
            rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
            audiusSourceProvider.overrideWith((ref) async => failing),
          ],
        );
        addTearDown(container.dispose);

        final resolved = await container.read(sourcedPlaybackResolverProvider)(
          const TrackRef(
            source: 'soundcloud',
            sourceId: '1936920611',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        );

        expect(resolved.source, 'soundcloud');
        expect(resolved.isHls, isTrue);
        expect(resolved.uri.toString(), 'http://127.0.0.1:9/bridge.m3u8');
      },
    );

    test('a progressive SoundCloud MP3 still wins at once', () async {
      final settings = await _settings();
      final progressive = _HlsSource(
        delay: const Duration(milliseconds: 10),
        isHls: false,
        uri: 'https://cf-media.sndcdn.com/track.mp3',
      );
      final rusMp3 = RusMp3Source(
        dio: Dio()..httpClientAdapter = _CleanAdapter(duration: '4:08'),
        mirrors: [Uri.parse('https://hitmotop.com')],
        timeout: const Duration(seconds: 2),
      );
      final failing = _ScriptedSource((ref) async => throw StateError('down'));
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          soundCloudSourceProvider.overrideWith((ref) async => progressive),
          rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
          audiusSourceProvider.overrideWith((ref) async => failing),
        ],
      );
      addTearDown(container.dispose);

      final resolved = await container.read(sourcedPlaybackResolverProvider)(
        const TrackRef(
          source: 'soundcloud',
          sourceId: '1936920611',
          title: 'Get Lucky',
          artist: 'Daft Punk',
          duration: Duration(seconds: 248),
        ),
      );

      expect(resolved.source, 'soundcloud');
      expect(resolved.isHls, isFalse);
      expect(resolved.uri.toString(), 'https://cf-media.sndcdn.com/track.mp3');
    });

    test('a 30s SoundCloud preview never beats a full RusMp3 track', () async {
      final settings = await _settings();
      // SoundCloud answers at once, but with a 30-second Go+ fragment.
      final preview = _PreviewSource(
        Uri.parse('https://sc.example/snip-preview.mp3'),
      );
      final rusMp3 = _ScriptedSource((ref) async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        return Uri.parse('https://rus.example/one-call.mp3');
      });
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          soundCloudSourceProvider.overrideWith((ref) async => preview),
          rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
          audiusSourceProvider.overrideWith(
            (ref) async =>
                _ScriptedSource((ref) async => throw StateError('audius down')),
          ),
        ],
      );
      addTearDown(container.dispose);

      final resolved = await container.read(sourcedPlaybackResolverProvider)(
        const TrackRef(
          source: 'soundcloud',
          sourceId: '1936920611',
          title: 'ONE CALL',
          artist: 'Pepel Nahudi',
          duration: Duration(minutes: 2, seconds: 15),
        ),
      );

      expect(preview.calls, 1);
      expect(resolved.source, 'rusmp3');
      expect(resolved.isPreview, isFalse);
      expect(resolved.uri.toString(), 'https://rus.example/one-call.mp3');
    });

    test('a preview is still played when nothing else answers', () async {
      final settings = await _settings();
      final preview = _PreviewSource(
        Uri.parse('https://sc.example/snip-preview.mp3'),
      );
      final failing = _ScriptedSource(
        (ref) async => throw StateError('no match'),
      );
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          soundCloudSourceProvider.overrideWith((ref) async => preview),
          rusMp3SourceProvider.overrideWith((ref) async => failing),
          audiusSourceProvider.overrideWith((ref) async => failing),
        ],
      );
      addTearDown(container.dispose);

      final resolved = await container.read(sourcedPlaybackResolverProvider)(
        const TrackRef(
          source: 'soundcloud',
          sourceId: '1936920611',
          title: 'ONE CALL',
          artist: 'Pepel Nahudi',
          duration: Duration(minutes: 2, seconds: 15),
        ),
      );

      expect(resolved.source, 'soundcloud');
      expect(resolved.isPreview, isTrue);
    });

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

    test('a RusMp3 Level 3 remix waits for a slower clean source', () async {
      final settings = await _settings();
      final youtube = YouTubeMusicSource(
        dio: Dio()..httpClientAdapter = _BlockedPlayerAdapter(),
      );
      final rusMp3 = RusMp3Source(
        dio: Dio()..httpClientAdapter = _RemixAdapter(),
        mirrors: [Uri.parse('https://hitmotop.com')],
        timeout: const Duration(seconds: 2),
      );
      final failing = _ScriptedSource((ref) async => throw StateError('down'));
      final clean = _ScriptedSource((ref) async {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        return Uri.parse('https://clean.example/song.mp3');
      });
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          youtubeMusicSourceProvider.overrideWithValue(youtube),
          pipedSourceProvider.overrideWith((ref) async => clean),
          invidiousSourceProvider.overrideWith((ref) async => failing),
          soundCloudSourceProvider.overrideWith((ref) async => failing),
          rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
          audiusSourceProvider.overrideWith((ref) async => failing),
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

      // The remix answered first but must not win while clean sources are
      // still trying.
      expect(resolved.source, 'piped');
      expect(resolved.isVariant, isFalse);
      expect(resolved.uri.toString(), 'https://clean.example/song.mp3');
    });

    test(
      'a RusMp3 Level 3 remix is returned only when clean sources fail',
      () async {
        final settings = await _settings();
        final youtube = YouTubeMusicSource(
          dio: Dio()..httpClientAdapter = _BlockedPlayerAdapter(),
        );
        final rusMp3 = RusMp3Source(
          dio: Dio()..httpClientAdapter = _RemixAdapter(),
          mirrors: [Uri.parse('https://hitmotop.com')],
          timeout: const Duration(seconds: 2),
        );
        final failing = _ScriptedSource(
          (ref) async => throw StateError('down'),
        );
        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            youtubeMusicSourceProvider.overrideWithValue(youtube),
            pipedSourceProvider.overrideWith((ref) async => failing),
            invidiousSourceProvider.overrideWith((ref) async => failing),
            soundCloudSourceProvider.overrideWith((ref) async => failing),
            rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
            audiusSourceProvider.overrideWith((ref) async => failing),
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
        expect(resolved.isVariant, isTrue);
        expect(resolved.uri.toString(), 'https://cdn.example/remix.mp3');
      },
    );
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
      'an unavailable track gets one fast retry then skips to the next',
      () async {
        final resolved = <String>[];
        Future<ResolvedStream> resolver(
          TrackRef track, {
          Set<String> exclude = const <String>{},
        }) async {
          final source = exclude.contains('youtube') ? 'rusmp3' : 'youtube';
          resolved.add('${track.sourceId}:$source');
          return ResolvedStream(
            uri: Uri.parse('https://$source.example/${track.sourceId}.mp3'),
            source: source,
          );
        }

        engine.failUris.addAll({
          'https://youtube.example/1.mp3',
          'https://rusmp3.example/1.mp3',
        });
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
          SourceTrack(source: 'youtube', id: '1', title: 'Dead', artist: 'A'),
          SourceTrack(source: 'youtube', id: '2', title: 'Alive', artist: 'B'),
        ]);

        final state = container.read(playbackProvider);
        // Initial load + exactly one fast retry, then one fallback source.
        // The last lookup only confirms that no source is left, and then the
        // queue moves on to the next track.
        final forDead = resolved
            .where((entry) => entry.startsWith('1:'))
            .toList();
        expect(forDead.take(3).toList(), [
          '1:youtube',
          '1:youtube',
          '1:rusmp3',
        ]);
        expect(forDead.where((entry) => entry == '1:youtube'), hasLength(2));
        expect(state.current?.id, '2');
        expect(state.playing, isTrue);
        expect(state.connectionLost, isFalse);
        expect(
          engine.loadedUris.last.toString(),
          'https://youtube.example/2.mp3',
        );
      },
    );

    test(
      'six real network failures in a row pause playback with a clear state',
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
          SourceTrack(source: 'youtube', id: '5', title: 'T5', artist: 'A'),
          SourceTrack(source: 'youtube', id: '6', title: 'T6', artist: 'A'),
          SourceTrack(source: 'youtube', id: '7', title: 'T7', artist: 'A'),
        ]);

        final state = container.read(playbackProvider);
        expect(state.connectionLost, isTrue);
        expect(state.playing, isFalse);
        // The seventh track is not touched: playback stops on the sixth one.
        expect(state.current?.id, '6');
      },
    );

    test('a host cooldown never shows the no-connection screen', () async {
      Future<ResolvedStream> resolver(
        TrackRef track, {
        Set<String> exclude = const <String>{},
      }) async => throw StateError(
        'SoundCloud HLS host playback.media-streaming.soundcloud.cloud is in '
        'cooldown',
      );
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
        SourceTrack(source: 'soundcloud', id: '1', title: 'T1', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '2', title: 'T2', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '3', title: 'T3', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '4', title: 'T4', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '5', title: 'T5', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '6', title: 'T6', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '7', title: 'T7', artist: 'A'),
        SourceTrack(source: 'soundcloud', id: '8', title: 'T8', artist: 'A'),
      ]);

      final state = container.read(playbackProvider);
      expect(state.connectionLost, isFalse);
      expect(state.error, isNull);
      // Every cooling track is skipped silently, so the queue reached the end.
      expect(state.current?.id, '8');
    });

    test('a fresh stream success keeps a short error burst silent', () async {
      Future<ResolvedStream> resolver(
        TrackRef track, {
        Set<String> exclude = const <String>{},
      }) async {
        if (track.sourceId == '1') {
          return ResolvedStream(
            uri: Uri.parse('https://youtube.example/1.mp3'),
            source: 'youtube',
          );
        }
        throw StateError('all sources down');
      }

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
        SourceTrack(source: 'youtube', id: '5', title: 'T5', artist: 'A'),
        SourceTrack(source: 'youtube', id: '6', title: 'T6', artist: 'A'),
        SourceTrack(source: 'youtube', id: '7', title: 'T7', artist: 'A'),
        SourceTrack(source: 'youtube', id: '8', title: 'T8', artist: 'A'),
      ]);

      // Track 1 played, so a failed request in the next 30 seconds is a local
      // skip, not a lost connection.
      final state = container.read(playbackProvider);
      expect(state.connectionLost, isFalse);
    });

    test(
      'a broken stream recovers the current track instead of a false end',
      () async {
        final lookups = <String>[];
        Future<ResolvedStream> resolver(
          TrackRef track, {
          Set<String> exclude = const <String>{},
        }) async {
          final source = exclude.contains('soundcloud')
              ? 'rusmp3'
              : 'soundcloud';
          lookups.add('${track.sourceId}:$source');
          return ResolvedStream(
            uri: Uri.parse('https://$source.example/${track.sourceId}.mp3'),
            source: source,
          );
        }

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
          SourceTrack(
            source: 'soundcloud',
            id: '1',
            title: 'First',
            artist: 'A',
          ),
          SourceTrack(
            source: 'soundcloud',
            id: '2',
            title: 'Second',
            artist: 'B',
          ),
        ]);
        // Let the "broke right after start" guard expire.
        await Future<void>.delayed(const Duration(milliseconds: 3100));
        // 83% of the 205 s fake track, then the HLS bridge dies.
        engine.position.add(const Duration(seconds: 170));
        await Future<void>.delayed(Duration.zero);
        engine.errors.add(
          StateError('hls stream: failed for playback.media-streaming'),
        );
        await Future<void>.delayed(Duration.zero);
        engine.completed.add(null);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final state = container.read(playbackProvider);
        expect(state.current?.id, '1');
        expect(lookups.last, '1:rusmp3');
        expect(
          engine.loadedUris.last.toString(),
          'https://rusmp3.example/1.mp3',
        );
        expect(engine.startAts.last, const Duration(seconds: 170));
      },
    );
  });
}
