import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/audio/audio_bitrate_policy.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/audio/stream_resolution.dart';
import 'package:spacesound/core/audio/stream_resolve_cache.dart';
import 'package:spacesound/core/audio/stream_source_policy.dart';
import 'package:spacesound/core/sources/ru_mp3/rus_mp3_source.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/network/route_racer.dart';
import 'package:spacesound/features/sources/artist_search_service.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/audius/audius.dart';
import 'package:spacesound/features/sources/deezer/deezer_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_match_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';
import 'package:spacesound/features/sources/youtube/mirror_auto_refresh.dart';
import 'package:spacesound/features/sources/youtube/mirror_repository.dart';
import 'package:spacesound/features/sources/youtube/mirrors.dart';
import 'package:spacesound/features/sources/youtube/piped_source.dart';
import 'package:spacesound/features/sources/youtube/invidious_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/features/sources/artwork/itunes_artwork_resolver.dart';
import 'package:spacesound/features/sources/fallback_source.dart';
import 'package:spacesound/features/sources/metadata_match_source.dart';

/// Shared HTTP client for the whole network layer.
final dioProvider = Provider<Dio>((ref) {
  final dio = createNetworkClient(proxy: ref.watch(proxyProvider));
  ref.onDispose(() => dio.close(force: true));
  return dio;
});

/// iTunes cover-art fallback, cached per track and shared by all cover tiles.
final itunesArtworkResolverProvider = Provider<ItunesArtworkResolver>(
  (ref) => ItunesArtworkResolver(dio: ref.watch(dioProvider)),
);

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

