import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spacesound/core/backup/profile_backup.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Import, export and sync helpers.
class BackupScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _importController = TextEditingController();
  final _pathController = TextEditingController();
  final _webDavUrlController = TextEditingController();
  final _webDavUserController = TextEditingController();
  final _webDavPassController = TextEditingController();
  bool _busy = false;
  String? _status;

  @override
  void dispose() {
    _importController.dispose();
    _pathController.dispose();
    _webDavUrlController.dispose();
    _webDavUserController.dispose();
    _webDavPassController.dispose();
    super.dispose();
  }

  Future<void> _importPlaylist() async {
    final input = _importController.text.trim();
    if (input.isEmpty) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final db = ref.read(databaseProvider);
      final source = await ref.read(soundCloudSourceProvider.future);
      final likes = LikesRepository(db);
      final tracks = <SourceTrack>[];
      if (input.startsWith('http')) {
        tracks.addAll(
          await (source as SoundCloudSource).client.resolvePlaylist(input),
        );
      } else {
        for (final line in input.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          final parts = trimmed.split(RegExp(r'\s*[-—]\s*'));
          final query = parts.length >= 2 ? '${parts[0]} ${parts[1]}' : trimmed;
          final found = await source.searchTracks(query, limit: 1);
          if (found.isNotEmpty) tracks.add(found.first);
        }
      }
      for (final track in tracks) {
        await likes.toggle(track);
      }
      setState(() => _status = 'Imported ${tracks.length} tracks');
    } catch (error) {
      setState(() => _status = 'Import failed: $error');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _exportProfile() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final db = ref.read(databaseProvider);
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/spacesound_backup.json');
      await ProfileBackup.toFile(
        db,
        file,
        settings: ref.read(settingsRepositoryProvider),
      );
      setState(() => _status = 'Exported to ${file.path}');
    } catch (error) {
      setState(() => _status = 'Export failed: $error');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _importProfile() async {
    final path = _pathController.text.trim();
    if (path.isEmpty) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final db = ref.read(databaseProvider);
      await ProfileBackup.fromFile(
        db,
        File(path),
        settings: ref.read(settingsRepositoryProvider),
      );
      setState(() => _status = 'Imported profile');
    } catch (error) {
      setState(() => _status = 'Import failed: $error');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _syncWebDav({required bool upload}) async {
    final url = _webDavUrlController.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final db = ref.read(databaseProvider);
      final settings = ref.read(settingsRepositoryProvider);
      final dio = Dio();
      final auth = _webDavUserController.text.isNotEmpty
          ? 'Basic ${base64Encode(utf8.encode('${_webDavUserController.text}:${_webDavPassController.text}'))}'
          : null;
      if (upload) {
        final data = await ProfileBackup.exportData(db, settings: settings);
        await dio.put(
          url,
          data: data,
          options: Options(
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': ?auth,
            },
          ),
        );
        setState(() => _status = 'Uploaded');
      } else {
        final response = await dio.get<Map<String, dynamic>>(
          url,
          options: Options(headers: {'Authorization': ?auth}),
        );
        await ProfileBackup.importData(
          db,
          response.data ?? const {},
          settings: settings,
        );
        setState(() => _status = 'Downloaded');
      }
    } catch (error) {
      setState(() => _status = 'Sync failed: $error');
    } finally {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ScreenBody(
      title: l10n.backupTitle,
      child: ListView(
        children: [
          Text(
            l10n.backupImportPlaylist,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _importController,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: 'https://soundcloud.com/.../sets/... or artist - title',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _importPlaylist,
            child: Text(l10n.backupImport),
          ),
          const Divider(height: 24),
          Text(
            l10n.backupExport,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _exportProfile,
            child: Text(l10n.backupExportButton),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pathController,
            decoration: const InputDecoration(
              hintText: '/path/to/spacesound_backup.json',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _importProfile,
            child: Text(l10n.backupImportFile),
          ),
          const Divider(height: 24),
          Text(
            l10n.backupWebDav,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _webDavUrlController,
            decoration: const InputDecoration(
              labelText: 'WebDAV URL',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _webDavUserController,
            decoration: const InputDecoration(
              labelText: 'Username',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _webDavPassController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _busy ? null : () => _syncWebDav(upload: true),
                  child: Text(l10n.backupUpload),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _busy ? null : () => _syncWebDav(upload: false),
                  child: Text(l10n.backupDownload),
                ),
              ),
            ],
          ),
          if (_status != null) ...[const SizedBox(height: 12), Text(_status!)],
        ],
      ),
    );
  }
}
