/// Helpers that upgrade low-resolution artwork URLs and provide safe fallbacks.
library;

final RegExp _soundCloudSuffix = RegExp(
  r'-(?:large|badge|small|tiny|mini|crop|t\d+x\d+)\.(jpe?g|png|webp)(\?.*)?$',
  caseSensitive: false,
);

final RegExp _youtubeFile = RegExp(
  r'/(?:vi|vi_webp)/([^/]+)/(?:default|mqdefault|hqdefault|sddefault|maxresdefault)\.(?:jpe?g|webp)(\?.*)?$',
  caseSensitive: false,
);

final RegExp _googleQuality = RegExp(
  r'=(?:w\d+(?:-h\d+)?|s\d+)(?:-[a-z0-9-]+)*$',
  caseSensitive: false,
);

/// SoundCloud artwork at 500x500 instead of the 100x100 `-large` preview.
String upgradeSoundCloudArtwork(String url) {
  if (url.isEmpty) return url;
  if (url.toLowerCase().contains('-t500x500.')) return url;
  return url.replaceFirstMapped(_soundCloudSuffix, (match) {
    final extension = match.group(1)!.toLowerCase() == 'png' ? 'png' : 'jpg';
    final query = match.group(2) ?? '';
    return '-t500x500.$extension$query';
  });
}

/// YouTube thumbnail in the best available size, optionally built from the
/// video id when the source returned no URL.
String? upgradeYouTubeThumbnail(String? url, {String? videoId}) {
  final raw = (url ?? '').trim();
  if (raw.isEmpty) {
    if (videoId == null || videoId.isEmpty) return null;
    return 'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg';
  }
  final uri = Uri.tryParse(raw);
  final host = uri?.host.toLowerCase() ?? '';
  final youtubeMatch = _youtubeFile.firstMatch(raw);
  if (host.contains('ytimg.com') || youtubeMatch != null) {
    if (youtubeMatch != null) {
      final id = videoId ?? youtubeMatch.group(1) ?? '';
      final query = youtubeMatch.group(2) ?? '';
      return id.isEmpty
          ? raw.replaceFirstMapped(
              _youtubeFile,
              (match) => '/maxresdefault.jpg${match.group(2) ?? ''}',
            )
          : raw.replaceFirstMapped(
              _youtubeFile,
              (_) => '/vi/$id/maxresdefault.jpg$query',
            );
    }
  }
  if (host.contains('googleusercontent.com') || host.contains('ggpht.com')) {
    if (_googleQuality.hasMatch(raw)) {
      return raw.replaceFirstMapped(_googleQuality, (_) => '=w544-h544-l90-rj');
    }
    if (!raw.contains('=w') && !raw.contains('=s')) {
      return '$raw=w544-h544-l90-rj';
    }
  }
  return raw;
}

/// Safe lower-resolution fallback for a cover URL that may return 404.
String? fallbackArtworkUrl(String? url) {
  if (url == null || url.isEmpty) return null;
  final lower = url.toLowerCase();
  if (lower.contains('sndcdn.com') && lower.contains('-t500x500.')) {
    final extension = lower.contains('.png') ? 'png' : 'jpg';
    return url.replaceFirst(
      RegExp(r'-t500x500\.(?:jpe?g|png|webp)', caseSensitive: false),
      '-large.$extension',
    );
  }
  if (lower.contains('ytimg.com') || _youtubeFile.hasMatch(url)) {
    if (lower.contains('maxresdefault.') || lower.contains('sddefault.')) {
      return url.replaceFirst(
        RegExp(
          r'(?:maxresdefault|sddefault)\.(?:jpe?g|webp)',
          caseSensitive: false,
        ),
        'hqdefault.jpg',
      );
    }
  }
  if ((lower.contains('googleusercontent.com') ||
          lower.contains('ggpht.com')) &&
      lower.contains('=w544')) {
    return url.replaceFirst('=w544-h544-l90-rj', '=w200-h200-l90-rj');
  }
  return null;
}
