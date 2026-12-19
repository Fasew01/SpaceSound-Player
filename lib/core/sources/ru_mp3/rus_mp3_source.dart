import 'dart:async';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/stream_probe.dart';

/// One direct MP3 hit parsed from a Russian MP3 server page.
final class RusMp3Track {
  /// Creates a parsed hit.
  const RusMp3Track({
    required this.title,
    required this.artist,
    required this.streamUrl,
    this.duration,
    this.pageUrl,
  });

  /// Track title.
  final String title;

  /// Artist name.
  final String artist;

  /// Direct MP3 stream URL.
  final String streamUrl;

  /// Track length when the page shows it.
  final Duration? duration;

  /// Page URL of the track, when known.
  final String? pageUrl;

  /// Converts to the app track model.
  SourceTrack toSourceTrack() => SourceTrack(
    source: RusMp3Source.sourceName,
    id: streamUrl,
    title: title,
    artist: artist,
    duration: duration,
  );
}

/// Strict HTML parser for Russian MP3 servers.
///
/// Any layout change returns an empty list instead of throwing: a broken
/// site must never break the shared search or the player.
abstract final class RusMp3Parser {
  static final RegExp _anchor = RegExp(
    r'<a\b([^>]*)>([\s\S]*?)</a>',
    caseSensitive: false,
  );
  static final RegExp _attr = RegExp(
    r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  static final RegExp _tag = RegExp(r'<[^>]+>');
  static final RegExp _durationText = RegExp(r'\b(\d{1,2}):(\d{2})\b');
  static final RegExp _dataDuration = RegExp(
    r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$',
  );
  static final RegExp _directMp3 = RegExp(
    r'''https?://[^\s"'<>]+\.(?:mp3|m4a|aac)(?:\?[^\s"'<>]*)?''',
    caseSensitive: false,
  );
  static final RegExp _htmlEntity = RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z]+);');

  /// Parses a search page. Never throws.
  static List<RusMp3Track> parse(String html, String baseUrl) {
    try {
      if (html.isEmpty) return const <RusMp3Track>[];
      final base = Uri.tryParse(baseUrl);
      final out = <RusMp3Track>[];
      final seen = <String>{};
      for (final match in _anchor.allMatches(html)) {
        final attrs = _attributes(match.group(1) ?? '');
        final innerHtml = match.group(2) ?? '';
        final innerText = _cleanText(innerHtml.replaceAll(_tag, ' '));
        final streamRaw = _firstNonEmpty([
          attrs['data-mp3'],
          attrs['data-mp3-url'],
          attrs['data-stream'],
          attrs['data-src'],
          attrs['data-url'],
          attrs['data-file'],
          attrs['href'],
        ]);
        final streamUrl = _resolveStreamUrl(base, streamRaw);
        if (streamUrl == null) continue;
        if (!seen.add(streamUrl)) continue;

        final rawLabel = _firstNonEmpty([
          attrs['data-title'],
          attrs['title'],
          innerText,
        ]);
        final parts = _splitArtistTitle(rawLabel ?? '');
        final artist =
            _firstNonEmpty([
              attrs['data-artist'],
              attrs['data-actor'],
              parts?.$1,
            ]) ??
            'Unknown';
        final title = _firstNonEmpty([attrs['data-song'], parts?.$2]) ?? '';
        final labelText = rawLabel ?? '';
        if (title.isEmpty && labelText.isEmpty) continue;
        final duration =
            _parseDuration(attrs['data-duration'] ?? '') ??
            _parseDuration(innerText) ??
            _parseDuration(attrs['title'] ?? '');
        final pageRaw = _firstNonEmpty([attrs['href'], attrs['data-href']]);
        String? pageUrl;
        if (pageRaw != null && !_looksLikeMedia(pageRaw)) {
          pageUrl = _resolve(base, pageRaw)?.toString();
        }
        out.add(
          RusMp3Track(
            title: title.isEmpty ? labelText : title,
            artist: artist,
            streamUrl: streamUrl,
            duration: duration,
            pageUrl: pageUrl,
          ),
        );
        if (out.length >= 60) break;
      }
      if (out.isNotEmpty) return out;
      // Secondary layout: bare MP3 links somewhere on the page.
      for (final match in _directMp3.allMatches(html)) {
        final raw = _decodeEntities(match.group(0)!);
        final uri = _resolve(base, raw);
        if (uri == null) continue;
        final value = uri.toString();
        if (!seen.add(value)) continue;
        final name = _decodeEntities(
          uri.pathSegments.isEmpty ? 'Track' : uri.pathSegments.last,
        ).replaceAll(RegExp(r'\.(mp3|m4a|aac)$', caseSensitive: false), '');
        final parts = _splitArtistTitle(name);
        out.add(
          RusMp3Track(
            title: parts?.$2 ?? name,
            artist: parts?.$1 ?? 'Unknown',
            streamUrl: value,
          ),
        );
        if (out.length >= 30) break;
      }
      return out;
    } catch (_) {
      return const <RusMp3Track>[];
    }
  }

  /// Picks the hit that best matches [title], [artist] and [duration].
  ///
  /// The duration must be within ±6 seconds when both sides know it.
  static RusMp3Track? pickMatch(
    List<RusMp3Track> tracks, {
    required String title,
    required String artist,
    Duration? duration,
  }) {
    try {
      final wantedTitle = _norm(title);
      final wantedArtist = _norm(artist);
      if (wantedTitle.isEmpty && wantedArtist.isEmpty) return null;
      RusMp3Track? best;
      var bestScore = -1;
      for (final track in tracks) {
        final candTitle = _norm(track.title);
        final candArtist = _norm(track.artist);
        if (candTitle.isEmpty) continue;
        final durationDelta = _durationDelta(track.duration, duration);
        if (durationDelta != null && durationDelta > 6) continue;
        var score = 0;
        if (wantedTitle.isNotEmpty) {
          if (candTitle == wantedTitle) {
            score += 60;
          } else if (candTitle.contains(wantedTitle) ||
              wantedTitle.contains(candTitle)) {
            score += 35;
          } else {
            continue;
          }
        }
        if (wantedArtist.isNotEmpty) {
          if (candArtist == wantedArtist) {
            score += 30;
          } else if (candArtist.contains(wantedArtist) ||
              wantedArtist.contains(candArtist)) {
            score += 18;
          } else if (wantedArtist.isNotEmpty) {
            score -= 10;
          }
        }
        if (durationDelta != null) {
          score += (6 - durationDelta) * 2;
        }
        if (score > bestScore) {
          bestScore = score;
          best = track;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  static int? _durationDelta(Duration? a, Duration? b) {
    if (a == null || b == null || a <= Duration.zero || b <= Duration.zero) {
      return null;
    }
    return (a.inSeconds - b.inSeconds).abs();
  }

  static Map<String, String> _attributes(String source) {
    final out = <String, String>{};
    for (final match in _attr.allMatches(source)) {
      final key = match.group(1)?.toLowerCase();
      if (key == null) continue;
      final value = match.group(2) ?? match.group(3) ?? '';
      out[key] = _decodeEntities(value);
    }
    return out;
  }

  static String? _resolveStreamUrl(Uri? base, String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final cleaned = _decodeEntities(raw.trim());
    final lower = cleaned.toLowerCase();
    // Skip obvious non-media links unless they are download endpoints.
    final looksMedia =
        _looksLikeMedia(cleaned) ||
        lower.contains('/download') ||
        lower.contains('download=') ||
        lower.contains('/dl/');
    if (!looksMedia) return null;
    return _resolve(base, cleaned)?.toString();
  }

  static bool _looksLikeMedia(String value) {
    final lower = value.toLowerCase();
    return lower.contains('.mp3') ||
        lower.contains('.m4a') ||
        lower.contains('.aac') ||
        lower.contains('format=mp3') ||
        lower.contains('type=mp3');
  }

  static Uri? _resolve(Uri? base, String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    try {
      final uri = Uri.parse(value);
      if (uri.hasScheme) {
        if (uri.scheme != 'http' && uri.scheme != 'https') return null;
        return uri;
      }
      if (base == null) return null;
      return base.resolve(value);
    } catch (_) {
      return null;
    }
  }

  static (String?, String?)? _splitArtistTitle(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final match = RegExp(r'\s+[-—–]\s+').firstMatch(text);
    if (match == null) return (null, text);
    final left = text.substring(0, match.start).trim();
    final right = text.substring(match.end).trim();
    if (left.isEmpty || right.isEmpty) return (null, text);
    return (left, right);
  }

  static Duration? _parseDuration(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final data = _dataDuration.firstMatch(text);
    if (data != null) {
      final h = data.group(3);
      if (h != null) {
        return Duration(
          hours: int.tryParse(data.group(1)!) ?? 0,
          minutes: int.tryParse(data.group(2)!) ?? 0,
          seconds: int.tryParse(h) ?? 0,
        );
      }
      return Duration(
        minutes: int.tryParse(data.group(1)!) ?? 0,
        seconds: int.tryParse(data.group(2)!) ?? 0,
      );
    }
    final found = _durationText.firstMatch(text);
    if (found == null) return null;
    final minutes = int.tryParse(found.group(1)!) ?? 0;
    final seconds = int.tryParse(found.group(2)!) ?? 0;
    final result = Duration(minutes: minutes, seconds: seconds);
    return result > Duration.zero ? result : null;
  }

  static String _cleanText(String raw) =>
      _decodeEntities(raw).replaceAll(RegExp(r'\s+'), ' ').trim();

  static String? _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  static String _decodeEntities(String value) {
    return value.replaceAllMapped(_htmlEntity, (match) {
      final code = match.group(1)!;
      switch (code.toLowerCase()) {
        case 'amp':
          return '&';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'nbsp':
          return ' ';
        case 'ndash':
          return '–';
        case 'mdash':
          return '—';
      }
      if (code.startsWith('#x') || code.startsWith('#X')) {
        final parsed = int.tryParse(code.substring(2), radix: 16);
        if (parsed != null) return String.fromCharCode(parsed);
      } else if (code.startsWith('#')) {
        final parsed = int.tryParse(code.substring(1));
        if (parsed != null) return String.fromCharCode(parsed);
      }
      return match.group(0)!;
    });
  }

  static String _norm(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[\(\)\[\]\{\}]'), ' ')
      .replaceAll(RegExp(r'[^a-zа-яё0-9]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
}

/// Top-level isolate entry point for parsing raw HTML.
List<RusMp3Track> parseRusMp3HtmlInIsolate(String html, String baseUrl) =>
    RusMp3Parser.parse(html, baseUrl);

/// Reserve source of direct MP3 streams on open Russian servers (no VPN).
///
/// The parser is strictly isolated: one 3.5 s timeout, a `Content-Type`
/// check and an empty result on any failure. A broken site layout never
/// breaks the shared search or the player.
final class RusMp3Source implements MusicSource {
  /// Creates the source. [dio] carries proxy and timeout settings.
  RusMp3Source({
    required this.dio,
    List<Uri> mirrors = const <Uri>[],
    this.log,
    this.timeout = const Duration(milliseconds: 3500),
  }) : mirrors = mirrors.isEmpty ? defaultMirrors : mirrors;

  /// Source name used in [TrackRef.source] and [SourceTrack.source].
  static const String sourceName = 'rusmp3';

  /// Default open mirrors. Kept in sync with `assets/mirrors.json`.
  static final List<Uri> defaultMirrors = <Uri>[
    Uri.parse('https://hitmotop.com'),
    Uri.parse('https://muzofond.fm'),
  ];

  /// HTTP client with proxy settings.
  final Dio dio;

  /// Mirror base URLs, primary first.
  final List<Uri> mirrors;

  /// Optional log sink.
  final void Function(String message)? log;

  /// Hard timeout for every network and parse step.
  final Duration timeout;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    try {
      final hits = await _search(query);
      return hits
          .skip(offset)
          .take(limit)
          .map((hit) => hit.toSourceTrack())
          .toList(growable: false);
    } catch (error) {
      log?.call('rusmp3 search failed: $error');
      return const <SourceTrack>[];
    }
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    try {
      final id = ref.sourceId.trim();
      final idUri = Uri.tryParse(id);
      if (ref.source == sourceName &&
          idUri != null &&
          (idUri.scheme == 'http' || idUri.scheme == 'https')) {
        final ok = await StreamProbe.isPlayable(
          dio,
          idUri,
          timeout: timeout,
          requireAudio: true,
        );
        if (ok) return idUri;
        throw StateError('RusMp3 stream is not playable');
      }
      final title = (ref.title ?? '').trim();
      final artist = (ref.artist ?? '').trim();
      if (title.isEmpty && artist.isEmpty) {
        throw StateError('RusMp3 needs a track name to search');
      }
      final query = _queryFor(title: title, artist: artist);
      final hits = await _search(query);
      final match = RusMp3Parser.pickMatch(
        hits,
        title: title,
        artist: artist,
        duration: ref.duration,
      );
      if (match == null) {
        throw StateError('RusMp3 has no matching track');
      }
      final uri = Uri.parse(match.streamUrl);
      final ok = await StreamProbe.isPlayable(
        dio,
        uri,
        timeout: timeout,
        requireAudio: true,
      );
      if (!ok) throw StateError('RusMp3 stream is not playable');
      log?.call('rusmp3 matched "${match.artist} - ${match.title}"');
      return uri;
    } catch (error) {
      log?.call('rusmp3 resolve failed: $error');
      rethrow;
    }
  }

  static String _queryFor({required String title, required String artist}) {
    if (title.isEmpty) return artist;
    if (artist.isEmpty) return title;
    final lowerTitle = title.toLowerCase();
    if (lowerTitle.startsWith(artist.toLowerCase())) return title;
    return '$artist $title';
  }

  Future<List<RusMp3Track>> _search(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return const <RusMp3Track>[];
    for (final mirror in mirrors) {
      final html = await _fetchHtml(_searchUri(mirror, clean));
      if (html == null || html.trim().isEmpty) {
        log?.call('rusmp3 ${mirror.host}: no HTML');
        continue;
      }
      try {
        final parsed = await Isolate.run(
          () => parseRusMp3HtmlInIsolate(html, mirror.toString()),
        ).timeout(timeout);
        if (parsed.isNotEmpty) return parsed;
      } catch (error) {
        log?.call('rusmp3 ${mirror.host}: parser failed: $error');
      }
    }
    return const <RusMp3Track>[];
  }

  Uri _searchUri(Uri mirror, String query) {
    final base = mirror.toString().replaceAll(RegExp(r'/+$'), '');
    final encoded = Uri.encodeQueryComponent(query);
    if (mirror.host.toLowerCase().contains('muzofond')) {
      return Uri.parse('$base/search/${Uri.encodeComponent(query)}');
    }
    return Uri.parse('$base/search?q=$encoded');
  }

  Future<String?> _fetchHtml(Uri uri) async {
    final cancelToken = CancelToken();
    final cancelTimer = Timer(timeout, () {
      if (!cancelToken.isCancelled) cancelToken.cancel('rusmp3 timeout');
    });
    try {
      final response = await dio
          .get<dynamic>(
            uri.toString(),
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.plain,
              connectTimeout: timeout,
              receiveTimeout: timeout,
              sendTimeout: timeout,
              validateStatus: (status) => status != null && status < 400,
              headers: <String, String>{
                'User-Agent': NetworkLimits.browserUserAgent,
                'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
                'Accept-Language': 'ru-RU,ru;q=0.9,en-US;q=0.8,en;q=0.7',
                'Referer': '${uri.scheme}://${uri.host}/',
              },
            ),
          )
          .timeout(timeout);
      final contentType = response.headers.value('content-type') ?? '';
      final kind = contentType.toLowerCase();
      if (kind.isNotEmpty &&
          !kind.contains('text/html') &&
          !kind.contains('application/xhtml') &&
          !kind.contains('text/plain')) {
        log?.call('rusmp3 ${uri.host}: non-HTML content type $contentType');
        return null;
      }
      final data = response.data;
      return data is String ? data : data?.toString();
    } catch (error) {
      log?.call('rusmp3 ${uri.host}: request failed: $error');
      return null;
    } finally {
      cancelTimer.cancel();
    }
  }
}
