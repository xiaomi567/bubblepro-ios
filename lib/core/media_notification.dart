import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/lyrics.dart';
import '../player/music_player.dart';
import 'playlist_store.dart';

/// 原生媒体通知（通知栏 / 锁屏 / 蓝牙 / 车机）桥。
///
/// 样式与行为对齐栖音：系统 MediaStyle 大卡片 + 封面大图 + 取色着色 +
/// 上一首 / 播放暂停 / 下一首 / 收藏 四个按钮，点按走显式 PendingIntent
/// 直连 Dart（不经过 audio_service 的 MediaButton 广播，国产 ROM 上更可靠）。
///
/// 蓝牙歌词：开关打开时，自维护一份当前曲目歌词缓存，定时取「当前行」
/// 通过 update(lyric:) 推给原生，原生写入 MediaSession.METADATA_KEY_LYRICS，
/// 车机 / 蓝牙耳机读取该键显示逐行歌词。
class MediaNotification {
  static const MethodChannel _ch = MethodChannel('com.bubble.water/media');

  static MusicPlayer? _player;
  static String _sig = '';
  static bool _started = false;

  // ---- 蓝牙歌词 ----
  static const String _kBtnLyric = 'bluetooth_lyric_enabled';
  static bool _btLyric = false;
  static bool get bluetoothLyric => _btLyric;
  static Lyrics? _lyrics;
  static String _loadedId = '';
  static String _lastLine = '';
  static Timer? _btTimer;

  /// 播放状态定时同步（鸿蒙 / 国产 ROM 控制中心关键）：
  /// 原生 Android 靠 PlaybackState 的 elapsedRealtime 自行插值推进度条，但
  /// 鸿蒙兼容层 / 部分国产 ROM **不认这套插值，只看 App 定时上报的 position**。
  /// 旧版只在「状态签名」变化时推一帧，播放中每秒前进的 position 被签名门控
  /// 挡掉，控制中心拿到的 position 长期停在切歌那一刻（0），于是判定为
  /// 「最近播放 / 暂停态」、进度 00:00，且不再下发播控命令（点按钮无反应）。
  /// 播放中每 800ms 主动推一帧真实进度 + isPlaying，控制中心即可正确显示
  /// 「正在播放」+ 走动的进度条，播控按钮也随之恢复。
  static Timer? _statusTimer;

