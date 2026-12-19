import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/network_route.dart';
import 'package:spacesound/features/sources/youtube/mirror_auto_refresh.dart';
import 'package:spacesound/features/sources/youtube/mirror_repository.dart';
import 'package:spacesound/features/sources/youtube/mirrors.dart';

final class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

const _remote = '''
{
  "schema_version": 1,
  "updated_at": "2026-12-16T10:00:00Z",
  "piped": ["https://piped.remote.example"],
  "invidious": ["https://inv.remote.example"]
}
''';

const _asset = '''
{
  "schema_version": 1,
  "updated_at": "2026-12-15T00:00:00Z",
  "piped": ["https://piped.asset.example"],
  "invidious": ["https://inv.asset.example"]
}
''';

void main() {
  group('MirrorsConfig validation', () {
    test('rejects broken schema, wrong scheme and empty lists', () {
      expect(MirrorsConfig.tryParse('{not json'), isNull);
      expect(MirrorsConfig.tryParse('{"schema_version": 2}'), isNull);
      expect(
        MirrorsConfig.tryParse(
          '{"schema_version": 1, "piped": [], "invidious": []}',
        ),
        isNull,
      );
      expect(
        MirrorsConfig.tryParse(
          '{"schema_version": 1, "piped": ["ftp://bad.example", 42]}',
        ),
        isNull,
      );
    });

    test('filters invalid entries and removes duplicates', () {
      final config = MirrorsConfig.tryParse('''
      {
        "schema_version": 1,
        "piped": [
          "https://piped.example/",
          "https://piped.example",
          "not a url",
          "ftp://bad.example"
        ],
        "invidious": ["https://inv.example"]
      }
      ''');
      expect(config, isNotNull);
      expect(config!.piped.map((u) => u.toString()), ['https://piped.example']);
      expect(config.invidious, hasLength(1));
      expect(config.hasMirrors, isTrue);
    });
  });

  group('MirrorRepository update flow', () {
    test(
      'falls back from GitHub to jsDelivr, busts cache and saves locally',
      () async {
        final requested = <RequestOptions>[];
        final dio = Dio()
          ..httpClientAdapter = _FakeAdapter((options) async {
            requested.add(options);
            final host = options.uri.host;
            if (host == 'raw.githubusercontent.com') {
              return ResponseBody.fromString('missing', 404);
            }
            if (host == 'cdn.jsdelivr.net') {
              return ResponseBody.fromString(_remote, 200);
            }
            return ResponseBody.fromString('', 404);
          });
        String? saved;
        final repository = MirrorRepository(
          dio: dio,
          loadAsset: () async => _asset,
          saveCache: (body) async => saved = body,
          clock: () => DateTime.utc(2026, 12, 16, 12),
        );

        final config = await repository.load();

        expect(config.piped.single.toString(), 'https://piped.remote.example');
        expect(repository.sourceLabel, 'cdn.jsdelivr.net');
        expect(saved, _remote);
        final remoteRequests = requested
            .where((r) => r.uri.queryParameters.containsKey('t'))
            .toList();
        expect(remoteRequests, hasLength(2));
        expect(
          remoteRequests.first.headers.entries.any(
            (entry) =>
                entry.key.toLowerCase() == 'cache-control' &&
                entry.value == 'no-cache',
          ),
          isTrue,
        );
        expect(
          NetworkLimits.mirrorsSources.every(
            (url) => url.contains('main/assets/mirrors.json'),
          ),
          isTrue,
        );
      },
    );

    test(
      'remote partial file merges built-in defaults and keeps extra sections',
      () async {
        const remoteWithExtras = '''
        {
          "schema_version": 1,
          "updated_at": "2026-12-16T10:00:00Z",
          "piped": ["https://piped.remote.example"],
          "invidious": ["https://inv.remote.example"],
          "deezer": {"enabled": true},
          "audius": ["https://audius.example"]
        }
        ''';
        final dio = Dio()
          ..httpClientAdapter = _FakeAdapter((options) async {
            return ResponseBody.fromString(remoteWithExtras, 200);
          });
        final repository = MirrorRepository(
          dio: dio,
          loadAsset: () async => _asset,
        );

        final config = await repository.load();

        expect(config.piped.single.host, 'piped.remote.example');
        // Missing known lists are filled from built-in defaults.
        expect(config.soundcloud, isNotEmpty);
        expect(config.ruMp3Mirrors, isNotEmpty);
        // Unknown sections survive untouched.
        expect(config.extra['deezer'], {'enabled': true});
        expect(config.extra['audius'], ['https://audius.example']);

        final filtered = await repository.filterLive(config);
        expect(filtered.extra['deezer'], {'enabled': true});
        expect(filtered.soundcloud, isNotEmpty);
      },
    );

    test('uses the built-in snapshot when both remote sources fail', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((options) async {
          return ResponseBody.fromString('down', 500);
        });
      final repository = MirrorRepository(
        dio: dio,
        loadAsset: () async => _asset,
      );

      final config = await repository.load();

      expect(config.piped.single.toString(), 'https://piped.asset.example');
      expect(repository.sourceLabel, 'built-in snapshot');
    });

    test(
      'uses a fresh local cache before network and falls back to it',
      () async {
        final now = DateTime.utc(2026, 12, 16, 12);
        var networkCalls = 0;
        final dio = Dio()
          ..httpClientAdapter = _FakeAdapter((options) async {
            networkCalls++;
            return ResponseBody.fromString('down', 500);
          });
        final fresh = MirrorRepository(
          dio: dio,
          loadAsset: () async => _asset,
          loadCache: () async => MirrorsCacheEntry(
            body: _remote,
            savedAt: now.subtract(const Duration(hours: 1)),
          ),
          clock: () => now,
        );
        final local = await fresh.load();
        expect(local.piped.single.host, 'piped.remote.example');
        expect(fresh.sourceLabel, 'local cache');
        expect(networkCalls, 0);

        final stale = MirrorRepository(
          dio: dio,
          loadAsset: () async => _asset,
          loadCache: () async => MirrorsCacheEntry(
            body: _remote,
            savedAt: now.subtract(const Duration(days: 2)),
          ),
          clock: () => now,
        );
        final fallback = await stale.load(refresh: true);
        expect(fallback.piped.single.host, 'piped.remote.example');
      },
    );

    test(
      'health check keeps live mirrors, orders fastest and falls back',
      () async {
        final dio = Dio()
          ..httpClientAdapter = _FakeAdapter((options) async {
            if (options.uri.host == 'piped.good.example' &&
                options.uri.path == '/healthcheck') {
              return ResponseBody.fromString('ok', 200);
            }
            if (options.uri.host == 'piped.slow.example' &&
                options.uri.path == '/healthcheck') {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              return ResponseBody.fromString('ok', 200);
            }
            if (options.uri.host == 'inv.good.example' &&
                options.uri.path == '/api/v1/stats') {
              return ResponseBody.fromString('{}', 200);
            }
            return ResponseBody.fromString('down', 503);
          });
        final repository = MirrorRepository(
          dio: dio,
          loadAsset: () async => _asset,
        );
        final config = MirrorsConfig(
          piped: [
            Uri.parse('https://piped.dead.example'),
            Uri.parse('https://piped.slow.example'),
            Uri.parse('https://piped.good.example'),
          ],
          invidious: [
            Uri.parse('https://inv.dead.example'),
            Uri.parse('https://inv.good.example'),
          ],
          soundcloud: [Uri.parse('https://corsproxy.io/?url=')],
        );

        final filtered = await repository.filterLive(config);

        expect(repository.livePiped, 2);
        expect(repository.liveInvidious, 1);
        expect(repository.liveMirrorCount, 3);
        expect(filtered.piped.first.host, 'piped.good.example');
        expect(repository.fastest(RouteKind.piped)?.host, 'piped.good.example');
        expect(filtered.invidious.single.host, 'inv.good.example');
        expect(
          filtered.soundcloud.single.toString(),
          'https://corsproxy.io/?url=',
        );
      },
    );

    test(
      'auto refresh chooses adaptive intervals and keeps one timer',
      () async {
        final dio = Dio()
          ..httpClientAdapter = _FakeAdapter((options) async {
            final host = options.uri.host;
            if (host == 'cdn.jsdelivr.net' ||
                host == 'raw.githubusercontent.com') {
              return ResponseBody.fromString(_remote, 200);
            }
            if (options.uri.path == '/healthcheck' ||
                options.uri.path == '/api/v1/stats') {
              return ResponseBody.fromString('ok', 200);
            }
            return ResponseBody.fromString('', 404);
          });
        final repository = MirrorRepository(
          dio: dio,
          loadAsset: () async => _asset,
        );
        final configured = MirrorAutoRefresh(repository: repository);
        expect(configured.intervalFor(0), const Duration(minutes: 7));
        expect(configured.intervalFor(2), const Duration(minutes: 10));
        expect(configured.intervalFor(3), const Duration(minutes: 25));
        final auto = MirrorAutoRefresh(
          repository: repository,
          initialDelay: const Duration(milliseconds: 5),
          unstableInterval: const Duration(milliseconds: 200),
          stabilizingInterval: const Duration(milliseconds: 200),
          normalInterval: const Duration(milliseconds: 200),
        );

        auto.start();
        auto.start();
        expect(auto.isRunning, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(auto.checks, greaterThanOrEqualTo(1));
        final checksBeforeStop = auto.checks;
        auto.stop();
        expect(auto.isRunning, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 260));
        expect(auto.checks, checksBeforeStop);
      },
    );
  });
}
