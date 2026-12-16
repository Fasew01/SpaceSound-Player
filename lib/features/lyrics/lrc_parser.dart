/// One timed lyric line.
final class LyricsLine {
  /// Creates a line.
  const LyricsLine(this.time, this.text);

  /// When the line starts.
  final Duration time;

  /// Line text.
  final String text;
}

/// Lyrics of a track: timed lines or a plain block of text.
final class Lyrics {
  /// Creates lyrics.
  const Lyrics({required this.lines, this.plain});

  /// Timed lines, sorted by time. Empty for plain lyrics.
  final List<LyricsLine> lines;

  /// Plain text, used when [lines] is empty.
  final String? plain;

  /// `true` when the lines can be highlighted during playback.
  bool get isSynced => lines.isNotEmpty;

  /// `true` when there is nothing to show.
  bool get isEmpty => lines.isEmpty && (plain == null || plain!.isEmpty);
}

/// Parses LRC text into timed lines (spec 8.5).
abstract final class LrcParser {
  static final RegExp _timeTag = RegExp(
    r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]',
  );

  /// Reads `[mm:ss.xx]` tags. Lines without a tag (metadata) are skipped.
  static List<LyricsLine> parse(String source) {
    final lines = <LyricsLine>[];
    for (final raw in source.split('\n')) {
      final matches = _timeTag.allMatches(raw).toList();
      if (matches.isEmpty) continue;
      final text = raw.replaceAll(_timeTag, '').trim();
      for (final match in matches) {
        final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
        final fraction = match.group(3);
        var millis = 0;
        if (fraction != null) {
          millis = switch (fraction.length) {
            1 => int.parse(fraction) * 100,
            2 => int.parse(fraction) * 10,
            _ => int.parse(fraction.substring(0, 3)),
          };
        }
        lines.add(
          LyricsLine(
            Duration(minutes: minutes, seconds: seconds, milliseconds: millis),
            text,
          ),
        );
      }
    }
    lines.sort((a, b) => a.time.compareTo(b.time));
    return lines;
  }

  /// Index of the line that is playing at [position], or `-1`.
  ///
  /// Uses binary search over the sorted lines, so forward and backward seeks
  /// both find the exact line for the current position.
  static int currentIndex(List<LyricsLine> lines, Duration position) {
    var low = 0;
    var high = lines.length - 1;
    var index = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].time <= position) {
        index = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return index;
  }
}
