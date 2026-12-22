import 'package:spacesound/core/config/network_limits.dart';

/// HTTP headers for audio stream requests made by probes and native players.
///
/// Russian MP3 mirrors expect a browser User-Agent and a Referer from their
/// own site. ExoPlayer (`just_audio`) and libmpv (`media_kit`) do not send
/// these by default, so the headers are attached to every stream request.
abstract final class StreamRequestHeaders {
  /// `true` for an HLS playlist URL (`.m3u8` in path or query).
  static bool isHls(Uri uri) =>
      uri.path.toLowerCase().endsWith('.m3u8') ||
      uri.toString().toLowerCase().contains('.m3u8');

  /// Browser headers for [uri]. A `Range` header is added only when
  /// [rangeProbe] is true and the URL is not an HLS playlist.
  static Map<String, String> forUri(Uri uri, {bool rangeProbe = false}) {
    final host = uri.host.toLowerCase();
    final soundCloud = host.contains('soundcloud') || host.contains('sndcdn');
    final muzofond = host.contains('muzofond');
    final hitmotop = host.contains('hitmotop');
    final muzika = host.contains('muzika.fun');
    return <String, String>{
      'User-Agent': NetworkLimits.browserUserAgent,
      'Accept': '*/*',
      if (soundCloud) 'Referer': 'https://soundcloud.com/',
      if (muzofond) 'Referer': 'https://muzofond.fm/',
      if (hitmotop) 'Referer': 'https://hitmotop.com/',
      if (muzika) 'Referer': 'https://muzika.fun/',
      if (rangeProbe && !isHls(uri)) 'Range': 'bytes=0-0',
    };
  }
}
