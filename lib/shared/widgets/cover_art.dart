import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/features/sources/models/artwork_url.dart';

/// Square cover image with a placeholder and a disk cache.
class CoverArt extends StatelessWidget {
  /// Creates a cover.
  const CoverArt({
    super.key,
    this.url,
    this.filePath,
    this.size,
    this.radius = 12,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  /// Image URL, or `null` for the placeholder.
  final String? url;

  /// Local image file path. Takes priority over [url] when present.
  final String? filePath;

  /// Side length. When `null` the widget fills its parent.
  final double? size;

  /// Corner radius.
  final double radius;

  /// Maximum width kept in the in-memory image cache.
  final int? memCacheWidth;

  /// Maximum height kept in the in-memory image cache.
  final int? memCacheHeight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = Container(
      color: colors.surfaceContainerHigh,
      child: Icon(Icons.album, color: colors.primary),
    );
    // Lists/cards decode covers at 256 px; the player explicitly asks 512.
    final cacheWidth = memCacheWidth ?? 256;
    final cacheHeight = memCacheHeight ?? 256;
    Widget image(String imageUrl, {required bool allowFallback}) =>
        CachedNetworkImage(
          imageUrl: imageUrl,
          fit: BoxFit.cover,
          memCacheWidth: cacheWidth,
          memCacheHeight: cacheHeight,
          placeholder: (_, _) => placeholder,
          errorWidget: (_, _, _) {
            final fallback = allowFallback
                ? fallbackArtworkUrl(imageUrl)
                : null;
            if (fallback == null || fallback == imageUrl) return placeholder;
            return image(fallback, allowFallback: false);
          },
        );
    Widget local(String path) => Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
      errorBuilder: (_, _, _) => placeholder,
    );
    final localPath = filePath;
    final child = localPath != null && localPath.isNotEmpty
        ? local(localPath)
        : (url == null || url!.isEmpty
              ? placeholder
              : image(url!, allowFallback: true));
    final boxed = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: size == null
          ? child
          : SizedBox.square(dimension: size, child: child),
    );
    return boxed;
  }
}
