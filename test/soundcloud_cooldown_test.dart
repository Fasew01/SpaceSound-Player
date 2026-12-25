import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/network/host_cooldown.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<String> requested = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requested.add(options.uri.toString());
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('host cooldown lasts 15 minutes and then expires', () {
    var now = DateTime(2026, 12, 24, 7, 4);
    final registry = HostCooldownRegistry(now: () => now);
    const host = HostCooldownRegistry.soundCloudHlsHost;

    expect(registry.isCoolingHost(host), isFalse);
    registry.markHost(host);
    expect(registry.isCoolingHost(host), isTrue);
    expect(
      registry.remainingForHost(host),
      HostCooldownRegistry.defaultCooldown,
    );

    now = now.add(const Duration(minutes: 14, seconds: 59));
    expect(registry.isCoolingHost(host), isTrue);
    now = now.add(const Duration(seconds: 1));
    expect(registry.isCoolingHost(host), isFalse);
  });

  test('HlsProxy marks playback.media-streaming.soundcloud.cloud on '
      'receiveTimeout and skips it afterwards', () async {
    final directory = await Directory.systemTemp.createTemp(
      'spacesound_hls_cooldown_test',
    );
    final cooldowns = HostCooldownRegistry();
    final adapter = _Adapter((options) async {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    });
    final proxy = await HlsProxy.start(
      dio: Dio()..httpClientAdapter = adapter,
      cacheDirectory: directory,
      cooldowns: cooldowns,
    );
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await proxy.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    const host = HostCooldownRegistry.soundCloudHlsHost;
    final playlist = Uri.parse('https://$host/media/stream.m3u8');
    expect(cooldowns.isCoolingHost(host), isFalse);

    final first = await client.getUrl(proxy.bridge(playlist));
    final firstResponse = await first.close().timeout(
      const Duration(seconds: 3),
    );
    expect(firstResponse.statusCode, HttpStatus.badGateway);
    await firstResponse.drain<void>();
    expect(cooldowns.isCoolingHost(host), isTrue);
    expect(adapter.requested, hasLength(1));

    // A second request must fail fast without touching the cooling host.
    final second = await client.getUrl(proxy.bridge(playlist));
    final secondResponse = await second.close().timeout(
      const Duration(seconds: 3),
    );
    expect(secondResponse.statusCode, HttpStatus.badGateway);
    await secondResponse.drain<void>();
    expect(adapter.requested, hasLength(1));
  });

  test('SoundCloudSource refuses HLS on a cooling host so playback can fall '
      'through to RusMp3', () async {
    final dir = await Directory.systemTemp.createTemp(
      'spacesound_sc_cooldown_test',
    );
    addTearDown(() => dir.delete(recursive: true));
    final store = ClientIdStore(directory: () async => dir);
    await store.write('c' * 32);

    const hlsHost = HostCooldownRegistry.soundCloudHlsHost;
    final cooldowns = HostCooldownRegistry();
    cooldowns.markHost(hlsHost);

    final requested = <String>[];
    final adapter = _Adapter((options) async {
      requested.add(options.uri.toString());
      if (options.uri.path == '/tracks/123') {
        return ResponseBody.fromString(
          jsonEncode({
            'id': 123,
            'title': 'Stalling Track',
            'duration': 200000,
            'policy': 'ALLOW',
            'streamable': true,
            'user': {'username': 'Artist'},
            'media': {
              'transcodings': [
                {
                  'format': {'protocol': 'hls', 'mime_type': 'audio/mpeg'},
                  'preset': 'aac_160k',
                  'url': 'https://api-v2.soundcloud.com/media/hls-160k',
                },
              ],
            },
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      if (options.uri.path == '/media/hls-160k') {
        return ResponseBody.fromString(
          jsonEncode({'url': 'https://$hlsHost/media/stream.m3u8?token=abc'}),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return ResponseBody.fromString('', 404);
    });
    final client = SoundCloudClient(
      dio: Dio()..httpClientAdapter = adapter,
      store: store,
      cooldown: cooldowns,
    );
    final directory = await Directory.systemTemp.createTemp(
      'spacesound_hls_dummy_test',
    );
    final proxy = await HlsProxy.start(
      dio: Dio()..httpClientAdapter = adapter,
      cacheDirectory: directory,
      cooldowns: cooldowns,
    );
    addTearDown(() async {
      await proxy.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final source = SoundCloudSource(
      client: client,
      proxy: proxy,
      cooldown: cooldowns,
    );

    await expectLater(
      source.resolveStream(
        const TrackRef(source: 'soundcloud', sourceId: '123'),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('cooldown'),
        ),
      ),
    );
    expect(
      requested.where((url) => url.contains('/media/stream.m3u8')),
      isEmpty,
    );
  });
}
