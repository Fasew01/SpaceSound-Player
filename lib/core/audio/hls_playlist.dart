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
