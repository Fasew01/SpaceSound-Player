import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/network/network_route.dart';
import 'package:spacesound/features/sources/youtube/mirrors.dart';

const _valid = '''
{
  "schema_version": 1,
  "updated_at": "2026-12-13T00:00:00Z",
  "piped": ["https://piped.example"],
  "invidious": ["https://inv.example", 42]
}
''';

void main() {
  test('parses mirrors and builds routes', () {
    final config = MirrorsConfig.tryParse(_valid);

    expect(config, isNotNull);
    expect(config!.piped, hasLength(1));
    expect(config.invidious, hasLength(1));
    expect(config.updatedAt, DateTime.utc(2026, 12, 13));

    final routes = config.toRoutes();
    expect(routes, hasLength(2));
    expect(routes.first.kind, RouteKind.piped);
    expect(routes.last.kind, RouteKind.invidious);
    expect(routes.first.id, 'piped:piped.example');
  });

  test('returns null for broken or unknown files', () {
    expect(MirrorsConfig.tryParse('{not json'), isNull);
    expect(MirrorsConfig.tryParse('{"schema_version": 2}'), isNull);
    expect(MirrorsConfig.tryParse('[]'), isNull);
  });

  test('parses SoundCloud proxy prefixes and exposes defaults', () {
    final config = MirrorsConfig.tryParse('''
    {
      "schema_version": 1,
      "soundcloud": [
        "https://corsproxy.io/?url=",
        "https://api.allorigins.win/raw?url=",
        "ftp://bad.example"
      ]
    }
    ''');
    expect(config, isNotNull);
    expect(config!.piped, isEmpty);
    expect(config.soundcloud, hasLength(2));
    expect(config.soundcloud.first.toString(), 'https://corsproxy.io/?url=');
    expect(config.hasMirrors, isTrue);
    expect(config.toRoutes(), isEmpty);

    final defaults = MirrorsConfig.defaults();
    expect(defaults.soundcloud, isNotEmpty);
    expect(MirrorsConfig.empty.hasMirrors, isFalse);
  });
}
