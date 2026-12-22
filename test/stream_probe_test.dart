import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/stream_probe.dart';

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

void main() {
  test(
    'SoundCloud HLS playlist accepts 200 and sends no Range header',
    () async {
      late Map<String, dynamic> headers;
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter((options) async {
          headers = Map<String, dynamic>.from(options.headers);
          return ResponseBody.fromString(
            '#EXTM3U',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/vnd.apple.mpegurl'],
            },
          );
        });
      final uri = Uri.parse(
        'https://playback.media-streaming.soundcloud.cloud/abc/aac_160k/'
        'playlist.m3u8?client_id=test',
      );
      expect(StreamProbe.isHls(uri), isTrue);
      expect(await StreamProbe.isPlayable(dio, uri), isTrue);
      expect(headers['Referer'], 'https://soundcloud.com/');
      expect(headers['User-Agent'], NetworkLimits.browserUserAgent);
      expect(headers.containsKey('Range'), isFalse);
    },
  );

  test('SoundCloud progressive stream uses Range and accepts 206', () async {
    late Map<String, dynamic> headers;
    final dio = Dio()
      ..httpClientAdapter = _FakeAdapter((options) async {
        headers = Map<String, dynamic>.from(options.headers);
        return ResponseBody.fromString(
          '',
          206,
          headers: {
            Headers.contentTypeHeader: ['audio/mpeg'],
          },
        );
      });
    final uri = Uri.parse(
      'https://cf-hls-media.sndcdn.com/media/0/0/stream.mp3?client_id=test',
    );
    expect(StreamProbe.isHls(uri), isFalse);
    expect(await StreamProbe.isPlayable(dio, uri), isTrue);
    expect(headers['Referer'], 'https://soundcloud.com/');
    expect(headers['Range'], 'bytes=0-0');
  });

  test('RusMp3 streams send browser User-Agent and mirror Referer', () async {
    final muzofond = StreamProbe.headersFor(
      Uri.parse('https://dl3s5.muzofond.fm/abc'),
    );
    expect(muzofond['User-Agent'], NetworkLimits.browserUserAgent);
    expect(muzofond['Referer'], 'https://muzofond.fm/');
    expect(muzofond['Range'], 'bytes=0-0');

    final hitmotop = StreamProbe.headersFor(
      Uri.parse('https://hitmotop.com/get/123.mp3'),
    );
    expect(hitmotop['Referer'], 'https://hitmotop.com/');

    final other = StreamProbe.headersFor(
      Uri.parse('https://cdn.example/track.mp3'),
    );
    expect(other.containsKey('Referer'), isFalse);
  });

  test('rejects a 403 answer and an expired URL', () async {
    final dio = Dio()
      ..httpClientAdapter = _FakeAdapter((options) async {
        return ResponseBody.fromString('', 403);
      });
    final uri = Uri.parse('https://cdn.example/audio.mp3');
    expect(await StreamProbe.isPlayable(dio, uri), isFalse);

    final expired = Uri.parse(
      'https://rr1.googlevideo.com/audio?expire=${DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60}',
    );
    expect(StreamProbe.isFresh(expired), isFalse);
    expect(await StreamProbe.isPlayable(dio, expired), isFalse);
  });

  test('local bridge files are always playable', () async {
    final dio = Dio()
      ..httpClientAdapter = _FakeAdapter((options) async {
        throw StateError('network must not be called for a local file');
      });
    expect(
      await StreamProbe.isPlayable(
        dio,
        Uri.file(
          '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'spacesound_streams${Platform.pathSeparator}track.mp4',
        ),
      ),
      isTrue,
    );
  });
}
