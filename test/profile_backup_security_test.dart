import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/backup/profile_backup.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

void main() {
  test('a profile backup keeps no passwords or proxy credentials', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'proxy.kind': 'socks5',
      'proxy.host': '127.0.0.1',
      'proxy.port': 1080,
      'proxy.username': 'night-user',
      // A legacy plain preference must never reach the backup file.
      'proxy.password': 'legacy-secret',
      'webdav.url': 'https://dav.example/backup.json',
      'webdav.username': 'dav-user',
      'webdav.password': 'dav-secret',
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(
      prefs: prefs,
      readProxyPassword: () async => 'proxy-secret',
    );
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final data = await ProfileBackup.exportData(db, settings: settings);
    final encoded = jsonEncode(data).toLowerCase();

    expect(encoded, isNot(contains('password')));
    expect(encoded, isNot(contains('secret')));
    expect(encoded, isNot(contains('proxy')));
    expect(encoded, isNot(contains('webdav')));
    expect(encoded, isNot(contains('night-user')));
    expect(encoded, isNot(contains('dav-user')));
    expect(data['playback'], {'volume': 1.0, 'muted': false});
  });
}
