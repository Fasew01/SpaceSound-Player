// Live self-test: real SoundCloud streams through the real Windows engine.
//
// Run: flutter test integration_test/live_soundcloud_test.dart -d windows
//
// It uses no mocks: SoundCloudSource, the local HLS bridge and
// MediaKitAudioEngine are the same classes the app runs.

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/audio/media_kit_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('live SoundCloud: play, pause, 5 tracks, like, filters', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final dio = createNetworkClient();
    final proxy = await HlsProxy.start(dio: dio);
    final client = SoundCloudClient(dio: dio);
    final source = SoundCloudSource(client: client, proxy: proxy);
    final engine = MediaKitAudioEngine(resolveStream: source.resolveStream);
    addTearDown(() async {
      await engine.dispose();
      await proxy.close();
      dio.close(force: true);
    });
    await engine.init();

    // 1. Find real, streamable, non-preview tracks.
    final candidates = await _searchRealTracks(source);
    expect(
      candidates.length,
      greaterThanOrEqualTo(5),
      reason: 'SoundCloud search returned too few usable tracks',
    );
    // ignore: avoid_print
    print('live: ${candidates.length} candidates found');

    // 2. First track: resolve, load and start. Position must move.
    final first = candidates.first;
    await _startTrack(engine, first);
    final startedAt = await _positionAfter(engine);
    expect(startedAt, greaterThan(Duration.zero));
    // ignore: avoid_print
    print('live: playing "${first.title}" at $startedAt');

    // 3. Pause: position must stop.
    await engine.pause();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final pausedAt = await _positionAfter(engine);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final laterAt = await _positionAfter(engine);
    expect(
      (laterAt - pausedAt).inMilliseconds,
      lessThan(400),
      reason: 'position kept moving while paused',
    );
    await engine.stop();

    // 4. Switch five tracks in a row. A dead track is skipped, but five must
    //    really play.
    var played = 0;
    final failures = <String>[];
    for (final track in candidates) {
      if (played >= 5) break;
      try {
        await _startTrack(engine, track);
        played++;
        // ignore: avoid_print
        print('live: track $played/5 ok — ${track.title}');
        await engine.stop();
      } catch (error) {
        failures.add('${track.title}: $error');
        // ignore: avoid_print
        print('live: skip ${track.title} — $error');
      }
    }
    expect(
      played,
      5,
      reason:
          'only $played of 5 tracks played:\n'
          '${failures.join('\n')}',
    );

    // 5. Likes and My Space filters through the real providers.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs: prefs);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final container = ProviderContainer.test(
      overrides: [
        databaseProvider.overrideWithValue(db),
        settingsRepositoryProvider.overrideWithValue(settings),
        streamResolverProvider.overrideWith((ref) => source.resolveStream),
        soundCloudSourceProvider.overrideWith((ref) async => source),
      ],
    );

    await container
        .read(mySpaceProvider.notifier)
        .setFilters(mood: Mood.energy);
    final wave = container.read(mySpaceProvider);
    await _waitUntil(
      () => container.read(playbackProvider).playing,
      const Duration(seconds: 25),
      reason: 'wave did not auto-play after a filter change',
    );
    expect(wave.tracks, isNotEmpty, reason: 'wave has no tracks');
    final snapshot = container.read(playbackProvider);
    expect(snapshot.queue, isNotEmpty);
    expect(snapshot.error, isNull, reason: 'playback error: ${snapshot.error}');
    // ignore: avoid_print
    print('live: wave playing "${snapshot.current?.title}"');

    // A second filter change must reset the queue and auto-play again.
    final oldKey = snapshot.current?.id;
    await container
        .read(mySpaceProvider.notifier)
        .setFilters(language: LanguageFilter.foreign);
    await _waitUntil(
      () {
        final now = container.read(playbackProvider);
        return now.playing && now.current != null;
      },
      const Duration(seconds: 25),
      reason: 'wave did not restart after the second filter change',
    );
    // ignore: avoid_print
    print(
      'live: wave restarted, old=$oldKey new='
      '${container.read(playbackProvider).current?.id}',
    );

    // Like the current track, then undo it.
    await container.read(playbackProvider.notifier).toggleLike();
    expect(container.read(playbackProvider).liked, isTrue);
    expect(
      await container.read(likesRepositoryProvider).all(),
      isNotEmpty,
      reason: 'like was not stored',
    );
    await container.read(playbackProvider.notifier).toggleLike();
    expect(container.read(playbackProvider).liked, isFalse);
    // ignore: avoid_print
    print('live: like toggle ok');

    await container.read(playbackProvider.notifier).shutdown();
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('live SoundCloud: every wave filter holds on 5 real tracks', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final dio = createNetworkClient();
    final proxy = await HlsProxy.start(dio: dio);
    final client = SoundCloudClient(dio: dio);
    final source = SoundCloudSource(client: client, proxy: proxy);
    addTearDown(() async {
      await proxy.close();
      dio.close(force: true);
    });

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs: prefs);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final engine = MediaKitAudioEngine(resolveStream: source.resolveStream);
    addTearDown(engine.dispose);
    await engine.init();

    final container = ProviderContainer.test(
      overrides: [
        databaseProvider.overrideWithValue(db),
        settingsRepositoryProvider.overrideWithValue(settings),
        streamResolverProvider.overrideWith((ref) => source.resolveStream),
        soundCloudSourceProvider.overrideWith((ref) async => source),
        audioEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(() async {
      await container.read(playbackProvider.notifier).shutdown();
    });

    final configs =
        <
          ({
            String name,
            Mood mood,
            VocalFilter vocal,
            LanguageFilter language,
            Familiarity familiarity,
          })
        >[
          for (final mood in Mood.values)
            (
              name: 'mood ${mood.name}',
              mood: mood,
              vocal: VocalFilter.any,
              language: LanguageFilter.any,
              familiarity: Familiarity.balance,
            ),
          for (final vocal in VocalFilter.values)
            (
              name: 'vocal ${vocal.name}',
              mood: Mood.energy,
              vocal: vocal,
              language: LanguageFilter.any,
              familiarity: Familiarity.balance,
            ),
          for (final language in LanguageFilter.values)
            (
              name: 'language ${language.name}',
              mood: Mood.energy,
              vocal: VocalFilter.any,
              language: language,
              familiarity: Familiarity.balance,
            ),
          for (final familiarity in Familiarity.values)
            (
              name: 'familiarity ${familiarity.name}',
              mood: Mood.energy,
              vocal: VocalFilter.any,
              language: LanguageFilter.any,
              familiarity: familiarity,
            ),
        ];

    final controller = container.read(mySpaceProvider.notifier);
    final moodFirst = <String, String>{};
    final cjk = RegExp(r'[\u3040-\u30FF\u4E00-\u9FFF\uAC00-\uD7AF]');
    final cyrillic = RegExp(r'[а-яёА-ЯЁ]');

    for (final config in configs) {
      // A like makes Favorites and Discover meaningful.
      if (config.familiarity != Familiarity.balance) {
        final firstWave = container.read(mySpaceProvider).tracks;
        if (firstWave.isNotEmpty) {
          await container.read(likesRepositoryProvider).toggle(firstWave.first);
          container.invalidate(likesProvider);
        }
      }
      await controller
          .setFilters(
            mood: config.mood,
            vocal: config.vocal,
            language: config.language,
            familiarity: config.familiarity,
          )
          .timeout(const Duration(seconds: 90));
      final tracks = container
          .read(mySpaceProvider)
          .tracks
          .take(5)
          .toList(growable: false);
      // ignore: avoid_print
      print(
        'live filter ${config.name}: ${tracks.length} tracks — '
        '${tracks.map((t) => '${t.artist} / ${t.title}').join(' | ')}',
      );
      expect(
        tracks.length,
        greaterThanOrEqualTo(5),
        reason: '${config.name} returned ${tracks.length} tracks',
      );
      for (final track in tracks) {
        final text = '${track.title} ${track.artist}';
        expect(
          passesWaveFilters(
            track,
            mood: config.mood,
            vocal: config.vocal,
            language: config.language,
          ),
          isTrue,
          reason: '${config.name} let through ${track.artist} — ${track.title}',
        );
        if (config.language == LanguageFilter.ru) {
          expect(cjk.hasMatch(text), isFalse, reason: 'CJK in Russian wave');
          expect(
            cyrillic.hasMatch(text),
            isTrue,
            reason: 'no Cyrillic in a Russian wave',
          );
        }
      }
      if (config.familiarity == Familiarity.discover) {
        final liked = await container.read(likesRepositoryProvider).all();
        final likedArtists = liked.map((like) => like.artist.toLowerCase());
        for (final track in tracks) {
          expect(
            likedArtists.contains(track.artist.toLowerCase()),
            isFalse,
            reason: 'Discover returned a liked artist',
          );
        }
      }
      if (config.name.startsWith('mood ')) {
        moodFirst[config.name] = tracks.first.id;
      }
      await container.read(playbackProvider.notifier).pause();
    }
    // Different moods must not give the same first track.
    expect(
      moodFirst.values.toSet().length,
      greaterThanOrEqualTo(3),
      reason: 'Mood filter barely changes the wave: $moodFirst',
    );
  }, timeout: const Timeout(Duration(minutes: 15)));
}

