import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/audio/stream_resolve_cache.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/network/route_racer.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/audius/audius.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_match_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';
import 'package:spacesound/features/sources/youtube/mirror_auto_refresh.dart';
import 'package:spacesound/features/sources/youtube/mirror_repository.dart';
import 'package:spacesound/features/sources/youtube/mirrors.dart';
import 'package:spacesound/features/sources/youtube/piped_source.dart';
import 'package:spacesound/features/sources/youtube/invidious_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';
import 'package:spacesound/features/sources/fallback_source.dart';

/// Shared HTTP client for the whole network layer.
final dioProvider = Provider<Dio>((ref) {
  final dio = createNetworkClient(proxy: ref.watch(proxyProvider));
  ref.onDispose(() => dio.close(force: true));
  return dio;
});

/// Shared circuit breaker for all routes.
final circuitBreakerProvider = Provider<CircuitBreaker>((ref) {
  final breaker = CircuitBreaker();
  ref.onDispose(breaker.reset);
  return breaker;
});

/// Route racer on top of the shared breaker.
final routeRacerProvider = Provider<RouteRacer>(
  (ref) => RouteRacer(breaker: ref.watch(circuitBreakerProvider)),
);

/// Mirror list: snapshot, then GitHub, then CDN.
final mirrorRepositoryProvider = Provider<MirrorRepository>(
  (ref) => MirrorRepository(
    dio: ref.watch(dioProvider),
    loadAsset: () => rootBundle.loadString('assets/mirrors.json'),
    loadCache: () async {
      final prefs = await SharedPreferences.getInstance();
      final body = prefs.getString('mirrors.cache.body');
      if (body == null || body.isEmpty) return null;
      return MirrorsCacheEntry(
        body: body,
        savedAt: DateTime.tryParse(prefs.getString('mirrors.cache.at') ?? ''),
      );
    },
    saveCache: (body) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('mirrors.cache.body', body);
      await prefs.setString(
        'mirrors.cache.at',
        DateTime.now().toUtc().toIso8601String(),
      );
    },
    log: (message) => _log(ref, message),
  ),
);

/// Background mirror health check with adaptive intervals.
final mirrorAutoRefreshProvider = Provider<MirrorAutoRefresh>((ref) {
  final repository = ref.watch(mirrorRepositoryProvider);
  final refresh = MirrorAutoRefresh(
    repository: repository,
    log: (message) => _log(ref, message),
    onRefreshed: () {
      // Rebuild source instances with the fresh mirror list.
      ref.invalidate(pipedSourceProvider);
      ref.invalidate(invidiousSourceProvider);
    },
  );
  ref.onDispose(refresh.stop);
  return refresh;
});

/// Official iTunes / Deezer metadata client. `null` in tests.
final releaseMetadataClientProvider = Provider<ReleaseMetadataClient?>(
  (ref) => null,
);

void _log(Ref ref, String message) {
  try {
    ref.read(loggerProvider).info(message);
  } catch (_) {
    // Logger is unavailable in isolated provider tests.
  }
}

/// SoundCloud client with a cached `client_id`.
final soundCloudClientProvider = Provider<SoundCloudClient>(
  (ref) => SoundCloudClient(
    dio: ref.watch(dioProvider),
    store: ClientIdStore(
      directory: () async {
        final dir = await getApplicationSupportDirectory();
        return Directory('${dir.path}/soundcloud');
      },
    ),
    log: (message) => _log(ref, message),
    loadMirrors: () async {
      try {
        final config = await ref.read(mirrorRepositoryProvider).load();
        if (config.soundcloud.isNotEmpty) return config.soundcloud;
      } catch (_) {
        // Fall through to the built-in defaults.
      }
      return MirrorsConfig.defaults().soundcloud;
    },
  ),
);

/// SoundCloud source with the HLS bridge started once.
final soundCloudSourceProvider = FutureProvider<MusicSource>((ref) async {
  final proxy = await HlsProxy.start(
    dio: ref.watch(dioProvider),
    log: (message) => _log(ref, message),
  );
  ref.onDispose(proxy.close);
  return SoundCloudSource(
    client: ref.watch(soundCloudClientProvider),
    proxy: proxy,
    log: (message) => _log(ref, message),
  );
});

/// Audius client with cached discovery nodes.
final audiusClientProvider = FutureProvider<AudiusClient>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return AudiusClient(
    dio: ref.watch(dioProvider),
    prefs: prefs,
    log: (message) => _log(ref, message),
  );
});

/// Audius source.
final audiusSourceProvider = FutureProvider<MusicSource>((ref) async {
  final client = await ref.watch(audiusClientProvider.future);
  return AudiusSource(client: client);
});

