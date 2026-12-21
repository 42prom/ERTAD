import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Bounded in-memory + temporary disk cache for authenticated Civic Feed and channel media.
/// Evicts oldest files cleanly once total disk usage crosses ~60 MB.
class MediaCacheService {
  MediaCacheService._();
  static final MediaCacheService instance = MediaCacheService._();

  static const int _maxDiskBytes = 60 * 1024 * 1024;
  static const int _maxMemEntries = 48;

  final Map<String, Uint8List> _mem = <String, Uint8List>{};
  Directory? _dir;

  String _safeName(String key, String ext) {
    final safeKey = key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final cleanExt = ext.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    return cleanExt.isEmpty ? safeKey : '$safeKey.$cleanExt';
  }

  Future<Directory?> _cacheDir() async {
    if (_dir != null) return _dir;
    try {
      final temp = await getTemporaryDirectory();
      final d = Directory('${temp.path}${Platform.pathSeparator}ertad_media_cache');
      if (!await d.exists()) {
        await d.create(recursive: true);
      }
      _dir = d;
      return d;
    } catch (_) {
      return null;
    }
  }

  Uint8List? getMemory(String key) {
    final hit = _mem.remove(key);
    if (hit != null) {
      _mem[key] = hit;
    }
    return hit;
  }

  void _putMemory(String key, Uint8List bytes) {
    // Skip RAM caching large videos (> 4 MB); keep those on disk only.
    if (bytes.length > 4 * 1024 * 1024) return;
    _mem.remove(key);
    _mem[key] = bytes;
    while (_mem.length > _maxMemEntries) {
      _mem.remove(_mem.keys.first);
    }
  }

  Future<Uint8List?> getBytes(String key, {String ext = 'bin'}) async {
    final memHit = getMemory(key);
    if (memHit != null) return memHit;
    final dir = await _cacheDir();
    if (dir == null) return null;
    try {
      final file = File('${dir.path}${Platform.pathSeparator}${_safeName(key, ext)}');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      _putMemory(key, bytes);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<File?> getCachedFile(String key, {String ext = 'bin'}) async {
    final dir = await _cacheDir();
    if (dir == null) return null;
    try {
      final file = File('${dir.path}${Platform.pathSeparator}${_safeName(key, ext)}');
      if (await file.exists() && await file.length() > 0) return file;
    } catch (_) {}
    return null;
  }

  Future<File?> putBytes(String key, Uint8List bytes, {String ext = 'bin'}) async {
    if (bytes.isEmpty) return null;
    _putMemory(key, bytes);
    final dir = await _cacheDir();
    if (dir == null) return null;
    try {
      final file = File('${dir.path}${Platform.pathSeparator}${_safeName(key, ext)}');
      await file.writeAsBytes(bytes, flush: false);
      await _pruneIfNeeded(dir);
      return file;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pruneIfNeeded(Directory dir) async {
    try {
      final entries = <_DiskEntry>[];
      int total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        total += stat.size;
        entries.add(_DiskEntry(entity, stat.modified, stat.size));
      }
      if (total <= _maxDiskBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final e in entries) {
        if (total <= (_maxDiskBytes * 3) ~/ 4) break;
        try {
          await e.file.delete();
          total -= e.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Clears all cached media bytes from memory and temporary disk cache.
  Future<void> clearAll() async {
    _mem.clear();
    final dir = await _cacheDir();
    if (dir == null) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }
}

class _DiskEntry {
  final File file;
  final DateTime modified;
  final int size;
  const _DiskEntry(this.file, this.modified, this.size);
}
