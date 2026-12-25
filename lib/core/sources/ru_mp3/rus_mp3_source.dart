import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show selfTitledMatchAllowed;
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

/// A picked search hit with its hierarchy level (1 original exact, 2 original
/// fallback, 3 variant/remix).
final class RusMp3Match {
  /// Creates a match.
  const RusMp3Match({required this.track, required this.level});

  /// Chosen hit.
  final RusMp3Track track;

  /// 1 = clean original with duration within tolerance, 2 = clean original
  /// without exact duration, 3 = remix/live/edit variant.
  final int level;

  /// `true` when the chosen hit is a variant recording (Level 3).
  bool get isVariant => level >= 3;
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
      if (out.isNotEmpty) return out.length > 60 ? out.sublist(0, 60) : out;
      // Muzofond markup: `<li class="item" data-duration ...>` with a nested
      // `<li class="play" data-url="https://dl3s4.muzofond.fm/...">`.
      final items = _parseItems(html, base);
      for (final track in items) {
        if (!seen.add(track.streamUrl)) continue;
        out.add(track);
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

  static final RegExp _itemOpen = RegExp(
    r'''<li\b[^>]*class\s*=\s*["'][^"']*\bitem\b[^"']*["'][^>]*>''',
    caseSensitive: false,
  );
  static final RegExp _playUrl = RegExp(
    r'''<li\b[^>]*class\s*=\s*["'][^"']*\bplay\b[^"']*["'][^>]*?data-url\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _anyDataUrl = RegExp(
    r'''data-url\s*=\s*["'](https?://[^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _itemArtist = RegExp(
    r'''<(?:span|div|a)\b[^>]*class\s*=\s*["'][^"']*\bartist\b[^"']*["'][^>]*>([\s\S]*?)</(?:span|div|a)>''',
    caseSensitive: false,
  );
  static final RegExp _itemTrack = RegExp(
    r'''<(?:span|div|a)\b[^>]*class\s*=\s*["'][^"']*\btrack\b[^"']*["'][^>]*>([\s\S]*?)</(?:span|div|a)>''',
    caseSensitive: false,
  );
  static final RegExp _itemDuration = RegExp(
    r'''<(?:div|span)\b[^>]*class\s*=\s*["'][^"']*\bduration\b[^"']*["'][^>]*>([\s\S]*?)</(?:div|span)>''',
    caseSensitive: false,
  );
  static final RegExp _trackHref = RegExp(
    r'''href\s*=\s*["']([^"']*/track/[^"']+)["']''',
    caseSensitive: false,
  );

  static List<RusMp3Track> _parseItems(String html, Uri? base) {
    final out = <RusMp3Track>[];
    final matches = _itemOpen.allMatches(html).toList();
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final start = match.start;
      final end = i + 1 < matches.length
          ? matches[i + 1].start
          : (start + 6000 < html.length ? start + 6000 : html.length);
      final chunk = html.substring(start, end);
      final openAttrs = _attributes(chunk.substring(0, chunk.indexOf('>') + 1));
      final urlRaw = _firstNonEmpty([
        for (final m in _playUrl.allMatches(chunk)) m.group(1),
        for (final m in _anyDataUrl.allMatches(chunk)) m.group(1),
      ]);
      if (urlRaw == null) continue;
      final uri = _resolve(base, _decodeEntities(urlRaw));
      if (uri == null) continue;

      String? innerText(RegExp pattern) {
        final m = pattern.firstMatch(chunk);
        if (m == null) return null;
        final text = _cleanText(m.group(1)!.replaceAll(_tag, ' '));
        return text.isEmpty ? null : text;
      }

      final artist = innerText(_itemArtist);
      final title = innerText(_itemTrack);
      if (artist == null && title == null) continue;
      final durationRaw =
          openAttrs['data-duration'] ?? innerText(_itemDuration);
      final duration = _parseDurationOrSeconds(durationRaw ?? '');
      final pageMatch = _trackHref.firstMatch(chunk);
      final pageUrl = pageMatch == null
          ? null
          : _resolve(base, _decodeEntities(pageMatch.group(1)!))?.toString();
      out.add(
        RusMp3Track(
          title: title ?? artist ?? '',
          artist: artist ?? 'Unknown',
          streamUrl: uri.toString(),
          duration: duration,
          pageUrl: pageUrl,
        ),
      );
      if (out.length >= 60) break;
    }
    return out;
  }

  static Duration? _parseDurationOrSeconds(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      return seconds > 0 ? Duration(seconds: seconds) : null;
    }
    return _parseDuration(trimmed);
  }

