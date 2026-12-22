import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/utils/isolate_parse.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart'
    show
        artistsMatch,
        hasReuploadMarkers,
        isOfficialRelease,
        normalizeForMatch,
        splitArtistTitle,
        titlesSimilar;
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';

/// Thrown when Yandex Music shows a captcha / anti-bot page instead of a
/// public playlist. The app never tries to bypass it; the UI shows a safe
/// "open in browser or try later" style message for this error.
final class YandexCaptchaException implements Exception {
  /// Creates the captcha error.
  const YandexCaptchaException();

  @override
  String toString() => 'Yandex Music requires captcha confirmation';
}

/// A playlist resolved from a public link or a pasted track list.
final class ImportedPlaylist {
  /// Creates an imported playlist.
  const ImportedPlaylist({required this.name, required this.tracks});

  /// Auto-generated display name such as `SoundCloud - Deep House`.
  final String name;

  /// Resolved playable tracks.
  final List<SourceTrack> tracks;
}

/// One requested track from a public playlist page.
final class _TrackRequest {
  const _TrackRequest({required this.artist, required this.title});

  final String artist;
  final String title;

  String get query => title.isEmpty
      ? artist
      : artist.isEmpty
      ? title
      : '$artist $title';
}

/// Parses public playlists (SoundCloud, YouTube / YouTube Music, Yandex
/// Music, Spotify) or a plain `Artist - Title` list and resolves every entry
/// to real tracks through our search sources.
final class PlaylistImportService {
  /// Creates the service.
  PlaylistImportService({
    required this.dio,
    required this.soundCloud,
    required this.sources,
  });

  /// Shared HTTP client with proxy settings.
  final Dio dio;

  /// SoundCloud client used for public playlist pages and short links.
  final SoundCloudClient soundCloud;

  /// Search sources (YouTube Music, SoundCloud) used to resolve entries.
  final List<MusicSource> sources;

  static final RegExp _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  static const Map<String, String> _youtubePageHeaders = {
    'Referer': 'https://music.youtube.com/',
    'Origin': 'https://music.youtube.com',
    'Sec-Fetch-Site': 'same-origin',
    'Sec-Fetch-Mode': 'navigate',
    'Sec-Fetch-Dest': 'document',
    'Upgrade-Insecure-Requests': '1',
    // Skip the consent interstitial that otherwise replaces ytInitialData.
    'Cookie': 'CONSENT=YES+cb.20210328-17-p0.en+FX+999',
  };

  static const Map<String, String> _yandexPageHeaders = {
    'Referer': 'https://music.yandex.ru/',
    'Origin': 'https://music.yandex.ru',
    'Sec-Fetch-Site': 'same-origin',
    'Sec-Fetch-Mode': 'navigate',
    'Sec-Fetch-Dest': 'document',
    'Upgrade-Insecure-Requests': '1',
  };

