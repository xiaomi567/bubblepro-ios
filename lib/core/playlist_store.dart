import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/models.dart';

/// 本机歌单：与汽水账号无关，未登录也能用；换账号 / 换设备互不影响。
class LocalPlaylist {
  final String id;
  String name;
  final List<Track> tracks;
  final int createdAt;

  LocalPlaylist({
    required this.id,
    required this.name,
    required this.tracks,
    required this.createdAt,
  });

  String get cover => tracks.isEmpty ? '' : tracks.first.cover;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tracks': tracks.map((e) => e.toJson()).toList(),
        'createdAt': createdAt,
      };

  factory LocalPlaylist.fromJson(Map<String, dynamic> j) => LocalPlaylist(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? '未命名歌单'}',
        tracks: ((j['tracks'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Track.fromJson(e.cast<String, dynamic>()))
            .toList(),
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}

class PlaylistStore extends ChangeNotifier {
  PlaylistStore._();
  static final PlaylistStore instance = PlaylistStore._();

  static const _key = 'bubble_local_playlists';
  static const _likedKey = 'bubble_liked_tracks';

  final List<LocalPlaylist> _lists = [];
  final List<Track> _liked = [];
  bool _loaded = false;

  /// 当前归属账号（汽水 uid）。空串 = 未登录，歌单只存本机。
  /// 非空时本地变更会推送云端，启动 / 切账号会拉取合并，实现手机/车机跨设备同步。
  String _accountUid = '';
  Timer? _pushTimer;

  List<LocalPlaylist> get lists => List.unmodifiable(_lists);
  List<Track> get liked => List.unmodifiable(_liked);
  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final arr = jsonDecode(raw);
        if (arr is List) {
          for (final e in arr.whereType<Map>()) {
            _lists.add(LocalPlaylist.fromJson(e.cast<String, dynamic>()));
          }
        }
      }
      final lr = sp.getString(_likedKey);
      if (lr != null && lr.isNotEmpty) {
        final arr = jsonDecode(lr);
        if (arr is List) {
          for (final e in arr.whereType<Map>()) {
            _liked.add(Track.fromJson(e.cast<String, dynamic>()));
          }
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
    // 登录后顺手拉取云端歌单合并（跨设备同步）。
    if (_accountUid.isNotEmpty) unawaited(_pullCloud());
  }

  /// 切换归属账号：先把当前账号数据推上去，再重置成本机、加载该账号本地数据，
  /// 最后合并云端快照。uid 为空 = 登出，回到本机歌单。
  Future<void> setAccount(String uid) async {
    final normalized = uid.trim();
    if (normalized == _accountUid) return;
    await _pushNow();
    _accountUid = normalized;
    _loaded = false;
    _lists.clear();
    _liked.clear();
    await load();
  }

  /// 云端快照载荷：歌单 + 喜欢的歌 + 毫秒时间戳（服务端按此做 last-write-wins）。
  Map<String, dynamic> _snapshot() => {
        'lists': _lists.map((e) => e.toJson()).toList(),
        'liked': _liked.map((e) => e.toJson()).toList(),
        'updated': DateTime.now().millisecondsSinceEpoch,
      };

  Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
          _key, jsonEncode(_lists.map((e) => e.toJson()).toList()));
      await sp.setString(
          _likedKey, jsonEncode(_liked.map((e) => e.toJson()).toList()));
    } catch (_) {}
    // 有账号就把快照推到云端（节流，失败不影响本地；下次变更会再试）。
    if (_accountUid.isNotEmpty) {
      _pushTimer?.cancel();
      _pushTimer = Timer(const Duration(seconds: 2), () => unawaited(_pushNow()));
    }
  }

  Future<void> _pushNow() async {
    if (_accountUid.isEmpty) return;
    try {
      await Api.playlistUpload(_accountUid, _snapshot()).timeout(
          const Duration(seconds: 12), onTimeout: () => false);
    } catch (_) {}
  }

  /// 拉取云端歌单并与本地合并（同 id 歌单按曲目合并、喜欢的歌去重合并）。
  Future<void> _pullCloud() async {
    try {
      final remote = await Api.playlistFetch(_accountUid).timeout(
          const Duration(seconds: 12), onTimeout: () => null);
      if (remote == null || remote['ok'] != true) return;
      final rl = remote['lists'];
      final rk = remote['liked'];
      final lists = <LocalPlaylist>[];
      if (rl is List) {
        for (final e in rl.whereType<Map>()) {
          lists.add(LocalPlaylist.fromJson(e.cast<String, dynamic>()));
        }
      }
      final liked = <Track>[];
      if (rk is List) {
        for (final e in rk.whereType<Map>()) {
          liked.add(Track.fromJson(e.cast<String, dynamic>()));
        }
      }
      if (lists.isEmpty && liked.isEmpty) return;
      await restoreAll(lists, liked);
    } catch (_) {}
  }

  bool isLiked(String id) => _liked.any((e) => e.id == id);

  Future<void> toggleLiked(Track t) async {
    final i = _liked.indexWhere((e) => e.id == t.id);
    if (i >= 0) {
      _liked.removeAt(i);
    } else {
      _liked.insert(0, t);
    }
    notifyListeners();
    await _save();
  }

  LocalPlaylist create(String name) {
    final p = LocalPlaylist(
      id: 'lp_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? '新建歌单' : name.trim(),
      tracks: [],
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    _lists.add(p);
    notifyListeners();
    _save();
    return p;
  }

  bool contains(String playlistId, String trackId) {
    final p = _byId(playlistId);
    return p != null && p.tracks.any((e) => e.id == trackId);
  }

  /// 返回 true = 新增，false = 已存在
  bool addTrack(String playlistId, Track t) {
    final p = _byId(playlistId);
    if (p == null) return false;
    if (p.tracks.any((e) => e.id == t.id)) return false;
    p.tracks.add(t);
    notifyListeners();
    _save();
    return true;
  }

  /// 批量加入（播放列表多选用）：自动跳过已存在的歌，返回实际新增条数。
  int addTracks(String playlistId, List<Track> tracks) {
    final p = _byId(playlistId);
    if (p == null) return 0;
    var added = 0;
    for (final t in tracks) {
      if (p.tracks.any((e) => e.id == t.id)) continue;
      p.tracks.add(t);
      added++;
    }
    if (added > 0) {
      notifyListeners();
      _save();
    }
    return added;
  }

  void removeTrack(String playlistId, String trackId) {
    final p = _byId(playlistId);
    if (p == null) return;
    p.tracks.removeWhere((e) => e.id == trackId);
    notifyListeners();
    _save();
  }

  void rename(String playlistId, String name) {
    final p = _byId(playlistId);
    if (p == null) return;
    p.name = name.trim().isEmpty ? p.name : name.trim();
    notifyListeners();
    _save();
  }

  void delete(String playlistId) {
    _lists.removeWhere((e) => e.id == playlistId);
    notifyListeners();
    _save();
  }

  /// 备份还原：同 id 歌单合并曲目，新增的直接追加；喜欢的歌去重合并。
  /// 返回实际新增的歌单数。
  Future<int> restoreAll(List<LocalPlaylist> lists, List<Track> liked) async {
    var added = 0;
    for (final src in lists) {
      final exist = _byId(src.id);
      if (exist == null) {
        _lists.add(src);
        added++;
      } else {
        for (final t in src.tracks) {
          if (exist.tracks.any((e) => e.id == t.id)) continue;
          exist.tracks.add(t);
        }
        if (src.name.isNotEmpty) exist.name = src.name;
      }
    }
    for (final t in liked.reversed) {
      if (_liked.any((e) => e.id == t.id)) continue;
      _liked.insert(0, t);
    }
    notifyListeners();
    await _save();
    return added;
  }

  LocalPlaylist? _byId(String id) {
    for (final p in _lists) {
      if (p.id == id) return p;
    }
    return null;
  }
}