  /// Words that mark a variant recording rather than the clean original.
  static const List<String> _variantMarkers = <String>[
    'remix',
    'rmx',
    'cover',
    'live',
    'nightcore',
    'speed up',
    'slowed',
    'reverb',
    'bass boosted',
    'bassboost',
    'mashup',
    'radio edit',
    'edit',
    'mix',
    'ремикс',
    'кавер',
    'лайв',
    // AI covers, parodies and generator-made reworks must never replace the
    // studio original when the user did not ask for them.
    'нейро',
    'neuro',
    'ai cover',
    'ai remix',
    'ии кавер',
    'ии ремикс',
    'parody',
    'пародия',
    'suno',
    'udio',
    'переделка',
  ];

  /// Duration tolerance for a Level 1 exact-duration original match.
  static const int _strictDurationToleranceMs = 12000;

  /// Picks the hit that best matches [title], [artist] and [duration].
  ///
  /// Strict hierarchy:
  /// 1. Clean original (no remix/live/edit marker unless the user searched
  ///    that marker) with duration inside +-12 seconds.
  /// 2. Clean original without an exact duration match.
  /// 3. Variant/remix/live/edit recordings only when Levels 1 and 2 are empty.
  static RusMp3Track? pickMatch(
    List<RusMp3Track> tracks, {
    required String title,
    required String artist,
    Duration? duration,
  }) => pickBestMatch(
    tracks,
    title: title,
    artist: artist,
    duration: duration,
  )?.track;

