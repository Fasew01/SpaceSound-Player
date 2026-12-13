import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Query typed by the user, already debounced (spec 8.6: 350 ms).
final class SearchQueryNotifier extends Notifier<String> {
  Timer? _debounce;

  @override
  String build() {
    ref.onDispose(() => _debounce?.cancel());
    return '';
  }

  /// Stores the query after the debounce delay.
  void setQuery(String query) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      state = query;
    });
  }
}

/// Current search query.
final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

/// Search results. A query shorter than 2 characters returns nothing.
final searchResultsProvider = FutureProvider.autoDispose<List<SourceTrack>>((
  ref,
) async {
  final query = ref.watch(searchQueryProvider).trim();
  if (query.length < 2) return const <SourceTrack>[];
  final source = await ref.watch(soundCloudSourceProvider.future);
  return source.searchTracks(query, limit: 25);
});
