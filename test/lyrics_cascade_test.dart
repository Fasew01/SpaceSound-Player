import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/lyrics/genius_client.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_cache_repository.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

final class _FakeSource implements LyricsSource {
  _FakeSource({required this.id, required this.providesSynced, this.result});

  @override
  final String id;

  @override
  final bool providesSynced;

  final Lyrics? result;
  int calls = 0;

  @override
  Future<Lyrics?> fetchLyrics({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    calls++;
    return result;
  }
}

void main() {
  group('LyricsCascade', () {
    test('synced LRC beats plain text from an earlier synced source', () async {
      final plainSource = _FakeSource(
        id: 'lrclib-plain',
        providesSynced: true,
        result: const Lyrics(lines: [], plain: 'plain text'),
      );
      final syncedSource = _FakeSource(
        id: 'lrclib-synced',
        providesSynced: true,
        result: Lyrics(
          lines: LrcParser.parse('[00:01.00]Hello\n[00:02.00]World'),
        ),
      );
      final genesis = _FakeSource(
        id: 'genius',
        providesSynced: false,
        result: const Lyrics(lines: [], plain: 'genius text'),
      );
      final cascade = LyricsCascade([plainSource, syncedSource, genesis]);

      final result = await cascade.resolve(title: 'Song', artist: 'Artist');

      expect(result?.isSynced, isTrue);
      expect(plainSource.calls, 1);
      expect(syncedSource.calls, 1);
      expect(genesis.calls, 0);
    });

    test('plain text is returned only after all synced sources fail', () async {
      final plainSource = _FakeSource(
        id: 'lrclib',
        providesSynced: true,
        result: const Lyrics(lines: [], plain: 'short'),
      );
      final syncedEmpty = _FakeSource(id: 'lrclib-2', providesSynced: true);
      final genius = _FakeSource(
        id: 'genius',
        providesSynced: false,
        result: const Lyrics(lines: [], plain: 'longer genius lyrics text'),
      );
      final cascade = LyricsCascade([plainSource, syncedEmpty, genius]);

      final result = await cascade.resolve(title: 'Song', artist: 'Artist');

      expect(result?.isSynced, isFalse);
      expect(result?.plain, 'longer genius lyrics text');
      expect(genius.calls, 1);
    });
  });

  group('GeniusLyricsProvider HTML parser', () {
    test('extracts lyrics, converts br and decodes entities', () {
      const html = '''
<html><body>
<div data-lyrics-container="true" class="Lyrics__Container-sc">
  First line<br>Second &amp; third<br/>
  <div data-testid="inline">Nested line</div>
  &quot;Quoted&quot; &#39;line&#39; &nbsp;end
</div>
<div class="other">Not lyrics</div>
</body></html>
''';
      final text = GeniusLyricsProvider.parseHtml(html);

      expect(text, isNotNull);
      expect(text, contains('First line\nSecond & third'));
      expect(text, contains('Nested line'));
      expect(text, contains('"Quoted" \'line\''));
      expect(text, isNot(contains('Not lyrics')));
    });

    test('returns null when there is no lyrics container', () {
      expect(
        GeniusLyricsProvider.parseHtml('<html><body>none</body></html>'),
        isNull,
      );
    });

    test('picks the hit that matches title and artist', () {
      final hits = [
        (url: 'https://genius.com/a', title: 'Other Song', artist: 'Other'),
        (url: 'https://genius.com/b', title: 'My Song', artist: 'Daft Punk'),
      ];
      final best = GeniusLyricsProvider.pickBestHit(
        hits,
        title: 'My Song',
        artist: 'Daft Punk',
      );
      expect(best?.url, 'https://genius.com/b');
    });
  });

  group('lyrics cache', () {
    test(
      'cached plain lyrics upgrade to synced when a source finds LRC',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final cache = LyricsCacheRepository(db);
        const track = SourceTrack(
          source: 'youtube',
          id: 'v1',
          title: 'Song',
          artist: 'Artist',
        );
        await cache.write(
          track.source,
          track.id,
          const Lyrics(lines: [], plain: 'old plain'),
        );
        final cascade = LyricsCascade([
          _FakeSource(
            id: 'lrclib',
            providesSynced: true,
            result: Lyrics(lines: LrcParser.parse('[00:01.00]Synced')),
          ),
        ]);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            lyricsCascadeProvider.overrideWithValue(cascade),
          ],
        );
        addTearDown(container.dispose);

        final lyrics = await container.read(lyricsProvider(track).future);

        expect(lyrics?.isSynced, isTrue);
        final stored = await cache.read(track.source, track.id);
        expect(stored?.isSynced, isTrue);
      },
    );
  });
}
