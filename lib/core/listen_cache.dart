import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// 一条缓存记录：歌 + 落盘文件 + 大小 + 最后一次被听到的时间。
class CacheEntry {
  final String id; // source:id
  final String name;
  final String artist;
  final String cover;
  final int duration;
  final String file;
  final int bytes;
  final int at; // 最后访问时间（LRU 清理用）

  const CacheEntry({
    required this.id,
    required this.name,
    required this.artist,
    required this.cover,
    required this.duration,
    required this.file,
    required this.bytes,
    required this.at,
  });

  Track get track => Track(
        id: id.contains(':') ? id.split(':').last : id,
        name: name,
        artist: artist,
        album: '',
        cover: cover,
        duration: duration,
        source: id.contains(':') ? id.split(':').first : 'qs',
      );

  CacheEntry copyWith({int? bytes, int? at}) => CacheEntry(
        id: id,
        name: name,
        artist: artist,
        cover: cover,
        duration: duration,
        file: file,
        bytes: bytes ?? this.bytes,
        at: at ?? this.at,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'artist': artist,
        'cover': cover,
        'duration': duration,
        'file': file,
        'bytes': bytes,
        'at': at,
      };

  factory CacheEntry.fromJson(Map<String, dynamic> j) => CacheEntry(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? ''}',
        artist: '${j['artist'] ?? ''}',
        cover: '${j['cover'] ?? ''}',
        duration: (j['duration'] as num?)?.toInt() ?? 0,
        file: '${j['file'] ?? ''}',
        bytes: (j['bytes'] as num?)?.toInt() ?? 0,
        at: (j['at'] as num?)?.toInt() ?? 0,
      );
}

/// 边听边存：播过的歌顺手落一份到本机缓存，离线 / 弱网时直接读本地。
///
/// 只缓存「听过的」，不做整库预下载；上限可调，超了按最久没听的先删。
class ListenCache extends ChangeNotifier {
  ListenCache._();
  static final ListenCache instance = ListenCache._();

  static const _indexKey = 'bubble_listen_cache_index';
  static const _onKey = 'bubble_listen_cache_on';
  static const _limitKey = 'bubble_listen_cache_limit';
  static const _dirName = 'listen_cache';

  final List<CacheEntry> _entries = [];
  final Set<String> _running = <String>{};
  bool _loaded = false;
  bool _enabled = true;
  int _limitMb = 1024;

  List<CacheEntry> get entries => List.unmodifiable(_entries);
  bool get enabled => _enabled;
  int get limitMb => _limitMb;
  int get totalBytes => _entries.fold(0, (s, e) => s + e.bytes);
  int get count => _entries.length;

  static String idOf(Track t) => '${t.source}:${t.id}';