/// Piped mirror source (full tracks).
final pipedSourceProvider = FutureProvider<MusicSource>((ref) async {
  final mirrors = await ref.watch(mirrorRepositoryProvider).load();
  return PipedSource(
    dio: ref.watch(dioProvider),
    instances: mirrors.piped,
    log: (message) => _log(ref, message),
  );
});

/// Invidious mirror source (full tracks).
final invidiousSourceProvider = FutureProvider<MusicSource>((ref) async {
  final mirrors = await ref.watch(mirrorRepositoryProvider).load();
  return InvidiousSource(
    dio: ref.watch(dioProvider),
    instances: mirrors.invidious,
    log: (message) => _log(ref, message),
  );
});

/// YouTube Music source over InnerTube (search, charts, play counts).
final youtubeMusicSourceProvider = Provider<YouTubeMusicSource>(
  (ref) => YouTubeMusicSource(
    dio: ref.watch(dioProvider),
    log: (message) => _log(ref, message),
  ),
);

/// Search source for the combined smart search. Overridable in tests.
final searchYoutubeSourceProvider = Provider<MusicSource>(
  (ref) => ref.watch(youtubeMusicSourceProvider),
);

/// Combined YouTube source: InnerTube search and direct stream resolve, then
/// Piped and Invidious mirrors, then a transparent SoundCloud match so a
/// YouTube track is never skipped while any playable stream exists.
final youtubeSourceProvider = FutureProvider<MusicSource>((ref) async {
  final ytMusic = ref.watch(youtubeMusicSourceProvider);
  final piped = await ref.watch(pipedSourceProvider.future);
  final invidious = await ref.watch(invidiousSourceProvider.future);
  MusicSource? soundCloudMatch;
  try {
    final soundCloud = await ref.watch(soundCloudSourceProvider.future);
    soundCloudMatch = SoundCloudMatchSource(soundCloud: soundCloud);
  } catch (_) {
    // SoundCloud may be unavailable; YouTube still works on its own.
  }
  return FallbackMusicSource([ytMusic, piped, invidious, ?soundCloudMatch]);
});

