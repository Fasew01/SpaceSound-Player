import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/artist_hit.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

/// Live artist search used by the favorite artists picker.
abstract interface class ArtistSearcher {
  /// Returns artist hits for [query], best matches first.
  Future<List<ArtistHit>> search(String query, {int limit = 24});
}

/// Searches artists through public network sources.
///
/// Cascade order: YouTube Music (InnerTube) -> Deezer `/search/artist` ->
/// iTunes `entity=musicArtist`. The first source with results wins; every
/// source failure is swallowed so the next one can still answer. Deezer and
/// iTunes work in Russia without a VPN.
final class ArtistSearchService implements ArtistSearcher {
  /// Creates the service.
  ArtistSearchService({
    required this.dio,
    required this.youtube,
    this.timeout = const Duration(seconds: 4),
    this.log,
  });

  /// Shared HTTP client.
  final Dio dio;

  /// YouTube Music client over InnerTube.
  final YouTubeMusicSource youtube;

  /// Upper bound for one source request.
  final Duration timeout;

  /// Optional log sink.
  final void Function(String message)? log;

  @override
  Future<List<ArtistHit>> search(String query, {int limit = 24}) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return const <ArtistHit>[];

    final yt = await _guard(() => youtube.searchArtists(trimmed, limit: limit));
    final fromYt = _dedupe(yt, limit);
    if (fromYt.isNotEmpty) return fromYt;

    final deezer = await _guard(() => _searchDeezer(trimmed, limit: limit));
    final fromDeezer = _dedupe(deezer, limit);
    if (fromDeezer.isNotEmpty) return fromDeezer;

    final itunes = await _guard(() => _searchItunes(trimmed, limit: limit));
    return _dedupe(itunes, limit);
  }

  Future<List<ArtistHit>> _guard(
    Future<List<ArtistHit>> Function() load,
  ) async {
    try {
      return await load().timeout(timeout);
    } catch (error) {
      log?.call('artist search source failed: $error');
      return const <ArtistHit>[];
    }
  }

  List<ArtistHit> _dedupe(List<ArtistHit> hits, int limit) {
    final out = <ArtistHit>[];
    final seen = <String>{};
    for (final hit in hits) {
      final name = hit.name.trim();
      if (name.isEmpty) continue;
      final key = normalizeForMatch(name);
      if (key.isEmpty || !seen.add(key)) continue;
      out.add(
        ArtistHit(
          name: name,
          avatarUrl: hit.avatarUrl?.trim().isEmpty ?? true
              ? null
              : hit.avatarUrl!.trim(),
          source: hit.source,
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  Future<List<ArtistHit>> _searchDeezer(
    String query, {
    required int limit,
  }) async {
    final response = await dio.get<dynamic>(
      'https://api.deezer.com/search/artist',
      queryParameters: {'q': query, 'limit': limit},
    );
    var data = response.data;
    if (data is String) data = jsonDecode(data);
    if (data is! Map) return const <ArtistHit>[];
    final list = data['data'];
    if (list is! List) return const <ArtistHit>[];
    final out = <ArtistHit>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final name = raw['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final picture =
          raw['picture_xl'] ?? raw['picture_big'] ?? raw['picture_medium'];
      out.add(
        ArtistHit(
          name: name,
          avatarUrl: picture is String ? picture : null,
          source: 'deezer',
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  Future<List<ArtistHit>> _searchItunes(
    String query, {
    required int limit,
  }) async {
    final response = await dio.get<dynamic>(
      'https://itunes.apple.com/search',
      queryParameters: {'term': query, 'entity': 'musicArtist', 'limit': limit},
    );
    var data = response.data;
    if (data is String) data = jsonDecode(data);
    if (data is! Map) return const <ArtistHit>[];
    final list = data['results'];
    if (list is! List) return const <ArtistHit>[];
    final out = <ArtistHit>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final name = raw['artistName']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final artwork = raw['artworkUrl100']?.toString();
      out.add(
        ArtistHit(
          name: name,
          avatarUrl: artwork == null || artwork.isEmpty
              ? null
              : artwork.replaceAll('100x100bb', '600x600bb'),
          source: 'itunes',
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }
}
