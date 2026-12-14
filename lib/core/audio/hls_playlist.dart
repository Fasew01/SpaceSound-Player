/// Initialization segment of a fragmented MP4 playlist (`EXT-X-MAP`).
Uri? playlistInitSegment(String playlist, {required Uri base}) {
  final match = RegExp(r'#EXT-X-MAP:.*URI="([^"]+)"').firstMatch(playlist);
  final value = match?.group(1);
  return value == null ? null : base.resolve(value);
}

/// Media segment addresses, in playback order.
List<Uri> playlistSegments(String playlist, {required Uri base}) => [
  for (final line in playlist.split('\n'))
    if (line.trim().isNotEmpty && !line.trim().startsWith('#'))
      base.resolve(line.trim()),
];

/// `true` when the playlist needs AES decryption before playback.
bool playlistIsEncrypted(String playlist) => playlist
    .split('\n')
    .any(
      (line) =>
          line.trimLeft().startsWith('#EXT-X-KEY') &&
          !line.contains('METHOD=NONE'),
    );

/// Rewrites a HLS playlist so every URI points where [map] says.
///
/// [base] resolves relative segment addresses. Unknown directives are kept.
String rewritePlaylist({
  required String playlist,
  required Uri base,
  required String Function(Uri target) map,
}) {
  final output = <String>[];
  for (final line in playlist.split('\n')) {
    final trimmed = line.trimRight();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('#EXT-X-KEY') || trimmed.startsWith('#EXT-X-MAP')) {
      final match = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
      if (match != null) {
        final target = base.resolve(match.group(1)!);
        output.add(
          trimmed.replaceFirst(match.group(0)!, 'URI="${map(target)}"'),
        );
        continue;
      }
    }
    if (trimmed.startsWith('#')) {
      output.add(trimmed);
      continue;
    }
    output.add(map(base.resolve(trimmed)));
  }
  return '${output.join('\n')}\n';
}
