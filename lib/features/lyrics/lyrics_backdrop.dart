import 'package:material_ui/material_ui.dart';

import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/cover_backdrop.dart';

/// Backdrop used behind Fullscreen Lyrics.
///
/// Uses the classic zoomed blurred cover look.
class LyricsBackdrop extends StatelessWidget {
  /// Creates the backdrop.
  const LyricsBackdrop({
    super.key,
    this.track,
    this.url,
    required this.child,
    this.enabled = false,
  });

  /// Current track, used for its artwork URL.
  final SourceTrack? track;

  /// Cover image URL. Takes precedence over [track].
  final String? url;

  /// Foreground content.
  final Widget child;

  /// Kept for compatibility with the old video backdrop API; ignored.
  final bool enabled;

  /// Resolved artwork URL.
  String? get artworkUrl => url ?? track?.artworkUrl;

  @override
  Widget build(BuildContext context) {
    return CoverBackdrop(url: artworkUrl, scale: 1.15, child: child);
  }
}
