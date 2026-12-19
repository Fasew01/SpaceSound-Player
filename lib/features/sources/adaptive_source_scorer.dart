import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

/// Source kinds watched by [AdaptiveSourceScorer].
///
/// [youtubeMusic] tracks the lightweight InnerTube JSON API used for
/// recommendations and search; [youtube] tracks the direct audio stream
/// (`googlevideo`) used by playback. They are independent: recommendations
/// keep working through InnerTube even when direct audio streams fail.
enum AdaptiveSourceKind { youtube, youtubeMusic, soundcloud, rusmp3, audius }

/// One ping/availability result for a source.
final class SourceStatus {
  /// Creates a status snapshot.
  const SourceStatus({
    required this.available,
    this.latencyMs,
    this.error,
    this.checkedAt,
  });

  /// `true` when the source answered.
  final bool available;

  /// Round-trip time of the probe, when it answered.
  final int? latencyMs;

  /// Short failure text, when it failed.
  final String? error;

  /// When the probe ran.
  final DateTime? checkedAt;
}

/// State of the adaptive source scorer.
final class AdaptiveScorerState {
  /// Creates a state.
  const AdaptiveScorerState({
    this.statuses = const <AdaptiveSourceKind, SourceStatus>{},
    this.lastChecked,
    this.refreshing = false,
  });

  /// Latest status per source.
  final Map<AdaptiveSourceKind, SourceStatus> statuses;

  /// When the last full check finished.
  final DateTime? lastChecked;

  /// `true` while probes are running.
  final bool refreshing;

  /// Status of [kind], or `null` before the first check.
  SourceStatus? statusOf(AdaptiveSourceKind kind) => statuses[kind];

  /// `true` when the source is not known to be down (unknown counts as yes).
  bool isAvailable(AdaptiveSourceKind kind) =>
      statuses[kind]?.available ?? true;

  /// Copy with changed fields.
  AdaptiveScorerState copyWith({
    Map<AdaptiveSourceKind, SourceStatus>? statuses,
    DateTime? lastChecked,
    bool? refreshing,
  }) => AdaptiveScorerState(
    statuses: statuses ?? this.statuses,
    lastChecked: lastChecked ?? this.lastChecked,
    refreshing: refreshing ?? this.refreshing,
  );
}

/// One probe function: returns `true` when the source is reachable.
typedef AdaptiveProbe = Future<bool> Function();

/// How often the scorer re-checks the sources.
final adaptiveRecheckIntervalProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 10),
);

/// Live probes for each source. Overridden in tests with fakes.
final adaptiveProbesProvider = Provider<Map<AdaptiveSourceKind, AdaptiveProbe>>(
  (ref) {
    return <AdaptiveSourceKind, AdaptiveProbe>{
      // Direct audio stream availability is not probed with its own network
      // request: it is reported from real stream resolutions. A refresh keeps
      // the last known value.
      AdaptiveSourceKind.youtube: () async => ref
          .read(adaptiveSourceScorerProvider)
          .isAvailable(AdaptiveSourceKind.youtube),
      // Lightweight InnerTube JSON API: recommendations and search.
      AdaptiveSourceKind.youtubeMusic: () async {
        final source = ref.read(youtubeMusicSourceProvider);
        final tracks = await source
            .searchTracks('Daft Punk', limit: 1)
            .timeout(const Duration(seconds: 4));
        return tracks.isNotEmpty;
      },
      AdaptiveSourceKind.soundcloud: () async {
        final client = ref.read(soundCloudClientProvider);
        await client.clientId().timeout(const Duration(seconds: 4));
        final source = await ref
            .read(soundCloudSourceProvider.future)
            .timeout(const Duration(seconds: 4));
        final tracks = await source
            .searchTracks('Daft Punk', limit: 1)
            .timeout(const Duration(seconds: 4));
        return tracks.isNotEmpty;
      },
      AdaptiveSourceKind.rusmp3: () async {
        final source = await ref
            .read(rusMp3SourceProvider.future)
            .timeout(const Duration(seconds: 4));
        final tracks = await source
            .searchTracks('Daft Punk', limit: 1)
            .timeout(const Duration(seconds: 4));
        return tracks.isNotEmpty;
      },
      AdaptiveSourceKind.audius: () async {
        final source = await ref
            .read(audiusSourceProvider.future)
            .timeout(const Duration(seconds: 5));
        final tracks = await source
            .searchTracks('audius', limit: 1)
            .timeout(const Duration(seconds: 5));
        return tracks.isNotEmpty;
      },
    };
  },
);

