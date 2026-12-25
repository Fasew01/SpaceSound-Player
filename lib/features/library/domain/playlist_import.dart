import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/utils/isolate_parse.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart'
    show cleanLyricsText;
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

/// Thrown when a public VK playlist needs a logged-in session.
///
/// Closed VK playlists do not open from a public link; the app never asks for
/// an account and never tries to bypass the login. The UI shows a hint that
/// the track list can be pasted as text instead.
final class VkPrivatePlaylistException implements Exception {
  /// Creates the VK login error.
  const VkPrivatePlaylistException();

  @override
  String toString() => 'VK playlist needs a logged-in session';
}

/// Thrown when Spotify could not be reached from the current network.
///
/// Spotify blocks direct requests from Russia, so a proxy in the app settings
/// is required for the import to work.
final class SpotifyProxyException implements Exception {
  /// Creates the Spotify proxy error.
  const SpotifyProxyException();

  @override
  String toString() => 'Spotify needs a proxy connection';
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
  const _TrackRequest({
    required this.artist,
    required this.title,
    this.duration,
  });

  final String artist;
  final String title;

  /// Track length from the playlist page, when the page shows it.
  final Duration? duration;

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
    this.log,
    this.proxyEnabled = false,
  });

  /// Shared HTTP client with proxy settings.
  final Dio dio;

  /// Diagnostics sink (`AppLogger`). Every network step writes one line, so a
  /// failed import shows the exact place that broke.
  final void Function(String message)? log;

  /// `true` when the app proxy is switched on, for the log header.
  final bool proxyEnabled;

  void _log(String message) => log?.call('playlist import: $message');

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
    'Cookie': 'CONSENT=YES+cb.20210328-17-p0.en+FX+100',
  };

  /// Public WEB client key that the YouTube site itself puts in its calls.
  static const String _youtubeWebKey =
      'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8';

  /// Client version sent to the inner YouTube browse API.
  static const String _youtubeClientVersion = '2.20241201.01.00';

  static const Map<String, String> _youtubeApiHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'Origin': 'https://www.youtube.com',
    'Referer': 'https://www.youtube.com/',
    'X-YouTube-Client-Name': '1',
    'X-YouTube-Client-Version': _youtubeClientVersion,
    'Cookie': 'CONSENT=YES+cb.20210328-17-p0.en+FX+100',
  };

  static const Map<String, String> _yandexPageHeaders = {
    'Referer': 'https://music.yandex.ru/',
    'Origin': 'https://music.yandex.ru',
    'Sec-Fetch-Site': 'same-origin',
    'Sec-Fetch-Mode': 'navigate',
    'Sec-Fetch-Dest': 'document',
    'Upgrade-Insecure-Requests': '1',
  };

  /// Headers the Yandex Music web app sends to `api.music.yandex.ru`.
  ///
  /// The old `music.yandex.ru/handlers/*.jsx` endpoints now return an HTML
  /// 404 page, so the API is the only JSON source that is left.
  static const Map<String, String> _yandexApiHeaders = {
    'x-yandex-music-client': 'YandexMusicWebNext/1.0.0',
    'x-yandex-music-without-invocation-info': '1',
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
    final kind = _platformOf(uri);
    _log('start url=$normalized kind=$kind proxy=$proxyEnabled');

    try {
      if (host.contains('soundcloud.com') ||
          host == 'snd.sc' ||
          host == 'soundcloud.app.goo.gl') {
        return await _importSoundCloud(text);
      }
      if (host.contains('vk.com') ||
          host.contains('vk.ru') ||
          host == 'vk.me' ||
          host == 'm.vk.com') {
        return await _importVk(uri, onProgress);
      }
      if (host.contains('youtube.com') || host.contains('youtu.be')) {
        return await _importYouTube(uri, onProgress);
      }
      if (host.contains('spotify.com')) {
        return await _importSpotify(uri, onProgress);
      }
      if (host.contains('yandex') || uri.path.contains('/music')) {
        return await _importYandex(uri, onProgress);
      }
    } catch (error, stack) {
      _log('failed kind=$kind url=$normalized: $error\n$stack');
      rethrow;
    }
    _log('unsupported link url=$normalized');
    throw FormatException('Unsupported playlist link: $rawUrl');
  }

  /// Short platform name used in the import log.
  static String _platformOf(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host.contains('spotify')) return 'spotify';
    if (host.contains('youtube') || host.contains('youtu.be')) {
      return 'youtube';
    }
    if (host.contains('yandex')) return 'yandex';
    if (host.contains('vk.')) return 'vk';
    if (host.contains('soundcloud') || host == 'snd.sc') return 'soundcloud';
    return 'unknown';
  }

  bool _looksLikeUrl(String text) {
    if (_schemePattern.hasMatch(text)) return true;
    final lower = text.toLowerCase();
    if (RegExp(r'\s').hasMatch(text)) return false;
    return lower.contains('soundcloud.com') ||
        lower.contains('snd.sc') ||
        lower.contains('vk.com') ||
        lower.contains('vk.ru') ||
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
    _log('soundcloud: loading playlist $url');
    final resolved = await soundCloud.resolvePlaylistDetails(url);
    _log('soundcloud: got ${resolved.tracks.length} tracks');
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

  static final RegExp _vkPlaylistPattern = RegExp(
    r'(-?\d+)_(\d+)(?:_([0-9a-zA-Z]+))?',
  );

  /// `owner_id`, `playlist_id` and the access hash of a VK audio playlist.
  ///
  /// Reads `vk.com/music/playlist/-1_2_hash`, `vk.ru/music/album/...`,
  /// `vk.com/audio?act=audio_playlist-1_2_hash` and `?z=audio_playlist...`.
  static String? vkPlaylistRef(Uri uri) {
    final sources = <String>[
      uri.path,
      uri.queryParameters['act'] ?? '',
      uri.queryParameters['z'] ?? '',
    ];
    for (final source in sources) {
      if (source.isEmpty) continue;
      final match = _vkPlaylistPattern.firstMatch(source);
      if (match == null) continue;
      final owner = match.group(1)!;
      final id = match.group(2)!;
      final hash = match.group(3);
      return hash == null ? '${owner}_$id' : '${owner}_${id}_$hash';
    }
    return null;
  }

  Future<ImportedPlaylist> _importVk(
    Uri uri,
    void Function(int done, int total)? onProgress,
  ) async {
    final ref = vkPlaylistRef(uri);
    if (ref == null) {
      throw const FormatException('VK link has no playlist id');
    }
    final urls = <String>[
      'https://m.vk.com/audio?act=audio_playlist$ref',
      'https://vk.com/audio?act=audio_playlist$ref',
      if (uri.path.contains('/music/')) uri.toString(),
    ];
    final requests = <_TrackRequest>[];
    String? title;
    _log('vk: playlist=$ref urls=${urls.length}');
    for (final url in urls) {
      try {
        final html = await _fetchText(
          url,
          label: 'vk page',
          headers: const {
            'Referer': 'https://vk.com/',
            'Accept-Language': 'ru,en;q=0.8',
            'Sec-Fetch-Site': 'same-origin',
            'Sec-Fetch-Mode': 'navigate',
          },
        );
        if (html.trim().isEmpty) continue;
        final parsed = _parseVkPlaylist(html);
        title ??= parsed.title;
        _log(
          'vk: rows=${parsed.requests.length} bytes=${html.length} '
          'login=${html.contains('login') || html.contains('Войти')}',
        );
        if (parsed.requests.isEmpty) continue;
        requests.addAll(parsed.requests);
        break;
      } catch (error) {
        _log('vk: request failed url=$url: $error');
      }
    }
    // A closed playlist or a login wall looks the same: no `.audio_row` rows.
    if (requests.isEmpty) {
      _log('vk: no public tracks for $ref');
      throw const VkPrivatePlaylistException();
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    _log(
      'vk: resolved ${tracks.length} of ${requests.length} tracks '
      '(title=$title)',
    );
    return ImportedPlaylist(
      name: 'VK - ${title?.trim().isNotEmpty == true ? title : 'Playlist'}',
      tracks: tracks,
    );
  }

  /// Reads `.audio_row` blocks of a public VK audio page.
  ///
  /// Each row keeps the track in the `data-audio` JSON attribute
  /// (`[id, ownerId, artist, title, seconds, ...]`); pages without it still
  /// have the `audio_row__performer` and `audio_row__title_inner` spans.
  static ({List<_TrackRequest> requests, String? title}) _parseVkPlaylist(
    String html,
  ) {
    final requests = <_TrackRequest>[];
    final seen = <String>{};
    void add(String artist, String title, {Duration? duration}) {
      final cleanArtist = _stripTags(artist).trim();
      final cleanTitle = _stripTags(title).trim();
      if (cleanTitle.isEmpty) return;
      final key = '${cleanArtist.toLowerCase()}|${cleanTitle.toLowerCase()}';
      if (!seen.add(key)) return;
      requests.add(
        _TrackRequest(
          artist: cleanArtist,
          title: cleanTitle,
          duration: duration,
        ),
      );
    }

    final rowPattern = RegExp(
      r'''<[^>]*class=["'][^"']*\baudio_row\b[^"']*["'][^>]*>''',
      caseSensitive: false,
    );
    final rows = rowPattern.allMatches(html).toList();
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final blockEnd = i + 1 < rows.length ? rows[i + 1].start : html.length;
      final block = html.substring(row.start, blockEnd);
      final performer = RegExp(
        r'''class=["'][^"']*audio_row__performer[^"']*["'][^>]*>([\s\S]*?)</''',
      ).firstMatch(block);
      final trackTitle = RegExp(
        r'''class=["'][^"']*audio_row__title_inner[^"']*["'][^>]*>([\s\S]*?)</''',
      ).firstMatch(block);
      if (performer != null && trackTitle != null) {
        add(
          _decodeEntities(performer.group(1)!),
          _decodeEntities(trackTitle.group(1)!),
        );
        continue;
      }
      final dataMatch = RegExp(r'''data-audio=["']([^"']+)["']''')
          .firstMatch(row.group(0)!);
      if (dataMatch == null) continue;
      try {
        final decoded = jsonDecode(_decodeEntities(dataMatch.group(1)!));
        if (decoded is! List || decoded.length < 4) continue;
        final seconds = decoded.length > 4 && decoded[4] is num
            ? (decoded[4] as num).toInt()
            : 0;
        add(
          '${decoded[2]}',
          '${decoded[3]}',
          duration: seconds > 0 ? Duration(seconds: seconds) : null,
        );
      } catch (_) {
        // Broken row JSON: skip it.
      }
    }
    return (requests: requests, title: _metaTitle(html));
  }

  static String _stripTags(String value) =>
      value.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ');

  /// Playlist id from any YouTube link: `watch?v=..&list=..`,
  /// `music.youtube.com/playlist?list=..`, `youtu.be/..?list=..`,
  /// `youtube.com/playlist?list=..` and links without a scheme.
  static String? youtubeListId(Uri uri) {
    final raw = uri.queryParameters['list'];
    if (raw == null) return null;
    final value = Uri.decodeComponent(raw).trim();
    if (value.isEmpty) return null;
    final match = RegExp(r'[A-Za-z0-9_-]+').firstMatch(value);
    return match?.group(0);
  }

  Future<ImportedPlaylist> _importYouTube(
    Uri uri,
    void Function(int done, int total)? onProgress,
  ) async {
    final listId = youtubeListId(uri);
    if (listId == null || listId.isEmpty) {
      throw const FormatException('YouTube link has no playlist id');
    }
    String? title;
    var requests = <_TrackRequest>[];

    // Stage 1: the public WEB client API returns one JSON answer, so the
    // playlist does not depend on the page markup.
    final api = await _youtubeBrowse(listId);
    if (api != null) {
      final parsed = _parseYouTube(api);
      requests = parsed.requests;
      title = parsed.title;
      _log(
        'youtube: inner API gave ${parsed.requests.length} tracks '
        '(list=$listId title=${parsed.title})',
      );
    }

    // Stage 2: the playlist page with `var ytInitialData = {...}`.
    if (requests.isEmpty) {
      final encodedList = Uri.encodeQueryComponent(listId);
      for (final pageUrl in <String>[
        'https://www.youtube.com/playlist?list=$encodedList',
        'https://music.youtube.com/playlist?list=$encodedList',
      ]) {
        try {
          final html = await _fetchText(
            pageUrl,
            label: 'youtube page',
            headers: _youtubePageHeaders,
          );
          final data = await _extractJsonAssignment(html, 'ytInitialData');
          if (data == null) {
            _log(
              'youtube: no ytInitialData in $pageUrl '
              '(bytes=${html.length}, consent=${html.contains('Before you continue')})',
            );
            continue;
          }
          _log(
            'youtube: ytInitialData found in $pageUrl bytes=${html.length} '
            'videoRenderers=${'playlistVideoRenderer'.allMatches(html).length}',
          );
          final parsed = _parseYouTube(data);
          if (parsed.requests.isEmpty) {
            title ??= parsed.title ?? _metaTitle(html);
            continue;
          }
          requests = parsed.requests;
          title ??= parsed.title;
          break;
        } catch (_) {
          // Try the other YouTube host before giving up on the page.
        }
      }
    }

    if (requests.isEmpty) {
      _log('youtube: no tracks for list=$listId');
      throw StateError('YouTube Music returned no playlist tracks');
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    _log(
      'youtube: resolved ${tracks.length} of ${requests.length} tracks '
      '(title=$title)',
    );
    return ImportedPlaylist(
      name:
          'YouTube Music - ${title?.trim().isNotEmpty == true ? title : listId}',
      tracks: tracks,
    );
  }

  /// Calls `youtubei/v1/browse` with `browseId: VL<listId>`.
  ///
  /// Returns the decoded JSON, or `null` when both hosts refuse the call.
  Future<Object?> _youtubeBrowse(String listId) async {
    final body = jsonEncode({
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': _youtubeClientVersion,
          'hl': 'en',
          'gl': 'US',
        },
      },
      'browseId': 'VL$listId',
    });
    for (final host in const ['www.youtube.com', 'music.youtube.com']) {
      try {
        final response = await dio.post<dynamic>(
          'https://$host/youtubei/v1/browse'
          '?key=$_youtubeWebKey&prettyPrint=false',
          data: body,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: true,
            maxRedirects: 5,
            contentType: Headers.jsonContentType,
            connectTimeout: NetworkLimits.soundCloudConnectTimeout,
            receiveTimeout: NetworkLimits.soundCloudReceiveTimeout,
            headers: {
              'User-Agent': NetworkLimits.browserUserAgent,
              ..._youtubeApiHeaders,
            },
          ),
        );
        final data = response.data;
        _log(
          'youtube: browse $host -> ${response.statusCode} '
          'bytes=${data is String ? data.length : 0}',
        );
        if (response.statusCode != 200 || data is! String) continue;
        if (data.trim().isEmpty) continue;
        final decoded = await decodeJsonInIsolate(data);
        if (decoded is Map) return decoded;
        _log('youtube: browse answer of $host is not a JSON object');
      } catch (error, stack) {
        _log('youtube: browse $host failed: $error\n$stack');
      }
    }
    return null;
  }

  /// Reads `playlistVideoRenderer` records and the playlist title from the
  /// `ytInitialData` JSON of a YouTube playlist answer.
  ({List<_TrackRequest> requests, String? title}) _parseYouTube(Object? data) {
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
          final request = _youtubeRequest(videoTitle, rawArtist);
          if (request != null) {
            final key =
                '${request.artist.toLowerCase()}|'
                '${request.title.toLowerCase()}';
            if (seen.add(key)) {
              requests.add(
                _TrackRequest(
                  artist: request.artist,
                  title: request.title,
                  duration: _youtubeDuration(video['lengthText']),
                ),
              );
            }
          }
        }
      }
      final lockup = map['lockupViewModel'];
      if (lockup is Map) {
        // Current WEB answers use `lockupViewModel` instead of
        // `playlistVideoRenderer`.
        final request = _youtubeLockupRequest(lockup);
        if (request != null) {
          final key =
              '${request.artist.toLowerCase()}|${request.title.toLowerCase()}';
          if (seen.add(key)) requests.add(request);
        }
      }
      for (final value in map.values) {
        if (value is Map || value is List) walk(value);
      }
    }

    walk(data);
    return (requests: requests, title: title);
  }

  /// One entry from a `lockupViewModel` row of the current playlist answer.
  ///
  /// The row keeps the title in `metadata.lockupMetadataViewModel.title
  /// .content` (usually `Song (Video Oficial) - Artist`), the artist in
  /// `metadataRows[0].metadataParts[0].text.content` and the length in a
  /// `thumbnailBadgeViewModel.text` badge such as `3:55`.
  static _TrackRequest? _youtubeLockupRequest(Map lockup) {
    final metadata = lockup['metadata'];
    final lockupMeta = metadata is Map
        ? metadata['lockupMetadataViewModel']
        : null;
    if (lockupMeta is! Map) return null;
    final titleNode = lockupMeta['title'];
    final rawTitle = titleNode is Map && titleNode['content'] is String
        ? (titleNode['content'] as String).trim()
        : '';
    if (rawTitle.isEmpty) return null;
    final artist = _cleanYouTubeArtist(_lockupArtist(lockupMeta));
    final cleaned = _cleanYouTubeTitle(rawTitle);
    var title = cleaned;
    if (cleaned.contains(' - ') || cleaned.contains(' — ')) {
      final match = RegExp(r'\s+[-—–]\s+').firstMatch(cleaned);
      if (match != null) {
        final before = cleaned.substring(0, match.start).trim();
        final after = cleaned.substring(match.end).trim();
        final lowerAfter = after.toLowerCase();
        final lowerArtist = artist.toLowerCase();
        // `Song - Artist` is the YouTube Music order.
        if (lowerArtist.isNotEmpty &&
            (lowerAfter.contains(lowerArtist) ||
                lowerArtist.contains(lowerAfter))) {
          title = before;
        } else if (lowerArtist.isEmpty) {
          title = before;
        }
      }
    }
    if (title.isEmpty) return null;
    final artistName = artist.isEmpty
        ? _splitArtistTitle(cleaned)?.title ?? ''
        : artist;
    return _TrackRequest(
      artist: artistName,
      title: title,
      duration: _lockupDuration(lockup),
    );
  }

  static String _lockupArtist(Map lockupMeta) {
    final metadata = lockupMeta['metadata'];
    final content = metadata is Map
        ? metadata['contentMetadataViewModel']
        : null;
    final rows = content is Map ? content['metadataRows'] : null;
    if (rows is! List || rows.isEmpty) return '';
    final parts = rows.first is Map
        ? (rows.first as Map)['metadataParts']
        : null;
    if (parts is! List) return '';
    for (final part in parts) {
      final text = part is Map ? part['text'] : null;
      if (text is Map && text['content'] is String) {
        final value = (text['content'] as String).trim();
        if (value.isNotEmpty) return value;
      }
    }
    return '';
  }

  static Duration? _lockupDuration(Object? node) {
    Duration? found;
    void walk(Object? current) {
      if (found != null) return;
      if (current is List) {
        for (final item in current) {
          walk(item);
        }
        return;
      }
      if (current is! Map) return;
      final badge = current['thumbnailBadgeViewModel'];
      if (badge is Map && badge['text'] is String) {
        final text = (badge['text'] as String).trim();
        final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$')
            .firstMatch(text);
        if (match != null) {
          final first = int.tryParse(match.group(1) ?? '') ?? 0;
          final second = int.tryParse(match.group(2) ?? '') ?? 0;
          final third = int.tryParse(match.group(3) ?? '');
          found = third == null
              ? Duration(minutes: first, seconds: second)
              : Duration(hours: first, minutes: second, seconds: third);
          return;
        }
      }
      for (final value in current.values) {
        walk(value);
      }
    }

    walk(node);
    return found;
  }

  /// Builds one entry from a video title and its channel name.
  static _TrackRequest? _youtubeRequest(String videoTitle, String rawArtist) {
    var artist = _cleanYouTubeArtist(rawArtist);
    var title = _cleanYouTubeTitle(videoTitle);
    // Uploads that carry `Artist - Title` in the video name and no channel.
    if (artist.isEmpty || artist.toLowerCase() == 'youtube') {
      final split = _splitArtistTitle(title);
      if (split != null) {
        artist = split.artist;
        title = split.title;
      }
    }
    if (title.isEmpty) return null;
    return _TrackRequest(artist: artist, title: title);
  }

  static ({String artist, String title})? _splitArtistTitle(String value) {
    final match = RegExp(r'\s+[-—–]\s+').firstMatch(value);
    if (match == null) return null;
    final artist = value.substring(0, match.start).trim();
    final title = value.substring(match.end).trim();
    if (artist.isEmpty || title.isEmpty) return null;
    return (artist: artist, title: title);
  }

  static Duration? _youtubeDuration(Object? node) {
    final text = node is Map ? _runsText(node) : null;
    if (text == null) return null;
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$')
        .firstMatch(text.trim());
    if (match == null) return null;
    final first = int.tryParse(match.group(1) ?? '') ?? 0;
    final second = int.tryParse(match.group(2) ?? '') ?? 0;
    final third = int.tryParse(match.group(3) ?? '');
    if (third == null) {
      return Duration(minutes: first, seconds: second);
    }
    return Duration(hours: first, minutes: second, seconds: third);
  }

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

  /// Removes upload tags such as `(Official Video)`, `(Audio)`, `[Lyrics]`.
  static String _cleanYouTubeTitle(String value) {
    final cleaned = cleanLyricsText(value)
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
    final ids = _yandexIds(uri);
    String? owner = ids.owner;
    String? kind = ids.kind;
    String? uuid = ids.uuid;
    final requests = <_TrackRequest>[];
    final seen = <String>{};
    String? title;
    var captchaSeen = false;
    _log(
      'yandex: start owner=$owner kind=$kind uuid=$uuid '
      'path=${uri.path}',
    );
    // Warm-up GET keeps the session cookies, so the requests below use the
    // same session as a browser tab.
    final cookies = await _yandexCookies();
    final pageHeaders = <String, String>{
      ..._yandexPageHeaders,
      if (cookies.isNotEmpty) 'Cookie': cookies,
    };

    void take(Object? data) {
      final playlist = _yandexPlaylistObject(data);
      if (playlist == null) return;
      final parsed = _parseYandexPlaylist(playlist);
      title ??= parsed.title;
      owner ??= parsed.owner;
      kind ??= parsed.kind;
      uuid ??= parsed.uuid;
      for (final request in parsed.requests) {
        final key =
            '${request.artist.toLowerCase()}|${request.title.toLowerCase()}';
        if (seen.add(key)) requests.add(request);
      }
      if (parsed.requests.isEmpty) {
        _log(
          'yandex: playlist has no titles (ids=${parsed.trackIds} '
          'owner=$owner kind=$kind uuid=$uuid)',
        );
      }
    }

    Future<bool> fetchApi() async {
      final urls = <String>[];
      if (uuid != null) urls.add(_yandexPlaylistUrl(uuid!));
      if (owner != null && kind != null) {
        urls.add(_yandexOwnerPlaylistUrl(owner!, kind!));
      }
      if (urls.isEmpty) {
        _log('yandex: no api ids in the link');
        return false;
      }
      _log(
        'yandex: api attempts=${urls.length} owner=$owner kind=$kind '
        'uuid=$uuid cookies=${cookies.isNotEmpty}',
      );
      for (final url in urls) {
        try {
          final data = await _fetchJson(
            url,
            referer: uri.toString(),
            cookie: cookies,
            label: 'yandex api',
            extraHeaders: _yandexApiHeaders,
          );
          if (data is String) {
            _log('yandex: api answer is html bytes=${data.length} url=$url');
            if (_looksLikeCaptchaPage(data) || _looksLikeYandexLogin(data)) {
              captchaSeen = true;
            }
            continue;
          }
          if (_isCaptchaPayload(data)) {
            captchaSeen = true;
            continue;
          }
          final before = requests.length;
          take(data);
          _log(
            'yandex: api parsed +${requests.length - before} '
            'total=${requests.length} title=$title url=$url',
          );
        } on DioException catch (error) {
          final status = error.response?.statusCode;
          final body = error.response?.data;
          _log(
            'yandex: api failed type=${error.type.name} status=$status '
            'url=$url',
          );
          if (status == 403 ||
              status == 429 ||
              status == 451 ||
              _isCaptchaPayload(body)) {
            captchaSeen = true;
          }
        } catch (error, stack) {
          _log('yandex: api error url=$url: $error\n$stack');
        }
        if (requests.isNotEmpty && title != null) break;
      }
      return requests.isNotEmpty;
    }

    if (!await fetchApi()) {
      // The page is client-rendered now. Its Next.js RSC payload carries the
      // owner, kind and uuid, which the API needs.
      try {
        final page = await _fetchText(
          uri.toString(),
          label: 'yandex page',
          headers: pageHeaders,
        );
        if (_looksLikeCaptchaPage(page)) {
          captchaSeen = true;
          _log('yandex: captcha page as the playlist page');
        } else {
          final preloaded = await _yandexPagePlaylist(page);
          if (preloaded != null) {
            take(preloaded);
          } else {
            _log(
              'yandex: no preloaded playlist in page '
              'bytes=${page.length}',
            );
          }
          title ??= _metaTitle(page);
          if (requests.isEmpty) await fetchApi();
        }
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        final body = error.response?.data?.toString() ?? '';
        _log('yandex: page failed type=${error.type.name} status=$status');
        if (_looksLikeCaptchaPage(body) ||
            status == 403 ||
            status == 429 ||
            status == 451) {
          captchaSeen = true;
        }
      } catch (error) {
        _log('yandex: page failed: $error');
      }
    }

    if (requests.isEmpty) {
      _log(
        'yandex: no tracks (captcha=$captchaSeen owner=$owner kind=$kind '
        'uuid=$uuid)',
      );
      if (captchaSeen) throw const YandexCaptchaException();
      throw StateError('Yandex Music returned no playlist tracks');
    }
    onProgress?.call(0, requests.length);
    final tracks = await _resolve(requests, onProgress);
    _log(
      'yandex: resolved ${tracks.length} of ${requests.length} tracks '
      '(title=$title)',
    );
    return ImportedPlaylist(
      name:
          'Yandex Music - ${title?.trim().isNotEmpty == true ? title : 'Playlist'}',
      tracks: tracks,
    );
  }

  /// Owner, numeric kind and playlist uuid taken from a Yandex Music link.
  ///
  /// The uuid keeps its `lk.` / `ch.` / `pl.` prefix: Yandex stores the prefix
  /// as part of the uuid.
  static ({String? owner, String? kind, String? uuid}) _yandexIds(Uri uri) {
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
        if (_yandexUuidPattern.hasMatch(raw)) {
          uuid ??= raw;
        } else if (raw.contains('.')) {
          // `1003.<uuid>` keeps the numeric kind and the uuid apart.
          final dot = raw.indexOf('.');
          final head = raw.substring(0, dot);
          if (int.tryParse(head) != null) {
            kind ??= head;
            uuid ??= raw.substring(dot + 1);
          } else {
            uuid ??= raw;
          }
        } else {
          kind ??= raw;
        }
      }
    }
    return (owner: owner, kind: kind, uuid: uuid);
  }

  /// UUID with an optional `lk.` / `ch.` / `pl.` prefix.
  static final RegExp _yandexUuidPattern = RegExp(
    r'^(?:[a-z]{2}\.)?[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static String _yandexPlaylistUrl(String uuid) =>
      'https://api.music.yandex.ru/playlist/'
      '${Uri.encodeComponent(uuid)}?richTracks=true';

  static String _yandexOwnerPlaylistUrl(String owner, String kind) =>
      'https://api.music.yandex.ru/users/'
      '${Uri.encodeComponent(owner)}/playlists/'
      '${Uri.encodeComponent(kind)}?richTracks=true';

  /// The playlist object of an API answer or of an RSC page preload.
  ///
  /// The API puts it at the top level, older answers wrap it in `result`.
  static Map? _yandexPlaylistObject(Object? data) {
    if (data is! Map) return null;
    final result = data['result'];
    if (result is Map) return result;
    final playlist = data['playlist'];
    if (playlist is Map) return playlist;
    return data;
  }

  /// Title and tracks of one Yandex Music playlist object.
  ///
  /// With `richTracks=true` every entry is `{track: {title, artists, ...}}`.
  /// The page preload has ids only, so [trackIds] tells the caller how many
  /// entries still need the API.
  static ({
    String? title,
    String? owner,
    String? kind,
    String? uuid,
    int trackIds,
    List<_TrackRequest> requests,
  })
  _parseYandexPlaylist(Map playlist) {
    final titleValue = playlist['title'];
    final title = titleValue is String && titleValue.trim().isNotEmpty
        ? titleValue.trim()
        : null;
    final uuidValue = playlist['playlistUuid'] ?? playlist['uuid'];
    final uuid = uuidValue is String && uuidValue.trim().isNotEmpty
        ? uuidValue.trim()
        : null;
    final uidValue = playlist['uid'];
    final ownerValue = playlist['owner'];
    String? owner;
    if (uidValue is num) {
      owner = '${uidValue.toInt()}';
    } else if (ownerValue is num) {
      owner = '${ownerValue.toInt()}';
    } else if (ownerValue is Map && ownerValue['uid'] is num) {
      owner = '${(ownerValue['uid'] as num).toInt()}';
    }
    final kindValue = playlist['kind'];
    final kind = kindValue is num
        ? '${kindValue.toInt()}'
        : kindValue is String && kindValue.trim().isNotEmpty
        ? kindValue.trim()
        : null;

    final requests = <_TrackRequest>[];
    final seen = <String>{};
    var trackIds = 0;
    final tracks = playlist['tracks'];
    if (tracks is List) {
      for (final entry in tracks) {
        if (entry is! Map) continue;
        final nested = entry['track'];
        final track = nested is Map ? nested : entry;
        if (nested is! Map) trackIds++; // ids-only entry from the preload
        final rawTitle = track['title'];
        if (rawTitle is! String || rawTitle.trim().isEmpty) continue;
        final names = <String>[];
        final artists = track['artists'];
        if (artists is List) {
          for (final artist in artists) {
            if (artist is Map && artist['name'] is String) {
              names.add((artist['name'] as String).trim());
            } else if (artist is String) {
              names.add(artist.trim());
            }
          }
        }
        final artist = names.where((name) => name.isNotEmpty).join(', ');
        final version = track['version'];
        final suffix = version is String && version.trim().isNotEmpty
            ? ' ${version.trim()}'
            : '';
        final trackTitle = '${rawTitle.trim()}$suffix';
        final key = '${artist.toLowerCase()}|${trackTitle.toLowerCase()}';
        if (!seen.add(key)) continue;
        requests.add(
          _TrackRequest(
            artist: artist,
            title: trackTitle,
            duration: _yandexDuration(track['durationMs']),
          ),
        );
      }
    }
    return (
      title: title,
      owner: owner,
      kind: kind,
      uuid: uuid,
      trackIds: trackIds,
      requests: requests,
    );
  }

  static Duration? _yandexDuration(Object? value) {
    if (value is num && value > 0) {
      return Duration(milliseconds: value.toInt());
    }
    return null;
  }

  /// Playlist of the Next.js RSC payload of a `music.yandex.ru` page.
  ///
  /// The payload sits in `self.__next_f.push([1, "…"])` strings under the key
  /// `preloadedPlaylistByUuid` (shared link) or `preloadedPlaylist`
  /// (`/users/<login>/playlists/<kind>`).
  static Future<Object?> _yandexPagePlaylist(String html) async {
    final buffer = StringBuffer();
    final pushes = RegExp(
      r'self\.__next_f\.push\(\[1,\s*"((?:[^"\\]|\\.)*)"\]\)',
      dotAll: true,
    );
    for (final match in pushes.allMatches(html)) {
      try {
        final chunk = await decodeJsonInIsolate('"${match.group(1)!}"');
        if (chunk is String) buffer.write(chunk);
      } catch (_) {
        // Not a plain string chunk: skip it.
      }
    }
    final text = buffer.isEmpty ? html : buffer.toString();
    for (final key in const [
      '"preloadedPlaylistByUuid"',
      '"preloadedPlaylist"',
    ]) {
      final raw = _balancedObjectAfter(text, key);
      if (raw == null) continue;
      try {
        final decoded = await decodeJsonInIsolate(raw);
        if (decoded is Map) return decoded;
      } catch (_) {
        // Try the next key.
      }
    }
    return null;
  }

  /// The JSON object that follows [key], braces balanced.
  static String? _balancedObjectAfter(String text, String key) {
    final index = text.indexOf(key);
    if (index < 0) return null;
    final start = text.indexOf('{', index);
    if (start < 0) return null;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final char = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == r'\') {
          escaped = true;
        } else if (char == '"') {
          inString = false;
        }
        continue;
      }
      if (char == '"') {
        inString = true;
      } else if (char == '{') {
        depth++;
      } else if (char == '}') {
        depth--;
        if (depth == 0) return text.substring(start, i + 1);
      }
    }
    return null;
  }

  /// Warm-up GET to `yandex.ru`: returns the session cookies for the next
  /// requests of this import. An empty string means the warm-up failed.
  Future<String> _yandexCookies() async {
    try {
      final response = await dio.get<String>(
        'https://yandex.ru',
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: true,
          maxRedirects: 5,
          connectTimeout: NetworkLimits.soundCloudConnectTimeout,
          receiveTimeout: NetworkLimits.soundCloudReceiveTimeout,
          headers: {
            'User-Agent': NetworkLimits.browserUserAgent,
            'Accept': 'text/html,application/xhtml+xml',
            'Accept-Language': 'ru,en;q=0.8',
          },
        ),
      );
      final raw = response.headers.map['set-cookie'];
      if (raw == null || raw.isEmpty) return '';
      final pairs = <String>{};
      for (final line in raw) {
        final value = line.split(';').first.trim();
        if (value.isNotEmpty) pairs.add(value);
      }
      return pairs.join('; ');
    } catch (_) {
      return '';
    }
  }

  static bool _looksLikeYandexLogin(String body) {
    final lower = body.toLowerCase();
    return lower.contains('passport.yandex') ||
        lower.contains('passport.yandex.ru') ||
        lower.contains('войти в аккаунт') ||
        lower.contains('sign in to yandex');
  }

  Future<Object?> _fetchJson(
    String url, {
    String? referer,
    String? cookie,
    String label = 'GET json',
    Map<String, String>? extraHeaders,
  }) async {
    final stopwatch = Stopwatch()..start();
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
          ...?extraHeaders,
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        },
      ),
    );
    final data = response.data;
    final length = data is String ? data.length : 0;
    _log(
      '$label $url -> ${response.statusCode} bytes=$length '
      'in ${stopwatch.elapsedMilliseconds}ms',
    );
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('<')) return trimmed;
      try {
        return await decodeJsonInIsolate(trimmed);
      } catch (error) {
        _log('$label $url: JSON decode failed: $error');
        return null;
      }
    }
    return data;
  }

  /// Playlist id from `open.spotify.com/playlist/<id>`, the embed link and
  /// `spotify:playlist:<id>` style links with a scheme.
  static String? spotifyPlaylistId(Uri uri) {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < segments.length; i++) {
      if (segments[i] != 'playlist') continue;
      if (i + 1 >= segments.length) continue;
      final value = Uri.decodeComponent(segments[i + 1]).trim();
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  Future<ImportedPlaylist> _importSpotify(
    Uri uri,
    void Function(int done, int total)? onProgress,
  ) async {
    final playlistId = spotifyPlaylistId(uri);
    if (playlistId == null) {
      throw const FormatException('Spotify link has no playlist id');
    }

    // The embed page is the v1.7.0 path: it always carries `__NEXT_DATA__`
    // with the full `trackList`. The normal playlist page is the fallback.
    final urls = <String>[
      'https://open.spotify.com/embed/playlist/$playlistId',
      'https://open.spotify.com/playlist/$playlistId',
    ];
    var networkFailed = false;
    var lastError = '';
    for (final url in urls) {
      final html = await _fetchPlaylistPage(
        url,
        networkFailure: () {
          networkFailed = true;
        },
      );
      if (html == null || html.trim().isEmpty) continue;
      final parsed = await _parseSpotifyPage(html);
      if (parsed.geoBlocked) {
        // Spotify answers 451 "not available in your country" without a
        // proxy: this is a network limit, not a broken page.
        _log('spotify: geo-blocked answer from ${Uri.parse(url).path}');
        networkFailed = true;
        continue;
      }
      if (parsed.requests.isEmpty) {
        lastError = 'no trackList in ${Uri.parse(url).path}';
        _log('spotify: $lastError (body=${html.length} bytes)');
        continue;
      }
      _log(
        'spotify: parsed ${parsed.requests.length} tracks from '
        '${Uri.parse(url).path} (title=${parsed.title ?? playlistId})',
      );
      onProgress?.call(0, parsed.requests.length);
      final tracks = await _resolve(parsed.requests, onProgress);
      _log(
        'spotify: resolved ${tracks.length} of ${parsed.requests.length} '
        'tracks to playable sources',
      );
      return ImportedPlaylist(
        name:
            'Spotify - ${parsed.title?.trim().isNotEmpty == true ? parsed.title : playlistId}',
        tracks: tracks,
      );
    }
    if (networkFailed) throw const SpotifyProxyException();
    throw StateError(
      lastError.isEmpty ? 'Spotify returned no playlist tracks' : lastError,
    );
  }

  /// Fetches one Spotify page and reports a connection failure.
  Future<String?> _fetchPlaylistPage(
    String url, {
    required void Function() networkFailure,
  }) async {
    try {
      final html = await _fetchText(
        url,
        label: 'spotify page',
        headers: const {
          'Referer': 'https://open.spotify.com/',
          'Accept-Language': 'en,ru;q=0.8',
          'Sec-Fetch-Site': 'same-origin',
          'Sec-Fetch-Mode': 'navigate',
        },
      );
      if (html.trim().isEmpty) {
        _log('spotify: empty body from $url');
        return null;
      }
      return html;
    } on DioException catch (error) {
      // A proxy may be off while a system-level DPI bypass still lets the
      // request through, so the error is raised only after the real attempt.
      if (_isNetworkFailure(error)) networkFailure();
      _log(
        'spotify: request failed ${error.type.name} '
        'status=${error.response?.statusCode} url=$url',
      );
      return null;
    } catch (error) {
      _log('spotify: request failed url=$url: $error');
      return null;
    }
  }

  Future<({List<_TrackRequest> requests, String? title, bool geoBlocked})>
  _parseSpotifyPage(String html) async {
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
      _log(
        'spotify: no __NEXT_DATA__ (body=${html.length} bytes, '
        'hasInitialState=${html.contains('__INITIAL_STATE__')})',
      );
      return (
        requests: const <_TrackRequest>[],
        title: null,
        geoBlocked: false,
      );
    }
    final geoBlocked = _isSpotifyGeoBlocked(html, state);

    // The embed page keeps the data in `state.data.entity`, the normal page
    // in `state.data.defaultData.entity`.
    final entity = _spotifyEntity(state);
    final title = entity?['name'] is String
        ? (entity!['name'] as String).trim()
        : _metaTitle(html);
    var requests = _spotifyRequests(entity?['trackList']);
    if (requests.isEmpty) {
      // Last resort: any `trackList` of the page.
      final found = <Object?>[];
      void walk(Object? node) {
        if (node is List) {
          for (final item in node) {
            walk(item);
          }
          return;
        }
        if (node is! Map) return;
        final list = node['trackList'] ?? node['trackListEntity'];
        if (list is List) found.addAll(list);
        for (final value in node.values) {
          if (value is Map || value is List) walk(value);
        }
      }

      walk(state);
      requests = _spotifyRequests(found);
    }
    return (requests: requests, title: title, geoBlocked: geoBlocked);
  }

  /// `true` when Spotify refuses the page by country.
  ///
  /// The embed page then carries `pageProps.status = 451` and the title
  /// "Sorry, that's not currently available."
  static bool _isSpotifyGeoBlocked(String html, Object? state) {
    if (html.contains('not available in your country') ||
        html.contains('not currently available')) {
      return true;
    }
    final props = state is Map ? state['props'] : null;
    final pageProps = props is Map ? props['pageProps'] : null;
    if (pageProps is Map && pageProps['status'] is num) {
      final status = (pageProps['status'] as num).toInt();
      if (status == 451) return true;
    }
    return false;
  }

  static bool _isNetworkFailure(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return true;
      case DioExceptionType.transformTimeout:
      case DioExceptionType.badResponse:
      case DioExceptionType.badCertificate:
      case DioExceptionType.cancel:
      case DioExceptionType.unknown:
        return false;
    }
  }

  static Map? _spotifyEntity(Object? state) {
    final props = state is Map ? state['props'] : null;
    final pageProps = props is Map ? props['pageProps'] : null;
    final pageState = pageProps is Map ? pageProps['state'] : null;
    final data = pageState is Map ? pageState['data'] : null;
    if (data is! Map) return null;
    final entity = data['entity'];
    if (entity is Map) return entity;
    final defaultData = data['defaultData'];
    if (defaultData is Map) {
      final inner = defaultData['entity'];
      if (inner is Map) return inner;
    }
    return null;
  }

  /// Rows of a Spotify `trackList`: `title` is the track, `subtitle` is the
  /// artist and `duration` is the length in milliseconds.
  static List<_TrackRequest> _spotifyRequests(Object? trackList) {
    if (trackList is! List) return const <_TrackRequest>[];
    final requests = <_TrackRequest>[];
    final seen = <String>{};
    for (final raw in trackList) {
      if (raw is! Map) continue;
      final trackTitle = raw['title'];
      final subtitle = raw['subtitle'];
      if (trackTitle is! String || trackTitle.trim().isEmpty) continue;
      final artist = subtitle is String ? subtitle.trim() : '';
      final key = '${artist.toLowerCase()}|${trackTitle.toLowerCase()}';
      if (!seen.add(key)) continue;
      final millis = (raw['duration'] as num?)?.toInt();
      requests.add(
        _TrackRequest(
          artist: artist,
          title: trackTitle.trim(),
          duration: millis != null && millis > 0
              ? Duration(milliseconds: millis)
              : null,
        ),
      );
    }
    return requests;
  }

  Future<List<SourceTrack>> _resolve(
    List<_TrackRequest> requests,
    void Function(int done, int total)? onProgress,
  ) async {
    final tracks = <SourceTrack>[];
    final seen = <String>{};
    _log('resolve: ${requests.length} entries to match');
    for (var i = 0; i < requests.length; i++) {
      final request = requests[i];
      final found = await _searchOne(request);
      if (found != null) {
        final key = '${found.source}|${found.id}';
        if (seen.add(key)) tracks.add(found);
      } else {
        _log('resolve: no match for "${request.artist} - ${request.title}"');
      }
      onProgress?.call(i + 1, requests.length);
    }
    _log('resolve: ${tracks.length} of ${requests.length} matched');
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
        wantedDuration: request.duration,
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
    Duration? wantedDuration,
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
    // A length from the playlist page separates the right edit from covers.
    if (wantedDuration != null &&
        wantedDuration > Duration.zero &&
        hit.duration != null &&
        hit.duration! > Duration.zero) {
      final diff = (hit.duration!.inSeconds - wantedDuration.inSeconds).abs();
      if (diff <= 5) {
        score += 1.5;
      } else if (diff > 30) {
        score -= 1.5;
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
    String label = 'GET',
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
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
      final data = response.data ?? '';
      _log(
        '$label $url -> ${response.statusCode} bytes=${data.length} '
        'in ${stopwatch.elapsedMilliseconds}ms',
      );
      return data;
    } on DioException catch (error) {
      _log(
        '$label $url FAILED in ${stopwatch.elapsedMilliseconds}ms '
        'type=${error.type.name} status=${error.response?.statusCode} '
        'error=${error.message}',
      );
      rethrow;
    }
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
