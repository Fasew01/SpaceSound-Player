import 'dart:async';

import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/network_route.dart';
import 'package:spacesound/features/sources/youtube/mirrors.dart';

/// A locally persisted copy of the last valid `mirrors.json`.
final class MirrorsCacheEntry {
  /// Creates a cache entry with the raw JSON [body].
  const MirrorsCacheEntry({required this.body, this.savedAt});

  /// Raw `mirrors.json` text.
  final String body;

  /// When the file was saved, if the store records it.
  final DateTime? savedAt;
}

/// Loads `mirrors.json`: the built-in snapshot, the local cache, then GitHub
/// Raw, then the jsDelivr CDN (spec 4.4). A broken or missing file never
/// breaks the app.
final class MirrorRepository {
  /// Creates the repository. [loadAsset] reads the bundled snapshot.
  MirrorRepository({
    required this.dio,
    required this.loadAsset,
    this.loadCache,
    this.saveCache,
    this.log,
    DateTime Function()? clock,
    this.ttl = NetworkLimits.mirrorCacheTtl,
  }) : _clock = clock ?? DateTime.now;

  /// HTTP client with proxy settings.
  final Dio dio;

  /// Reads the bundled snapshot.
  final Future<String> Function() loadAsset;

  /// Reads the locally persisted list, when a store is configured.
  final Future<MirrorsCacheEntry?> Function()? loadCache;

  /// Saves a valid downloaded list locally.
  final Future<void> Function(String body)? saveCache;

  /// Optional log sink.
  final void Function(String message)? log;

  /// How long a loaded list is reused.
  final Duration ttl;

  final DateTime Function() _clock;
  MirrorsConfig? _cached;
  DateTime? _cachedAt;
  final Map<RouteKind, Uri> _fastest = <RouteKind, Uri>{};

  /// Number of Piped mirrors that answered the last health check.
  int livePiped = 0;

  /// Number of Invidious mirrors that answered the last health check.
  int liveInvidious = 0;

  /// Where the current list came from, for the diagnostics screen.
  String sourceLabel = 'none';

  /// Total number of mirrors that answered the last health check.
  int get liveMirrorCount => livePiped + liveInvidious;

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
      soundcloud: config.soundcloud,
      ruMp3Mirrors: config.ruMp3Mirrors,
      updatedAt: config.updatedAt,
      extra: config.extra,
    );
    _cached = filtered;
    _cachedAt = _clock();
    return filtered;
  }

  /// Reloads the list from the network and then checks every mirror.
  Future<MirrorsConfig> checkAndRefresh() async {
    final loaded = await load(refresh: true);
    var filtered = loaded;
    try {
      filtered = await filterLive(loaded);
    } catch (error) {
      log?.call('mirror health check failed: $error');
    }
    log?.call(
      'mirror check: live piped=$livePiped invidious=$liveInvidious '
      'source=$sourceLabel',
    );
    return filtered;
  }

  Future<List<Uri>> _probeAll(List<Uri> mirrors, RouteKind kind) async {
    if (mirrors.isEmpty) {
      if (kind == RouteKind.piped) {
        livePiped = 0;
      } else {
        liveInvidious = 0;
      }
      return const <Uri>[];
    }
    final live = await Future.wait([
      for (final mirror in mirrors) _probe(mirror, kind),
    ]);
    final alive = live.whereType<({Uri uri, Duration elapsed})>().toList()
      ..sort((a, b) => a.elapsed.compareTo(b.elapsed));
    if (kind == RouteKind.piped) {
      livePiped = alive.length;
    } else {
      liveInvidious = alive.length;
    }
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
    } catch (error) {
      // Dead or slow mirror: log only, the caller falls back to the list.
      log?.call('mirror ${base.host} probe failed: $error');
    }
    return null;
  }

  /// Returns the mirror list, refreshing it when the cache is cold.
  Future<MirrorsConfig> load({bool refresh = false}) async {
    final cached = _cached;
    if (!refresh && cached != null && _cachedAt != null) {
      if (_clock().difference(_cachedAt!) < ttl) return cached;
    }

    // A fresh local copy avoids a slow network call on every cold start. On
    // an explicit refresh the local copy is still kept as a fallback.
    MirrorsConfig? local;
    if (loadCache != null) {
      try {
        final entry = await loadCache!();
        if (entry != null) {
          final parsed = MirrorsConfig.tryParse(entry.body)
              ?.mergedWithDefaults();
          if (parsed != null) {
            local = parsed;
            final savedAt = entry.savedAt;
            if (!refresh &&
                savedAt != null &&
                !_clock().isBefore(savedAt) &&
                _clock().difference(savedAt) < ttl) {
              _cached = parsed;
              _cachedAt = savedAt;
              sourceLabel = 'local cache';
              return parsed;
            }
          }
        }
      } catch (error) {
        log?.call('mirror local cache read failed: $error');
      }
    }

    try {
      final parsedAsset = MirrorsConfig.tryParse(await loadAsset());
      final asset = parsedAsset?.mergedWithDefaults();
      if (asset != null) {
        _cached = asset;
        _cachedAt = _clock();
        sourceLabel = 'built-in snapshot';
      }
    } catch (error) {
      log?.call('mirror built-in snapshot failed: $error');
    }

    for (final url in NetworkLimits.mirrorsSources) {
      try {
        final uri = _cacheBusted(url);
        final response = await dio
            .get<dynamic>(
              uri.toString(),
              options: Options(
                responseType: ResponseType.plain,
                receiveTimeout: const Duration(seconds: 5),
                sendTimeout: const Duration(seconds: 5),
                headers: const <String, String>{
                  'Cache-Control': 'no-cache',
                  'Pragma': 'no-cache',
                },
              ),
            )
            .timeout(const Duration(seconds: 6));
        final status = response.statusCode ?? 0;
        if (status < 200 || status >= 300) {
          log?.call('mirror source ${Uri.parse(url).host} HTTP $status');
          continue;
        }
        final body = response.data?.toString() ?? '';
        final parsed = MirrorsConfig.tryParse(body)?.mergedWithDefaults();
        if (parsed == null || !parsed.hasMirrors) {
          log?.call('mirror source ${Uri.parse(url).host} invalid JSON');
          continue;
        }
        _cached = parsed;
        _cachedAt = _clock();
        sourceLabel = Uri.parse(url).host;
        if (saveCache != null) {
          try {
            await saveCache!(body);
          } catch (error) {
            log?.call('mirror local cache save failed: $error');
          }
        }
        return parsed;
      } catch (error) {
        // Try the next source.
        log?.call('mirror source ${Uri.parse(url).host} failed: $error');
      }
    }

    if (local != null) {
      _cached = local;
      sourceLabel = 'local cache';
      return local;
    }
    final resolved = _cached;
    if (resolved != null && resolved.hasMirrors) return resolved;
    return MirrorsConfig.defaults();
  }

  Uri _cacheBusted(String url) {
    final base = Uri.parse(url);
    return base.replace(
      queryParameters: {
        ...base.queryParameters,
        // GitHub Raw and jsDelivr cache branch files aggressively.
        't': '${_clock().millisecondsSinceEpoch}',
      },
    );
  }
}