  Future<Directory> _dir() async {
    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final d = Directory('${base.path}/$_dirName');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final sp = await SharedPreferences.getInstance();
      _enabled = sp.getBool(_onKey) ?? true;
      _limitMb = sp.getInt(_limitKey) ?? 1024;
      final raw = sp.getString(_indexKey);
      if (raw != null && raw.isNotEmpty) {
        final arr = jsonDecode(raw);
        if (arr is List) {
          for (final e in arr.whereType<Map>()) {
            _entries.add(CacheEntry.fromJson(e.cast<String, dynamic>()));
          }
        }
      }
    } catch (_) {}
    _loaded = true;
    // 索引与磁盘对一次账：外面被系统清过的文件从列表里剔掉。
    try {
      final d = await _dir();
      final alive = <CacheEntry>[];
      for (final e in _entries) {
        final f = File('${d.path}/${e.file}');
        if (await f.exists()) {
          final len = await f.length();
          alive.add(len == e.bytes ? e : e.copyWith(bytes: len));
        }
      }
      if (alive.length != _entries.length) {
        _entries
          ..clear()
          ..addAll(alive);
        await _save();
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
          _indexKey, jsonEncode(_entries.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> setEnabled(bool v) async {
    _enabled = v;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_onKey, v);
    } catch (_) {}
  }

  Future<void> setLimitMb(int mb) async {
    _limitMb = mb;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_limitKey, mb);
    } catch (_) {}
    await trim();
  }

  /// 播放到某一首时调用：没缓存就后台悄悄存一份，不阻塞起播。
  Future<void> touch(Track t, String quality) async {
    await load();
    if (!_enabled || t.id.isEmpty) return;
    final id = idOf(t);
    if (_running.contains(id)) return;

    final idx = _entries.indexWhere((e) => e.id == id);
    final dir = await _dir();
    if (idx >= 0) {
      final f = File('${dir.path}/${_entries[idx].file}');
      if (await f.exists()) {
        _entries[idx] = _entries[idx].copyWith(at: DateTime.now().millisecondsSinceEpoch);
        notifyListeners();
        await _save();
        await trim();
        return;
      }
      _entries.removeAt(idx);
    }

    _running.add(id);
    try {
      final url = await Api.audioUrlOf(t, quality);
      if (url == null || url.isEmpty) return;
      final ext = _extOf(url, null);
      final file = '${_safe(id)}.$ext';
      final tmp = File('${dir.path}/$file.part');
      final client = http.Client();
      try {
        final req = http.Request('GET', Uri.parse(url));
        req.headers['User-Agent'] = Api.ua;
        final resp = await client.send(req).timeout(const Duration(seconds: 20));
        if (resp.statusCode != 200) return;
        final realExt = _extOf(url, resp.headers['content-type']);
        var target = File('${dir.path}/${_safe(id)}.$realExt');
        final sink = tmp.openWrite();
        var received = 0;
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          received += chunk.length;
          // 超过单曲上限（比如 200MB）直接放弃，别把盘写满
          if (received > 200 * 1024 * 1024) {
            await sink.close();
            await tmp.delete();
            return;
          }
        }
        await sink.flush();
        await sink.close();
        if (received < 16 * 1024) {
          await tmp.delete();
          return;
        }
        if (await target.exists()) await target.delete();
        target = await tmp.rename(target.path);
        _entries.insert(
          0,
          CacheEntry(
            id: id,
            name: t.name,
            artist: t.artist,
            cover: t.cover,
            duration: t.duration,
            file: target.uri.pathSegments.last,
            bytes: received,
            at: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        // 扩展名跟响应头不一致时，把上一次的旧文件删掉
        if (ext != realExt) {
          final stale = File('${dir.path}/$file');
          if (await stale.exists()) await stale.delete();
        }
        notifyListeners();
        await _save();
        await trim();
      } finally {
        client.close();
      }
    } catch (_) {
      // 缓存失败不影响播放
    } finally {
      _running.remove(id);
    }
  }

  String _extOf(String url, String? ctype) {
    final low = url.split('?').first.toLowerCase();
    final ct = (ctype ?? '').toLowerCase();
    if (ct.contains('flac') || low.endsWith('.flac')) return 'flac';
    if (ct.contains('mp4') || ct.contains('m4a') || low.endsWith('.m4a')) {
      return 'm4a';
    }
    if (ct.contains('wav') || low.endsWith('.wav')) return 'wav';
    return 'mp3';
  }

  String _safe(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), '_').trim();

  /// 超出上限时，按「最久没听」删到上限以内。
  Future<void> trim() async {
    if (_limitMb <= 0) return;
    final limit = _limitMb * 1024 * 1024;
    if (totalBytes <= limit) return;
    final dir = await _dir();
    final sorted = [..._entries]..sort((a, b) => a.at.compareTo(b.at));
    for (final e in sorted) {
      if (totalBytes <= limit) break;
      try {
        final f = File('${dir.path}/${e.file}');
        if (await f.exists()) await f.delete();
      } catch (_) {}
      _entries.removeWhere((x) => x.id == e.id);
    }
    notifyListeners();
    await _save();
  }

  Future<void> removeOne(String id) async {
    final idx = _entries.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    try {
      final dir = await _dir();
      final f = File('${dir.path}/${_entries[idx].file}');
      if (await f.exists()) await f.delete();
    } catch (_) {}
    _entries.removeAt(idx);
    notifyListeners();
    await _save();
  }

  Future<void> clear() async {
    try {
      final dir = await _dir();
      if (await dir.exists()) {
        await for (final e in dir.list()) {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
    _entries.clear();
    notifyListeners();
    await _save();
  }
}
