import 'dart:async';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Audio engine that records calls and lets a test push state changes.
final class FakeAudioEngine implements AudioEngine {
  final StreamController<Duration> position = StreamController.broadcast();
  final StreamController<Duration?> duration = StreamController.broadcast();
  final StreamController<Duration> buffered = StreamController.broadcast();
  final StreamController<bool> playing = StreamController.broadcast();
  final StreamController<ProcessingState> processing =
      StreamController.broadcast();
  final StreamController<Object> errors = StreamController.broadcast();
  final StreamController<void> completed = StreamController.broadcast();

  final List<TrackRef> loadAttempts = <TrackRef>[];
  final List<TrackRef> loaded = <TrackRef>[];
  final List<Uri> loadedUris = <Uri>[];
  final List<Uri?> preloaded = <Uri?>[];
  final List<Duration?> startAts = <Duration?>[];
  final List<Duration> seeks = <Duration>[];
  final List<double> volumes = <double>[];
  final Set<String> failLoadIds = <String>{};
  final Set<String> failOnceLoadIds = <String>{};
  final Set<String> failUris = <String>{};
  final Map<String, Completer<void>> loadGates = <String, Completer<void>>{};
  bool disposed = false;

  /// When `true`, [play] does not emit a playing event (silent stream start).
  bool silentPlay = false;

  @override
  Stream<Duration> get positionStream => position.stream;
  @override
  Stream<Duration?> get durationStream => duration.stream;
  @override
  Stream<Duration> get bufferedPositionStream => buffered.stream;
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<ProcessingState> get processingStateStream => processing.stream;
  @override
  Stream<Object> get errorStream => errors.stream;
  @override
  Stream<void> get completedStream => completed.stream;

  @override
  Future<void> init() async {}

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  Future<void> load(TrackRef ref, {Duration? startAt}) => loadPrepared(
    ref,
    Uri.parse('https://fake.stream/${ref.source}/${ref.sourceId}'),
    startAt: startAt,
  );

  @override
  Future<void> loadPrepared(TrackRef ref, Uri uri, {Duration? startAt}) async {
    loadAttempts.add(ref);
    final gate = loadGates[ref.sourceId];
    if (gate != null) await gate.future;
    if (failLoadIds.contains(ref.sourceId) ||
        failOnceLoadIds.remove(ref.sourceId) ||
        failUris.contains(uri.toString())) {
      throw StateError('dead stream ${ref.sourceId}');
    }
    loaded.add(ref);
    loadedUris.add(uri);
    startAts.add(startAt);
    duration.add(const Duration(seconds: 205));
  }

  @override
  void preloadNext(Uri? uri) {
    preloaded.add(uri);
  }

  @override
  Future<void> play() async {
    if (!silentPlay) playing.add(true);
  }

  @override
  Future<void> pause() async => playing.add(false);

  @override
  Future<void> stop() async => playing.add(false);

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
  }

  @override
  Future<void> setSpeed(double speed) async {}
}

/// Music source with a fixed answer.
final class FakeMusicSource implements MusicSource {
  FakeMusicSource(this.answer);

  /// Tracks returned by [searchTracks].
  final List<SourceTrack> answer;

  /// Every query the app asked for.
  final List<String> queries = <String>[];

  /// Last query.
  String? lastQuery;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    if (offset == 0) {
      lastQuery = query;
      queries.add(query);
    }
    return answer.skip(offset).take(limit).toList();
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
}
