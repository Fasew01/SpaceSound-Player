import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';

import 'fakes.dart';

void main() {
  testWidgets('My Space quick cards form a two-column grid on phones', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
    final prefs = await SharedPreferences.getInstance();
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: prefs),
          ),
          databaseProvider.overrideWithValue(database),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
          soundCloudSourceProvider.overrideWith(
            (ref) async => FakeMusicSource(const []),
          ),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.soundcloud,
                source: FakeMusicSource(const []),
              ),
            ]),
          ),
        ],
        child: const SpaceSoundApp(locale: Locale('ru')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    Rect cardRect(IconData icon) {
      final inkWell = find.ancestor(
        of: find.byIcon(icon),
        matching: find.byType(InkWell),
      );
      return tester.getRect(inkWell.first);
    }

    final likes = cardRect(Icons.favorite_rounded);
    final recent = cardRect(Icons.history_rounded);
    final pin = cardRect(Icons.push_pin_outlined);

    // First two cards share a row, the pin card wraps to a second row.
    expect(likes.top, closeTo(recent.top, 1.0));
    expect(recent.left, greaterThan(likes.left));
    expect(pin.top, greaterThan(likes.bottom));
    expect(pin.left, closeTo(likes.left, 1.0));
    expect(pin.width, closeTo(likes.width, 1.0));
    expect(likes.width, greaterThan(150));
    expect(recent.right, lessThanOrEqualTo(390));
  });
}
