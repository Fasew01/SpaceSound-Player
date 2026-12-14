import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// Square cover image with a placeholder and a disk cache.
class CoverArt extends StatelessWidget {
  /// Creates a cover.
  const CoverArt({
    super.key,
    this.url,
    this.size,
    this.radius = 12,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  /// Image URL, or `null` for the placeholder.
  final String? url;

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
    final child = (url == null || url!.isEmpty)
        ? placeholder
        : CachedNetworkImage(
            imageUrl: url!,
            fit: BoxFit.cover,
            memCacheWidth: memCacheWidth ?? 150,
            memCacheHeight: memCacheHeight ?? 150,
            placeholder: (_, _) => placeholder,
            errorWidget: (_, _, _) => placeholder,
          );
    final boxed = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: size == null
          ? child
          : SizedBox.square(dimension: size, child: child),
    );
    return boxed;
  }
}
