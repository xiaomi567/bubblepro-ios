import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'playlist_store.dart';

/// 歌单备份 / 还原。
///
/// 备份内容：
///   · 汽水账号歌单（连曲目一起拉取，换号 / 换机后仍可还原成本机歌单）
///   · 本机自定义歌单
///   · 我喜欢的歌
/// 产物是一份纯文本 JSON，可以存文件、发微信、丢网盘。
class BackupResult {
  final int localCount;
  final int qsCount;
  final int likedCount;
  final int trackCount;
  const BackupResult(this.localCount, this.qsCount, this.likedCount,
      this.trackCount);
}

class BackupService {
  static const int formatVersion = 1;

  /// 生成备份 JSON 文本（汽水歌单需要联网，失败时自动跳过）
  static Future<String> build({bool includeQs = true}) async {
    final store = PlaylistStore.instance;
    await store.load();

    final map = <String, dynamic>{
      'app': 'bubble_water',
      'format': formatVersion,
      'at': DateTime.now().toIso8601String(),
      'local': store.lists.map((e) => e.toJson()).toList(),
      'liked': store.liked.map((e) => e.toJson()).toList(),
      'qs': <dynamic>[],
    };

    if (includeQs) {
      try {
        final lists = await Api.playlists();
        // 歌单曲目并发拉取（最多 4 路）：串行等 20 个歌单要十几秒，
        // 并发后通常 2~3 秒就能导完。
        final out = List<Map<String, dynamic>?>.filled(lists.length, null);
        var next = 0;
        Future<void> worker() async {
          while (true) {
            final i = next++;
            if (i >= lists.length) return;
            final p = lists[i];
            try {
              final tracks = await Api.playlistTracks(p.id,
                  ownerId: p.ownerId, total: p.count);
              out[i] = {
                'id': p.id,
                'name': p.name,
                'cover': p.cover,
                'count': p.count,
                'tracks': tracks.map((e) => e.toJson()).toList(),
              };
            } catch (_) {
              // 单个歌单拉失败不影响整体备份
            }
          }
        }

        final n = lists.length < 4 ? lists.length : 4;
        await Future.wait([for (var i = 0; i < n; i++) worker()]);
        map['qs'] = out.whereType<Map<String, dynamic>>().toList();
      } catch (_) {}
    }
    return jsonEncode(map);
  }

  /// 备份摘要（不联网，用现有内存数据估算）
  static Future<BackupResult> summary() async {
    final store = PlaylistStore.instance;
    await store.load();
    var n = 0;
    for (final p in store.lists) {
      n += p.tracks.length;
    }
    return BackupResult(store.lists.length, 0, store.liked.length, n);
  }

  /// 还原：本机歌单按 id 合并（同名同 id 覆盖），汽水歌单还原成本机歌单
  static Future<BackupResult> restore(String raw,
      {bool alsoQs = true}) async {
    final j = jsonDecode(raw);
    if (j is! Map || j['app'] != 'bubble_water') {
      throw '这不是气泡水的备份文件';
    }
    final store = PlaylistStore.instance;
    await store.load();

    final locals = <LocalPlaylist>[];
    for (final e in ((j['local'] as List?) ?? const []).whereType<Map>()) {
      locals.add(LocalPlaylist.fromJson(e.cast<String, dynamic>()));
    }
    var qsCount = 0;
    if (alsoQs) {
      for (final e in ((j['qs'] as List?) ?? const []).whereType<Map>()) {
        final tracks = ((e['tracks'] as List?) ?? const [])
            .whereType<Map>()
            .map((x) => Track.fromJson(x.cast<String, dynamic>()))
            .toList();
        if (tracks.isEmpty) continue;
        locals.add(LocalPlaylist(
          id: 'bk_${e['id'] ?? DateTime.now().microsecondsSinceEpoch}',
          name: '${e['name'] ?? '汽水歌单'}',
          tracks: tracks,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ));
        qsCount++;
      }
    }
    final liked = ((j['liked'] as List?) ?? const [])
        .whereType<Map>()
        .map((x) => Track.fromJson(x.cast<String, dynamic>()))
        .toList();

    await store.restoreAll(locals, liked);

    var tracks = 0;
    for (final p in locals) {
      tracks += p.tracks.length;
    }
    return BackupResult(locals.length - qsCount, qsCount, liked.length, tracks);
  }

  /// 记住上次备份时间（菜单里显示）
  static Future<DateTime?> lastBackupAt() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final ms = sp.getInt('bubble_backup_at') ?? 0;
      return ms <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      return null;
    }
  }

  static Future<void> markBackup() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt('bubble_backup_at', DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }
}
