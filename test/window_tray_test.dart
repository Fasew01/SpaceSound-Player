import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/cache/image_cache_limits.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/window/window_activity.dart';
import 'package:spacesound/core/window/window_close_controller.dart';

void main() {
  test('close button hides to tray when minimize-to-tray is enabled', () async {
    var hidden = 0;
    var exited = 0;
    final controller = WindowCloseController(
      hideToTray: () async => hidden++,
      exitApp: () async => exited++,
    );

    await controller.handleClose(minimizeToTray: true);

    expect(hidden, 1);
    expect(exited, 0);
  });

  test('close button exits fully when minimize-to-tray is disabled', () async {
    var hidden = 0;
    var exited = 0;
    final controller = WindowCloseController(
      hideToTray: () async => hidden++,
      exitApp: () async => exited++,
    );

    await controller.handleClose(minimizeToTray: false);

    expect(hidden, 0);
    expect(exited, 1);
  });

  test('repeated close events while hiding are ignored', () async {
    final gate = Completer<void>();
    var hidden = 0;
    var exited = 0;
    final controller = WindowCloseController(
      hideToTray: () async {
        hidden++;
        await gate.future;
      },
      exitApp: () async => exited++,
    );

    final first = controller.handleClose(minimizeToTray: true);
    final second = controller.handleClose(minimizeToTray: true);
    gate.complete();
    await Future.wait([first, second]);

    expect(hidden, 1);
    expect(exited, 0);

    // A later close works again after the first finished.
    await controller.handleClose(minimizeToTray: true);
    expect(hidden, 2);
  });

  test(
    'minimize-to-tray setting defaults to true and can be switched off',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repository = SettingsRepository(prefs: prefs);

      expect(repository.load().minimizeToTrayOnClose, isTrue);
      await repository.save(
        repository.load().copyWith(minimizeToTrayOnClose: false),
      );

      final restored = SettingsRepository(prefs: prefs).load();
      expect(restored.minimizeToTrayOnClose, isFalse);
    },
  );

  test('window activity notifier toggles the foreground flag', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(appWindowActiveProvider), isTrue);
    container.read(appWindowActiveProvider.notifier).setActive(false);
    expect(container.read(appWindowActiveProvider), isFalse);
    container.read(appWindowActiveProvider.notifier).setActive(true);
    expect(container.read(appWindowActiveProvider), isTrue);
  });

  test('image cache is capped at 64 MiB and 150 entries', () {
    final cache = ImageCache();
    applyImageCacheLimits(cache);

    expect(maxImageCacheBytes, 64 * 1024 * 1024);
    expect(maxImageCacheEntries, 150);
    expect(cache.maximumSize, 150);
    expect(cache.maximumSizeBytes, 64 * 1024 * 1024);
  });
}
