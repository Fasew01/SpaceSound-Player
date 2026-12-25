import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/stream_source_policy.dart';
import 'package:spacesound/core/config/network_limits.dart';

void main() {
  group('StreamSourcePolicy', () {
    test('ranks exact high-quality providers before metadata fallbacks', () {
      final ranked = StreamSourcePolicy.rank(const [
        'audius',
        'soundcloud-match',
        'invidious',
        'youtube',
        'rusmp3',
      ]);
      expect(ranked, [
        'youtube',
        'invidious',
        'soundcloud-match',
        'rusmp3',
        'audius',
      ]);
    });

    test('keeps relative order inside the same tier', () {
      expect(StreamSourcePolicy.rank(const ['piped', 'invidious']), [
        'piped',
        'invidious',
      ]);
    });

    test('every provider has a strict timeout and quality rationale', () {
      for (final profile in StreamSourcePolicy.profiles.values) {
        expect(profile.timeout, greaterThan(Duration.zero));
        expect(profile.timeout, lessThanOrEqualTo(const Duration(seconds: 8)));
        expect(profile.quality, isNotEmpty);
      }
      expect(
        NetworkLimits.streamLoadTimeout,
        lessThanOrEqualTo(const Duration(seconds: 4)),
      );
      expect(
        NetworkLimits.streamRetryTimeout,
        lessThanOrEqualTo(const Duration(seconds: 4)),
      );
      expect(
        NetworkLimits.soundCloudResolveTimeout,
        lessThanOrEqualTo(const Duration(seconds: 8)),
      );
    });
  });
}
