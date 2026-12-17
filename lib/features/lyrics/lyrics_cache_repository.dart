import 'package:drift/drift.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';

/// Reads and writes cached lyrics in the local database.
final class LyricsCacheRepository {
  /// Creates the repository.
  const LyricsCacheRepository(this._db);

  final AppDatabase _db;

  /// Returns cached lyrics, or `null` when nothing is cached.
  Future<Lyrics?> read(String source, String sourceId) async {
    final row =
        await (_db.select(_db.lyricsCache)
              ..where(
                (table) =>
                    table.source.equals(source) &
                    table.sourceId.equals(sourceId),
              )
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return null;
    final lines = row.synced == null || row.synced!.isEmpty
        ? const <LyricsLine>[]
        : LrcParser.parse(row.synced!);
    if (lines.isEmpty && (row.plain == null || row.plain!.isEmpty)) {
      return null;
    }
    return Lyrics(lines: lines, plain: row.plain);
  }

  /// Maximum number of cached lyrics rows kept in the database.
  static const int maxEntries = 500;

  /// Stores [lyrics] for the track and trims the oldest rows over [maxEntries].
  Future<void> write(String source, String sourceId, Lyrics lyrics) async {
    await _db
        .into(_db.lyricsCache)
        .insertOnConflictUpdate(
          LyricsCacheCompanion.insert(
            source: source,
            sourceId: sourceId,
            synced: Value(lyrics.isSynced ? _encode(lyrics.lines) : null),
            plain: Value(lyrics.plain),
            cachedAt: DateTime.now(),
          ),
        );
    await _db.customStatement(
      'DELETE FROM lyrics_cache WHERE (source, source_id) NOT IN '
      '(SELECT source, source_id FROM lyrics_cache '
      'ORDER BY cached_at DESC LIMIT $maxEntries)',
    );
  }

  static String _encode(List<LyricsLine> lines) => lines
      .map(
        (line) =>
            '[${line.time.inMinutes.toString().padLeft(2, '0')}:'
            '${line.time.inSeconds.remainder(60).toString().padLeft(2, '0')}.'
            '${line.time.inMilliseconds.remainder(1000).toString().padLeft(3, '0')}] '
            '${line.text}',
      )
      .join('\n');
}
