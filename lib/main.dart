import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/cache/cover_cache.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/utils/app_logger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final appLogger = await AppLogger.create();
  _installErrorHandlers(appLogger);

  final database = AppDatabase.openFile(await defaultDatabaseFile());
  final settings = await SettingsRepository.create();
  unawaited(CoverCache.cleanup(settings.load().coverCacheLimitMb));

  runApp(
    ProviderScope(
      overrides: [
        loggerProvider.overrideWithValue(appLogger),
        databaseProvider.overrideWithValue(database),
        settingsRepositoryProvider.overrideWithValue(settings),
        // Keep the cover cache under the configured size.
        // (cleanup runs below)

        // Stream URLs come from the SoundCloud source; step 6.
        streamResolverProvider.overrideWith(
          (ref) => (track) async {
            final source = await ref.read(soundCloudSourceProvider.future);
            return source.resolveStream(track);
          },
        ),
      ],
      child: const SpaceSoundApp(),
    ),
  );
}

void _installErrorHandlers(AppLogger appLogger) {
  FlutterError.onError = (details) {
    appLogger.error(
      'FlutterError: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (error, stackTrace) {
    appLogger.error(
      'Uncaught platform error',
      error: error,
      stackTrace: stackTrace,
    );
    return true;
  };
}