  /// Imports from a URL or a multi-line track list.
  ///
  /// [onProgress] is called as `(done, total)` while entries are resolved.
  Future<ImportedPlaylist> importText(
    String input, {
    required String fallbackName,
    void Function(int done, int total)? onProgress,
  }) async {
    final text = input.trim();
    if (text.isEmpty) {
      throw const FormatException('Nothing to import');
    }
    if (_looksLikeUrl(text)) {
      return importUrl(text, onProgress: onProgress);
    }
    final requests = <_TrackRequest>[];
    for (final rawLine in text.split(RegExp(r'[\r\n]+'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      requests.add(_parseLine(line));
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    return ImportedPlaylist(name: fallbackName, tracks: tracks);
  }

  /// Imports one public playlist URL.
  Future<ImportedPlaylist> importUrl(
    String rawUrl, {
    void Function(int done, int total)? onProgress,
  }) async {
    final text = rawUrl.trim();
    final normalized = _schemePattern.hasMatch(text)
        ? text
        : 'https://${text.replaceFirst(RegExp(r'^/+'), '')}';
    final uri = Uri.tryParse(normalized);
    if (uri == null) {
      throw FormatException('Unsupported playlist link: $rawUrl');
    }
    final host = uri.host.toLowerCase();

    if (host.contains('soundcloud.com') ||
        host == 'snd.sc' ||
        host == 'soundcloud.app.goo.gl') {
      return _importSoundCloud(text);
    }
    if (host.contains('youtube.com') || host.contains('youtu.be')) {
      return _importYouTube(uri, onProgress);
    }
    if (host.contains('spotify.com')) {
      return _importSpotify(uri, onProgress);
    }
    if (host.contains('yandex') || uri.path.contains('/music')) {
      return _importYandex(uri, onProgress);
    }
    throw FormatException('Unsupported playlist link: $rawUrl');
  }

  bool _looksLikeUrl(String text) {
    if (_schemePattern.hasMatch(text)) return true;
    final lower = text.toLowerCase();
    if (RegExp(r'\s').hasMatch(text)) return false;
    return lower.contains('soundcloud.com') ||
        lower.contains('snd.sc') ||
        lower.contains('youtube.com') ||
        lower.contains('youtu.be') ||
        lower.contains('spotify.com') ||
        lower.contains('music.yandex') ||
        lower.contains('yandex.ru') ||
        lower.contains('yandex.com') ||
        lower.contains('yandex.by') ||
        lower.contains('yandex.kz');
  }

  _TrackRequest _parseLine(String line) {
    final match = RegExp(r'\s+[-—–]\s+').firstMatch(line);
    if (match == null) {
      return _TrackRequest(artist: '', title: line);
    }
    final artist = line.substring(0, match.start).trim();
    final title = line.substring(match.end).trim();
    if (artist.isEmpty || title.isEmpty) {
      return _TrackRequest(artist: '', title: line);
    }
    return _TrackRequest(artist: artist, title: title);
  }

  Future<ImportedPlaylist> _importSoundCloud(String url) async {
    final resolved = await soundCloud.resolvePlaylistDetails(url);
    if (resolved.tracks.isEmpty) {
      throw StateError('SoundCloud returned no tracks');
    }
    final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    final last = segments.isEmpty ? '' : segments.last;
    final title = resolved.title?.trim();
    final slug = _slugTitle(last);
    final name = (title != null && title.isNotEmpty)
        ? title
        : (slug.isNotEmpty ? slug : 'Playlist');
    return ImportedPlaylist(
      name: 'SoundCloud - $name',
      tracks: resolved.tracks,
    );
  }

  Future<ImportedPlaylist> _importYouTube(
    Uri uri,
    void Function(int done, int total)? onProgress,
  ) async {
    final listId = uri.queryParameters['list'];
    if (listId == null || listId.isEmpty) {
      throw const FormatException('YouTube link has no playlist id');
    }
    final encodedList = Uri.encodeQueryComponent(listId);
    final pageUrls = <String>[
      'https://www.youtube.com/playlist?list=$encodedList',
      'https://music.youtube.com/playlist?list=$encodedList',
    ];
    var html = '';
    Object? data;
    for (final pageUrl in pageUrls) {
      try {
        html = await _fetchText(pageUrl, headers: _youtubePageHeaders);
        data = await _extractJsonAssignment(html, 'ytInitialData');
        if (data != null) break;
      } catch (_) {
        // Try the other YouTube host before giving up on the playlist page.
      }
    }
    if (data == null) {
      throw StateError('Could not read the YouTube Music playlist');
    }
    final requests = <_TrackRequest>[];
    final seen = <String>{};
    String? title;
    void walk(Object? node) {
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;
      final map = node;
      final header = map['playlistMetadataRenderer'];
      if (title == null && header is Map) {
        final value = header['title'];
        if (value is String && value.trim().isNotEmpty) {
          title = _cleanPlaylistTitle(value);
        }
      }
      final video = map['playlistVideoRenderer'];
      if (video is Map) {
        final videoTitle = _runsText(video['title']);
        final rawArtist =
            _runsText(video['longBylineText']) ??
            _runsText(video['shortBylineText']) ??
            _runsText(video['ownerText']) ??
            '';
        if (videoTitle != null && videoTitle.isNotEmpty) {
          final cleanTitle = _cleanYouTubeTitle(videoTitle);
          final artist = _cleanYouTubeArtist(rawArtist);
          final key = '${artist.toLowerCase()}|${cleanTitle.toLowerCase()}';
          if (seen.add(key)) {
            requests.add(_TrackRequest(artist: artist, title: cleanTitle));
          }
        }
      }
      for (final value in map.values) {
        if (value is Map || value is List) walk(value);
      }
    }

    walk(data);
    if (title == null) {
      final meta = await _extractJsonAssignment(
        html,
        'ytInitialPlayerResponse',
      );
      if (meta is Map) {
        final details = meta['microformat'];
        if (details is Map) {
          final renderer = details['microformatDataRenderer'];
          if (renderer is Map && renderer['title'] is String) {
            title = _cleanPlaylistTitle(renderer['title'] as String);
          }
        }
      }
    }
    if (requests.isEmpty) {
      throw StateError('YouTube Music returned no playlist tracks');
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    return ImportedPlaylist(
      name:
          'YouTube Music - ${title?.trim().isNotEmpty == true ? title : listId}',
      tracks: tracks,
    );
  }

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static bool _looksLikeCaptchaPage(String html) {
    final lower = html.toLowerCase();
    return lower.contains('showcaptcha') ||
        lower.contains('smartcaptcha') ||
        lower.contains('captcha-page') ||
        lower.contains('checkcaptcha') ||
        lower.contains('я не робот') ||
        lower.contains("i'm not a robot");
  }

  static bool _isCaptchaPayload(Object? data) {
    if (data is String) {
      final lower = data.toLowerCase();
      return lower.contains('captcha') ||
          lower.contains('я не робот') ||
          lower.contains("i'm not a robot");
    }
    if (data is Map) {
      final error = '${data['error'] ?? ''} ${data['result'] ?? ''}';
      if (error.toLowerCase().contains('captcha')) return true;
      return data.keys.any(
        (key) => key.toString().toLowerCase().contains('captcha'),
      );
    }
    return false;
  }

  static String _cleanYouTubeTitle(String value) {
    final cleaned = value
        .replaceAll(
          RegExp(
            r'\s*[\(\[][^\)\]]*\b(?:official\s+)?(?:music\s+)?'
            r'(?:video|audio|lyrics?|visualizer|hd|hq)\b[^\)\]]*[\)\]]',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? value.trim() : cleaned;
  }

  static String _cleanYouTubeArtist(String value) {
    final cleaned = value
        .replaceFirst(RegExp(r'\s*[-–—]\s*Topic\s*$', caseSensitive: false), '')
        .trim();
    return cleaned.isEmpty ? value.trim() : cleaned;
  }

  static String _cleanPlaylistTitle(String value) {
    var title = value.trim();
    title = title.replaceAll(
      RegExp(
        r'\s*[-–—|]\s*(?:YouTube Music|YouTube)\s*$',
        caseSensitive: false,
      ),
      '',
    );
    return title.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  Future<ImportedPlaylist> _importYandex(
    Uri uri,
    void Function(int done, int total)? onProgress,
  ) async {
    final requests = <_TrackRequest>[];
    final seen = <String>{};
    String? title;
    String? owner = uri.queryParameters['owner'];
    String? kind = uri.queryParameters['kind'];
    String? uuid =
        uri.queryParameters['playlistUuid'] ?? uri.queryParameters['uuid'];
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < segments.length; i++) {
      if (segments[i] == 'users' && i + 1 < segments.length) {
        owner ??= Uri.decodeComponent(segments[i + 1]);
      }
      if (segments[i] == 'playlists' && i + 1 < segments.length) {
        final raw = Uri.decodeComponent(segments[i + 1]);
        if (raw.startsWith('lk.')) {
          uuid ??= raw.substring(3);
          kind ??= raw;
        } else if (_uuidPattern.hasMatch(raw)) {
          // `music.yandex.ru/playlists/<uuid>` has no owner/kind; the public
          // handler accepts the UUID directly.
          uuid ??= raw;
        } else {
          kind ??= raw;
        }
      }
    }
    var captchaSeen = false;

    void walk(Object? node) {
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;
      final map = node;
      if (owner == null && map['owner'] is num) {
        owner = '${map['owner']}';
      }
      if (kind == null && map['kind'] is String) {
        final value = map['kind'] as String;
        if (value.isNotEmpty && value.length < 128) kind = value;
      }
      if (uuid == null) {
        if (map['playlistUuid'] is String) {
          uuid = map['playlistUuid'] as String;
        } else if (map['uuid'] is String) {
          uuid = map['uuid'] as String;
        }
      }
      final hasPlaylistShape =
          map['title'] is String &&
          (map['tracks'] is List ||
              map['trackIds'] is List ||
              map['trackCount'] is int ||
              map['kind'] == 'playlist');
      if (title == null && hasPlaylistShape) {
        title = (map['title'] as String).trim();
      }
      final mapTitle = map['title'];
      final artists = map['artists'];
      if (mapTitle is String &&
          mapTitle.trim().isNotEmpty &&
          artists is List &&
          artists.isNotEmpty) {
        final names = <String>[];
        for (final artist in artists) {
          if (artist is Map && artist['name'] is String) {
            names.add((artist['name'] as String).trim());
          } else if (artist is String) {
            names.add(artist.trim());
          }
        }
        final artist = names.where((n) => n.isNotEmpty).join(', ');
        if (artist.isNotEmpty) {
          final key = '${artist.toLowerCase()}|${mapTitle.toLowerCase()}';
          if (seen.add(key)) {
            requests.add(_TrackRequest(artist: artist, title: mapTitle.trim()));
          }
        }
      }
      for (final value in map.values) {
        if (value is Map || value is List) walk(value);
      }
    }

    String? html;
    try {
      html = await _fetchText(uri.toString(), headers: _yandexPageHeaders);
      if (_looksLikeCaptchaPage(html)) captchaSeen = true;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final body = error.response?.data?.toString() ?? '';
      if (_looksLikeCaptchaPage(body) ||
          status == 403 ||
          status == 429 ||
          status == 451) {
        captchaSeen = true;
      }
    } catch (_) {
      // Some short/new links have no server-rendered page; the handler below
      // still resolves them.
    }
    if (html != null && !_looksLikeCaptchaPage(html)) {
      Object? state = await _extractJsonAssignment(html, '__INITIAL_STATE__');
      if (state == null) {
        final scripts = RegExp(
          r'<script[^>]*type="application/json"[^>]*>([\s\S]*?)</script>',
        ).allMatches(html);
        for (final match in scripts) {
          try {
            state = await decodeJsonInIsolate(match.group(1) ?? '');
            if (state != null) break;
          } catch (_) {
            // Try the next script block.
          }
        }
      }
      if (state != null) walk(state);
      title ??= _metaTitle(html);
      owner ??=
          _firstGroup(html, r'"owner"\s*:\s*"?(\d+)"?') ??
          _firstGroup(html, r'"owner"\s*:\s*\{\s*"uid"\s*:\s*"?(\d+)"?');
      kind ??= _firstGroup(html, r'"kind"\s*:\s*"([^"]+)"');
      uuid ??=
          _firstGroup(html, r'"playlistUuid"\s*:\s*"([^"]+)"') ??
          _firstGroup(html, r'"uuid"\s*:\s*"([0-9a-fA-F-]{8,})"');
    }

    // Public Yandex Music playlist handler: resolves links whose page is
    // client-rendered (including the `playlists/lk.<uuid>` format).
    if (requests.isEmpty || title == null) {
      final attempts = <String>[];
      if (owner != null && kind != null) {
        final base = StringBuffer()
          ..write('owner=${Uri.encodeQueryComponent(owner!)}');
        if (uuid != null) {
          base.write('&playlistUuid=${Uri.encodeQueryComponent(uuid!)}');
        }
        // Yandex has used both `kind` and `kinds` for the same parameter.
        for (final key in const ['kind', 'kinds']) {
          attempts.add(
            'https://music.yandex.ru/handlers/playlist.jsx'
            '?$base&$key=${Uri.encodeQueryComponent(kind!)}',
          );
        }
      }
      if (uuid != null) {
        attempts.add(
          'https://music.yandex.ru/handlers/playlist.jsx'
          '?playlistUuid=${Uri.encodeQueryComponent(uuid!)}',
        );
        if (kind == null && owner != null) {
          attempts.add(
            'https://music.yandex.ru/handlers/playlist.jsx'
            '?owner=${Uri.encodeQueryComponent(owner!)}'
            '&kind=${Uri.encodeQueryComponent('lk.$uuid')}',
          );
        }
      }
      for (final url in attempts) {
        try {
          final data = await _fetchJson(url, referer: uri.toString());
          if (_isCaptchaPayload(data)) {
            captchaSeen = true;
            continue;
          }
          if (data != null) walk(data);
        } on DioException catch (error) {
          final status = error.response?.statusCode;
          final body = error.response?.data;
          if (status == 403 ||
              status == 429 ||
              status == 451 ||
              _isCaptchaPayload(body)) {
            captchaSeen = true;
          }
        } catch (_) {
          // Try the next handler variant.
        }
        if (requests.isNotEmpty && title != null) break;
      }
    }

    if (requests.isEmpty) {
      if (captchaSeen) throw const YandexCaptchaException();
      throw StateError('Yandex Music returned no playlist tracks');
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    return ImportedPlaylist(
      name:
          'Yandex Music - ${title?.trim().isNotEmpty == true ? title : 'Playlist'}',
      tracks: tracks,
    );
  }

  static String? _firstGroup(String source, String pattern) {
    final match = RegExp(pattern, caseSensitive: false).firstMatch(source);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<Object?> _fetchJson(String url, {String? referer}) async {
    final response = await dio.get<dynamic>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
        connectTimeout: NetworkLimits.soundCloudConnectTimeout,
        receiveTimeout: NetworkLimits.soundCloudReceiveTimeout,
        headers: {
          'User-Agent': NetworkLimits.browserUserAgent,
          'Accept': 'application/json, text/plain, */*',
          'Accept-Language': 'ru,en;q=0.8',
          'Origin': 'https://music.yandex.ru',
          'X-Requested-With': 'XMLHttpRequest',
          'Referer': ?referer,
        },
      ),
    );
    final data = response.data;
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('<')) return trimmed;
      try {
        return await decodeJsonInIsolate(trimmed);
      } catch (_) {
        return null;
      }
    }
    return data;
  }

  Future<ImportedPlaylist> _importSpotify(
    Uri uri,
    void Function(int done, int total)? onProgress,
  ) async {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    String? playlistId;
    for (var i = 0; i < segments.length; i++) {
      if (segments[i] == 'playlist' && i + 1 < segments.length) {
        playlistId = segments[i + 1];
        break;
      }
    }
    if (playlistId == null) {
      throw const FormatException('Spotify link has no playlist id');
    }
    final html = await _fetchText(
      'https://open.spotify.com/embed/playlist/$playlistId',
    );
    final nextDataMatch = RegExp(
      r'<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]*?)</script>',
    ).firstMatch(html);
    Object? state;
    if (nextDataMatch != null) {
      state = await decodeJsonInIsolate(nextDataMatch.group(1)!);
    } else {
      state = await _extractJsonAssignment(html, '__INITIAL_STATE__');
    }
    if (state == null) {
      throw StateError('Could not read the Spotify playlist');
    }
    String? title;
    final requests = <_TrackRequest>[];
    final seen = <String>{};
    void walk(Object? node) {
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;
      final map = node;
      final trackList = map['trackList'] ?? map['trackListEntity'];
      if (title == null && map['name'] is String) {
        final name = (map['name'] as String).trim();
        if (name.isNotEmpty) title = name;
      }
      if (trackList is List) {
        for (final raw in trackList) {
          if (raw is! Map) continue;
          final trackTitle = raw['title'];
          final subtitle = raw['subtitle'];
          if (trackTitle is String && trackTitle.trim().isNotEmpty) {
            final artist = subtitle is String ? subtitle.trim() : '';
            final key = '${artist.toLowerCase()}|${trackTitle.toLowerCase()}';
            if (seen.add(key)) {
              requests.add(
                _TrackRequest(artist: artist, title: trackTitle.trim()),
              );
            }
          }
        }
      }
      for (final value in map.values) {
        if (value is Map || value is List) walk(value);
      }
    }

    walk(state);
    title ??= _metaTitle(html);
    if (requests.isEmpty) {
      throw StateError('Spotify returned no playlist tracks');
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    return ImportedPlaylist(
      name:
          'Spotify - ${title?.trim().isNotEmpty == true ? title : playlistId}',
      tracks: tracks,
    );
  }

  Future<List<SourceTrack>> _resolve(
    List<_TrackRequest> requests,
    void Function(int done, int total)? onProgress,
  ) async {
    final tracks = <SourceTrack>[];
    final seen = <String>{};
    for (var i = 0; i < requests.length; i++) {
      final request = requests[i];
      final found = await _searchOne(request);
      if (found != null) {
        final key = '${found.source}|${found.id}';
        if (seen.add(key)) tracks.add(found);
      }
      onProgress?.call(i + 1, requests.length);
    }
    return tracks;
  }

  Future<SourceTrack?> _searchOne(_TrackRequest request) async {
    for (final source in sources) {
      try {
        final hits = await source
            .searchTracks(request.query, limit: 5)
            .timeout(const Duration(seconds: 8));
        final chosen = _pickMatch(hits, request);
        if (chosen != null) return chosen;
      } catch (_) {
        // Try the next source.
      }
    }
    return null;
  }

  SourceTrack? _pickMatch(List<SourceTrack> hits, _TrackRequest request) {
    final rawWantedTitle = request.title.trim();
    final rawWantedArtist = request.artist.trim();
    final wantedTitle = normalizeForMatch(rawWantedTitle);
    final wantedArtist = normalizeForMatch(rawWantedArtist);
    final wantedIsEdit = hasReuploadMarkers(
      SourceTrack(
        source: '',
        id: '',
        title: rawWantedTitle,
        artist: rawWantedArtist,
      ),
    );

    SourceTrack? best;
    var bestScore = double.negativeInfinity;
    for (final hit in hits) {
      if (hit.isPreview) continue;
      final score = _scoreTextHit(
        hit,
        wantedTitle: wantedTitle,
        wantedArtist: wantedArtist,
        rawWantedArtist: rawWantedArtist,
        wantedIsEdit: wantedIsEdit,
      );
      if (score != null && score > bestScore) {
        bestScore = score;
        best = hit;
      }
    }
    if (best != null) return best;
    for (final hit in hits) {
      if (!hit.isPreview) return hit;
    }
    return hits.isNotEmpty ? hits.first : null;
  }

  /// Scores one search hit for a pasted `Artist - Title` line.
  ///
  /// Returns `null` when the title is not the same song. Exact title and
  /// exact artist are preferred, a hit with cover art beats one without, and
  /// reuploads/remixes/fan edits are pushed down unless the request itself
  /// names such an edit.
  static double? _scoreTextHit(
    SourceTrack hit, {
    required String wantedTitle,
    required String wantedArtist,
    required String rawWantedArtist,
    required bool wantedIsEdit,
  }) {
    final derived = splitArtistTitle(hit.artist, hit.title);
    final uploader = normalizeForMatch(hit.artist);
    final genericUploader =
        uploader.isEmpty ||
        uploader == 'youtube' ||
        uploader == 'youtube music' ||
        uploader == 'topic' ||
        uploader == 'unknown' ||
        uploader == 'unknown artist' ||
        uploader == 'auto-generated by youtube';
    final uploaderMismatch =
        derived != null &&
        !genericUploader &&
        !artistsMatch(hit.artist, derived.artist);
    final candidateArtist =
        derived != null && (genericUploader || uploaderMismatch)
        ? derived.artist
        : hit.artist;
    final candidateTitles = <String>{
      normalizeForMatch(hit.title),
      if (derived != null) normalizeForMatch(derived.title),
    }..removeWhere((title) => title.isEmpty);
    if (candidateTitles.isEmpty) return null;

    var exactTitle = false;
    var titleMatches = wantedTitle.isEmpty;
    var titleScore = 0.0;
    if (wantedTitle.isNotEmpty) {
      for (final title in candidateTitles) {
        if (title == wantedTitle) {
          exactTitle = true;
          break;
        }
      }
      titleMatches =
          exactTitle ||
          candidateTitles.any((title) => titlesSimilar(title, wantedTitle));
      if (titleMatches) titleScore = exactTitle ? 10.0 : 5.0;
    }
    if (!titleMatches) return null;

    var score = titleScore;
    if (wantedArtist.isNotEmpty) {
      final candidateArtistKey = normalizeForMatch(candidateArtist);
      if (candidateArtistKey == wantedArtist) {
        score += 6.0;
      } else if (artistsMatch(candidateArtist, rawWantedArtist)) {
        score += 4.0;
      } else if (candidateArtistKey.isNotEmpty &&
          !genericUploader &&
          !artistsMatch(hit.artist, rawWantedArtist)) {
        // A different artist with a similar song title is usually a cover or
        // an unrelated track with the same name.
        score -= 5.0;
      }
    }
    if (!wantedIsEdit && hasReuploadMarkers(hit)) score -= 6.0;
    if (!wantedIsEdit && uploaderMismatch) score -= 4.0;
    if (isOfficialRelease(hit)) score += 2.0;
    // Prefer hits that already have cover art so the imported playlist tile
    // does not fall back to a placeholder when a better-covered match exists.
    if (hit.artworkUrl?.trim().isNotEmpty == true) score += 2.0;
    score += math.min(2.0, math.log((hit.playCount ?? 0) + 1) / math.ln10);
    return score;
  }

  Future<String> _fetchText(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final response = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
        connectTimeout: NetworkLimits.soundCloudConnectTimeout,
        receiveTimeout: NetworkLimits.soundCloudReceiveTimeout,
        headers: {
          'User-Agent': NetworkLimits.browserUserAgent,
          'Accept': 'text/html,application/xhtml+xml,application/json',
          'Accept-Language': 'ru,en;q=0.8',
          ...headers,
        },
      ),
    );
    final data = response.data;
    return data ?? '';
  }

  /// Reads `marker = {...}` / `marker": {...}` from a page and decodes it.
  static Future<Object?> _extractJsonAssignment(
    String html,
    String marker,
  ) async {
    final index = html.indexOf(marker);
    if (index < 0) return null;
    var start = -1;
    for (var i = index + marker.length; i < html.length; i++) {
      final char = html.codeUnitAt(i);
      if (char == 0x7B || char == 0x5B) {
        start = i;
        break;
      }
      // Do not scan past the end of this script/line searching for the value.
      if (i - (index + marker.length) > 80) return null;
    }
    if (start < 0) return null;
    final end = _matchingBracket(html, start);
    if (end < 0) return null;
    try {
      return await decodeJsonInIsolate(html.substring(start, end + 1));
    } catch (_) {
      return null;
    }
  }

  static int _matchingBracket(String text, int start) {
    final open = text.codeUnitAt(start);
    final close = open == 0x7B ? 0x7D : 0x5D;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final char = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == 0x5C) {
          escaped = true;
        } else if (char == 0x22) {
          inString = false;
        }
        continue;
      }
      if (char == 0x22) {
        inString = true;
      } else if (char == open) {
        depth++;
      } else if (char == close) {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  static String? _runsText(Object? node) {
    if (node is! Map) return null;
    final runs = node['runs'];
    if (runs is List) {
      final text = runs
          .whereType<Map>()
          .map((run) => run['text'])
          .whereType<String>()
          .join()
          .trim();
      if (text.isNotEmpty) return text;
    }
    final simple = node['simpleText'];
    if (simple is String && simple.trim().isNotEmpty) return simple.trim();
    return null;
  }

  static String? _metaTitle(String html) {
    final og = RegExp(
      r'''<meta[^>]+(?:property|name)=["']og:title["'][^>]+content=["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (og != null) return _decodeEntities(og.group(1)!);
    final title = RegExp(
      r'<title[^>]*>([\s\S]*?)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    if (title != null) return _decodeEntities(title.group(1)!).trim();
    return null;
  }

  static String _decodeEntities(String value) {
    return value
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .trim();
  }

  static String _slugTitle(String segment) {
    var value = segment;
    try {
      value = Uri.decodeComponent(value);
    } catch (_) {
      // Keep the raw segment.
    }
    value = value.replaceAll(RegExp(r'[-_]+'), ' ').trim();
    if (value.isEmpty) return '';
    return value
        .split(RegExp(r'\s+'))
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }
}
