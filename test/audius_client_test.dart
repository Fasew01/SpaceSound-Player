import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/features/sources/audius/audius_client.dart';

final class _NodeAdapter implements HttpClientAdapter {
  _NodeAdapter(this.handler);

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

Future<SharedPreferences> _prefsWithNodes(List<String> nodes) async {
  SharedPreferences.setMockInitialValues({
    'audius.nodes': nodes,
    'audius.nodes.fetched_at': DateTime.now().toUtc().toIso8601String(),
  });
  return SharedPreferences.getInstance();
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  test('dead discovery nodes never delay a live Audius node', () async {
    final prefs = await _prefsWithNodes([
      'https://dead-a.example',
      'https://dead-b.example',
      'https://live.example',
    ]);
    final deadGate = Completer<void>();
    final deadRequests = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _NodeAdapter((options) async {
        final host = options.uri.host;
        if (host == 'live.example') {
          return _json({
            'data': [
              {
                'id': 'aud-1',
                'title': 'Live Track',
                'user': {'name': 'Artist'},
                'duration': 180000,
              },
            ],
          });
        }
        deadRequests.add(host);
        await deadGate.future;
        return ResponseBody.fromString('timeout', 500);
      });
    addTearDown(() async {
      if (!deadGate.isCompleted) deadGate.complete();
      await Future<void>.delayed(Duration.zero);
    });

    final client = AudiusClient(dio: dio, prefs: prefs);
    final stopwatch = Stopwatch()..start();
    final tracks = await client
        .searchTracks('live')
        .timeout(const Duration(seconds: 2));
    stopwatch.stop();

    expect(tracks.single.id, 'aud-1');
    expect(tracks.single.title, 'Live Track');
    expect(stopwatch.elapsedMilliseconds, lessThan(1200));
    // All nodes were tried concurrently, so a hanging node is skipped.
    expect(deadRequests, containsAll(['dead-a.example', 'dead-b.example']));
  });

  test('all hanging Audius nodes fail after the short node timeout', () async {
    final prefs = await _prefsWithNodes([
      'https://dead-a.example',
      'https://dead-b.example',
    ]);
    final gate = Completer<void>();
    final dio = Dio()
      ..httpClientAdapter = _NodeAdapter((options) async {
        await gate.future;
        return ResponseBody.fromString('timeout', 500);
      });
    addTearDown(() async {
      if (!gate.isCompleted) gate.complete();
      await Future<void>.delayed(Duration.zero);
    });

    final client = AudiusClient(dio: dio, prefs: prefs);
    final stopwatch = Stopwatch()..start();
    await expectLater(
      client.searchTracks('anything'),
      throwsA(isA<TimeoutException>()),
    );
    stopwatch.stop();

    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(1500));
    expect(stopwatch.elapsedMilliseconds, lessThan(3000));
  });
}
