import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';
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

  /// Where the current list came from, for the diagnostics screen.
  String sourceLabel = 'none';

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

    return _cached ?? MirrorsConfig.empty;
  }
}
