import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/utils/redacting_log_output.dart';

/// App-wide logger with a rotating log file in the private app directory.
///
/// Release builds keep info and above (stream timings included); debug builds
/// keep everything.
class AppLogger {
  AppLogger._(this._logger, this.logDirectory);

  final Logger _logger;

  /// Folder that contains `latest.log` and rotated log files.
  final Directory logDirectory;

  /// Full path to the current log file.
  String get logFilePath =>
      '${logDirectory.path}${Platform.pathSeparator}latest.log';

  /// Creates the logger and prepares the log folder.
  ///
  /// On Android the log lives in the app-specific external folder
  /// (`Android/data/<package>/files/logs/latest.log`). Any file manager or a
  /// PC over USB can read it without root. Other platforms keep the logs in
  /// the private application support folder.
  static Future<AppLogger> create() async {
    final logDir = await _prepareLogDirectory();

    final fileOutput = AdvancedFileOutput(
      path: logDir.path,
      fileHeader: '--- SpaceSound log started at ${DateTime.now().toUtc()} ---',
      maxFileSizeKB: 1024,
      // latest.log + 4 rotated files = 5 files x 1 MB (section 12.2).
      maxRotatedFilesCount: 4,
    );

    final logger = Logger(
      filter: kReleaseMode ? ProductionFilter() : DevelopmentFilter(),
      level: kReleaseMode ? Level.info : Level.trace,
      printer: PrettyPrinter(
        methodCount: 0,
        errorMethodCount: 8,
        colors: false,
        printEmojis: false,
        dateTimeFormat: DateTimeFormat.dateAndTime,
      ),
      output: RedactingLogOutput(MultiOutput([ConsoleOutput(), fileOutput])),
    );

    await logger.init;
    return AppLogger._(logger, logDir);
  }

  static Future<Directory> _prepareLogDirectory() async {
    if (Platform.isAndroid) {
      try {
        final external = await getExternalStorageDirectory();
        if (external != null) {
          final dir = Directory(
            '${external.path}${Platform.pathSeparator}logs',
          );
          await dir.create(recursive: true);
          return dir;
        }
      } catch (_) {
        // External storage can be unavailable; fall back to private storage.
      }
    }
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory('${supportDir.path}${Platform.pathSeparator}logs');
    await dir.create(recursive: true);
    return dir;
  }

  /// Fine-grained diagnostic message.
  void trace(Object? message) => _logger.t(message);

  /// Developer-oriented message.
  void debug(Object? message) => _logger.d(message);

  /// Normal lifecycle event.
  void info(Object? message) => _logger.i(message);

  /// Recoverable problem.
  void warning(Object? message, {Object? error, StackTrace? stackTrace}) =>
      _logger.w(message, error: error, stackTrace: stackTrace);

  /// Failed operation.
  void error(Object? message, {Object? error, StackTrace? stackTrace}) =>
      _logger.e(message, error: error, stackTrace: stackTrace);

  /// Unrecoverable error.
  void fatal(Object? message, {Object? error, StackTrace? stackTrace}) =>
      _logger.f(message, error: error, stackTrace: stackTrace);

  /// Flushes buffered lines and closes the file sink.
  Future<void> close() => _logger.close();
}
