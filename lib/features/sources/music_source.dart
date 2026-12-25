import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Contract every music source implements (spec 10.3).
abstract interface class MusicSource {
  /// Searches tracks by a free-text query.
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit,
    int offset,
    CancelToken? cancelToken,
  });

  /// Resolves a playable address for [ref].
  Future<Uri> resolveStream(TrackRef ref);
}

/// A source that can tell a full stream from a short preview.
///
/// SoundCloud returns 30-second Go+ fragments for some tracks. The resolver
/// keeps such a stream as the last fallback, so a full track from RusMp3 or
/// YouTube wins when it is available.
abstract interface class PreviewAwareStreamSource {
  /// Resolves the stream and reports whether it is a short preview.
  Future<({Uri uri, bool isPreview})> resolveStreamInfo(TrackRef ref);
}

/// A source that can also report an HLS bridge stream.
///
/// SoundCloud returns an HLS playlist for some tracks (`playback.media-
/// streaming.soundcloud.cloud`). The bridge for it can stall, so the stream
/// race holds such a stream until a stable source answers.
abstract interface class DetailedStreamSource {
  /// Resolves the stream with preview and HLS details.
  Future<({Uri uri, bool isPreview, bool isHls})> resolveStreamDetails(
    TrackRef ref,
  );
}
