import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/download_item.dart';

/// Local SQLite store for YT Flow download queue and history.
class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationSupportDirectory();
    final dbPath = p.join(dir.path, 'yt_flow.db');
    _db = await openDatabase(
      dbPath,
      version: 2,
      onConfigure: (db) async {
        await db.execute('PRAGMA journal_mode=WAL;');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS downloads (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            uploader TEXT NOT NULL,
            page_url TEXT NOT NULL,
            thumbnail_url TEXT NOT NULL,
            media_kind TEXT NOT NULL,
            format TEXT NOT NULL,
            quality_label TEXT NOT NULL,
            resolution INTEGER NOT NULL,
            bitrate_kbps INTEGER NOT NULL,
            video_url TEXT NOT NULL,
            audio_url TEXT NOT NULL,
            needs_muxing INTEGER NOT NULL,
            needs_transcode INTEGER NOT NULL,
            video_itag INTEGER NOT NULL,
            audio_itag INTEGER NOT NULL,
            status TEXT NOT NULL,
            progress REAL NOT NULL,
            downloaded_bytes INTEGER NOT NULL,
            total_bytes INTEGER NOT NULL,
            phase_text TEXT NOT NULL,
            saved_uri TEXT NOT NULL,
            display_path TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            error_message TEXT NOT NULL,
            created_at_ms INTEGER NOT NULL,
            updated_at_ms INTEGER NOT NULL,
            is_private INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_downloads_created ON downloads(created_at_ms DESC)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          final cols = await db.rawQuery('PRAGMA table_info(downloads)');
          final hasPrivate = cols.any((row) => row['name'] == 'is_private');
          if (!hasPrivate) {
            await db.execute(
              'ALTER TABLE downloads ADD COLUMN is_private INTEGER NOT NULL DEFAULT 0',
            );
          }
        }
      },
    );
    return _db!;
  }

  Future<List<DownloadItem>> getAllDownloads() async {
    final db = await database;
    final rows = await db.query('downloads', orderBy: 'created_at_ms DESC');
    return rows.map(DownloadItem.fromDbMap).toList();
  }

  Future<void> upsertDownload(DownloadItem item) async {
    final db = await database;
    await db.insert(
      'downloads',
      item.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteById(String id) async {
    final db = await database;
    await db.delete('downloads', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearCompletedHistory() async {
    final db = await database;
    await db.delete(
      'downloads',
      where: 'status = ? AND is_private = 0',
      whereArgs: [DownloadStatus.completed.name],
    );
  }

  Future<void> clearFinishedHistory() async {
    final db = await database;
    await db.delete(
      'downloads',
      where: 'status IN (?, ?, ?) AND is_private = 0',
      whereArgs: [
        DownloadStatus.completed.name,
        DownloadStatus.failed.name,
        DownloadStatus.cancelled.name,
      ],
    );
  }

  Future<void> deletePrivateCompletedHistory() async {
    final db = await database;
    await db.delete(
      'downloads',
      where: 'is_private = 1 AND status = ?',
      whereArgs: [DownloadStatus.completed.name],
    );
  }
}