  static Future<void> init(MusicPlayer p) async {
    _player = p;
    _ch.setMethodCallHandler(_onCall);
    // 不主动 start：没歌的时候拉起前台服务会先弹一条空通知。
    // 第一次 update 时若服务还没起来，原生会自己 startForegroundService，
    // 并保证第一帧就带着标题 / 封面（见 MainActivity 的 update 分支）。
    _started = true;
    // Android 13+ 需要 POST_NOTIFICATIONS 授权，否则通知栏看不到媒体卡片
    try {
      await _ch.invokeMethod('requestNotificationPermission');
    } catch (_) {}
    // 恢复蓝牙歌词开关
    try {
      final sp = await SharedPreferences.getInstance();
      _btLyric = sp.getBool(_kBtnLyric) ?? false;
    } catch (_) {}
    p.addListener(_onChanged);
    _onChanged();
    // 蓝牙歌词定时推送：每 500ms 取当前行，变化时才过 MethodChannel。
    _btTimer?.cancel();
    _btTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_btLyric) _tickBtLyric();
    });
    // 鸿蒙 / 国产 ROM 控制中心：播放中定时推真实进度，见 _statusTimer 注释。
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(milliseconds: 800), (_) {
      final p = _player;
      if (p == null || !p.playing || p.current == null) return;
      // 只推状态，不推 queue（queue 只在切歌时 force 推），开销极小。
      sync();
    });
  }

  /// 蓝牙歌词开关（持久化）。关闭时推一帧空串，清掉车机上的旧歌词。
  static Future<void> setBluetoothLyric(bool v) async {
    _btLyric = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kBtnLyric, v);
    } catch (_) {}
    if (v) {
      _loadedId = ''; // 强制重新加载歌词
      await _tickBtLyric();
    } else {
      _lastLine = '';
      _lyrics = null;
      await sync(force: true);
    }
  }

  /// 定时取当前歌词行 → 推给原生。整体静默失败，绝不影响播放。
  static Future<void> _tickBtLyric() async {
    final p = _player;
    final t = p?.current;
    if (p == null || t == null) return;
    // 切歌后重新加载歌词
    if (t.id != _loadedId) {
      _loadedId = t.id;
      _lyrics = null;
      _lastLine = '';
      try {
        final rich = await Api.lyricRich(t);
        _lyrics = rich.content.trim().isNotEmpty
            ? Lyrics.parseRich(rich.content, rich.translation)
            : Lyrics.parse(await Api.lyric(t.id));
      } catch (_) {
        _lyrics = null;
      }
    }
    final l = _lyrics;
    if (l == null || l.lines.isEmpty) {
      if (_lastLine.isNotEmpty) {
        _lastLine = '';
        await sync(force: true);
      }
      return;
    }
    final idx = l.indexAt(p.position);
    final line = idx >= 0 && idx < l.lines.length
        ? l.lines[idx].text.trim()
        : '';
    if (line == _lastLine) return;
    _lastLine = line;
    await sync(force: true);
  }

  /// 播放器状态变化 → 推一帧给原生。内容签名没变就不推，
  /// 避免每秒 position 回调都过一次 MethodChannel。
  static void _onChanged() {
    final p = _player;
    final t = p?.current;
    if (p == null || t == null) return;
    final sig = '${t.id}|${p.playing}|${p.index}|${p.queue.length}|${p.quality}';
    if (sig == _sig) return;
    _sig = sig;
    _loadedId = ''; // 切歌：让蓝牙歌词重新加载
    sync(force: true);
  }

  static Future<void> sync({bool force = false}) async {
    final p = _player;
    final t = p?.current;
    if (p == null || t == null || !_started) return;
    final dur = p.duration.inMilliseconds > 0
        ? p.duration.inMilliseconds
        : t.duration;
    try {
      await _ch.invokeMethod<bool>('update', <String, dynamic>{
        'title': t.name,
        'artist': t.artist.isEmpty ? '未知歌手' : t.artist,
        'album': t.album,
        'cover': t.cover,
        'isPlaying': p.playing,
        'positionMs': p.position.inMilliseconds,
        'durationMs': dur,
        'isFavorite': PlaylistStore.instance.isLiked(t.id),
        'lyric': _btLyric ? _lastLine : '',
        if (force)
          'queue': p.queue
              .take(120)
              .map((e) => <String, dynamic>{
                    'title': e.name,
                    'artist': e.artist,
                  })
              .toList(),
      });
    } catch (_) {}
  }

  static Future<dynamic> _onCall(MethodCall call) async {
    if (call.method != 'mediaAction') return null;
    final p = _player;
    if (p == null) return null;
    final args = (call.arguments as Map?) ?? const {};
    final action = '${args['action'] ?? ''}';
    final pos = ((args['position'] as num?) ?? 0).toInt();
    switch (action) {
      case 'play':
        await p.resume();
        break;
      case 'pause':
        await p.pause();
        break;
      case 'next':
        await p.next();
        break;
      case 'previous':
        await p.prev();
        break;
      case 'seek':
        await p.seek(Duration(milliseconds: pos));
        break;
      case 'stop':
        await p.pause();
        break;
      case 'favorite':
        final t = p.current;
        if (t != null) {
          await PlaylistStore.instance.toggleLiked(t);
          // 震动反馈只是锦上添花：某些机型/无界面时它会抛 MissingPluginException，
          // 以前它一抛异常，下面的 sync 就不执行，通知栏心形图标不刷新，用户看到
          // 的就是「点了收藏按钮没反应」。必须单独吞掉，保证 sync 一定跑到。
          try {
            HapticFeedback.lightImpact();
          } catch (_) {}
        }
        break;
      case 'queue':
        await p.playAt(pos);
        break;
    }
    sync(force: true);
    return null;
  }
}
