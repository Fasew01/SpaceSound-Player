import 'package:flutter/gestures.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';

/// Artist name shown as a subtle link that opens the in-app artist page.
///
/// A credit line with several artists (`greyrock, tewiq & madk1d`) is split
/// into separate clickable links, one per artist.
/// On desktop the cursor becomes a hand and the text gets a soft underline
/// and accent color on hover.
class ArtistLink extends StatefulWidget {
  /// Creates a link for [artist].
  const ArtistLink({
    super.key,
    required this.artist,
    this.style,
    this.maxLines = 1,
    this.textAlign,
  });

  /// Artist name (or a co-artist credit line) to show and open.
  final String artist;

  /// Text style; defaults to the surrounding text style.
  final TextStyle? style;

  /// Maximum number of lines.
  final int maxLines;

  /// Horizontal text alignment.
  final TextAlign? textAlign;

  @override
  State<ArtistLink> createState() => _ArtistLinkState();
}

class _ArtistLinkState extends State<ArtistLink> {
  bool _hovering = false;
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];
  List<String>? _lastNames;

  void _open(String artist) {
    final name = artist.trim();
    if (name.isEmpty) return;
    context.push('/artist/${Uri.encodeComponent(name)}');
  }

  void _clearRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    _lastNames = null;
  }

  /// Keeps recognizers alive across rebuilds of the whole mini player
  /// (for example while the progress bar ticks). Recreating them on every
  /// build cancels an in-flight tap, so the first click is lost.
  void _syncRecognizers(List<String> names) {
    if (_lastNames != null && _sameNames(_lastNames!, names)) return;
    _clearRecognizers();
    _lastNames = List<String>.of(names);
  }

  bool _sameNames(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(widget.style);
    final names = splitArtists(widget.artist);
    if (names.isEmpty) {
      return Text(
        widget.artist,
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: widget.textAlign,
        style: base,
      );
    }
    _syncRecognizers(names);
    final accent = Theme.of(context).colorScheme.primary;
    final highlight = base.copyWith(
      color: _hovering ? accent : base.color,
      decoration: _hovering ? TextDecoration.underline : TextDecoration.none,
      decorationColor: accent.withValues(alpha: 0.55),
      decorationThickness: 1.2,
    );
    final separatorStyle = base.copyWith(
      color: base.color ?? accent.withValues(alpha: 0.75),
    );
    final spans = <InlineSpan>[];
    for (var i = 0; i < names.length; i++) {
      final name = names[i];
      if (i > 0) spans.add(TextSpan(text: ', ', style: separatorStyle));
      TapGestureRecognizer recognizer;
      if (i < _recognizers.length) {
        recognizer = _recognizers[i];
      } else {
        recognizer = TapGestureRecognizer()..onTap = () => _open(name);
        _recognizers.add(recognizer);
      }
      spans.add(TextSpan(text: name, style: highlight, recognizer: recognizer));
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Text.rich(
        TextSpan(style: base, children: spans),
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: widget.textAlign,
      ),
    );
  }
}

/// Album name shown as a subtle link that opens the album track list.
class AlbumLink extends StatefulWidget {
  /// Creates a link for [album] of [artist].
  const AlbumLink({
    super.key,
    required this.artist,
    required this.album,
    this.style,
    this.maxLines = 1,
    this.textAlign,
  });

  /// Album artist.
  final String artist;

  /// Album title.
  final String album;

  /// Text style; defaults to the surrounding text style.
  final TextStyle? style;

  /// Maximum number of lines.
  final int maxLines;

  /// Horizontal text alignment.
  final TextAlign? textAlign;

  @override
  State<AlbumLink> createState() => _AlbumLinkState();
}

class _AlbumLinkState extends State<AlbumLink> {
  bool _hovering = false;

  void _open() {
    final album = widget.album.trim();
    final artist = widget.artist.trim();
    if (album.isEmpty || artist.isEmpty) return;
    context.push(
      '/artist/${Uri.encodeComponent(artist)}/album/'
      '${Uri.encodeComponent(album)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final album = widget.album.trim();
    final base = DefaultTextStyle.of(context).style.merge(widget.style);
    if (album.isEmpty || widget.artist.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final accent = Theme.of(context).colorScheme.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: Text(
          album,
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          textAlign: widget.textAlign,
          style: base.copyWith(
            color: _hovering ? accent : base.color,
            decoration: _hovering
                ? TextDecoration.underline
                : TextDecoration.none,
            decorationColor: accent.withValues(alpha: 0.55),
            decorationThickness: 1.2,
          ),
        ),
      ),
    );
  }
}
