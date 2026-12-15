import 'dart:math' as math;

import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Picks 3-5 popular seeds from chart tracks for the cold start.
///
/// Tracks with a known play count below 1000 or shorter than 45 seconds are
/// dropped. Official studio tracks go first. The result is shuffled so two
/// fresh installs do not start with the exact same order.
List<SourceTrack> pickColdStartSeeds(
  List<SourceTrack> chartTracks, {
  math.Random? random,
  int min = 3,
  int max = 5,
}) {
  final rng = random ?? math.Random();
  final seen = <String>{};
  final eligible = <SourceTrack>[];
  for (final track in chartTracks) {
    if (!passesPopularity(track)) continue;
    if (track.isPreview) continue;
    final duration = track.duration;
    if (duration != null && duration < const Duration(seconds: 45)) continue;
    if (!seen.add(trackKey(track))) continue;
    eligible.add(track);
  }
  if (eligible.isEmpty) return const <SourceTrack>[];
  eligible.sort((a, b) {
    final official = (b.isOfficial ? 1 : 0) - (a.isOfficial ? 1 : 0);
    if (official != 0) return official;
    final plays = (b.playCount ?? 0) - (a.playCount ?? 0);
    return plays;
  });
  final pool = eligible.take(math.max(max * 2, max)).toList()..shuffle(rng);
  final upper = math.min(max, pool.length);
  final lower = math.min(min, upper);
  final count = lower + rng.nextInt(upper - lower + 1);
  return pool.take(count).toList(growable: false);
}
