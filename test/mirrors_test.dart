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
  test('preserves unknown sections and merges safely with defaults', () {
    final config = MirrorsConfig.tryParse('''
    {
      "schema_version": 1,
      "updated_at": "2026-12-18T00:00:00Z",
      "piped": ["https://piped.remote.example"],
      "invidious": ["https://inv.remote.example"],
      "deezer": {"enabled": true, "limit": 25},
      "audius": ["https://audius.example"],
      "custom_flag": "kept"
    }
    ''')!;
    expect(config.extra['deezer'], {'enabled': true, 'limit': 25});
    expect(config.extra['audius'], ['https://audius.example']);
    expect(config.extra['custom_flag'], 'kept');

    final merged = config.mergedWithDefaults();
    // Remote Piped/Invidious win; missing SoundCloud/RusMp3 come from defaults.
    expect(merged.piped.single.host, 'piped.remote.example');
    expect(merged.invidious.single.host, 'inv.remote.example');
    expect(merged.soundcloud, isNotEmpty);
    expect(merged.ruMp3Mirrors, isNotEmpty);
    expect(merged.extra['deezer'], {'enabled': true, 'limit': 25});
  });

  test('built-in mirrors.json merge keeps all sections', () {
    final defaults = MirrorsConfig.defaults();
    final fallback = MirrorsConfig(
      piped: defaults.piped,
      invidious: defaults.invidious,
      soundcloud: defaults.soundcloud,
      ruMp3Mirrors: defaults.ruMp3Mirrors,
      extra: const {
        'rus_mp3': ['https://rus.example'],
        'audius': ['https://audius.example'],
      },
    );
    final merged = MirrorsConfig.defaults().mergedWith(fallback);
    expect(merged.soundcloud, isNotEmpty);
    expect(merged.ruMp3Mirrors, isNotEmpty);
    expect(merged.extra['audius'], ['https://audius.example']);
  });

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

  test('drops plain http and local or private mirror hosts', () {
    final config = MirrorsConfig.tryParse('''
    {
      "schema_version": 1,
      "piped": [
        "https://piped.example",
        "http://piped.plain.example",
        "https://localhost",
        "https://127.0.0.1",
        "https://0.0.0.0",
        "https://10.1.2.3",
        "https://192.168.1.10",
        "https://172.16.0.5",
        "https://172.31.9.9",
        "https://169.254.1.1",
        "https://[::1]",
        "file:///etc/passwd",
        "https://172.32.0.5"
      ]
    }
    ''');

    expect(config, isNotNull);
    expect(config!.piped.map((uri) => uri.host), [
      'piped.example',
      '172.32.0.5',
    ]);
    expect(MirrorsConfig.isSafeMirrorHost('piped.example'), isTrue);
    expect(MirrorsConfig.isSafeMirrorHost('localhost'), isFalse);
    expect(MirrorsConfig.isSafeMirrorHost('127.0.0.1'), isFalse);
    expect(MirrorsConfig.isSafeMirrorHost('10.0.0.1'), isFalse);
    expect(MirrorsConfig.isSafeMirrorHost('172.20.0.1'), isFalse);
    expect(MirrorsConfig.isSafeMirrorHost('192.168.0.1'), isFalse);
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
