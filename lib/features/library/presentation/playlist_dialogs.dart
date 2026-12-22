import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/utils/track_count_format.dart';
import 'package:spacesound/shared/widgets/dialog_constraints.dart';

/// `true` when [track] is already present in at least one user playlist.
bool isTrackInAnyPlaylist(Iterable<Playlist> playlists, SourceTrack track) {
  for (final playlist in playlists) {
    for (final item in playlist.tracks) {
      if (item.source == track.source && item.id == track.id) return true;
    }
  }
  return false;
}

/// Shows a dialog that asks for a playlist name.
///
/// Returns the trimmed name, or `null` when the dialog was cancelled.
Future<String?> promptPlaylistName(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const PlaylistNameDialog(),
  );
}

/// Dialog with a single playlist name field; owns its text controller.
class PlaylistNameDialog extends StatefulWidget {
  /// Creates the dialog, optionally prefilled with [initialName].
  const PlaylistNameDialog({
    super.key,
    this.initialName = '',
    this.rename = false,
  });

  /// Initial text shown in the field.
  final String initialName;

  /// `true` to show the rename title instead of the create title.
  final bool rename;

  @override
  State<PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<PlaylistNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      constraints: desktopDialogConstraints(context),
      title: Text(widget.rename ? l10n.plRename : l10n.plNewTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: l10n.plNameHint),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          key: const ValueKey('playlist_name_confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(l10n.plCreateAction),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(l10n.plCancel),
        ),
      ],
    );
  }
}

/// Opens the shared playlist picker for [track].
Future<void> showPlaylistPicker(BuildContext context, SourceTrack track) {
  return showDialog<void>(
    context: context,
    builder: (_) => PlaylistPickerDialog(track: track),
  );
}

/// Modal playlist picker: toggles [track] in existing playlists and creates
/// new playlists with the track already added.
class PlaylistPickerDialog extends ConsumerStatefulWidget {
  /// Creates the picker for [track].
  const PlaylistPickerDialog({super.key, required this.track});

  /// Track being added or removed.
  final SourceTrack track;

  @override
  ConsumerState<PlaylistPickerDialog> createState() =>
      _PlaylistPickerDialogState();
}

class _PlaylistPickerDialogState extends ConsumerState<PlaylistPickerDialog> {
  List<Playlist>? _playlists;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final all = await ref.read(playlistRepositoryProvider).all();
      if (!mounted) return;
      setState(() => _playlists = all);
    } catch (_) {
      if (!mounted) return;
      setState(() => _playlists = const <Playlist>[]);
    }
  }

  bool _contains(Playlist playlist) {
    for (final item in playlist.tracks) {
      if (item.source == widget.track.source && item.id == widget.track.id) {
        return true;
      }
    }
    return false;
  }

  void _notify(ScaffoldMessengerState? messenger, String message) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggle(Playlist playlist, bool add) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repository = ref.read(playlistRepositoryProvider);
    setState(() => _busy = true);
    try {
      if (add) {
        if (await repository.contains(playlist.id, widget.track)) {
          _notify(messenger, l10n.plAlreadyIn(playlist.name));
          return;
        }
        await repository.addTrack(playlist.id, widget.track);
        ref.invalidate(playlistsProvider);
        if (!mounted) return;
        _notify(messenger, l10n.plAddedTo(playlist.name));
      } else {
        await repository.removeTrack(playlist.id, widget.track);
        ref.invalidate(playlistsProvider);
        if (!mounted) return;
        _notify(messenger, l10n.plRemovedFrom(playlist.name));
      }
    } catch (_) {
      if (mounted) _notify(messenger, l10n.plUpdateFailed);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _reload();
      }
    }
  }

  Future<void> _createPlaylist() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final name = await promptPlaylistName(context);
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final id = await ref.read(playlistsProvider.notifier).create(trimmed);
      await ref.read(playlistRepositoryProvider).addTrack(id, widget.track);
      ref.invalidate(playlistsProvider);
      if (!mounted) return;
      _notify(messenger, l10n.plAddedTo(trimmed));
    } catch (_) {
      if (mounted) _notify(messenger, l10n.plUpdateFailed);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final playlists = _playlists;
    final width = MediaQuery.sizeOf(context).width;
    return AlertDialog(
      constraints: desktopDialogConstraints(context),
      title: Text(l10n.plAddTo),
      content: SizedBox(
        width: width >= 768 ? 480 : 340,
        child: playlists == null
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              )
            : playlists.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(l10n.plEmpty),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final playlist in playlists)
                      CheckboxListTile(
                        key: ValueKey('playlist_toggle_${playlist.id}'),
                        value: _contains(playlist),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        title: Text(playlist.name),
                        subtitle: Text(
                          formatTrackCount(
                            playlist.tracks.length,
                            languageCode: l10n.localeName,
                          ),
                        ),
                        onChanged: _busy
                            ? null
                            : (value) => _toggle(playlist, value ?? false),
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton.icon(
          key: const ValueKey('playlist_picker_create'),
          onPressed: _busy ? null : _createPlaylist,
          icon: const Icon(Icons.add_rounded),
          label: Text(l10n.plCreate),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.plCancel),
        ),
      ],
    );
  }
}

/// Button that opens [PlaylistPickerDialog] for [track].
///
/// The icon switches to a checked playlist once the track belongs to any
/// user playlist, and refreshes automatically after the picker edits it.
class PlaylistActionButton extends ConsumerWidget {
  /// Creates the button for [track].
  const PlaylistActionButton({
    super.key,
    required this.track,
    this.iconSize = 26,
    this.color,
    this.constraints,
    this.padding = EdgeInsets.zero,
    this.visualDensity = VisualDensity.compact,
    this.style,
  });

  /// Track to add to playlists.
  final SourceTrack track;

  /// Icon size.
  final double iconSize;

  /// Optional icon color.
  final Color? color;

  /// Optional button constraints for compact toolbars.
  final BoxConstraints? constraints;

  /// Optional button padding.
  final EdgeInsetsGeometry padding;

  /// Button density.
  final VisualDensity visualDensity;

  /// Optional button style, e.g. to shrink the tap target in mini player.
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final added = isTrackInAnyPlaylist(playlists, track);
    final l10n = AppLocalizations.of(context);
    return IconButton(
      tooltip: l10n.plAddTo,
      iconSize: iconSize,
      color: color,
      padding: padding,
      constraints: constraints,
      visualDensity: visualDensity,
      style: style,
      icon: Icon(
        added ? Icons.playlist_add_check_rounded : Icons.playlist_add_rounded,
      ),
      onPressed: () => showPlaylistPicker(context, track),
    );
  }
}
