import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mimori/core/storage/library_db.dart';
import 'package:mimori/core/models/work.dart';
import 'package:mimori/state/library_state.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  test('version 3 upgrades without losing existing documents', () async {
    final folder = await Directory.systemTemp.createTemp('mimori-v3-');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/library.db';
    final old = await openDatabase(path, version: 3, onCreate: (db, _) async {
      await db.execute('CREATE TABLE documents (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
      await db.insert('documents', {'key':'playerQueue','value':'[1]'});
    });
    await old.close();
    final db = await LibraryDb.open(path: path);
    addTearDown(db.close);
    expect(await db.readDocument('playerQueue'), [1]);
    await db.follow('tag','2','test',true);
    expect(await db.facets(), hasLength(1));
  });
  test('resume skips completed tracks and isolates works', () async {
    final db = await LibraryDb.open(path: inMemoryDatabasePath);
    for (final hash in ['old', 'new', 'end']) {
      await db.saveProgress(hash: hash, workId: 1,
          positionMs: hash == 'end' ? 7000 : 1000, durationMs: 10000);
    }
    expect(await db.resumable(1), ['new', 'old']);
    expect(await db.resumable(2), isEmpty);
    await db.close();
  });
  test('manual secondary survives export and auto-cache cleanup', () async {
    final db = await LibraryDb.open(path: inMemoryDatabasePath);
    await db.writeDocument('secondarySubtitle:1:a', {'source':'local','offsetMs':300});
    await db.writeDocument('matchedSecondarySubtitle:1:b', {'source':'auto','offsetMs':500,'attachmentId':'b'});
    final backup = await db.exportBackup();
    expect(backup, isNot(contains('matchedSecondarySubtitle')));
    expect(await db.clearAutoSubtitleCache(), 1);
    expect(await db.readDocument('subtitleOffset:1:b'), {'b':500});
    await db.writeDocument('secondarySubtitle:1:a', null);
    await db.importBackup(backup);
    expect(await db.readDocument('secondarySubtitle:1:a'), {'source':'local','offsetMs':300});
    await db.close();
  });
  test('facets merge once and legacy backups remain readable', () async {
    final db = await LibraryDb.open(path: inMemoryDatabasePath);
    await db.follow('va', 'a', 'A', true);
    final source = await db.exportBackup();
    await db.clearFacets();
    await db.importBackup(source);
    await db.importBackup(source);
    expect(await db.facets(), hasLength(1));
    final old = jsonDecode(source);
    old['version'] = 1;
    old['tables'].remove('saved_facets');
    await db.importBackup(jsonEncode(old));
    await db.follow('va', 'a', 'A', false);
    expect(await db.facets(), isEmpty);
    await db.close();
  });
  test('favorites beyond 500 survive refresh; backup merges atomically and remaps lists', () async {
    final db = await LibraryDb.open(path: inMemoryDatabasePath);
    for (var i = 1; i <= 501; i++) {
      await db.toggleFavorite(Work.fromJson({'id': i, 'title': 'Work $i'}));
    }
    expect(await db.favorites(), hasLength(501));
    final playlist = await db.createLocalPlaylist('A');
    await db.addToLocalPlaylist(playlist, Work.fromJson({'id': 501}));
    await db.saveProgress(
      hash: '501/a',
      workId: 501,
      positionMs: 4000,
      durationMs: 10000,
    );
      await db.writeDocument('downloadQueue', {
        'url': 'https://example.invalid?token=secret',
      });
      await db.writeDocument('matchedSubtitle:501:501/a', {
        'attachmentId': '501/sub',
        'name': '01.lrc',
        'source': '[00:01.00]AutoCached',
        'language': 'zh-hans',
        'ruleVersion': 1,
        'offsetMs': 0,
      });
      await db.writeDocument('subtitle:501:501/a', {
        'name': 'manual.lrc',
        'source': '[00:01.00]ManualSaved',
        'offsetMs': 500,
      });
      final backup = await db.exportBackup();
      expect(backup, isNot(contains('secret')));
      expect(backup, isNot(contains('AutoCached')));
      expect(backup, contains('ManualSaved'));
    await db.clearFavorites();
    await db.deleteLocalPlaylist(playlist);
    await db.createLocalPlaylist('Unrelated');
    await db.importBackup(backup);
    await db.importBackup(backup);
    expect(await db.favorites(), hasLength(501));
    final lists = await db.localPlaylists();
    expect(lists, hasLength(2));
    expect(
      await db.localPlaylistWorks(lists.singleWhere((p) => p.name == 'A').id),
      hasLength(1),
    );
    final bad = jsonDecode(backup) as Map<String, dynamic>;
    bad['tables']['favorites'] = [
      {'work_id': 999, 'data': '{"id":999}', 'created_at': 1},
    ];
    bad['tables']['progress'] = [
      {'unexpected_column': 1},
    ];
    await expectLater(db.importBackup(jsonEncode(bad)), throwsA(anything));
    expect(await db.isFavorite(999), isFalse);
    await db.close();
  });

  test(
    'backup merges bookmarks by ID and keeps local edits on reimport',
    () async {
      final db = await LibraryDb.open(path: inMemoryDatabasePath);
      addTearDown(db.close);
      const key = 'bookmarks:101:101/0';
      const backedUp = {'id': 'A', 'positionMs': 1000, 'note': 'Old note'};
      const edited = {'id': 'A', 'positionMs': 1000, 'note': 'Local edit'};
      const missing = {'id': 'B', 'positionMs': 2000, 'note': 'Restored note'};
      await db.writeDocument(key, [backedUp, missing]);
      final backup = await db.exportBackup();
      await db.writeDocument(key, [edited]);

      await db.importBackup(backup);
      await db.importBackup(backup);

      expect(await db.readDocument(key), [edited, missing]);
    },
  );

  test(
    'LibraryState.clearFavorites clears favorites in DB while preserving bookmarks, subtitles, progress and downloads',
    () async {
      final db = await LibraryDb.open(path: inMemoryDatabasePath);
      final library = LibraryState(db);
      final work1 = Work.fromJson({'id': 1, 'title': 'Work 1'});
      final work2 = Work.fromJson({'id': 2, 'title': 'Work 2'});
      await library.toggleFavorite(work1);
      await library.toggleFavorite(work2);
      await library.recordHistory(work1);
      final pid = await library.createLocalPlaylist('List');
      await library.addToLocalPlaylist(pid, work1);
      await library.saveProgress(
        hash: '1/0',
        workId: 1,
        positionMs: 9000,
        durationMs: 30000,
      );
      await library.writeDocument('bookmarks:1:1/0', [
        {'positionMs': 1000, 'note': 'Bookmark'},
      ]);
      await library.writeDocument('subtitle:1:1/0', {
        'name': 'a.lrc',
        'source': '[00:01.00]Hi',
        'offsetMs': 0,
      });
      await library.saveDownload(
        DownloadRow(
          workId: 1,
          workTitle: 'Work 1',
          hash: '1/0',
          title: '01.mp3',
          filePath: '/tmp/01.mp3',
          size: 100,
        ),
      );

      await library.clearFavorites();

      expect(library.favorites, isEmpty);
      expect(library.favoriteCount, 0);
      expect(await db.favorites(), isEmpty);
      expect(await db.history(), hasLength(1));
      expect(await db.localPlaylists(), hasLength(1));
      expect(await db.progressFor('1/0'), 9000);
      expect(await db.readDocument('bookmarks:1:1/0'), isNotNull);
      expect(await db.readDocument('subtitle:1:1/0'), isNotNull);
      expect(await db.downloads(), hasLength(1));

      library.dispose();
      await db.close();
    },
  );
}
