import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/audius/audius_models.dart';
import 'package:spacesound/features/sources/fallback_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

class _FakeSource implements MusicSource {
  _FakeSource(this.tracks, {this.fail = false});

  final List<SourceTrack> tracks;
  final bool fail;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    if (fail) throw StateError('boom');
    return tracks;
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    if (fail) throw StateError('boom');
    return Uri.parse('https://example.com/${ref.sourceId}.mp3');
  }
}

void main() {
  test('parses an Audius track', () {
    final track = AudiusTrack.tryParse({
      'id': 'abc123',
      'title': 'Hello',
      'user': {'name': 'Artist'},
      'duration': 120000,
      'artwork': {'150x150': 'https://img/150.jpg'},
      'genre': 'Electronic',
      'tags': 'edm, house',
      'play_count': 42,
    });

    expect(track, isNotNull);
    expect(track!.id, 'abc123');
    expect(track.artist, 'Artist');
    expect(track.duration, const Duration(milliseconds: 120000));
    expect(track.artworkUrl, 'https://img/150.jpg');
    expect(track.toSourceTrack().source, 'audius');
  });

  test('rejects objects without an id', () {
    expect(AudiusTrack.tryParse({'title': 'x'}), isNull);
  });

  test('fallback source tries the next source', () async {
    final first = _FakeSource(const <SourceTrack>[], fail: true);
    final second = _FakeSource(const [
      SourceTrack(source: 'audius', id: '1', title: 'T', artist: 'A'),
    ]);
    final composite = FallbackMusicSource([first, second]);

    final found = await composite.searchTracks('q');
    expect(found, hasLength(1));
    expect(found.single.source, 'audius');
  });

  test('fallback source resolves through the second source', () async {
    final first = _FakeSource(const <SourceTrack>[], fail: true);
    final second = _FakeSource(const []);
    final composite = FallbackMusicSource([first, second]);

    final uri = await composite.resolveStream(
      const TrackRef(source: 'audius', sourceId: '7'),
    );
    expect(uri.toString(), contains('7.mp3'));
  });
}
