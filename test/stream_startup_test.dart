import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/stream_resolve_cache.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

const _first = TrackRef(source: 'youtube', sourceId: 'one');

final class _FakeAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '{"playabilityStatus":{"status":"LOGIN_REQUIRED"}}',
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

final class _ScriptedSource implements MusicSource {
  _ScriptedSource(this.handler, {this.tracks = const <SourceTrack>[]});

  final Future<Uri> Function(TrackRef ref) handler;
  final List<SourceTrack> tracks;
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => tracks.skip(offset).take(limit).toList();

  @override
  Future<Uri> resolveStream(TrackRef ref) {
    calls++;
    return handler(ref);
  }
}

void main() {
  group('ResolvedStreamCache', () {
    test('prefetch is consumed once by playback', () async {
      var calls = 0;
      final cache = ResolvedStreamCache(
        resolve: (ref) async {
          calls++;
          return Uri.parse('https://stream.example/${ref.sourceId}/$calls');
        },
      );

      await cache.prefetch(_first);
      final uri = await cache.resolveForPlayback(_first);

      expect(uri.toString(), 'https://stream.example/one/1');
      expect(calls, 1);

      // The entry is consumed: a later resolve asks the network again.
      final again = await cache.resolveForPlayback(_first);
      expect(again.toString(), 'https://stream.example/one/2');
      expect(calls, 2);
    });

    test(
      'playback awaits an in-flight prefetch without a second resolve',
      () async {
        final gate = Completer<Uri>();
        var calls = 0;
        final cache = ResolvedStreamCache(
          resolve: (ref) {
            calls++;
            return gate.future;
          },
        );

        final prefetch = cache.prefetch(_first);
        final playback = cache.resolveForPlayback(_first);
        gate.complete(Uri.parse('https://stream.example/one'));
        await prefetch;

        expect(await playback, Uri.parse('https://stream.example/one'));
        expect(calls, 1);
      },
    );

    test('failed prefetch is ignored and playback resolves again', () async {
      var calls = 0;
      final messages = <String>[];
      final cache = ResolvedStreamCache(
        resolve: (ref) async {
          calls++;
          if (calls == 1) throw StateError('network down');
          return Uri.parse('https://stream.example/${ref.sourceId}/ok');
        },
        log: messages.add,
      );

      await cache.prefetch(_first);
      final uri = await cache.resolveForPlayback(_first);

      expect(uri.toString(), 'https://stream.example/one/ok');
      expect(calls, 2);
      expect(messages.any((line) => line.contains('failed')), isTrue);
    });

    test('expired cache entry resolves fresh', () async {
      var calls = 0;
      final cache = ResolvedStreamCache(
        resolve: (ref) async {
          calls++;
          return Uri.parse('https://stream.example/${ref.sourceId}/$calls');
        },
        ttl: Duration.zero,
      );

      await cache.prefetch(_first);
      final uri = await cache.resolveForPlayback(_first);

      expect(uri.toString(), 'https://stream.example/one/2');
      expect(calls, 2);
    });
  });

  group('YouTube startup chain', () {
    test('slow Invidious does not delay the SoundCloud fallback', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs: prefs);
      final invidiousStarted = Completer<void>();
      final failingYt = YouTubeMusicSource(
        dio: Dio()..httpClientAdapter = _FakeAdapter(),
      );
      final failingPiped = _ScriptedSource(
        (ref) async => throw StateError('Piped HTTP 500'),
      );
      final slowInvidious = _ScriptedSource((ref) {
        if (!invidiousStarted.isCompleted) invidiousStarted.complete();
        return Completer<Uri>().future;
      });
      final soundCloud = _ScriptedSource(
        (ref) async => Uri.parse('https://sc.example/${ref.sourceId}'),
        tracks: const [
          SourceTrack(
            source: 'soundcloud',
            id: 'sc1',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          youtubeMusicSourceProvider.overrideWithValue(failingYt),
          pipedSourceProvider.overrideWith((ref) async => failingPiped),
          invidiousSourceProvider.overrideWith((ref) async => slowInvidious),
          soundCloudSourceProvider.overrideWith((ref) async => soundCloud),
        ],
      );
      addTearDown(container.dispose);

      final resolver = container.read(playbackStreamResolverProvider);
      final stopwatch = Stopwatch()..start();
      final uri = await resolver(
        const TrackRef(
          source: 'youtube',
          sourceId: 'abc',
          title: 'Get Lucky',
          artist: 'Daft Punk',
          duration: Duration(seconds: 248),
        ),
      ).timeout(const Duration(seconds: 2));
      stopwatch.stop();

      expect(uri.toString(), 'https://sc.example/sc1');
      expect(invidiousStarted.isCompleted, isTrue);
      expect(stopwatch.elapsedMilliseconds, lessThan(1500));
    });
  });
}
