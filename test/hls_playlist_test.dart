import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/hls_playlist.dart';

void main() {
  test('rewrites segment and key URIs, keeps directives', () {
    const playlist = '''
#EXTM3U
#EXT-X-TARGETDURATION:10
#EXT-X-KEY:METHOD=AES-128,URI="key.bin"
#EXTINF:10.0,
data000.m4s
#EXTINF:10.0,
https://cdn.example/data001.m4s
''';

    final result = rewritePlaylist(
      playlist: playlist,
      base: Uri.parse('https://cdn.example/path/playlist.m3u8'),
      map: (target) => 'local:${target.path}',
    );

    expect(result, contains('URI="local:/path/key.bin"'));
    expect(result, contains('local:/path/data000.m4s'));
    expect(result, contains('local:/data001.m4s'));
    expect(result, contains('#EXT-X-TARGETDURATION:10'));
  });

  test('finds the init segment and media segments in order', () {
    const playlist = '''
#EXTM3U
#EXT-X-VERSION:7
#EXT-X-MAP:URI="init.mp4?x=1"
#EXTINF:10.0,
data000.m4s
#EXTINF:10.0,
data001.m4s
#EXT-X-ENDLIST
''';
    final base = Uri.parse('https://cdn.example/a/playlist.m3u8');
    expect(
      playlistInitSegment(playlist, base: base),
      Uri.parse('https://cdn.example/a/init.mp4?x=1'),
    );
    expect(playlistSegments(playlist, base: base), [
      Uri.parse('https://cdn.example/a/data000.m4s'),
      Uri.parse('https://cdn.example/a/data001.m4s'),
    ]);
    expect(playlistIsEncrypted(playlist), isFalse);
  });

  test('detects encrypted playlists', () {
    const playlist = '''
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="key.bin"
#EXTINF:10.0,
data000.m4s
''';
    expect(playlistIsEncrypted(playlist), isTrue);
  });
}
