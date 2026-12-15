import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/network/route_racer.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/audius/audius.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';
import 'package:spacesound/features/sources/youtube/mirror_repository.dart';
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
  ),
);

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
  ),
);

/// SoundCloud source with the HLS bridge started once.
final soundCloudSourceProvider = FutureProvider<MusicSource>((ref) async {
  final proxy = await HlsProxy.start(dio: ref.watch(dioProvider));
  ref.onDispose(proxy.close);
  return SoundCloudSource(
    client: ref.watch(soundCloudClientProvider),
    proxy: proxy,
  );
});

/// Audius client with cached discovery nodes.
final audiusClientProvider = FutureProvider<AudiusClient>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return AudiusClient(
    dio: ref.watch(dioProvider),
    prefs: prefs,
    log: (message) => debugPrint(message),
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
  return PipedSource(dio: ref.watch(dioProvider), instances: mirrors.piped);
});

/// Invidious mirror source (full tracks).
final invidiousSourceProvider = FutureProvider<MusicSource>((ref) async {
  final mirrors = await ref.watch(mirrorRepositoryProvider).load();
  return InvidiousSource(
    dio: ref.watch(dioProvider),
    instances: mirrors.invidious,
  );
});

/// YouTube Music source over InnerTube (search, charts, play counts).
final youtubeMusicSourceProvider = Provider<YouTubeMusicSource>(
  (ref) => YouTubeMusicSource(dio: ref.watch(dioProvider)),
);

/// Combined YouTube source (InnerTube search + Piped/Invidious streams).
final youtubeSourceProvider = FutureProvider<MusicSource>((ref) async {
  final ytMusic = ref.watch(youtubeMusicSourceProvider);
  final piped = await ref.watch(pipedSourceProvider.future);
  final invidious = await ref.watch(invidiousSourceProvider.future);
  return FallbackMusicSource([ytMusic, piped, invidious]);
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
