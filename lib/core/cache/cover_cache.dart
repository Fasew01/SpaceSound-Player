import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Keeps the album cover cache under the configured size (spec 8.4).
abstract final class CoverCache {
  /// Folder used by `cached_network_image` for downloaded covers.
  static Future<Directory> directory() async {
    final base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'libCachedImageData'));
  }

  /// Deletes the oldest cover files until the folder is under [limitMb].
  static Future<void> cleanup(int limitMb) async {
    final dir = await directory();
    if (!await dir.exists()) return;
    final files = <File>[];
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) files.add(entity);
    }
    var total = 0;
    for (final file in files) {
      total += await file.length();
    }
    final limit = limitMb * 1024 * 1024;
    if (total <= limit) return;
    files.sort(
      (a, b) => a.statSync().modified.compareTo(b.statSync().modified),
    );
    for (final file in files) {
      if (total <= limit) break;
      final size = await file.length();
      try {
        await file.delete();
        total -= size;
      } catch (_) {
        // Skip files that cannot be removed.
      }
    }
  }
}
