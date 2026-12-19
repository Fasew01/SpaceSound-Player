import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

/// Audio source kinds watched by [AdaptiveSourceScorer].
enum AdaptiveSourceKind { youtube, soundcloud, rusmp3, audius }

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
      AdaptiveSourceKind.youtube: () async {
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
    return const AdaptiveScorerState();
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

  /// Preferred stream order for the current state and user setting.
  ///
  /// YouTube Music is strictly first whenever it is available. When YouTube
  /// Music and SoundCloud are both down, RusMp3 and Audius lead.
  List<AdaptiveSourceKind> streamOrder(SourcePriority priority) {
    final available = <AdaptiveSourceKind>[
      for (final kind in AdaptiveSourceKind.values)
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
    for (final kind in AdaptiveSourceKind.values) {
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
