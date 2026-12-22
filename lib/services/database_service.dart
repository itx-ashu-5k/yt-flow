import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/download_item.dart';
import '../models/library_collection_item.dart';

/// Local persistent store for YT Flow download queue, history, and NewPipe bookmarks.
/// Uses SQLite on Android and pure-Dart atomic JSON stores on Windows Desktop.
class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  Database? _db;
  File? _winStoreFile;
  File? _winBookmarksFile;
  List<Map<String, dynamic>>? _winCache;
  List<Map<String, dynamic>>? _winBookmarksCache;

  bool get _isWindows => !kIsWeb && Platform.isWindows;

  Future<void> init() async {
    if (_isWindows) {
      await _loadWinStore();
      return;
    }
    await database;
  }

  Future<File> _getWinStoreFile() async {
    if (_winStoreFile != null) return _winStoreFile!;
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _winStoreFile = File(p.join(dir.path, 'yt_flow_downloads.json'));
    return _winStoreFile!;
  }

  Future<List<Map<String, dynamic>>> _loadWinStore() async {
    if (_winCache != null) return _winCache!;
    final file = await _getWinStoreFile();
    if (await file.exists()) {
      try {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _winCache = decoded
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          return _winCache!;
        }
      } catch (_) {}
    }
    _winCache = [];
    return _winCache!;
  }

  Future<void> _saveWinStore() async {
    final file = await _getWinStoreFile();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(_winCache ?? const []), flush: true);
    try {
      await tmp.rename(file.path);
    } catch (_) {
      await file.writeAsString(jsonEncode(_winCache ?? const []), flush: true);
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationSupportDirectory();
    final dbPath = p.join(dir.path, 'yt_flow.db');
    _db = await openDatabase(
      dbPath,
      version: 3,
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
        await _createBookmarksTable(db);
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
        if (oldVersion < 3) {
          await _createBookmarksTable(db);
        }
      },
    );
    return _db!;
  }

  Future<List<DownloadItem>> getAllDownloads() async {
    if (_isWindows) {
      final rows = await _loadWinStore();
      final items = rows.map(DownloadItem.fromDbMap).toList();
      items.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
      return items;
    }
    final db = await database;
    final rows = await db.query('downloads', orderBy: 'created_at_ms DESC');
    return rows.map(DownloadItem.fromDbMap).toList();
  }

  Future<void> upsertDownload(DownloadItem item) async {
    if (_isWindows) {
      final rows = await _loadWinStore();
      final map = item.toDbMap();
      final idx = rows.indexWhere((r) => r['id'] == item.id);
      if (idx >= 0) {
        rows[idx] = map;
      } else {
        rows.insert(0, map);
      }
      await _saveWinStore();
      return;
    }
    final db = await database;
    await db.insert(
      'downloads',
      item.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteById(String id) async {
    if (_isWindows) {
      final rows = await _loadWinStore();
      rows.removeWhere((r) => r['id'] == id);
      await _saveWinStore();
      return;
    }
    final db = await database;
    await db.delete('downloads', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearCompletedHistory() async {
    if (_isWindows) {
      final rows = await _loadWinStore();
      rows.removeWhere(
        (r) =>
            r['status'] == DownloadStatus.completed.name &&
            ((r['is_private'] as num?)?.toInt() ?? 0) == 0,
      );
      await _saveWinStore();
      return;
    }
    final db = await database;
    await db.delete(
      'downloads',
      where: 'status = ? AND is_private = 0',
      whereArgs: [DownloadStatus.completed.name],
    );
  }

  Future<void> clearFinishedHistory() async {
    if (_isWindows) {
      final rows = await _loadWinStore();
      final finished = {
        DownloadStatus.completed.name,
        DownloadStatus.failed.name,
        DownloadStatus.cancelled.name,
      };
      rows.removeWhere(
        (r) =>
            finished.contains(r['status']) &&
            ((r['is_private'] as num?)?.toInt() ?? 0) == 0,
      );
      await _saveWinStore();
      return;
    }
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
    if (_isWindows) {
      final rows = await _loadWinStore();
      rows.removeWhere(
        (r) =>
            ((r['is_private'] as num?)?.toInt() ?? 0) == 1 &&
            r['status'] == DownloadStatus.completed.name,
      );
      await _saveWinStore();
      return;
    }
    final db = await database;
    await db.delete(
      'downloads',
      where: 'is_private = 1 AND status = ?',
      whereArgs: [DownloadStatus.completed.name],
    );
  }

  Future<void> _createBookmarksTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bookmarks (
        url TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        uploader TEXT NOT NULL,
        thumbnail_url TEXT NOT NULL,
        stream_count INTEGER NOT NULL DEFAULT 0,
        added_at_ms INTEGER NOT NULL
      )
    ''');
  }

  Future<File> _getWinBookmarksFile() async {
    if (_winBookmarksFile != null) return _winBookmarksFile!;
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _winBookmarksFile = File(p.join(dir.path, 'yt_flow_bookmarks.json'));
    return _winBookmarksFile!;
  }

  Future<List<Map<String, dynamic>>> _loadWinBookmarks() async {
    if (_winBookmarksCache != null) return _winBookmarksCache!;
    final file = await _getWinBookmarksFile();
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          _winBookmarksCache = decoded
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          return _winBookmarksCache!;
        }
      } catch (_) {}
    }
    _winBookmarksCache = [];
    return _winBookmarksCache!;
  }

  Future<void> _saveWinBookmarks() async {
    final file = await _getWinBookmarksFile();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(_winBookmarksCache ?? const []), flush: true);
    try {
      await tmp.rename(file.path);
    } catch (_) {
      await file.writeAsString(jsonEncode(_winBookmarksCache ?? const []), flush: true);
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }

  Future<List<LibraryCollectionItem>> getAllBookmarks() async {
    if (_isWindows) {
      final rows = await _loadWinBookmarks();
      final list = rows.map(LibraryCollectionItem.fromDbMap).toList();
      list.sort((a, b) => b.addedAtMs.compareTo(a.addedAtMs));
      return list;
    }
    final db = await database;
    final rows = await db.query('bookmarks', orderBy: 'added_at_ms DESC');
    return rows.map(LibraryCollectionItem.fromDbMap).toList();
  }

  Future<void> upsertBookmark(LibraryCollectionItem item) async {
    if (_isWindows) {
      final rows = await _loadWinBookmarks();
      rows.removeWhere((r) => r['url'] == item.url);
      rows.insert(0, item.toDbMap());
      await _saveWinBookmarks();
      return;
    }
    final db = await database;
    await db.insert(
      'bookmarks',
      item.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteBookmark(String url) async {
    if (_isWindows) {
      final rows = await _loadWinBookmarks();
      rows.removeWhere((r) => r['url'] == url);
      await _saveWinBookmarks();
      return;
    }
    final db = await database;
    await db.delete('bookmarks', where: 'url = ?', whereArgs: [url]);
  }
}
