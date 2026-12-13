import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/utils/app_logger.dart';

/// Global logger. Must be overridden in `main()` with a ready instance.
final loggerProvider = Provider<AppLogger>(
  (ref) => throw StateError('loggerProvider must be overridden in main()'),
);