Future<List<SourceTrack>> _searchRealTracks(SoundCloudSource source) async {
  const queries = ['daft punk', 'lofi hip hop', 'chill electronic', 'jazz'];
  final seen = <String>{};
  final result = <SourceTrack>[];
  for (final query in queries) {
    final found = await source.searchTracks(query, limit: 25);
    for (final track in found) {
      final duration = track.duration;
      if (track.isPreview) continue;
      if (duration == null || duration < const Duration(seconds: 60)) continue;
      if (duration > const Duration(minutes: 10)) continue;
      if (!seen.add(track.id)) continue;
      result.add(track);
    }
    if (result.length >= 20) break;
  }
  return result;
}

Future<void> _startTrack(MediaKitAudioEngine engine, SourceTrack track) async {
  final errors = <Object>[];
  final errorSubscription = engine.errorStream.listen(errors.add);
  final started = Completer<void>();
  final positionSubscription = engine.positionStream.listen((position) {
    if (position > Duration.zero && !started.isCompleted) started.complete();
  });
  try {
    await engine.load(track.ref);
    await engine.play();
    await started.future.timeout(const Duration(seconds: 40));
    if (errors.isNotEmpty) {
      throw StateError('engine error: ${errors.first}');
    }
  } finally {
    await positionSubscription.cancel();
    await errorSubscription.cancel();
  }
}

Future<Duration> _positionAfter(MediaKitAudioEngine engine) async {
  final first = await engine.positionStream.first.timeout(
    const Duration(seconds: 5),
    onTimeout: () => Duration.zero,
  );
  return first;
}

Future<void> _waitUntil(
  bool Function() predicate,
  Duration timeout, {
  required String reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError(reason);
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}
