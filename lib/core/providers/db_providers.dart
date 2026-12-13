import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';

/// Local database. Must be overridden in `main()`.
final databaseProvider = Provider<AppDatabase>(
  (ref) => throw StateError('databaseProvider is not overridden'),
);

/// Playback history storage.
final historyRepositoryProvider = Provider<HistoryRepository>(
  (ref) => HistoryRepository(ref.watch(databaseProvider)),
);

/// Likes storage.
final likesRepositoryProvider = Provider<LikesRepository>(
  (ref) => LikesRepository(ref.watch(databaseProvider)),
);

/// Saved queue storage.
final queueRepositoryProvider = Provider<QueueRepository>(
  (ref) => QueueRepository(ref.watch(databaseProvider)),
);

/// Recent playback events, newest first.
final recentHistoryProvider = FutureProvider<List<HistoryEntry>>(
  (ref) => ref.watch(historyRepositoryProvider).recent(),
);

/// Liked tracks, newest first.
final likesProvider = FutureProvider<List<Like>>(
  (ref) => ref.watch(likesRepositoryProvider).all(),
);
