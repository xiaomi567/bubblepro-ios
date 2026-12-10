import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// 一首歌的累计收听记录（只存本机，用于「气泡水听歌榜」）。
class ListenSong {
  const ListenSong({
    required this.id,
    required this.name,
    required this.artist,
    required this.cover,
    required this.seconds,
  });

  final String id; // source:id
  final String name;
  final String artist;
  final String cover;
  final double seconds;

  ListenSong plus(double s) => ListenSong(
        id: id,
        name: name,
        artist: artist,
        cover: cover,
        seconds: seconds + s,
      );

  Map<String, dynamic> toJson() => {
        'n': name,
        'a': artist,
        'c': cover,
        's': double.parse(seconds.toStringAsFixed(1)),
      };

  factory ListenSong.fromJson(String id, Map j) => ListenSong(
        id: id,
        name: '${j['n'] ?? ''}',
        artist: '${j['a'] ?? ''}',
        cover: '${j['c'] ?? ''}',
        seconds: (j['s'] as num?)?.toDouble() ?? 0,
      );
}

/// 本机听歌统计：从 App 第一次开始播放算起，累计到此刻。
///
/// 只记三件事，够「听歌榜」用，又不会把本机存储撑大：
///   · 总收听时长 + 首次开听时间
///   · 每首歌的累计时长（最多留 200 首，按长的留）
///   · 24 个小时桶，用来看「最常在几点听歌」
///
/// 全部本地落盘，不上传、不跨设备同步。
class ListenStats extends ChangeNotifier {
  ListenStats._();
  static final ListenStats instance = ListenStats._();

  // 听歌榜不再 200 首封顶：放宽到 2 万首，实际听过的歌全部实时计入统计。
  static const _maxSongs = 20000;

  /// 当前归属账号（汽水 uid）。空串 = 未登录，数据落在本机默认 key。
  /// 切换账号时 [setAccount] 会先落盘旧数据，再加载/合并新账号的数据。
  String _accountUid = '';
  String _accountNick = '';
  String _accountAvatar = '';
  /// 当前账号 key（由 _accountUid 派生），load/flush 都用它。
  String get _key => _accountUid.isEmpty ? _baseKey : '${_baseKey}_$_accountUid';
  static const _baseKey = 'bubble_listen_stats_v1';

  double totalSeconds = 0;
  int firstAt = 0; // 首次听歌时间（毫秒）
  final List<double> hours = List<double>.filled(24, 0);
  final Map<String, ListenSong> songs = {};

  /// 当前 key 是否已加载（切账号会重置）
  bool _loaded = false;
  Timer? _saveTimer;
  int _dirty = 0;

  /// 切换归属账号：先落盘旧账号数据，再加载新账号的本地数据并合并云端快照。
  /// 登录时 uid 非空；登出传空串回到本机默认数据。
  Future<void> setAccount(String uid, {String nick = '', String avatar = ''}) async {
    final normalized = uid.trim();
    if (normalized == _accountUid &&
        nick == _accountNick &&
        avatar == _accountAvatar) {
      return;
    }
    await flush();
    _accountUid = normalized;
    _accountNick = nick;
    _accountAvatar = avatar;
    _loaded = false;
    totalSeconds = 0;
    firstAt = 0;
    for (var i = 0; i < 24; i++) {
      hours[i] = 0;
    }
    songs.clear();
    await load();
    // 登录后合并云端快照（同账号换设备也能看到历史时长）。
    if (_accountUid.isNotEmpty) {
      unawaited(_pullCloud());
    }
  }

  /// 拉云端快照并与本地合并（逐首取 max，时段/total 取 max）。
  /// 公开入口：进「气泡水听歌榜」页面时主动拉云端快照对齐时长。
  /// 登录后 uid 才有云端数据；未登录时直接跳过。逐项取 max，不会倒退本机数据。
  Future<void> pullCloudNow() async {
    if (_accountUid.isEmpty) return;
    await load();
    await _pullCloud();
  }

