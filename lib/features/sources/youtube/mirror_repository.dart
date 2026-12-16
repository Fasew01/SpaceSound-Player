import 'dart:async';

import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/network_route.dart';
import 'package:spacesound/features/sources/youtube/mirrors.dart';

/// Loads `mirrors.json`: the built-in snapshot first, then GitHub, then CDN
/// (spec 4.4). A broken or missing file never breaks the app.
final class MirrorRepository {
  /// Creates the repository. [loadAsset] reads the bundled snapshot.
  MirrorRepository({
    required this.dio,
    required this.loadAsset,
    DateTime Function()? clock,
    this.ttl = NetworkLimits.mirrorCacheTtl,
  }) : _clock = clock ?? DateTime.now;

  /// HTTP client with proxy settings.
  final Dio dio;

  /// Reads the bundled snapshot.
  final Future<String> Function() loadAsset;

  /// How long a loaded list is reused.
  final Duration ttl;

  final DateTime Function() _clock;
  MirrorsConfig? _cached;
  DateTime? _cachedAt;
  final Map<RouteKind, Uri> _fastest = <RouteKind, Uri>{};

  /// Where the current list came from, for the diagnostics screen.
  String sourceLabel = 'none';

  /// Fastest healthy mirror for [kind] from the last health check.
  Uri? fastest(RouteKind kind) => _fastest[kind];

  /// Keeps only mirrors that answer their health endpoint, fastest first.
  ///
  /// A dead mirror list must not break playback: when no mirror answers, the
  /// original order is returned so the resolve race can still try them.
  Future<MirrorsConfig> filterLive(MirrorsConfig config) async {
    final piped = await _probeAll(config.piped, RouteKind.piped);
    final invidious = await _probeAll(config.invidious, RouteKind.invidious);
    final filtered = MirrorsConfig(
      piped: piped.isNotEmpty ? piped : config.piped,
      invidious: invidious.isNotEmpty ? invidious : config.invidious,
      updatedAt: config.updatedAt,
    );
    _cached = filtered;
    _cachedAt = _clock();
    return filtered;
  }

  Future<List<Uri>> _probeAll(List<Uri> mirrors, RouteKind kind) async {
    if (mirrors.isEmpty) return const <Uri>[];
    final live = await Future.wait([
      for (final mirror in mirrors) _probe(mirror, kind),
    ]);
    final alive = live.whereType<({Uri uri, Duration elapsed})>().toList()
      ..sort((a, b) => a.elapsed.compareTo(b.elapsed));
    if (alive.isNotEmpty) _fastest[kind] = alive.first.uri;
    return [for (final entry in alive) entry.uri];
  }

  Future<({Uri uri, Duration elapsed})?> _probe(
    Uri base,
    RouteKind kind,
  ) async {
    final stopwatch = Stopwatch()..start();
    final path = kind == RouteKind.piped ? '/healthcheck' : '/api/v1/stats';
    try {
      final response = await dio
          .get<dynamic>(
            '${base.toString().replaceAll(RegExp(r'/+$'), '')}$path',
            options: Options(
              responseType: ResponseType.plain,
              sendTimeout: const Duration(seconds: 2),
              receiveTimeout: const Duration(seconds: 2),
              validateStatus: (status) => status != null && status < 400,
            ),
          )
          .timeout(const Duration(seconds: 2));
      if ((response.statusCode ?? 0) >= 200 &&
          (response.statusCode ?? 0) < 400) {
        return (uri: base, elapsed: stopwatch.elapsed);
      }
    } catch (_) {
      // Dead or slow mirror.
    }
    return null;
  }

  /// Returns the mirror list, refreshing it when the cache is cold.
  Future<MirrorsConfig> load({bool refresh = false}) async {
    final cached = _cached;
    if (!refresh && cached != null && _cachedAt != null) {
      if (_clock().difference(_cachedAt!) < ttl) return cached;
    }

    final asset = MirrorsConfig.tryParse(await loadAsset());
    if (asset != null) {
      _cached = asset;
      _cachedAt = _clock();
      sourceLabel = 'built-in snapshot';
    }

    for (final url in NetworkLimits.mirrorsSources) {
      try {
        final response = await dio.get<String>(
          url,
          options: Options(responseType: ResponseType.plain),
        );
        final parsed = MirrorsConfig.tryParse(response.data ?? '');
        if (parsed != null) {
          _cached = parsed;
          _cachedAt = _clock();
          sourceLabel = Uri.parse(url).host;
          return parsed;
        }
      } catch (_) {
        // Try the next source.
      }
    }

    final resolved = _cached;
    if (resolved != null &&
        (resolved.piped.isNotEmpty || resolved.invidious.isNotEmpty)) {
      return resolved;
    }
    return MirrorsConfig.defaults();
  }
}