/// Deezer metadata / recommendation graph client.
final deezerSourceProvider = Provider<DeezerSource>((ref) {
  return DeezerSource(
    dio: ref.watch(dioProvider),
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
    preferLowBitrate: (track) => ref
        .read(audioBitratePolicyProvider)
        .preferLowFor('${track.source}:${track.sourceId}', track.duration),
  ),
);

/// Live artist search for the favorite artists picker.
final artistSearchServiceProvider = Provider<ArtistSearcher>(
  (ref) => ArtistSearchService(
    dio: ref.watch(dioProvider),
    youtube: ref.watch(youtubeMusicSourceProvider),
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

/// RusMp3 source: open Russian MP3 servers, usable without a VPN.
final rusMp3SourceProvider = FutureProvider<MusicSource>((ref) async {
  List<Uri> mirrors = MirrorsConfig.defaults().ruMp3Mirrors;
  try {
    // Never hold playback behind a slow mirror-list download: built-in
    // mirrors already work without a VPN, so wait only a short moment for the
    // cached/remote list.
    final loaded = await ref
        .watch(mirrorRepositoryProvider)
        .load()
        .timeout(const Duration(milliseconds: 800));
    if (loaded.ruMp3Mirrors.isNotEmpty) {
      // Keep the remote order, but always append built-in backups (for
      // example Muzika) that the remote file may not list yet.
      final merged = <Uri>[...loaded.ruMp3Mirrors];
      for (final fallback in mirrors) {
        if (!merged.any((uri) => uri.host == fallback.host)) {
          merged.add(fallback);
        }
      }
      mirrors = merged;
    }
  } catch (_) {
    // Built-in mirrors are always available.
  }
  return RusMp3Source(
    dio: ref.watch(dioProvider),
    mirrors: mirrors,
    log: (message) => _log(ref, message),
    timeout: NetworkLimits.rusMp3Timeout,
  );
});

typedef _StreamAttempt = ({
  String name,
  Future<MusicSource> Function() load,
  Duration timeout,
});

/// Full playback stream chain with source names and exclusions.
///
/// The priority source gets a short head start; backups join the race after
/// that threshold or immediately when the priority source fails. Sources
/// known to be down (adaptive scorer) are skipped.
final sourcedPlaybackResolverProvider = Provider<SourcedStreamResolver>((ref) {
  return (track, {Set<String> exclude = const <String>{}}) async {
    final priority = ref.read(settingsProvider).sourcePriority;
    final scorer = ref.read(adaptiveSourceScorerProvider.notifier);
    final scorerState = ref.read(adaptiveSourceScorerProvider);
    final label = '${track.source}:${track.sourceId}';

    Future<MusicSource> soundCloud() =>
        ref.read(soundCloudSourceProvider.future);
    Future<MusicSource> audius() async => MetadataMatchSource(
      source: await ref.read(audiusSourceProvider.future),
      sourceName: 'audius',
    );
    Future<MusicSource> ytMusic() async => ref.read(youtubeMusicSourceProvider);
    Future<MusicSource> piped() => ref.read(pipedSourceProvider.future);
    Future<MusicSource> invidious() => ref.read(invidiousSourceProvider.future);
    Future<MusicSource> rusMp3() => ref.read(rusMp3SourceProvider.future);
    Future<MusicSource> soundCloudMatch() async => SoundCloudMatchSource(
      soundCloud: await soundCloud(),
      log: (message) => _log(ref, message),
    );

    Future<ResolvedStream> runAttempt(_StreamAttempt attempt) async {
      final stopwatch = Stopwatch()..start();
      try {
        final source = await attempt.load().timeout(
          NetworkLimits.sourceInitTimeout,
        );
        final uri = await source.resolveStream(track).timeout(attempt.timeout);
        if (uri.scheme.isEmpty || (uri.host.isEmpty && uri.scheme != 'file')) {
          throw StateError('Empty stream URL from ${attempt.name}');
        }
        _log(
          ref,
          'resolve $label ${attempt.name} OK in '
          '${stopwatch.elapsedMilliseconds} ms',
        );
        if (attempt.name == 'youtube') {
          scorer.reportStreamAvailability(
            AdaptiveSourceKind.youtube,
            available: true,
            latencyMs: stopwatch.elapsedMilliseconds,
          );
        }
        return ResolvedStream(uri: uri, source: attempt.name);
      } catch (error) {
        _log(
          ref,
          'resolve $label ${attempt.name} FAIL in '
          '${stopwatch.elapsedMilliseconds} ms: $error',
        );
        if (attempt.name == 'youtube') {
          // Direct googlevideo failed, but InnerTube recommendations stay up.
          scorer.reportStreamAvailability(
            AdaptiveSourceKind.youtube,
            available: false,
            error: '$error',
          );
        }
        rethrow;
      }
    }

    Future<ResolvedStream> race(List<_StreamAttempt> attempts) {
      if (attempts.isEmpty) {
        return Future<ResolvedStream>.error(
          StateError('No audio source available for $label'),
        );
      }
      // Grade attempts by quality and exactness independent of which service
      // recommended the track. The first ranked attempt gets the head start;
      // the rest join only if it is slow or fails.
      final rankedNames = StreamSourcePolicy.rank(
        attempts.map((attempt) => attempt.name),
      );
      attempts.sort(
        (a, b) =>
            rankedNames.indexOf(a.name).compareTo(rankedNames.indexOf(b.name)),
      );
      if (attempts.length == 1) return runAttempt(attempts.first);
      final completer = Completer<ResolvedStream>();
      Object? lastError;
      StackTrace? lastStack;
      var pending = attempts.length;
      Timer? timer;
      var backupsStarted = false;

      void onOk(ResolvedStream stream) {
        if (completer.isCompleted) return;
        timer?.cancel();
        completer.complete(stream);
      }

      void onFail(Object error, StackTrace stack) {
        lastError = error;
        lastStack = stack;
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.completeError(lastError!, lastStack);
        }
      }

      late void Function() startBackups;
      void launch(_StreamAttempt attempt, {bool primary = false}) {
        unawaited(
          runAttempt(attempt).then(
            onOk,
            onError: (Object error, StackTrace stack) {
              onFail(error, stack);
              if (primary) startBackups();
            },
          ),
        );
      }

      startBackups = () {
        if (backupsStarted) return;
        backupsStarted = true;
        timer?.cancel();
        timer = null;
        for (final attempt in attempts.skip(1)) {
          launch(attempt);
        }
      };

      launch(attempts.first, primary: true);
      timer = Timer(NetworkLimits.priorityHeadStart, startBackups);
      return completer.future;
    }

    final attempts = <_StreamAttempt>[];
    final addedNames = <String>{};
    void add(
      String name,
      Future<MusicSource> Function() load,
      Duration timeout,
    ) {
      if (exclude.contains(name) || !addedNames.add(name)) return;
      attempts.add((name: name, load: load, timeout: timeout));
    }

    bool up(AdaptiveSourceKind kind) => scorerState.isAvailable(kind);

    if (track.source == 'youtube') {
      // 1) YouTube Music directly (with a head start).
      if (up(AdaptiveSourceKind.youtube)) {
        add('youtube', ytMusic, NetworkLimits.youtubeSourceTimeout);
      }
      // 2) Mirrors and the SoundCloud cross-match join the race.
      add('piped', piped, NetworkLimits.youtubeSourceTimeout);
      add('invidious', invidious, NetworkLimits.youtubeSourceTimeout);
      if (up(AdaptiveSourceKind.soundcloud)) {
        add(
          'soundcloud-match',
          soundCloudMatch,
          NetworkLimits.soundCloudResolveTimeout,
        );
      }
      // 3) Russian MP3 / Audius as the last resort (both match by metadata).
      // RusMp3 is always tried: one failed probe or a single 403 must not
      // disable it for a manual Play tap.
      add('rusmp3', rusMp3, NetworkLimits.rusMp3Timeout);
      if (up(AdaptiveSourceKind.audius)) {
        add('audius', audius, NetworkLimits.streamResolveTimeout);
      }
      return race(attempts);
    }

    // Non-YouTube tracks: the track's own source goes first when available,
    // then the adaptive order (YouTube Music first when it is up).
    final order = scorer.streamOrder(priority);
    final own = switch (track.source) {
      'soundcloud' => AdaptiveSourceKind.soundcloud,
      'rusmp3' => AdaptiveSourceKind.rusmp3,
      'audius' => AdaptiveSourceKind.audius,
      _ => null,
    };
    final ordered = <AdaptiveSourceKind>[];
    if (own != null && order.contains(own) && up(own)) ordered.add(own);
    for (final kind in order) {
      if (up(kind) && !ordered.contains(kind)) ordered.add(kind);
    }
    for (final kind in order) {
      if (!ordered.contains(kind)) ordered.add(kind);
    }
    for (final kind in ordered) {
      switch (kind) {
        case AdaptiveSourceKind.youtubeMusic:
        case AdaptiveSourceKind.piped:
        case AdaptiveSourceKind.deezer:
          break;
        case AdaptiveSourceKind.youtube:
          if (track.source == 'youtube') {
            add('youtube', ytMusic, NetworkLimits.youtubeSourceTimeout);
            add('piped', piped, NetworkLimits.youtubeSourceTimeout);
            add('invidious', invidious, NetworkLimits.youtubeSourceTimeout);
          }
        case AdaptiveSourceKind.soundcloud:
          if (track.source == 'soundcloud') {
            add(
              'soundcloud',
              soundCloud,
              NetworkLimits.soundCloudResolveTimeout,
            );
          }
          add(
            'soundcloud-match',
            soundCloudMatch,
            NetworkLimits.soundCloudResolveTimeout,
          );
        case AdaptiveSourceKind.rusmp3:
          add('rusmp3', rusMp3, NetworkLimits.rusMp3Timeout);
        case AdaptiveSourceKind.audius:
          add('audius', audius, NetworkLimits.streamResolveTimeout);
      }
    }
    return race(attempts);
  };
});

/// Full playback stream chain used by PlaybackController (URI only).
///
/// For a YouTube track: direct InnerTube -> Piped -> Invidious -> SoundCloud
/// match / RusMp3 / Audius. Each step has its own timeout; the priority
/// source gets a short head start and backups join the race after it.
final playbackStreamResolverProvider = Provider<Future<Uri> Function(TrackRef)>(
  (ref) {
    final sourced = ref.watch(sourcedPlaybackResolverProvider);
    return (track) async => (await sourced(track, exclude: const {})).uri;
  },
);

/// Resolved stream cache shared by the player and the next-track prefetcher.
final sourcedStreamCacheProvider = Provider<SourcedStreamCache>((ref) {
  final resolver = ref.watch(sourcedPlaybackResolverProvider);
  return SourcedStreamCache(
    resolve: resolver,
    log: (message) => _log(ref, message),
  );
});

/// URI-only view for older call sites.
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
