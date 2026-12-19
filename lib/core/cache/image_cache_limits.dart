import 'package:flutter/painting.dart';

/// Hard cap on the in-memory image cache: 64 MiB and 150 decoded covers.
///
/// This keeps the desktop process from holding large uncompressed textures
/// in RAM while the app is minimized or running games in the background.
const int maxImageCacheEntries = 150;
const int maxImageCacheBytes = 64 * 1024 * 1024;

/// Applies [maxImageCacheEntries] and [maxImageCacheBytes] to [cache], or to
/// the global [PaintingBinding.instance.imageCache] when omitted.
void applyImageCacheLimits([ImageCache? cache]) {
  final target = cache ?? PaintingBinding.instance.imageCache;
  target.maximumSize = maxImageCacheEntries;
  target.maximumSizeBytes = maxImageCacheBytes;
}
