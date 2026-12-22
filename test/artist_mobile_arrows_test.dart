import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/features/artist/presentation/artist_screen.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

const _track = SourceTrack(
  source: 'youtube',
  id: 'artist-track',
  title: 'Popular Song',
  artist: 'Artist',
  duration: Duration(seconds: 200),
);

final _releases = List<ArtistRelease>.generate(
  6,
  (i) => ArtistRelease(
    title: 'Album $i',
    artist: 'Artist',
    source: 'itunes',
    id: '$i',
  ),
);

Future<void> _pumpArtist(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        artistProfileProvider.overrideWith(
          (ref, artist) async =>
              const ArtistProfile(name: 'Artist', tracks: [_track]),
        ),
        artistReleasesProvider.overrideWith((ref, artist) async => _releases),
        likedArtistsProvider.overrideWith((ref) async => const <LikedArtist>[]),
        dislikedArtistsProvider.overrideWith(
          (ref) async => const <DislikedArtist>[],
        ),
      ],
      child: const MaterialApp(
        locale: Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ArtistScreen(artist: 'Artist'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('artist release arrows are hidden on mobile widths', (
    tester,
  ) async {
    await _pumpArtist(tester, 500);
    expect(find.byKey(const ValueKey('artist_prev_albums')), findsNothing);
    expect(find.byKey(const ValueKey('artist_next_albums')), findsNothing);
    expect(
      find.byKey(const ValueKey('artist_show_all_albums')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('artist release arrows stay on desktop widths', (tester) async {
    await _pumpArtist(tester, 900);
    expect(find.byKey(const ValueKey('artist_prev_albums')), findsOneWidget);
    expect(find.byKey(const ValueKey('artist_next_albums')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
