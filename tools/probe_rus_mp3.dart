// Live check of RusMp3 streams: search, resolve and download the first MP3
// bytes with the same headers the native players send.
//
// Run from the project root:
//   dart tools/probe_rus_mp3.dart

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/stream_request_headers.dart';
import 'package:spacesound/core/sources/ru_mp3/rus_mp3_source.dart';

Future<void> main() async {
  final dio = Dio();
  final mirrors = RusMp3Source.defaultMirrors;
  var anyWorking = false;
  for (final mirror in mirrors) {
    stdout.writeln('\n=== ${mirror.host} ===');
    final source = RusMp3Source(
      dio: dio,
      mirrors: <Uri>[mirror],
      log: (message) => stdout.writeln('  $message'),
    );
    try {
      final tracks = await source.searchTracks('Кино Группа крови', limit: 5);
      stdout.writeln('  search: ${tracks.length} tracks');
      if (tracks.isEmpty) continue;
      final first = tracks.first;
      stdout.writeln('  first: ${first.artist} - ${first.title}');
      final uri = await source.resolveStream(first.ref);
      stdout.writeln('  stream: ${uri.scheme}://${uri.host}${uri.path}');
      final response = await dio
          .get<ResponseBody>(
            uri.toString(),
            options: Options(
              responseType: ResponseType.stream,
              validateStatus: (status) => status != null,
              headers: <String, String>{
                ...StreamRequestHeaders.forUri(uri),
                'Range': 'bytes=0-32767',
              },
            ),
          )
          .timeout(const Duration(seconds: 12));
      final body = response.data;
      final bytes = <int>[];
      if (body != null) {
        await for (final chunk in body.stream.timeout(
          const Duration(seconds: 8),
        )) {
          bytes.addAll(chunk);
          if (bytes.length >= 32768) break;
        }
      }
      final contentType = response.headers.value('content-type') ?? '?';
      final status = response.statusCode ?? 0;
      final statusOk = status == 200 || status == 206;
      final audio = contentType.toLowerCase().startsWith('audio/');
      final hasAudio = audio && bytes.length >= 4096;
      final prefix = bytes
          .take(4)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(' ');
      stdout.writeln(
        '  result: HTTP $status, $contentType, ${bytes.length} bytes, '
        'prefix=$prefix',
      );
      if (statusOk && hasAudio) {
        anyWorking = true;
        stdout.writeln('  OK: real MP3 audio');
      } else {
        stdout.writeln('  FAIL: not playable MP3 audio');
      }
    } catch (error) {
      stdout.writeln('  FAIL: $error');
    }
  }
  if (!anyWorking) {
    stderr.writeln('\nNo working RusMp3 mirror answered with audio.');
    exitCode = 1;
  } else {
    stdout.writeln('\nRusMp3 live probe passed.');
  }
  dio.close(force: true);
}
