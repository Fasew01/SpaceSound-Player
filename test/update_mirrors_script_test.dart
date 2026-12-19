import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('update_mirrors.py rewrites only piped/invidious/updated_at', () async {
    final dir = await Directory.systemTemp.createTemp('spacesound_mirrors');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'mirrors.json'));
    await file.writeAsString(
      jsonEncode({
        'schema_version': 1,
        'updated_at': '2026-12-18T00:00:00Z',
        'piped': ['https://old-piped.example'],
        'invidious': ['https://old-inv.example'],
        'soundcloud': ['https://corsproxy.io/?url='],
        'ru_mp3_mirrors': ['https://hitmotop.com'],
        'rus_mp3': ['https://rus.example'],
        'audius': ['https://audius.example'],
        'deezer': {'enabled': true},
        'custom_setting': 'keep me',
      }),
    );

    final script = p.join(
      Directory.current.path,
      'scripts',
      'update_mirrors.py',
    );
    final python = Platform.isWindows ? 'python' : 'python3';
    ProcessResult result;
    try {
      result = await Process.run(
        python,
        [
          '-c',
          'import importlib.util, sys\n'
              'spec = importlib.util.spec_from_file_location("um", sys.argv[1])\n'
              'm = importlib.util.module_from_spec(spec)\n'
              'spec.loader.exec_module(m)\n'
              'm.write_mirrors(["https://new-piped.example"], '
              '["https://new-inv.example"])\n',
          script,
        ],
        environment: {
          ...Platform.environment,
          'SPACESOUND_MIRRORS_PATH': file.path,
        },
      );
    } on ProcessException {
      // Python is not installed on every developer machine.
      return;
    }
    expect(result.exitCode, 0, reason: '${result.stderr}');

    final updated =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(updated['piped'], ['https://new-piped.example']);
    expect(updated['invidious'], ['https://new-inv.example']);
    expect(updated['updated_at'], isNot('2026-12-18T00:00:00Z'));
    // Everything else is preserved verbatim.
    expect(updated['schema_version'], 1);
    expect(updated['soundcloud'], ['https://corsproxy.io/?url=']);
    expect(updated['ru_mp3_mirrors'], ['https://hitmotop.com']);
    expect(updated['rus_mp3'], ['https://rus.example']);
    expect(updated['audius'], ['https://audius.example']);
    expect(updated['deezer'], {'enabled': true});
    expect(updated['custom_setting'], 'keep me');
  });
}
