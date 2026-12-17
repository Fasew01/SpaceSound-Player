import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';

/// Copies [sourcePath] into the app support folder as a playlist cover.
Future<String?> importPlaylistCoverFile({
  required String sourcePath,
  required int playlistId,
  Directory? appDir,
}) async {
  final base = appDir ?? await getApplicationSupportDirectory();
  final folder = Directory(p.join(base.path, 'playlist_covers'));
  await folder.create(recursive: true);
  var extension = p.extension(sourcePath).toLowerCase();
  if (extension.isEmpty || extension.length > 8) extension = '.img';
  final target = p.join(
    folder.path,
    '${playlistId}_${DateTime.now().microsecondsSinceEpoch}$extension',
  );
  await File(sourcePath).copy(target);
  return target;
}

/// Deletes a previously imported custom cover when it lives in our folder.
Future<void> deleteImportedPlaylistCover(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final file = File(path);
    if (p.basename(p.dirname(path)) != 'playlist_covers') return;
    if (await file.exists()) await file.delete();
  } catch (_) {
    // A missing or locked old cover must not block the new one.
  }
}

/// Lets the user pick an image and saves a private copy for [playlist].
Future<void> changePlaylistCover(
  BuildContext context,
  WidgetRef ref,
  Playlist playlist,
) async {
  try {
    final picked = await FilePicker.pickFile(type: FileType.image);
    final sourcePath = picked?.path;
    if (sourcePath == null || sourcePath.isEmpty) return;
    final saved = await importPlaylistCoverFile(
      sourcePath: sourcePath,
      playlistId: playlist.id,
    );
    if (saved == null) return;
    await deleteImportedPlaylistCover(playlist.coverPath);
    await ref.read(playlistsProvider.notifier).setCover(playlist.id, saved);
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).plCoverFailed)),
    );
  }
}

/// Removes the custom cover of [playlist] and falls back to track artwork.
Future<void> resetPlaylistCover(
  BuildContext context,
  WidgetRef ref,
  Playlist playlist,
) async {
  try {
    await deleteImportedPlaylistCover(playlist.coverPath);
    await ref.read(playlistsProvider.notifier).setCover(playlist.id, null);
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).plCoverFailed)),
    );
  }
}
