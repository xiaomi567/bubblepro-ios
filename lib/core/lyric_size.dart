import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放页歌词字号档位：影响所有播放页（SyncedLyrics / NowLyrics /
/// 全屏歌词 / 横屏歌词）的歌词文字大小，切换后即时生效。
enum LyricSize { small, medium, large }

/// 歌词字号服务：静态单例 + ValueNotifier + 本地持久化。
/// 各歌词组件监听 [notifier] 变化后 setState，实现「调好立即生效」。
class LyricSizeService {
  LyricSizeService._();
  static final LyricSizeService instance = LyricSizeService._();

  static const _key = 'bubble_lyric_size';

  final ValueNotifier<LyricSize> notifier =
      ValueNotifier<LyricSize>(LyricSize.medium);

  LyricSize get value => notifier.value;

  /// 字号倍率：小 0.80 / 中 1.0 / 大 1.26。
  double get scale => switch (notifier.value) {
        LyricSize.small => 0.80,
        LyricSize.medium => 1.0,
        LyricSize.large => 1.26,
      };

  String get label => switch (notifier.value) {
        LyricSize.small => '小',
        LyricSize.medium => '中',
        LyricSize.large => '大',
      };

  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getString(_key);
      notifier.value = switch (v) {
        'small' => LyricSize.small,
        'large' => LyricSize.large,
        _ => LyricSize.medium,
      };
    } catch (_) {
      notifier.value = LyricSize.medium;
    }
  }

  Future<void> set(LyricSize v) async {
    notifier.value = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, v.name);
    } catch (_) {}
  }
}
