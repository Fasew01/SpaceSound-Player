import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/utils/app_logger.dart';

/// `true` on Android and iOS phones/tablets.
final isMobileDeviceProvider = Provider<bool>(
  (ref) => !kIsWeb && (Platform.isAndroid || Platform.isIOS),
);

/// Global logger. Must be overridden in `main()` with a ready instance.
final loggerProvider = Provider<AppLogger>(
  (ref) => throw StateError('loggerProvider must be overridden in main()'),
);
