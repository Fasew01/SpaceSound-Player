import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

final class _BlockedAdapter implements HttpClientAdapter {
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

final class _FailingSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      throw StateError('mirror down');
}

final class _CountingSource implements MusicSource {
  _CountingSource(this.uri);

  final Uri uri;
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    calls++;
    return uri;
  }
}

void main() {
  test('default recheck interval is 10 minutes', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(
      container.read(adaptiveRecheckIntervalProvider),
      const Duration(minutes: 10),
    );
  });

  test('refresh records availability, ping and error text', () async {
    final counts = <AdaptiveSourceKind, int>{};
    final container = ProviderContainer(
      overrides: [
        adaptiveProbesProvider.overrideWithValue({
          AdaptiveSourceKind.youtube: () async {
            counts.update(
              AdaptiveSourceKind.youtube,
              (v) => v + 1,
              ifAbsent: () => 1,
            );
            await Future<void>.delayed(const Duration(milliseconds: 15));
            return true;
          },
          AdaptiveSourceKind.soundcloud: () async {
            counts.update(
              AdaptiveSourceKind.soundcloud,
              (v) => v + 1,
              ifAbsent: () => 1,
            );
            throw StateError('soundcloud blocked');
          },
          AdaptiveSourceKind.rusmp3: () async {
            counts.update(
              AdaptiveSourceKind.rusmp3,
              (v) => v + 1,
              ifAbsent: () => 1,
            );
            return false;
          },
          AdaptiveSourceKind.audius: () async {
            counts.update(
              AdaptiveSourceKind.audius,
              (v) => v + 1,
              ifAbsent: () => 1,
            );
            return true;
          },
        }),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(adaptiveSourceScorerProvider.notifier);
    await notifier.refresh();
    final state = container.read(adaptiveSourceScorerProvider);

    expect(state.lastChecked, isNotNull);
    expect(state.refreshing, isFalse);
    expect(state.statusOf(AdaptiveSourceKind.youtube)?.available, isTrue);
    expect(
      state.statusOf(AdaptiveSourceKind.youtube)?.latencyMs,
      greaterThanOrEqualTo(0),
    );
    expect(state.statusOf(AdaptiveSourceKind.soundcloud)?.available, isFalse);
    expect(
      state.statusOf(AdaptiveSourceKind.soundcloud)?.error,
      contains('soundcloud blocked'),
    );
    expect(state.statusOf(AdaptiveSourceKind.rusmp3)?.available, isFalse);
    expect(state.statusOf(AdaptiveSourceKind.audius)?.available, isTrue);
    expect(counts.values, everyElement(1));
  });

  test(
    'YouTube Music is first; down sources move behind healthy ones',
    () async {
      final probes = <AdaptiveSourceKind, bool>{
        AdaptiveSourceKind.youtube: true,
        AdaptiveSourceKind.soundcloud: false,
        AdaptiveSourceKind.rusmp3: true,
        AdaptiveSourceKind.audius: true,
      };
      final container = ProviderContainer(
        overrides: [
          adaptiveProbesProvider.overrideWithValue({
            for (final kind in AdaptiveSourceKind.values)
              kind: () async => probes[kind] ?? true,
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(adaptiveSourceScorerProvider.notifier);
      await notifier.refresh();

      expect(notifier.streamOrder(SourcePriority.auto), [
        AdaptiveSourceKind.youtube,
        AdaptiveSourceKind.rusmp3,
        AdaptiveSourceKind.audius,
        AdaptiveSourceKind.soundcloud,
      ]);

      // YouTube and SoundCloud are down: RusMp3 leads, YouTube stays in the
      // list only as the last resort.
      probes[AdaptiveSourceKind.youtube] = false;
      await notifier.refresh();
      expect(notifier.streamOrder(SourcePriority.auto), [
        AdaptiveSourceKind.rusmp3,
        AdaptiveSourceKind.audius,
        AdaptiveSourceKind.youtube,
        AdaptiveSourceKind.soundcloud,
      ]);
    },
  );

  test('rechecks periodically and cancels the timer on dispose', () async {
    var youtubeChecks = 0;
    final container = ProviderContainer(
      overrides: [
        adaptiveRecheckIntervalProvider.overrideWithValue(
          const Duration(milliseconds: 40),
        ),
        adaptiveProbesProvider.overrideWithValue({
          AdaptiveSourceKind.youtube: () async {
            youtubeChecks++;
            return true;
          },
          AdaptiveSourceKind.soundcloud: () async => true,
          AdaptiveSourceKind.rusmp3: () async => true,
          AdaptiveSourceKind.audius: () async => true,
        }),
      ],
    );
    final notifier = container.read(adaptiveSourceScorerProvider.notifier);
    unawaited(notifier.refresh());
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final checksBeforeDispose = youtubeChecks;
    expect(youtubeChecks, greaterThanOrEqualTo(2));
    expect(container.read(adaptiveSourceScorerProvider).lastChecked, isNotNull);
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(youtubeChecks, checksBeforeDispose);
  });

  test(
    'InnerTube recommendations stay available when audio streams fail',
    () async {
      final container = ProviderContainer(
        overrides: [
          adaptiveProbesProvider.overrideWithValue({
            AdaptiveSourceKind.youtubeMusic: () async => true,
            AdaptiveSourceKind.youtube: () async => true,
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(adaptiveSourceScorerProvider.notifier);
      await notifier.refresh();

      notifier.reportStreamAvailability(
        AdaptiveSourceKind.youtube,
        available: false,
        error: 'googlevideo 403',
      );
      final state = container.read(adaptiveSourceScorerProvider);
      expect(state.isAvailable(AdaptiveSourceKind.youtube), isFalse);
      expect(state.isAvailable(AdaptiveSourceKind.youtubeMusic), isTrue);

      // Recommendation-only kind never enters the audio stream order.
      expect(
        notifier.streamOrder(SourcePriority.auto),
        isNot(contains(AdaptiveSourceKind.youtubeMusic)),
      );
    },
  );

  test('scorer statuses are persisted and restored from settings', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs: prefs);

    final first = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        adaptiveProbesProvider.overrideWithValue({
          AdaptiveSourceKind.youtubeMusic: () async => false,
          AdaptiveSourceKind.youtube: () async => false,
          AdaptiveSourceKind.soundcloud: () async => true,
          AdaptiveSourceKind.rusmp3: () async => false,
          AdaptiveSourceKind.audius: () async => false,
        }),
      ],
    );
    final notifier = first.read(adaptiveSourceScorerProvider.notifier);
    await notifier.refresh();
    await notifier.persist();
    first.dispose();

    final second = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(settings)],
    );
    addTearDown(second.dispose);
    final restored = second.read(adaptiveSourceScorerProvider);
    expect(restored.isAvailable(AdaptiveSourceKind.youtubeMusic), isFalse);
    expect(restored.isAvailable(AdaptiveSourceKind.youtube), isFalse);
    expect(restored.isAvailable(AdaptiveSourceKind.soundcloud), isTrue);
    expect(restored.isAvailable(AdaptiveSourceKind.rusmp3), isFalse);
  });

  test('resolver skips sources the scorer marked unavailable', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs: prefs);
    final youtube = _CountingSource(Uri.parse('https://yt.example/a.mp3'));
    final soundCloud = _CountingSource(Uri.parse('https://sc.example/a.mp3'));
    final rusMp3 = _CountingSource(Uri.parse('https://rus.example/a.mp3'));
    final audius = _CountingSource(Uri.parse('https://aud.example/a.mp3'));

    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        youtubeMusicSourceProvider.overrideWithValue(
          YouTubeMusicSource(dio: Dio()..httpClientAdapter = _BlockedAdapter()),
        ),
        soundCloudSourceProvider.overrideWith((ref) async => soundCloud),
        rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
        audiusSourceProvider.overrideWith((ref) async => audius),
        pipedSourceProvider.overrideWith((ref) async => _FailingSource()),
        invidiousSourceProvider.overrideWith((ref) async => _FailingSource()),
        adaptiveProbesProvider.overrideWithValue({
          AdaptiveSourceKind.youtube: () async => false,
          AdaptiveSourceKind.soundcloud: () async => false,
          AdaptiveSourceKind.rusmp3: () async => true,
          AdaptiveSourceKind.audius: () async => false,
        }),
      ],
    );
    addTearDown(container.dispose);

    await container.read(adaptiveSourceScorerProvider.notifier).refresh();
    // No network in the test: piped/invidious fail quickly.
    final resolved = await container.read(sourcedPlaybackResolverProvider)(
      const TrackRef(source: 'youtube', sourceId: 'yt1'),
    );

    expect(resolved.source, 'rusmp3');
    expect(resolved.uri.toString(), 'https://rus.example/a.mp3');
    expect(youtube.calls, 0);
    expect(soundCloud.calls, 0);
    expect(audius.calls, 0);
    expect(rusMp3.calls, 1);
  });
}
