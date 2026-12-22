import 'dart:convert';

import 'package:dio/dio.dart';

/// Finds cover art through the public, VPN-free iTunes Search API.
///
/// Results (including "not found") are cached per `artist|title`, so a list
/// of tiles does not repeat the same lookup. Every error is swallowed: cover
/// art is an enhancement and must never break playback or lists.
final class ItunesArtworkResolver {
  /// Creates the resolver.
  ItunesArtworkResolver({
    required this.dio,
    this.timeout = const Duration(seconds: 3),
    this.ttl = const Duration(days: 7),
    this.negativeTtl = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Shared HTTP client.
  final Dio dio;

  /// Timeout for the single iTunes Search request.
  final Duration timeout;

  /// How long a found artwork URL stays cached.
  final Duration ttl;

  /// How long a failed/empty lookup is cached to avoid request storms.
  final Duration negativeTtl;

  final DateTime Function() _clock;
  final Map<String, _ArtworkEntry> _cache = <String, _ArtworkEntry>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  /// Cached result without hitting the network.
  ///
  /// [hit] tells whether a lookup (possibly a cached "nothing found") exists;
  /// [url] is the `600x600bb` mzstatic address when one was found.
  ({String? url, bool hit}) cached(String artist, String title) {
    final key = _key(artist, title);
    if (key == null) return (url: null, hit: false);
    final entry = _cache[key];
    if (entry == null) return (url: null, hit: false);
    final age = _clock().difference(entry.at);
    final maxAge = entry.url == null ? negativeTtl : ttl;
    if (age >= maxAge) {
      _cache.remove(key);
      return (url: null, hit: false);
    }
    return (url: entry.url, hit: true);
  }

  /// Returns the high-resolution mzstatic cover for [artist] + [title], or
  /// `null` when iTunes has no match.
  Future<String?> lookup(String artist, String title) {
    final key = _key(artist, title);
    if (key == null) return Future<String?>.value();
    final cachedResult = cached(artist, title);
    if (cachedResult.hit) return Future<String?>.value(cachedResult.url);
    final running = _inFlight[key];
    if (running != null) return running;
    final cleanArtist = artist.trim();
    final cleanTitle = title.trim();
    final term = cleanArtist.isEmpty ? cleanTitle : '$cleanArtist $cleanTitle';
    final future = _fetch(key, term);
    _inFlight[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    });
  }

  static String? _key(String artist, String title) {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return null;
    return '${artist.trim().toLowerCase()}|${cleanTitle.toLowerCase()}';
  }

  Future<String?> _fetch(String key, String term) async {
    String? url;
    try {
      final response = await dio
          .get<dynamic>(
            'https://itunes.apple.com/search',
            queryParameters: {'term': term, 'media': 'music', 'limit': '1'},
            options: Options(
              responseType: ResponseType.json,
              connectTimeout: timeout,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      url = _parseArtwork(response.data);
    } catch (_) {
      url = null;
    }
    if (_cache.length > 256) {
      _cache.removeWhere((_, entry) {
        final age = _clock().difference(entry.at);
        return age >= (entry.url == null ? negativeTtl : ttl);
      });
      if (_cache.length > 256) _cache.remove(_cache.keys.first);
    }
    _cache[key] = _ArtworkEntry(url: url, at: _clock());
    return url;
  }

  static String? _parseArtwork(Object? data) {
    Object? decoded = data;
    if (decoded is String) {
      try {
        decoded = jsonDecode(decoded);
      } catch (_) {
        return null;
      }
    }
    if (decoded is! Map) return null;
    final results = decoded['results'];
    if (results is! List || results.isEmpty) return null;
    final first = results.first;
    if (first is! Map) return null;
    final raw = first['artworkUrl100']?.toString().trim();
    if (raw == null || raw.isEmpty) return null;
    final url = raw
        .replaceAll('100x100bb', '600x600bb')
        .replaceAll('60x60bb', '600x600bb')
        .replaceAll('30x30bb', '600x600bb');
    if (!url.contains('mzstatic.com')) return null;
    return url;
  }
}

final class _ArtworkEntry {
  const _ArtworkEntry({required this.url, required this.at});

  final String? url;
  final DateTime at;
}
