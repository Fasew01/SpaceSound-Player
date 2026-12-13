import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:sqlite3/sqlite3.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: '42',
  title: 'Carefree',
  artist: 'Kevin MacLeod',
  duration: Duration(seconds: 205),
);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('spacesound_db');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('history, likes and queue survive a reopen', () async {
    final file = File(p.join(dir.path, 'app.sqlite'));

    var db = AppDatabase.openFile(file);
    await HistoryRepository(db).record(_track);
    await LikesRepository(db).toggle(_track);
    await QueueRepository(db).save(const [
      _track,
      SourceTrack(source: 'soundcloud', id: '7', title: 'B', artist: 'C'),
    ]);
    await db.close();

    db = AppDatabase.openFile(file);
    final history = await HistoryRepository(db).recent();
    final liked = await LikesRepository(db).isLiked(_track.ref);
    final queue = await QueueRepository(db).load();
    await db.close();

    expect(history.single.title, 'Carefree');
    expect(liked, isTrue);
    expect(queue.map((row) => row.sourceId), ['42', '7']);
  });

  test('like toggle removes the track', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final likes = LikesRepository(db);

    expect(await likes.toggle(_track), isTrue);
    expect(await likes.toggle(_track), isFalse);
    expect(await likes.all(), isEmpty);
    await db.close();
  });

  test('migration from an empty version 0 file creates the tables', () async {
    final file = File(p.join(dir.path, 'legacy.sqlite'));
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 0');
    raw.close();

    final db = AppDatabase.openFile(file);
    await HistoryRepository(db).record(_track);
    final rows = await HistoryRepository(db).recent();
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    await db.close();

    expect(rows, hasLength(1));
    expect(version.data.values.first, 2);
  });
}
