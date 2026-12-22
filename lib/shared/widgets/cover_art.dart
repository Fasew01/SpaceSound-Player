import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/sources/models/artwork_url.dart';

/// Square cover image with a placeholder and a disk cache.
///
/// When a track has no cover, or its `i.ytimg.com` / `sndcdn.com` image fails
/// or hangs for 3 seconds, the widget falls back to the public iTunes Search
/// API (`mzstatic.com`, 600×600) and caches the found URL through
/// [itunesArtworkResolverProvider].
class CoverArt extends ConsumerStatefulWidget {
  /// Creates a cover.
  const CoverArt({
    super.key,
    this.url,
    this.filePath,
    this.artist,
    this.title,
    this.size,
    this.radius = 12,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  /// Image URL, or `null` for the placeholder.
  final String? url;

  /// Local image file path. Takes priority over [url] when present.
  final String? filePath;

  /// Track artist, used for the iTunes artwork fallback.
  final String? artist;

  /// Track title, used for the iTunes artwork fallback.
  final String? title;

  /// Side length. When `null` the widget fills its parent.
  final double? size;

  /// Corner radius.
  final double radius;

  /// Maximum width kept in the in-memory image cache.
  final int? memCacheWidth;

  /// Maximum height kept in the in-memory image cache.
  final int? memCacheHeight;

  @override
  ConsumerState<CoverArt> createState() => _CoverArtState();
}

class _CoverArtState extends ConsumerState<CoverArt> {
  Timer? _loadTimer;
  bool _primaryLoaded = false;
  bool _primaryErrored = false;
  bool _timedOut = false;
  bool _itunesRequested = false;
  String? _itunesUrl;
  int _generation = 0;

  bool get _hasLocalFile => widget.filePath?.isNotEmpty == true;

  String get _artist => widget.artist?.trim() ?? '';

  String get _title => widget.title?.trim() ?? '';

  bool get _canLookupItunes => _title.isNotEmpty && !_hasLocalFile;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(covariant CoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.filePath != widget.filePath ||
        oldWidget.artist != widget.artist ||
        oldWidget.title != widget.title) {
      _reset();
      _arm();
    }
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    super.dispose();
  }

  void _reset() {
    _generation++;
    _loadTimer?.cancel();
    _loadTimer = null;
    _primaryLoaded = false;
    _primaryErrored = false;
    _timedOut = false;
    _itunesRequested = false;
    _itunesUrl = null;
  }

  void _arm() {
    if (_hasLocalFile || !_canLookupItunes) return;
    final primary = widget.url?.trim() ?? '';
    // No source cover at all: keep the placeholder rather than hitting iTunes
    // for every track tile that simply has no artwork metadata.
    if (primary.isEmpty) return;
    _startTimer();
  }

  void _startTimer() {
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 3), () {
      _loadTimer = null;
      if (!mounted || _primaryLoaded || _timedOut || _primaryErrored) return;
      setState(() {
        _timedOut = true;
      });
      _requestItunes();
    });
  }

  void _requestItunes() {
    if (_itunesRequested || !_canLookupItunes) return;
    _itunesRequested = true;
    final generation = _generation;
    final resolver = ref.read(itunesArtworkResolverProvider);
    resolver
        .lookup(_artist, _title)
        .then((url) {
          if (!mounted || generation != _generation || url == null) return;
          if (_itunesUrl == url) return;
          setState(() {
            _itunesUrl = url;
          });
        })
        .catchError((Object _) {
          // The placeholder stays; artwork is never a critical failure.
        });
  }

  void _markPrimaryLoaded() {
    _primaryLoaded = true;
    _loadTimer?.cancel();
    _loadTimer = null;
  }

  void _schedulePrimaryError() {
    if (_primaryErrored) return;
    _primaryErrored = true;
    _loadTimer?.cancel();
    _loadTimer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_canLookupItunes && !_itunesRequested) {
        _requestItunes();
      } else if (_itunesUrl != null) {
        setState(() {});
      }
    });
  }

  void _scheduleItunesClear(String badUrl) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _itunesUrl != badUrl) return;
      setState(() {
        _itunesUrl = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = Container(
      color: colors.surfaceContainerHigh,
      child: Icon(Icons.album, color: colors.primary),
    );
    // Lists/cards decode covers at 256 px; the player explicitly asks 512.
    final cacheWidth = widget.memCacheWidth ?? 256;
    final cacheHeight = widget.memCacheHeight ?? 256;

    Widget remoteImage(
      String imageUrl, {
      required bool allowDowngrade,
      required bool isItunes,
    }) {
      return CachedNetworkImage(
        key: ValueKey('$imageUrl|$allowDowngrade|$isItunes'),
        imageUrl: imageUrl,
        fit: BoxFit.cover,
        memCacheWidth: cacheWidth,
        memCacheHeight: cacheHeight,
        placeholder: (_, _) => placeholder,
        imageBuilder: (_, imageProvider) {
          if (allowDowngrade) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _markPrimaryLoaded();
            });
          }
          return Image(
            image: imageProvider,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
          );
        },
        errorWidget: (_, _, _) {
          if (allowDowngrade) {
            final fallback = fallbackArtworkUrl(imageUrl);
            if (fallback != null && fallback != imageUrl) {
              return remoteImage(
                fallback,
                allowDowngrade: false,
                isItunes: false,
              );
            }
            _schedulePrimaryError();
            return placeholder;
          }
          if (!isItunes) {
            // Even the lower-resolution source URL failed: try iTunes.
            _schedulePrimaryError();
            return placeholder;
          }
          // An iTunes URL that 404s should not keep a broken image around.
          _scheduleItunesClear(imageUrl);
          return placeholder;
        },
      );
    }

    Widget localImage(String path) => Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
      errorBuilder: (_, _, _) => placeholder,
    );

    final localPath = widget.filePath;
    final primary = widget.url?.trim() ?? '';
    final Widget child;
    if (localPath != null && localPath.isNotEmpty) {
      child = localImage(localPath);
    } else if (primary.isNotEmpty && !_primaryErrored && !_timedOut) {
      child = remoteImage(primary, allowDowngrade: true, isItunes: false);
    } else if (_itunesUrl != null && _itunesUrl!.isNotEmpty) {
      child = remoteImage(_itunesUrl!, allowDowngrade: false, isItunes: true);
    } else {
      child = placeholder;
    }

    final boxed = ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: widget.size == null
          ? child
          : SizedBox.square(dimension: widget.size, child: child),
    );
    return boxed;
  }
}
