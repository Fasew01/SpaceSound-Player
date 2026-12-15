import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/fallback_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

final class _SlowSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) =>
      Future<Uri>.delayed(const Duration(seconds: 5), () => Uri.parse('slow'));
}

final class _FastSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async => Uri.parse('https://fast');
}

void main() {
  test('resolveStream skips a hanging source after the timeout', () async {
    final source = FallbackMusicSource([
      _SlowSource(),
      _FastSource(),
    ], timeout: const Duration(milliseconds: 100));
    final stopwatch = Stopwatch()..start();

    final uri = await source.resolveStream(
      const TrackRef(source: 'youtube', sourceId: 'x'),
    );
    stopwatch.stop();

    expect(uri.toString(), 'https://fast');
    expect(stopwatch.elapsedMilliseconds, lessThan(1500));
  });
}
