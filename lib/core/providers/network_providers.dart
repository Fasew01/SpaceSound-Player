import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/network/proxy_config.dart';
import 'package:spacesound/core/network/route_racer.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';
import 'package:spacesound/features/sources/youtube/mirror_repository.dart';

/// Proxy chosen by the user. Persisted in step 5.
final class ProxyNotifier extends Notifier<ProxyConfig> {
  @override
  ProxyConfig build() => ProxyConfig.none;

  /// Replaces the proxy settings.
  void set(ProxyConfig config) => state = config;
}

/// Current proxy settings.
final proxyProvider = NotifierProvider<ProxyNotifier, ProxyConfig>(
  ProxyNotifier.new,
);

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
final soundCloudSourceProvider = FutureProvider<SoundCloudSource>((ref) async {
  final proxy = await HlsProxy.start(dio: ref.watch(dioProvider));
  ref.onDispose(proxy.close);
  return SoundCloudSource(
    client: ref.watch(soundCloudClientProvider),
    proxy: proxy,
  );
});
