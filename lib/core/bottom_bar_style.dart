import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Free 模式播放页底栏样式：
/// - native：原生底栏（默认），朴素文字 + 中间播放键，无玻璃胶囊。
/// - glass ：CyShine 玻璃底栏，中性深色玻璃胶囊 + 青绿强调播放键。
enum BottomBarStyle { native, glass }

/// 底栏样式服务：静态单例 + ValueNotifier，仿 CarLayoutService。
/// 在「我的歌单」页底部提供切换开关，切换后 free 播放页实时生效。
class BottomBarStyleService {
  BottomBarStyleService._();
  static final BottomBarStyleService instance = BottomBarStyleService._();

  static const _key = 'bubble_free_bottom_bar_style';

  /// 默认原生底栏。
  final ValueNotifier<BottomBarStyle> notifier =
      ValueNotifier<BottomBarStyle>(BottomBarStyle.native);

  BottomBarStyle get value => notifier.value;
  bool get isGlass => notifier.value == BottomBarStyle.glass;

  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getString(_key);
      notifier.value = v == 'glass' ? BottomBarStyle.glass : BottomBarStyle.native;
    } catch (_) {
      notifier.value = BottomBarStyle.native;
    }
  }

  Future<void> set(BottomBarStyle v) async {
    notifier.value = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, v.name);
    } catch (_) {}
  }

  Future<void> toggle() async {
    await set(isGlass ? BottomBarStyle.native : BottomBarStyle.glass);
  }
}