/// Measures source availability and latency at startup and every 10 minutes.
final class AdaptiveSourceScorer extends Notifier<AdaptiveScorerState> {
  Timer? _timer;
  bool _inFlight = false;

  @override
  AdaptiveScorerState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
    });
    final interval = ref.read(adaptiveRecheckIntervalProvider);
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) {
      unawaited(refresh());
    });
    return _restore();
  }

  AdaptiveScorerState _restore() {
    try {
      final raw = ref.read(settingsRepositoryProvider).loadAdaptiveScorer();
      if (raw == null || raw.isEmpty) return const AdaptiveScorerState();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const AdaptiveScorerState();
      final statuses = <AdaptiveSourceKind, SourceStatus>{};
      final map = decoded['statuses'];
      if (map is Map) {
        for (final kind in AdaptiveSourceKind.values) {
          final entry = map[kind.name];
          if (entry is! Map) continue;
          statuses[kind] = SourceStatus(
            available: entry['available'] == true,
            latencyMs: (entry['latencyMs'] as num?)?.toInt(),
            error: entry['error']?.toString(),
            checkedAt: DateTime.tryParse(entry['checkedAt']?.toString() ?? ''),
          );
        }
      }
      return AdaptiveScorerState(
        statuses: statuses,
        lastChecked: DateTime.tryParse(
          decoded['lastChecked']?.toString() ?? '',
        ),
      );
    } catch (_) {
      return const AdaptiveScorerState();
    }
  }

  /// Saves the current ratings to disk. Call on refresh, tray hide, close and
  /// shutdown so the next launch starts with the known live sources.
  Future<void> persist() async {
    try {
      final data = <String, dynamic>{
        'statuses': <String, dynamic>{
          for (final entry in state.statuses.entries)
            entry.key.name: <String, dynamic>{
              'available': entry.value.available,
              if (entry.value.latencyMs != null)
                'latencyMs': entry.value.latencyMs,
              if (entry.value.error != null) 'error': entry.value.error,
              if (entry.value.checkedAt != null)
                'checkedAt': entry.value.checkedAt!.toIso8601String(),
            },
        },
        if (state.lastChecked != null)
          'lastChecked': state.lastChecked!.toIso8601String(),
      };
      await ref
          .read(settingsRepositoryProvider)
          .saveAdaptiveScorer(jsonEncode(data));
    } catch (_) {
      // Persistence is best effort.
    }
  }

  /// Probes all sources in parallel and stores availability and ping.
  Future<void> refresh() async {
    if (_inFlight) return;
    _inFlight = true;
    state = state.copyWith(refreshing: true);
    try {
      final probes = ref.read(adaptiveProbesProvider);
      final results = await Future.wait([
        for (final entry in probes.entries) _probeOne(entry.key, entry.value),
      ]);
      final statuses = <AdaptiveSourceKind, SourceStatus>{
        for (final entry in results) entry.key: entry.value,
      };
      state = AdaptiveScorerState(
        statuses: statuses,
        lastChecked: DateTime.now(),
        refreshing: false,
      );
      await persist();
    } catch (_) {
      state = state.copyWith(refreshing: false);
    } finally {
      _inFlight = false;
    }
  }

  Future<MapEntry<AdaptiveSourceKind, SourceStatus>> _probeOne(
    AdaptiveSourceKind kind,
    AdaptiveProbe probe,
  ) async {
    final stopwatch = Stopwatch()..start();
    try {
      final ok = await probe().timeout(const Duration(seconds: 6));
      return MapEntry(
        kind,
        SourceStatus(
          available: ok,
          latencyMs: ok ? stopwatch.elapsedMilliseconds : null,
          error: ok ? null : 'empty response',
          checkedAt: DateTime.now(),
        ),
      );
    } catch (error) {
      final text = '$error';
      return MapEntry(
        kind,
        SourceStatus(
          available: false,
          error: text.length > 80 ? '${text.substring(0, 80)}...' : text,
          checkedAt: DateTime.now(),
        ),
      );
    }
  }

  /// Records the outcome of a real playback stream resolution.
  ///
  /// Used for [AdaptiveSourceKind.youtube]: a failed `googlevideo` stream
  /// marks the direct audio source down without affecting InnerTube
  /// recommendation availability (`youtubeMusic`).
  void reportStreamAvailability(
    AdaptiveSourceKind kind, {
    required bool available,
    String? error,
  }) {
    final previous = state.statuses[kind];
    final next = SourceStatus(
      available: available,
      latencyMs: available ? previous?.latencyMs : null,
      error: available ? null : error,
      checkedAt: DateTime.now(),
    );
    state = state.copyWith(
      statuses: <AdaptiveSourceKind, SourceStatus>{
        ...state.statuses,
        kind: next,
      },
    );
  }

  /// Preferred stream order for the current state and user setting.
  ///
  /// YouTube Music is strictly first whenever it is available. When YouTube
  /// Music and SoundCloud are both down, RusMp3 and Audius lead.
  List<AdaptiveSourceKind> streamOrder(SourcePriority priority) {
    // Recommendation-only kinds (InnerTube JSON) never take part in audio
    // stream selection.
    const audioKinds = <AdaptiveSourceKind>[
      AdaptiveSourceKind.youtube,
      AdaptiveSourceKind.soundcloud,
      AdaptiveSourceKind.rusmp3,
      AdaptiveSourceKind.audius,
    ];
    final available = <AdaptiveSourceKind>[
      for (final kind in audioKinds)
        if (state.isAvailable(kind)) kind,
    ];
    final out = <AdaptiveSourceKind>[];
    void add(AdaptiveSourceKind kind) {
      if (!out.contains(kind)) out.add(kind);
    }

    if (priority == SourcePriority.soundcloudOnly) {
      if (available.contains(AdaptiveSourceKind.soundcloud)) {
        add(AdaptiveSourceKind.soundcloud);
      }
      if (available.contains(AdaptiveSourceKind.youtube)) {
        add(AdaptiveSourceKind.youtube);
      }
      if (available.contains(AdaptiveSourceKind.rusmp3)) {
        add(AdaptiveSourceKind.rusmp3);
      }
      if (available.contains(AdaptiveSourceKind.audius)) {
        add(AdaptiveSourceKind.audius);
      }
    } else if (priority == SourcePriority.audiusFirst) {
      if (available.contains(AdaptiveSourceKind.youtube)) {
        add(AdaptiveSourceKind.youtube);
      }
      if (available.contains(AdaptiveSourceKind.audius)) {
        add(AdaptiveSourceKind.audius);
      }
      if (available.contains(AdaptiveSourceKind.soundcloud)) {
        add(AdaptiveSourceKind.soundcloud);
      }
      if (available.contains(AdaptiveSourceKind.rusmp3)) {
        add(AdaptiveSourceKind.rusmp3);
      }
    } else {
      // auto / youtubeFirst: YouTube Music is unconditionally first.
      if (available.contains(AdaptiveSourceKind.youtube)) {
        add(AdaptiveSourceKind.youtube);
      }
      if (available.contains(AdaptiveSourceKind.soundcloud)) {
        add(AdaptiveSourceKind.soundcloud);
      }
      if (available.contains(AdaptiveSourceKind.rusmp3)) {
        add(AdaptiveSourceKind.rusmp3);
      }
      if (available.contains(AdaptiveSourceKind.audius)) {
        add(AdaptiveSourceKind.audius);
      }
    }
    for (final kind in audioKinds) {
      add(kind);
    }
    return out;
  }
}

/// Adaptive source scorer state.
final adaptiveSourceScorerProvider =
    NotifierProvider<AdaptiveSourceScorer, AdaptiveScorerState>(
      AdaptiveSourceScorer.new,
    );
