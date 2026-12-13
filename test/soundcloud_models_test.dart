import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_models.dart';

Map<String, dynamic> _track({
  int duration = 205000,
  String policy = 'ALLOW',
  List<Map<String, dynamic>> transcodings = const [],
}) => {
  'id': 42,
  'title': 'Carefree',
  'duration': duration,
  'policy': policy,
  'streamable': true,
  'user': {'username': 'Kevin'},
  'media': {'transcodings': transcodings},
};

Map<String, dynamic> _transcoding(String protocol, String preset) => {
  'format': {'protocol': protocol, 'mime_type': 'audio/mpeg'},
  'preset': preset,
  'url': 'https://api-v2.soundcloud.com/media/$preset',
};

void main() {
  test('prefers a progressive stream over HLS', () {
    final track = SoundCloudTrack.tryParse(
      _track(
        transcodings: [
          _transcoding('hls', 'aac_160k'),
          _transcoding('progressive', 'mp3_1_0'),
        ],
      ),
    );

    expect(track, isNotNull);
    expect(track!.playable?.protocol, 'progressive');
  });

  test('falls back to HLS when no progressive stream exists', () {
    final track = SoundCloudTrack.tryParse(
      _track(
        transcodings: [
          _transcoding('hls', 'aac_96k'),
          _transcoding('hls', 'abr_sq'),
        ],
      ),
    );

    expect(track!.playable?.preset, 'aac_96k');
  });

  test('marks 30 second previews', () {
    final preview = SoundCloudTrack.tryParse(_track(duration: 30000));
    final full = SoundCloudTrack.tryParse(_track());

    expect(preview!.isPreview, isTrue);
    expect(preview.toSourceTrack().isPreview, isTrue);
    expect(full!.isPreview, isFalse);
  });

  test('rejects objects without an id', () {
    expect(SoundCloudTrack.tryParse({'title': 'x'}), isNull);
  });
}
