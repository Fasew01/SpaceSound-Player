import 'dart:math' as math;

import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// English-language modern artists offered during onboarding.
const List<String> onboardingArtistsEn = <String>[
  'The Weeknd',
  'Taylor Swift',
  'Billie Eilish',
  'Ed Sheeran',
  'Drake',
  'Ariana Grande',
  'Eminem',
  'Rihanna',
  'Coldplay',
  'Imagine Dragons',
  'Linkin Park',
  'Dua Lipa',
  'Post Malone',
  'Kanye West',
  'SZA',
  'Bad Bunny',
];

/// Russian-speaking modern artists offered during onboarding.
const List<String> onboardingArtistsRu = <String>[
  'Баста',
  'Скриптонит',
  'Макс Корж',
  'Miyagi & Andy Panda',
  'Zivert',
  'Мот',
  'ЛСП',
  'Эндшпиль',
  'Тима Белорусских',
  'Artik & Asti',
];

/// Onboarding starter artists for the current app locale.
///
/// The returned list is mostly Russian-speaking for the Russian interface and
/// mostly English-language otherwise, while keeping a few cross-locale names
/// so the picker is never one-dimensional.
List<String> onboardingArtists({required bool russian}) {
  if (russian) {
    return <String>[...onboardingArtistsRu, ...onboardingArtistsEn.take(4)];
  }
  return <String>[...onboardingArtistsEn, ...onboardingArtistsRu.take(2)];
}

/// Popular multi-genre artist pool used for a truly empty profile.
///
/// Kept as the union of both locale starter lists for callers that still use
/// the flat pool. New code picks [onboardingArtists] by app locale.
const List<String> coldStartArtistPool = <String>[
  ...onboardingArtistsEn,
  ...onboardingArtistsRu,
];

/// Number of user signals at which the cold-start boost is fully gone.
///
/// Cold start exists only for a completely empty profile; a single like or
/// selected favorite artist switches the wave to the artist graph.
const int coldStartSignalCutoff = 1;

/// Cold-start weight for [signalCount] (`likes + selected favorite artists`).
///
/// `1.0` only when the profile has no signals at all, `0.0` from the first
/// signal on.
double coldStartWeightForSignals(int signalCount) {
  if (signalCount <= 0) return 1.0;
  return 0.0;
}

/// Cold-start weight for [likesCount] likes plus the distinct selected
/// favorite artists in [favoriteArtists].
double coldStartWeight({
  int likesCount = 0,
  Iterable<String> favoriteArtists = const <String>[],
}) {
  final seen = <String>{};
  for (final artist in favoriteArtists) {
    final key = favoriteArtistKey(artist);
    if (key.isNotEmpty) seen.add(key);
  }
  return coldStartWeightForSignals(math.max(0, likesCount) + seen.length);
}

/// Keeps only cold-start candidates that can be found in the playable
/// fallback catalogues. Each candidate must match at least one result from
/// both [searchRusMp3] and [searchSoundCloud] so a cold-start seed never
/// points at a track those sources cannot resolve.
Future<List<SourceTrack>> filterVerifiedColdStartTracks(
  List<SourceTrack> candidates, {
  Future<List<SourceTrack>> Function(String query)? searchRusMp3,
  Future<List<SourceTrack>> Function(String query)? searchSoundCloud,
  int maxCandidates = 18,
  int maxVerified = 20,
}) async {
  if (candidates.isEmpty) return const <SourceTrack>[];
  if (searchRusMp3 == null && searchSoundCloud == null) return candidates;
  final selected = candidates.take(maxCandidates).toList(growable: false);

  bool matches(List<SourceTrack> results, SourceTrack candidate) {
    for (final result in results) {
      if (areLikelySameTrack(result, candidate)) return true;
    }
    return false;
  }

  Future<bool> findIn(
    Future<List<SourceTrack>> Function(String query) search,
    SourceTrack candidate,
  ) async {
    final artist = candidate.artist.trim();
    final title = candidate.title.trim();
    if (artist.isEmpty || title.isEmpty) return false;
    final queries = <String>['$artist $title', '$artist $title song'];
    for (final query in queries) {
      try {
        final results = await search(query);
        if (matches(results, candidate)) return true;
      } catch (_) {
        // One failed lookup does not make a missing match fatal.
      }
    }
    return false;
  }

  final found = await Future.wait(<Future<SourceTrack?>>[
    for (final candidate in selected)
      () async {
        if (searchRusMp3 != null && !await findIn(searchRusMp3, candidate)) {
          return null;
        }
        if (searchSoundCloud != null &&
            !await findIn(searchSoundCloud, candidate)) {
          return null;
        }
        return candidate;
      }(),
  ]);
  return <SourceTrack>[for (final track in found) ?track]
      .take(maxVerified)
      .toList(growable: false);
}

/// `true` when [track] may seed the zero-signal cold start.
///
/// The pool is built strictly from popular top tracks of onboarding artists;
/// remixes, background/technical filler, previews, clips, tracks above eight
/// minutes and low-play entries are dropped.
bool passesColdStartFilter(SourceTrack track) {
  if (track.isPreview) return false;
  if (isRemixTrack(track)) return false;
  if (isColdStartFiller(track)) return false;
  if (!isRecommendable(track, Mood.any)) return false;
  final duration = track.duration;
  if (duration != null && duration > const Duration(milliseconds: 480000)) {
    return false;
  }
  return passesPopularity(track);
}

/// Picks 3-5 popular seeds from the onboarding top-track pool.
///
/// Tracks failing [passesColdStartFilter] are dropped. Official studio tracks
/// go first. The result is shuffled so two fresh installs do not start with
/// the exact same order.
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
    if (!passesColdStartFilter(track)) continue;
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