  /// Same hierarchy as [pickMatch], also returning the chosen level so the
  /// stream race can hold a Level 3 remix while clean sources are still trying.
  ///
  /// All hits of the page are inspected (the parser yields up to 60, far more
  /// than the first 15 visible rows) so a clean original below several remixes
  /// still wins.
  static RusMp3Match? pickBestMatch(
    List<RusMp3Track> tracks, {
    required String title,
    required String artist,
    Duration? duration,
  }) {
    try {
      final wantedTitle = _norm(title);
      final wantedArtist = _norm(artist);
      if (wantedTitle.isEmpty && wantedArtist.isEmpty) return null;
      final allowedMarkers = <String>{
        ..._markersIn(wantedTitle),
        ..._markersIn(wantedArtist),
      };
      final levels = <List<(RusMp3Track, int)>>[
        <(RusMp3Track, int)>[],
        <(RusMp3Track, int)>[],
        <(RusMp3Track, int)>[],
      ];
      for (final track in tracks) {
        final candTitle = _norm(track.title);
        if (candTitle.isEmpty) continue;
        final candArtist = _norm(track.artist);
        // `Нервы — Нервы` must not accept `Нервы - Батареи`: one shared word
        // would otherwise count as both the artist and the title.
        if (!selfTitledMatchAllowed(
          title: title,
          artist: artist,
          candidateTitle: track.title,
          candidateArtist: track.artist,
        )) {
          continue;
        }
        final durationDeltaMs = _durationDeltaMs(track.duration, duration);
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
          } else {
            score -= 10;
          }
        }
        final variant = _hasUnallowedMarker(
          '$candTitle $candArtist',
          allowedMarkers,
        );
        final int level;
        if (variant) {
          level = 2;
        } else if (durationDeltaMs != null &&
            durationDeltaMs <= _strictDurationToleranceMs) {
          level = 0;
        } else {
          level = 1;
        }
        if (durationDeltaMs != null) {
          // Closer duration wins inside the same level.
          final maxDelta = 10 * 60 * 1000;
          score +=
              ((maxDelta - durationDeltaMs.clamp(0, maxDelta)) * 30 / maxDelta)
                  .round();
        }
        levels[level].add((track, score));
      }
      for (var i = 0; i < levels.length; i++) {
        final candidates = levels[i];
        if (candidates.isEmpty) continue;
        candidates.sort((a, b) => b.$2.compareTo(a.$2));
        return RusMp3Match(track: candidates.first.$1, level: i + 1);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Set<String> _markersIn(String normalized) => <String>{
    for (final marker in _variantMarkers)
      if (_hasMarker(normalized, marker)) marker,
  };

  static bool _hasUnallowedMarker(
    String normalized,
    Set<String> allowedMarkers,
  ) {
    for (final marker in _variantMarkers) {
      if (allowedMarkers.contains(marker)) continue;
      if (_hasMarker(normalized, marker)) return true;
    }
    return false;
  }

  static bool _hasMarker(String normalized, String marker) {
    final pattern = RegExp('(?:^| )${RegExp.escape(marker)}(?: |\$)');
    return pattern.hasMatch(normalized);
  }

  static int? _durationDeltaMs(Duration? a, Duration? b) {
    if (a == null || b == null || a <= Duration.zero || b <= Duration.zero) {
      return null;
    }
    return (a.inMilliseconds - b.inMilliseconds).abs();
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
    // Check only the path and query, not the host. A host such as
    // `books.mp3party.net` contains `.mp3` and must not turn a plain page
    // link into a stream URL.
    final uri = Uri.tryParse(value.trim());
    final target = uri == null
        ? value.toLowerCase()
        : '${uri.path}?${uri.query}'.toLowerCase();
    return target.contains('.mp3') ||
        target.contains('.m4a') ||
        target.contains('.aac') ||
        target.contains('format=mp3') ||
        target.contains('type=mp3');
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
  ///
  /// Android logs show `muzofond.fm` answering `403` and timing out, so the
  /// stable Hitmotop and Muzika mirrors go first. Muzofond stays last as an
  /// extra option: its CDN still works from desktops.
  static final List<Uri> defaultMirrors = <Uri>[
    Uri.parse('https://hitmotop.com'),
    Uri.parse('https://w1.muzika.fun'),
    Uri.parse('https://muzofond.fm'),
  ];

  /// HTTP client with proxy settings.
  final Dio dio;

  /// How long a mirror that answered `403 Forbidden` is skipped.
  static const Duration forbiddenCooldown = Duration(minutes: 20);

  /// Mirror base URLs, primary first.
  final List<Uri> mirrors;

  /// Hosts that answered `403` and their cooldown end time.
  final Map<String, DateTime> _mirrorCooldownUntil = <String, DateTime>{};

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

  /// Loads a genre collection (`/popular/<genre>` on muzofond) with a search
  /// fallback for mirrors without genre sections.
  Future<List<SourceTrack>> fetchGenre(String genre, {int limit = 25}) async {
    final name = genre.trim();
    if (name.isEmpty) return const <SourceTrack>[];
    final slug = _genreSlug(name);
    try {
      final hits = await _loadFromMirrors((mirror) {
        if (_isMuzofond(mirror)) return _uriFor(mirror, '/popular/$slug');
        return _searchUri(mirror, '$name хиты');
      });
      final selected = hits.isNotEmpty ? hits : await _search('$name хиты');
      return selected
          .take(limit)
          .map((hit) => hit.toSourceTrack())
          .toList(growable: false);
    } catch (error) {
      log?.call('rusmp3 genre $name failed: $error');
      return const <SourceTrack>[];
    }
  }

  /// Loads fresh releases (`/collections/new` on muzofond).
  Future<List<SourceTrack>> fetchNew({int limit = 25}) async {
    try {
      final hits = await _loadFromMirrors((mirror) {
        if (_isMuzofond(mirror)) return _uriFor(mirror, '/collections/new');
        return _searchUri(mirror, 'новинки');
      });
      final selected = hits.isNotEmpty ? hits : await _search('новинки');
      return selected
          .take(limit)
          .map((hit) => hit.toSourceTrack())
          .toList(growable: false);
    } catch (error) {
      log?.call('rusmp3 new releases failed: $error');
      return const <SourceTrack>[];
    }
  }

  /// Loads an artist collection as a "similar" graph seed.
  Future<List<SourceTrack>> fetchSimilar(
    String artist, {
    int limit = 25,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const <SourceTrack>[];
    try {
      final hits = await _loadFromMirrors((mirror) {
        if (_isMuzofond(mirror)) {
          return _uriFor(mirror, '/collections/artists/$name');
        }
        return _searchUri(mirror, '$name похожие');
      });
      final selected = hits.isNotEmpty ? hits : await _search(name);
      return selected
          .take(limit)
          .map((hit) => hit.toSourceTrack())
          .toList(growable: false);
    } catch (error) {
      log?.call('rusmp3 similar $name failed: $error');
      return const <SourceTrack>[];
    }
  }

  static const Map<String, String> _genreSlugs = <String, String>{
    'pop': 'pop',
    'rock': 'rock',
    'rap': 'rap',
    'electronic': 'dance-house',
    'phonk': 'rap',
    'indie': 'indie-rock',
    'metal': 'metal',
    'lofi': 'chillout',
    'classical': 'classical',
    'rnb': 'rnb',
  };

  static String _genreSlug(String genre) {
    final key = genre.trim().toLowerCase();
    final mapped = _genreSlugs[key];
    if (mapped != null) return mapped;
    return Uri.encodeComponent(key.replaceAll(RegExp(r'\s+'), '-'));
  }

  static bool _isMuzofond(Uri mirror) =>
      mirror.host.toLowerCase().contains('muzofond');

  static Uri _uriFor(Uri mirror, String path) {
    final base = mirror.toString().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      (await resolveStreamInfo(ref)).uri;

  /// Resolves [ref] and reports the match level and whether the chosen hit is
  /// a Level 3 variant (remix/cover/live/edit).
  ///
  /// Level 1 is an exact title, artist and duration match: such a stream wins
  /// over an unstable SoundCloud HLS bridge. Level 2 keeps the clean title and
  /// artist but with another duration, so the race only prefers it when no
  /// HLS bridge is available.
  Future<({Uri uri, bool variant, int level})> resolveStreamInfo(
    TrackRef ref,
  ) async {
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
        if (ok) return (uri: idUri, variant: false, level: 1);
        throw StateError('RusMp3 stream is not playable');
      }
      final title = (ref.title ?? '').trim();
      final artist = (ref.artist ?? '').trim();
      if (title.isEmpty && artist.isEmpty) {
        throw StateError('RusMp3 needs a track name to search');
      }
      final query = _queryFor(title: title, artist: artist);
      final hits = await _search(query);
      var match = RusMp3Parser.pickBestMatch(
        hits,
        title: title,
        artist: artist,
        duration: ref.duration,
      );
      // A Latin transliteration (for example "MakSim - Znaesh' Li Ty")
      // does not match the Cyrillic catalogue. Search again with the
      // transliterated title and artist.
      if (match == null) {
        final cyrTitle = transliterateLatinToCyrillic(title) ?? title;
        final cyrArtist = transliterateLatinToCyrillic(artist) ?? artist;
        if (cyrTitle != title || cyrArtist != artist) {
          final fallbackQuery = _queryFor(title: cyrTitle, artist: cyrArtist);
          log?.call('rusmp3 translit fallback: "$fallbackQuery"');
          final cyrHits = await _search(fallbackQuery);
          match = RusMp3Parser.pickBestMatch(
            cyrHits,
            title: cyrTitle,
            artist: cyrArtist,
            duration: ref.duration,
          );
        }
      }
      if (match == null) {
        throw StateError('RusMp3 has no matching track');
      }
      final uri = Uri.parse(match.track.streamUrl);
      final ok = await StreamProbe.isPlayable(
        dio,
        uri,
        timeout: timeout,
        requireAudio: true,
      );
      if (!ok) throw StateError('RusMp3 stream is not playable');
      log?.call(
        'rusmp3 matched "${match.track.artist} - ${match.track.title}" '
        'level=${match.level}',
      );
      return (uri: uri, variant: match.isVariant, level: match.level);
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
    return _loadFromMirrors((mirror) => _searchUri(mirror, clean));
  }

  bool _isCooling(Uri mirror) {
    final host = mirror.host.toLowerCase();
    final until = _mirrorCooldownUntil[host];
    if (until == null) return false;
    if (!DateTime.now().isBefore(until)) {
      _mirrorCooldownUntil.remove(host);
      return false;
    }
    return true;
  }

  void _startCooldown(Uri uri) {
    final host = uri.host.toLowerCase();
    _mirrorCooldownUntil[host] = DateTime.now().add(forbiddenCooldown);
    log?.call(
      'rusmp3 $host: 403, cooling down for '
      '${forbiddenCooldown.inMinutes} min',
    );
  }

  Future<List<RusMp3Track>> _loadFromMirrors(
    Uri Function(Uri mirror) uriFor,
  ) async {
    final active = [
      for (final mirror in mirrors)
        if (!_isCooling(mirror)) mirror,
    ];
    if (active.isEmpty) return const <RusMp3Track>[];
    // Share one hard deadline across all mirrors. A stalled first mirror must
    // not consume the whole budget and hide the next working mirror.
    final deadline = DateTime.now().add(timeout);
    for (var i = 0; i < active.length; i++) {
      final mirror = active[i];
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= const Duration(milliseconds: 200)) break;
      final slots = active.length - i;
      final share = Duration(milliseconds: remaining.inMilliseconds ~/ slots);
      final budget = share < remaining ? share : remaining;
      final html = await _fetchHtml(uriFor(mirror), budget);
      if (html == null || html.trim().isEmpty) {
        log?.call('rusmp3 ${mirror.host}: no HTML');
        continue;
      }
      final parseRemaining = deadline.difference(DateTime.now());
      if (parseRemaining <= const Duration(milliseconds: 100)) continue;
      final parseBudget = parseRemaining < const Duration(seconds: 1)
          ? parseRemaining
          : const Duration(seconds: 1);
      try {
        final parsed = await Isolate.run(
          () => parseRusMp3HtmlInIsolate(html, mirror.toString()),
        ).timeout(parseBudget);
        if (parsed.isNotEmpty) return parsed;
      } catch (error) {
        log?.call('rusmp3 ${mirror.host}: parser failed: $error');
      }
    }
    return const <RusMp3Track>[];
  }

  Uri _searchUri(Uri mirror, String query) {
    final host = mirror.host.toLowerCase();
    if (host.contains('muzofond')) {
      // Pass the raw query: `Uri.https` percent-encodes the path segment
      // exactly once. Feeding it an already encoded string double-encodes
      // Cyrillic into `%C3%90...` and the mirror answers with a redirect loop.
      return Uri.https(mirror.host, '/music/$query');
    }
    if (host.contains('muzika.fun')) {
      // `/poisk/` avoids the multi-hop `/search?q=` redirect. The raw query is
      // encoded once by `Uri.https`, never manually beforehand.
      return Uri.https(mirror.host, '/poisk/$query');
    }
    return Uri.https(mirror.host, '/search', {'q': query});
  }

  /// Maximum number of redirect hops followed for one HTML request.
  static const int _maxRedirects = 4;

  static bool _isRedirectStatus(int status) =>
      status == 301 || status == 302 || status == 307 || status == 308;

  /// Repairs a `Location` header whose UTF-8 bytes were decoded as Latin-1.
  ///
  /// HTTP headers are strings; when a mirror sends raw UTF-8 Cyrillic bytes
  /// they arrive as `Ð...` mojibake. Encoding back to Latin-1 bytes and
  /// decoding as UTF-8 recovers the original text before `Uri.parse` encodes
  /// it once. Already decoded Cyrillic and percent-escaped ASCII stay as-is.
  static String _repairLocationEncoding(String value) {
    if (!value.codeUnits.any((unit) => unit > 0x7f)) return value;
    try {
      final bytes = latin1.encode(value);
      final decoded = utf8.decode(bytes);
      if (decoded != value) return decoded;
    } catch (_) {
      // Not Latin-1 mojibake: already valid Unicode text.
    }
    return value;
  }

  /// Resolves a `Location` header without re-encoding existing `%HH` escapes.
  ///
  /// `muzika.fun` answers 301 with an unescaped Cyrillic path in `Location`.
  /// Dart's `Uri.parse` accepts raw Unicode and encodes it once, so the header
  /// only needs its transport decoding repaired before resolution.
  static Uri? _resolveRedirect(Uri base, String location) {
    final trimmed = location.trim();
    if (trimmed.isEmpty) return null;
    try {
      final parsed = Uri.parse(_repairLocationEncoding(trimmed));
      if (parsed.hasScheme) {
        if (parsed.scheme != 'http' && parsed.scheme != 'https') return null;
        return parsed;
      }
      return base.resolveUri(parsed);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchHtml(Uri uri, Duration budget) async {
    final cancelToken = CancelToken();
    final deadline = DateTime.now().add(budget);
    final cancelTimer = Timer(budget, () {
      if (!cancelToken.isCancelled) cancelToken.cancel('rusmp3 timeout');
    });
    try {
      var current = uri;
      for (var step = 0; step <= _maxRedirects; step++) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          log?.call('rusmp3 ${current.host}: timeout before step $step');
          return null;
        }
        final response = await dio
            .get<dynamic>(
              current.toString(),
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.plain,
                // Redirects are followed by hand: the built-in follower in
                // Dio throws `Redirect loop detected` on an unescaped
                // Cyrillic `Location` header.
                followRedirects: false,
                connectTimeout: remaining,
                receiveTimeout: remaining,
                sendTimeout: remaining,
                validateStatus: (status) => status != null && status < 400,
                headers: <String, String>{
                  'User-Agent': NetworkLimits.browserUserAgent,
                  'Accept':
                      'text/html,application/xhtml+xml,application/xml;q=0.9,'
                      'image/avif,image/webp,*/*;q=0.8',
                  'Accept-Language': 'ru-RU,ru;q=0.9,en-US;q=0.8,en;q=0.7',
                  'Referer': '${current.scheme}://${current.host}/',
                  // Sec-Fetch and Upgrade-Insecure-Requests make the request
                  // look like a real browser navigation. Android's HTTP stack
                  // sends none of them by default, and muzofond answers 403
                  // without them.
                  'Sec-Fetch-Dest': 'document',
                  'Sec-Fetch-Mode': 'navigate',
                  'Sec-Fetch-Site': 'none',
                  'Sec-Fetch-User': '?1',
                  'Upgrade-Insecure-Requests': '1',
                  'Cache-Control': 'no-cache',
                  'Pragma': 'no-cache',
                },
              ),
            )
            .timeout(remaining);
        final status = response.statusCode ?? 0;
        if (status == 403) {
          _startCooldown(uri);
          return null;
        }
        final location = response.headers.value('location');
        if (_isRedirectStatus(status)) {
          if (step == _maxRedirects) {
            log?.call(
              'rusmp3 ${current.host}: too many redirects at ${current.path}',
            );
            return null;
          }
          final next = location == null
              ? null
              : _resolveRedirect(current, location);
          if (next == null) {
            log?.call('rusmp3 ${current.host}: bad redirect location');
            return null;
          }
          current = next;
          continue;
        }
        final contentType = response.headers.value('content-type') ?? '';
        final kind = contentType.toLowerCase();
        if (kind.isNotEmpty &&
            !kind.contains('text/html') &&
            !kind.contains('application/xhtml') &&
            !kind.contains('text/plain')) {
          log?.call(
            'rusmp3 ${current.host}: non-HTML content type $contentType',
          );
          return null;
        }
        final data = response.data;
        return data is String ? data : data?.toString();
      }
      return null;
    } catch (error) {
      log?.call('rusmp3 ${uri.host}: request failed: $error');
      if (error is DioException && error.response?.statusCode == 403) {
        _startCooldown(uri);
      }
      return null;
    } finally {
      cancelTimer.cancel();
    }
  }
}

/// Converts a Latin transliteration of Russian words back to Cyrillic.
///
/// `Znaesh' Li Ty` becomes `Знаешь ли ты`, `MakSim` becomes `Максим`.
/// Returns `null` when [input] has no Latin letters or produces no
/// Cyrillic text.
String? transliterateLatinToCyrillic(String input) {
  if (input.trim().isEmpty) return null;
  final latin = RegExp(r'[A-Za-z]');
  if (!latin.hasMatch(input)) return null;
  final token = RegExp(r"[A-Za-z`'’]+|[^A-Za-z`'’]+");
  final out = StringBuffer();
  var capitalizeNext = true;
  for (final match in token.allMatches(input)) {
    final part = match.group(0)!;
    if (!latin.hasMatch(part)) {
      out.write(part);
      if (RegExp(r'[-—–:]').hasMatch(part)) capitalizeNext = true;
      continue;
    }
    final cyr = _cyrillicWord(part, capitalizeNext: capitalizeNext);
    out.write(cyr);
    capitalizeNext = false;
  }
  final result = out.toString();
  if (!RegExp(r'[а-яёА-ЯЁ]').hasMatch(result)) return null;
  return result;
}

const Map<String, String> _translitSingle = <String, String>{
  'a': 'а',
  'b': 'б',
  'c': 'ц',
  'd': 'д',
  'e': 'е',
  'f': 'ф',
  'g': 'г',
  'h': 'х',
  'i': 'и',
  'j': 'й',
  'k': 'к',
  'l': 'л',
  'm': 'м',
  'n': 'н',
  'o': 'о',
  'p': 'п',
  'q': 'к',
  'r': 'р',
  's': 'с',
  't': 'т',
  'u': 'у',
  'v': 'в',
  'w': 'в',
  'x': 'кс',
  'y': 'ы',
  'z': 'з',
  "'": 'ь',
  '’': 'ь',
  '`': 'ь',
};

const Map<String, String> _translitDigraphs = <String, String>{
  'shch': 'щ',
  'sch': 'щ',
  'zh': 'ж',
  'kh': 'х',
  'ts': 'ц',
  'ch': 'ч',
  'sh': 'ш',
  'yo': 'ё',
  'yu': 'ю',
  'ya': 'я',
  'ye': 'е',
  'ja': 'я',
  'ju': 'ю',
  'jo': 'ё',
  'iy': 'ий',
  'yy': 'ый',
  'ii': 'ий',
};

String _cyrillicWord(String word, {required bool capitalizeNext}) {
  final lower = word.toLowerCase();
  final allUpper =
      word == word.toUpperCase() && RegExp(r'[A-Z]').hasMatch(word);
  final out = StringBuffer();
  var i = 0;
  while (i < lower.length) {
    var matched = false;
    for (var len = 4; len >= 2; len--) {
      if (i + len > lower.length) continue;
      final chunk = lower.substring(i, i + len);
      final mapped = _translitDigraphs[chunk];
      if (mapped != null) {
        out.write(mapped);
        i += len;
        matched = true;
        break;
      }
    }
    if (matched) continue;
    final ch = lower[i];
    out.write(_translitSingle[ch] ?? ch);
    i++;
  }
  var result = out.toString();
  if (allUpper) return result.toUpperCase();
  if (capitalizeNext && result.isNotEmpty) {
    result = result[0].toUpperCase() + result.substring(1);
  }
  return result;
}
