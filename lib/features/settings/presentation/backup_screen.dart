import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/backup/profile_backup.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/library/domain/playlist_import.dart';
import 'package:spacesound/shared/utils/track_count_format.dart';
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
  final _webDavUrlController = TextEditingController();
  final _webDavUserController = TextEditingController();
  final _webDavPassController = TextEditingController();
  bool _busy = false;
  bool _obscurePassword = true;
  double? _progress;
  String? _status;
  bool _statusIsError = false;

  @override
  void dispose() {
    _importController.dispose();
    _webDavUrlController.dispose();
    _webDavUserController.dispose();
    _webDavPassController.dispose();
    super.dispose();
  }

  void _begin() {
    setState(() {
      _busy = true;
      _progress = null;
      _status = null;
      _statusIsError = false;
    });
  }

  void _finish(String? status, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _progress = null;
      _status = status;
      _statusIsError = error;
    });
  }

  Future<void> _importPlaylist() async {
    final input = _importController.text.trim();
    if (input.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    _begin();
    try {
      final source = await ref.read(soundCloudSourceProvider.future);
      final service = PlaylistImportService(
        dio: ref.read(dioProvider),
        soundCloud: ref.read(soundCloudClientProvider),
        sources: [ref.read(youtubeMusicSourceProvider), source],
        // Every import step goes to latest.log, so a failed link shows the
        // exact request that broke.
        log: (message) => ref.read(loggerProvider).info(message),
        proxyEnabled: ref.read(settingsProvider).proxy.isEnabled,
      );
      final imported = await service.importText(
        input,
        fallbackName: l10n.backupImportPlaylist,
        onProgress: (done, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress = (done / total).clamp(0.0, 1.0));
        },
      );
      if (imported.tracks.isEmpty) {
        _finish(l10n.backupPlaylistEmpty, error: true);
        return;
      }
      final id = await ref
          .read(playlistsProvider.notifier)
          .create(imported.name);
      final repository = ref.read(playlistRepositoryProvider);
      for (final track in imported.tracks) {
        await repository.addTrack(id, track);
      }
      ref.invalidate(playlistsProvider);
      _finish(
        l10n.backupPlaylistDone(
          imported.name,
          formatTrackCount(
            imported.tracks.length,
            languageCode: l10n.localeName,
          ),
        ),
      );
    } on YandexCaptchaException {
      _finish(l10n.backupPlaylistCaptcha, error: true);
    } on VkPrivatePlaylistException {
      _finish(l10n.backupPlaylistVkPrivate, error: true);
    } on SpotifyProxyException {
      _finish(l10n.backupPlaylistProxy, error: true);
    } catch (error) {
      _finish('${l10n.backupPlaylistEmpty}: $error', error: true);
    }
  }

  Future<void> _exportProfile() async {
    final l10n = AppLocalizations.of(context);
    _begin();
    try {
      final db = ref.read(databaseProvider);
      final data = await ProfileBackup.exportData(
        db,
        settings: ref.read(settingsRepositoryProvider),
      );
      final bytes = Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(data)),
      );
      final uri = await FilePicker.saveFile(
        dialogTitle: l10n.backupJsonExport,
        fileName: 'spacesound_backup.json',
        bytes: bytes,
        mimeType: 'application/json',
      );
      if (uri == null) {
        _finish(null);
        return;
      }
      _finish(l10n.backupExportDone(uri.toString()));
    } catch (error) {
      _finish('${l10n.backupExportButton}: $error', error: true);
    }
  }

  Future<void> _importProfile() async {
    final l10n = AppLocalizations.of(context);
    _begin();
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: l10n.backupJsonImport,
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (files.isEmpty) {
        _finish(null);
        return;
      }
      final bytes = await files.first.readAsBytes();
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        throw const FormatException('Backup file is not a JSON object');
      }
      final db = ref.read(databaseProvider);
      await ProfileBackup.importData(
        db,
        decoded.cast<String, dynamic>(),
        settings: ref.read(settingsRepositoryProvider),
      );
      ref.invalidate(likesProvider);
      ref.invalidate(dislikesProvider);
      ref.invalidate(recentHistoryProvider);
      _finish(l10n.backupImported);
    } catch (error) {
      _finish('${l10n.backupJsonImport}: $error', error: true);
    }
  }

  Future<void> _syncWebDav({required bool upload}) async {
    final url = _webDavUrlController.text.trim();
    if (url.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    _begin();
    try {
      final db = ref.read(databaseProvider);
      final settings = ref.read(settingsRepositoryProvider);
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          sendTimeout: const Duration(seconds: 30),
        ),
      );
      final user = _webDavUserController.text;
      final headers = <String, String>{
        if (user.isNotEmpty)
          'Authorization':
              'Basic ${base64Encode(utf8.encode('$user:${_webDavPassController.text}'))}',
      };
      if (upload) {
        final data = await ProfileBackup.exportData(db, settings: settings);
        await dio.put<dynamic>(
          url,
          data: data,
          options: Options(
            headers: <String, String>{
              ...headers,
              'Content-Type': 'application/json',
            },
          ),
        );
        _finish(l10n.backupUploaded);
      } else {
        final response = await dio.get<dynamic>(
          url,
          options: Options(headers: headers),
        );
        var data = response.data;
        if (data is String) data = jsonDecode(data);
        if (data is! Map) {
          throw const FormatException('WebDAV backup is not a JSON object');
        }
        await ProfileBackup.importData(
          db,
          data.cast<String, dynamic>(),
          settings: settings,
        );
        ref.invalidate(likesProvider);
        ref.invalidate(dislikesProvider);
        ref.invalidate(recentHistoryProvider);
        _finish(l10n.backupDownloaded);
      }
    } catch (error) {
      _finish(
        '${upload ? l10n.backupUpload : l10n.backupDownload}: $error',
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ScreenBody(
      title: l10n.backupTitle,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _BackupCard(
                icon: Icons.playlist_add_rounded,
                title: l10n.backupImportPlaylist,
                children: [
                  TextField(
                    key: const ValueKey('backup_import_input'),
                    controller: _importController,
                    enabled: !_busy,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: l10n.backupImportHint,
                      hintMaxLines: 3,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('backup_import_button'),
                        onPressed: _busy ? null : _importPlaylist,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(l10n.backupImport),
                      ),
                      if (_progress != null) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              key: const ValueKey('backup_import_progress'),
                              value: _progress,
                              minHeight: 6,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _BackupCard(
                icon: Icons.description_outlined,
                title: l10n.backupExport,
                children: [
                  Text(
                    l10n.backupExportButton,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        key: const ValueKey('backup_export_button'),
                        onPressed: _busy ? null : _exportProfile,
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: Text(l10n.backupJsonExport),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('backup_import_file_button'),
                        onPressed: _busy ? null : _importProfile,
                        icon: const Icon(Icons.upload_file_rounded, size: 18),
                        label: Text(l10n.backupJsonImport),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _BackupCard(
                icon: Icons.cloud_outlined,
                title: l10n.backupWebDav,
                children: [
                  TextField(
                    key: const ValueKey('backup_webdav_url'),
                    controller: _webDavUrlController,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l10n.backupWebDavUrl,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('backup_webdav_user'),
                    controller: _webDavUserController,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l10n.backupUsername,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('backup_webdav_password'),
                    controller: _webDavPassController,
                    enabled: !_busy,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l10n.backupPassword,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      suffixIcon: IconButton(
                        key: const ValueKey('backup_webdav_password_toggle'),
                        tooltip: _obscurePassword
                            ? l10n.backupShowPassword
                            : l10n.backupHidePassword,
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('backup_webdav_upload'),
                          onPressed: _busy
                              ? null
                              : () => _syncWebDav(upload: true),
                          icon: const Icon(
                            Icons.cloud_upload_outlined,
                            size: 18,
                          ),
                          label: Text(
                            l10n.backupUpload,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('backup_webdav_download'),
                          onPressed: _busy
                              ? null
                              : () => _syncWebDav(upload: false),
                          icon: const Icon(
                            Icons.cloud_download_outlined,
                            size: 18,
                          ),
                          label: Text(
                            l10n.backupDownload,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (_status != null) ...[
                const SizedBox(height: 12),
                Text(
                  _status!,
                  key: const ValueKey('backup_status'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _statusIsError
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded section card used by the backup screen.
class _BackupCard extends StatelessWidget {
  const _BackupCard({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerHigh.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}
