import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';

/// Checks that an audio stream URL is usable before it goes to the player.
abstract final class StreamProbe {
  /// `true` when [uri] is not empty and its expiry time is still valid.
  ///
  /// YouTube links carry an `expire` query parameter with a Unix timestamp in
  /// seconds. A link without it is accepted; other checks decide.
  static bool isFresh(Uri uri) {
    if (uri.scheme == 'file') return true;
    if (uri.scheme.isEmpty || uri.host.isEmpty) return false;
    final raw =
        uri.queryParameters['expire'] ??
        uri.queryParameters['exp'] ??
        uri.queryParameters['Expires'];
    if (raw == null) return true;
    final seconds = int.tryParse(raw);
    if (seconds == null || seconds <= 0) return true;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // Reject links that expired or are about to expire.
    return seconds > now + 15;
  }

  /// `true` for an HLS playlist URL (`.m3u8` in path or query).
  static bool isHls(Uri uri) =>
      uri.path.toLowerCase().endsWith('.m3u8') ||
      uri.toString().toLowerCase().contains('.m3u8');

  /// Headers for probing one stream host.
  ///
  /// SoundCloud CDNs expect the browser User-Agent and the SoundCloud
  /// Referer. HLS playlists are plain text: a `Range` header can make some
  /// CDNs reject them, so it is sent only to progressive media URLs.
  static Map<String, String> headersFor(Uri uri) {
    final host = uri.host.toLowerCase();
    final soundCloud = host.contains('soundcloud') || host.contains('sndcdn');
    return <String, String>{
      'User-Agent': NetworkLimits.browserUserAgent,
      'Accept': '*/*',
      if (soundCloud) 'Referer': 'https://soundcloud.com/',
      if (!isHls(uri)) 'Range': 'bytes=0-0',
    };
  }

  /// Sends a tiny ranged request and accepts 2xx answers.
  ///
  /// File URLs from the local HLS bridge are always playable. SoundCloud
  /// HLS playlists answer `200 OK` without a body offset; that is accepted.
  /// Only clear client errors (403, 404, 410) fail.
  static Future<bool> isPlayable(
    Dio dio,
    Uri uri, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (!isFresh(uri)) return false;
    if (uri.scheme == 'file') return true;
    try {
      final response = await dio
          .get<ResponseBody>(
            uri.toString(),
            options: Options(
              responseType: ResponseType.stream,
              receiveTimeout: timeout,
              sendTimeout: timeout,
              validateStatus: (status) => status != null && status < 500,
              headers: headersFor(uri),
            ),
          )
          .timeout(timeout);
      try {
        await response.data?.stream.listen((_) {}).cancel();
      } catch (_) {
        // Closing the probe body is best effort.
      }
      final code = response.statusCode ?? 0;
      if (code == 403 || code == 404 || code == 410) return false;
      return code == 200 ||
          code == 206 ||
          code == 416 ||
          code == 405 ||
          code == 501 ||
          (code > 0 && code < 400);
    } catch (_) {
      return false;
    }
  }
}
