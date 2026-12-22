import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/shared/utils/track_count_format.dart';

void main() {
  group('formatTrackCount', () {
    test('uses all Russian plural forms', () {
      expect(formatTrackCount(1), '1 трек');
      expect(formatTrackCount(2), '2 трека');
      expect(formatTrackCount(3), '3 трека');
      expect(formatTrackCount(4), '4 трека');
      expect(formatTrackCount(5), '5 треков');
      expect(formatTrackCount(0), '0 треков');
      expect(formatTrackCount(11), '11 треков');
      expect(formatTrackCount(12), '12 треков');
      expect(formatTrackCount(14), '14 треков');
      expect(formatTrackCount(21), '21 трек');
      expect(formatTrackCount(22), '22 трека');
      expect(formatTrackCount(25), '25 треков');
      expect(formatTrackCount(101), '101 трек');
      expect(formatTrackCount(111), '111 треков');
    });

    test('uses English plural forms when requested', () {
      expect(formatTrackCount(1, languageCode: 'en'), '1 track');
      expect(formatTrackCount(2, languageCode: 'en-US'), '2 tracks');
      expect(formatTrackCount(0, languageCode: 'en'), '0 tracks');
    });
  });
}
