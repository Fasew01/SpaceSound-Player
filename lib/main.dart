import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/audio/media_handler.dart';
import 'package:spacesound/core/cache/cover_cache.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/utils/app_logger.dart';
import 'package:system_tray/system_tray.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_manager/src/legacy/window_manager.dart';
import 'package:window_manager/src/legacy/window_listener.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final appLogger = await AppLogger.create();
  _installErrorHandlers(appLogger);

  final database = AppDatabase.openFile(await defaultDatabaseFile());
  final settings = await SettingsRepository.create();
  unawaited(CoverCache.cleanup(settings.load().coverCacheLimitMb));

  late ProviderContainer container;
  final handler = await AudioService.init(
    builder: () => MediaHandler(
      onPlay: () async =>
          container.read(playbackProvider.notifier).togglePlay(),
      onPause: () async => container.read(playbackProvider.notifier).pause(),
      onNext: () async => container.read(playbackProvider.notifier).next(),
      onPrevious: () async =>
          container.read(playbackProvider.notifier).previous(),
      onSeek: (position) async =>
          container.read(playbackProvider.notifier).seek(position),
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelName: 'SpaceSound',
      androidNotificationOngoing: true,
    ),
  );

  container = ProviderContainer(
    overrides: [
      loggerProvider.overrideWithValue(appLogger),
      databaseProvider.overrideWithValue(database),
      settingsRepositoryProvider.overrideWithValue(settings),
      mediaHandlerProvider.overrideWithValue(handler),
      // Stream URLs come from the SoundCloud source; step 6.
      streamResolverProvider.overrideWith(
        (ref) => (track) async {
          final source = await ref.read(soundCloudSourceProvider.future);
          return source.resolveStream(track);
        },
      ),
    ],
  );

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(_WindowListener(container));
    await _setupTray(container);
    await _registerHotkeys(container);
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SpaceSoundApp(),
    ),
  );
}

Future<void> _setupTray(ProviderContainer container) async {
  final tray = SystemTray();
  await tray.initSystemTray(
    title: 'SpaceSound',
    iconPath: 'windows/runner/resources/app_icon.ico',
  );
  await tray.setContextMenu([
    MenuItem(
      label: 'Play/Pause',
      onClicked: () {
        unawaited(container.read(playbackProvider.notifier).togglePlay());
      },
    ),
    MenuItem(
      label: 'Next',
      onClicked: () {
        unawaited(container.read(playbackProvider.notifier).next());
      },
    ),
    MenuItem(
      label: 'Previous',
      onClicked: () {
        unawaited(container.read(playbackProvider.notifier).previous());
      },
    ),
    MenuSeparator(),
    MenuItem(
      label: 'Show',
      onClicked: () {
        unawaited(windowManager.show());
      },
    ),
    MenuItem(
      label: 'Quit',
      onClicked: () {
        unawaited(windowManager.destroy());
      },
    ),
  ]);
  tray.registerSystemTrayEventHandler((eventName) {
    if (eventName == "leftMouseUp") {
      windowManager.show();
    }
  });
}

Future<void> _registerHotkeys(ProviderContainer container) async {
  final notifier = container.read(playbackProvider.notifier);
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaPlayPause, modifiers: []),
    keyDownHandler: (_) => notifier.togglePlay(),
  );
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaTrackNext, modifiers: []),
    keyDownHandler: (_) => notifier.next(),
  );
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaTrackPrevious, modifiers: []),
    keyDownHandler: (_) => notifier.previous(),
  );
}

class _WindowListener extends WindowListener {
  _WindowListener(this.container);
  final ProviderContainer container;

  @override
  void onWindowClose() {
    windowManager.hide();
  }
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
