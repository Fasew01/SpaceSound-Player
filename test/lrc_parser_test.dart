import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';

void main() {
  test('parses timed lines and skips metadata', () {
    const raw = '''
[ar:Daft Punk]
[00:12.50]First line
[00:15.00]Second line
[01:02.25][01:20.25]Repeated line
''';
    final lines = LrcParser.parse(raw);

    expect(lines, hasLength(4));
    expect(lines.first.time, const Duration(seconds: 12, milliseconds: 500));
    expect(lines.first.text, 'First line');
    expect(
      lines.last.time,
      const Duration(minutes: 1, seconds: 20, milliseconds: 250),
    );
    expect(lines.last.text, 'Repeated line');
  });

  test('works with one and three digit fractions', () {
    final lines = LrcParser.parse('[00:05.1]a\n[00:06.123]b');
    expect(lines[0].time, const Duration(seconds: 5, milliseconds: 100));
    expect(lines[1].time, const Duration(seconds: 6, milliseconds: 123));
  });

  test('finds the line playing at a position', () {
    final lines = LrcParser.parse('[00:10.00]a\n[00:20.00]b\n[00:30.00]c');
    expect(LrcParser.currentIndex(lines, Duration.zero), -1);
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 15)), 0);
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 20)), 1);
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 99)), 2);
  });

  test('empty text gives no lines', () {
    expect(LrcParser.parse(''), isEmpty);
  });
}