/// Full playback stream chain used by PlaybackController.
///
/// For a YouTube track: direct InnerTube -> Piped -> Invidious -> SoundCloud
/// match search. Each step has its own timeout. SoundCloud gets a long budget
/// because Windows merges HLS segments into a local file before playback.
final playbackStreamResolverProvider = Provider<Future<Uri> Function(TrackRef)>(
  (ref) {
    return (track) async {
      final priority = ref.read(settingsProvider).sourcePriority;
      Future<MusicSource> soundCloud() =>
          ref.read(soundCloudSourceProvider.future);
      Future<MusicSource> audius() => ref.read(audiusSourceProvider.future);
      Future<MusicSource> ytChain() => ref.read(youtubeSourceProvider.future);
      Future<MusicSource> ytMusic() async =>
          ref.read(youtubeMusicSourceProvider);
      Future<MusicSource> piped() => ref.read(pipedSourceProvider.future);
      Future<MusicSource> invidious() =>
          ref.read(invidiousSourceProvider.future);
      Future<MusicSource> soundCloudMatch() async => SoundCloudMatchSource(
        soundCloud: await soundCloud(),
        log: (message) => _log(ref, message),
      );

      final label = '${track.source}:${track.sourceId}';
      Future<Uri> runAttempt(
        String name,
        Future<MusicSource> Function() load,
        Duration timeout,
      ) async {
        final stopwatch = Stopwatch()..start();
        try {
          final source = await load().timeout(NetworkLimits.sourceInitTimeout);
          final uri = await source.resolveStream(track).timeout(timeout);
          _log(
            ref,
            'resolve $label $name OK in ${stopwatch.elapsedMilliseconds} ms',
          );
          return uri;
        } catch (error) {
          _log(
            ref,
            'resolve $label $name FAIL in '
            '${stopwatch.elapsedMilliseconds} ms: $error',
          );
          rethrow;
        }
      }

      Future<Uri> race(
        List<
          ({String name, Future<MusicSource> Function() load, Duration timeout})
        >
        attempts,
      ) {
        final completer = Completer<Uri>();
        var pending = attempts.length;
        Object? lastError;
        StackTrace? lastStack;
        for (final attempt in attempts) {
          unawaited(
            runAttempt(attempt.name, attempt.load, attempt.timeout).then(
              (uri) {
                if (!completer.isCompleted) completer.complete(uri);
              },
              onError: (Object error, StackTrace stack) {
                lastError = error;
                lastStack = stack;
                pending--;
                if (pending == 0 && !completer.isCompleted) {
                  completer.completeError(lastError!, lastStack);
                }
              },
            ),
          );
        }
        return completer.future;
      }

      final attempts =
          <
            ({
              String name,
              Future<MusicSource> Function() load,
              Duration timeout,
            })
          >[];
      void add(
        String name,
        Future<MusicSource> Function() load,
        Duration timeout,
      ) => attempts.add((name: name, load: load, timeout: timeout));

      if (track.source == 'youtube') {
        // Direct YouTube fails fast when blocked (~0.3 s). After it fails,
        // run the slow mirrors and the SoundCloud match in parallel: the
        // first playable stream wins, so a 4 s Invidious timeout never delays
        // the SoundCloud fallback.
        try {
          return await runAttempt(
            'youtube-direct',
            ytMusic,
            NetworkLimits.youtubeSourceTimeout,
          );
        } catch (_) {
          // Continue with the parallel race below.
        }
        return race([
          (
            name: 'piped',
            load: piped,
            timeout: NetworkLimits.youtubeSourceTimeout,
          ),
          (
            name: 'invidious',
            load: invidious,
            timeout: NetworkLimits.youtubeSourceTimeout,
          ),
          (
            name: 'soundcloud-match',
            load: soundCloudMatch,
            timeout: NetworkLimits.soundCloudResolveTimeout,
          ),
        ]);
      }

      switch (priority) {
        case SourcePriority.soundcloudOnly:
          add('soundcloud', soundCloud, NetworkLimits.soundCloudResolveTimeout);
        case SourcePriority.audiusFirst:
          add('audius', audius, NetworkLimits.streamResolveTimeout);
          add('soundcloud', soundCloud, NetworkLimits.soundCloudResolveTimeout);
          add('youtube', ytChain, NetworkLimits.streamResolveTimeout);
        case SourcePriority.youtubeFirst:
          add('youtube', ytChain, NetworkLimits.streamResolveTimeout);
          add('audius', audius, NetworkLimits.streamResolveTimeout);
          add('soundcloud', soundCloud, NetworkLimits.soundCloudResolveTimeout);
        case SourcePriority.auto:
          add('soundcloud', soundCloud, NetworkLimits.soundCloudResolveTimeout);
          add('audius', audius, NetworkLimits.streamResolveTimeout);
          add('youtube', ytChain, NetworkLimits.streamResolveTimeout);
          add(
            'soundcloud-match',
            soundCloudMatch,
            NetworkLimits.soundCloudResolveTimeout,
          );
      }

      Object? lastError;
      StackTrace? lastStack;
      for (final attempt in attempts) {
        try {
          return await runAttempt(attempt.name, attempt.load, attempt.timeout);
        } catch (error, stack) {
          lastError = error;
          lastStack = stack;
        }
      }
      Error.throwWithStackTrace(
        lastError ?? StateError('No audio source available'),
        lastStack ?? StackTrace.current,
      );
    };
  },
);

/// Resolved stream cache shared by the player and the next-track prefetcher.
final resolvedStreamCacheProvider = Provider<ResolvedStreamCache>((ref) {
  final resolver = ref.watch(playbackStreamResolverProvider);
  return ResolvedStreamCache(
    resolve: resolver,
    log: (message) => _log(ref, message),
  );
});

/// Music source chosen by the source priority setting.
final musicSourceProvider = FutureProvider<MusicSource>((ref) async {
  final priority = ref.watch(settingsProvider).sourcePriority;
  final soundcloud = await ref.watch(soundCloudSourceProvider.future);
  MusicSource? audius;
  try {
    audius = await ref.watch(audiusSourceProvider.future);
  } catch (_) {}
  MusicSource? youtube;
  try {
    youtube = await ref.watch(youtubeSourceProvider.future);
  } catch (_) {}
  final sources = <MusicSource>[];
  switch (priority) {
    case SourcePriority.soundcloudOnly:
      sources.add(soundcloud);
    case SourcePriority.audiusFirst:
      if (audius != null) sources.add(audius);
      sources.add(soundcloud);
      if (youtube != null) sources.add(youtube);
    case SourcePriority.youtubeFirst:
      if (youtube != null) sources.add(youtube);
      if (audius != null) sources.add(audius);
      sources.add(soundcloud);
    case SourcePriority.auto:
      if (youtube != null) sources.add(youtube);
      if (audius != null) sources.add(audius);
      sources.add(soundcloud);
  }
  if (sources.length == 1) return sources.first;
  return FallbackMusicSource(sources);
});