  Future<void> _pullCloud() async {
    try {
      final remote = await Api.listenFetch(_accountUid);
      if (remote == null || remote['ok'] != true) return;
      final rHours = remote['hours'];
      if (rHours is List) {
        for (var i = 0; i < 24 && i < rHours.length; i++) {
          final v = (rHours[i] as num?)?.toDouble() ?? 0;
          if (v > hours[i]) hours[i] = v;
        }
      }
      final rTotal = (remote['total'] as num?)?.toDouble() ?? 0;
      if (rTotal > totalSeconds) totalSeconds = rTotal;
      final rFirst = (remote['firstAt'] as num?)?.toInt() ?? 0;
      if (rFirst > 0 && (firstAt == 0 || rFirst < firstAt)) firstAt = rFirst;
      final rSongs = remote['songs'];
      if (rSongs is Map) {
        for (final e in rSongs.entries) {
          if (e.value is! Map) continue;
          final rs = ListenSong.fromJson('${e.key}', e.value.cast<String, dynamic>());
          final old = songs[rs.id];
          if (old == null || rs.seconds > old.seconds) {
            songs[rs.id] = rs;
          }
        }
      }
      _trim();
      notifyListeners();
      await flush();
    } catch (_) {}
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw == null || raw.isEmpty) {
        notifyListeners();
        return;
      }
      final j = jsonDecode(raw);
      if (j is! Map) {
        notifyListeners();
        return;
      }
      totalSeconds = (j['total'] as num?)?.toDouble() ?? 0;
      firstAt = (j['firstAt'] as num?)?.toInt() ?? 0;
      final h = j['hours'];
      if (h is List) {
        for (var i = 0; i < 24 && i < h.length; i++) {
          hours[i] = (h[i] as num?)?.toDouble() ?? 0;
        }
      }
      final s = j['songs'];
      if (s is Map) {
        for (final e in s.entries) {
          final v = e.value;
          if (v is Map) {
            songs['${e.key}'] = ListenSong.fromJson('${e.key}', v);
          }
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  /// 播放进度前进时调用（由播放器按 position 增量喂进来）。
  void add(Track t, Duration delta) {
    final secs = delta.inMilliseconds / 1000.0;
    if (secs <= 0 || secs > 5) return; // seek / 跳曲的跳跃量不计
    final now = DateTime.now();
    if (firstAt == 0) firstAt = now.millisecondsSinceEpoch;
    totalSeconds += secs;
    hours[now.hour] += secs;
    final key = '${t.source}:${t.id}';
    final old = songs[key];
    songs[key] = old == null
        ? ListenSong(
            id: key,
            name: t.name,
            artist: t.artist,
            cover: t.cover,
            seconds: secs,
          )
        : old.plus(secs);
    _trim();
    _dirty++;
    // 位置流每几百毫秒一次，落盘必须节流；累计改动够多时也强制存一次
    if (_dirty >= 60) {
      _dirty = 0;
      unawaited(flush());
    } else {
      _saveTimer?.cancel();
      _saveTimer = Timer(const Duration(seconds: 8), () => unawaited(flush()));
    }
  }

  void _trim() {
    if (songs.length <= _maxSongs) return;
    final list = songs.values.toList()
      ..sort((a, b) => b.seconds.compareTo(a.seconds));
    songs
      ..clear()
      ..addEntries(list.take(_maxSongs).map((e) => MapEntry(e.id, e)));
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final snapshot = {
      'total': double.parse(totalSeconds.toStringAsFixed(1)),
      'firstAt': firstAt,
      'hours': hours.map((e) => double.parse(e.toStringAsFixed(1))).toList(),
      'songs': {
        for (final e in songs.entries) e.key: e.value.toJson(),
      },
    };
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, jsonEncode(snapshot));
    } catch (_) {}
    // 有登录账号就把快照同步到云端（换设备/重装也能跟随账号找回）。
    // 上传是尽力而为：失败不影响本地落盘，下次 flush 会再试。
    if (_accountUid.isNotEmpty) {
      unawaited(Api.listenUpload(_accountUid, {
        ...snapshot,
        'nick': _accountNick,
        'avatar': _accountAvatar,
      }));
    }
  }

  /// 听得最多的歌（按时长倒序）
  List<ListenSong> get topSongs {
    final list = songs.values.toList()
      ..sort((a, b) => b.seconds.compareTo(a.seconds));
    return list;
  }

  /// 听得最频繁的小时（0-23）；完全没数据时返回 -1
  int get bestHour {
    var best = -1;
    var maxV = 0.0;
    for (var i = 0; i < 24; i++) {
      if (hours[i] > maxV) {
        maxV = hours[i];
        best = i;
      }
    }
    return maxV > 0 ? best : -1;
  }

  bool get isEmpty => totalSeconds < 1 && songs.isEmpty;

  /// 总时长文案：不足 1 分钟、X 分钟、X 小时 Y 分
  String get totalText {
    final total = totalSeconds.round();
    if (total < 60) return total <= 0 ? '0 分钟' : '不到 1 分钟';
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    if (h <= 0) return '$m 分钟';
    if (m == 0) return '$h 小时';
    return '$h 小时 $m 分';
  }

  /// 时长（秒）转「X分Y秒 / X小时Y分」，用于单曲
  static String durationText(double seconds) {
    final total = seconds.round();
    if (total < 60) return '$total 秒';
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    if (h <= 0) return '$m 分钟';
    return '$h 小时 $m 分';
  }
}
