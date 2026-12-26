import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 界面主题：
/// - mint：奶绿薄荷（极浅奶绿底 + 深墨绿文字），1.06.8.1 现有界面，默认。
/// - cyan：淡青绿（深青绿渐层底 + 薄荷绿强调 + 淡黑播放菜单）。
/// - lavender：浅紫灰毛玻璃（低饱和浅蓝紫渐变 #E9EEF8→#E7E4F3 + 磨砂半透明 + 深紫灰文字）。
enum UiTheme { mint, cyan, lavender }

/// 界面主题服务：静态单例 + ValueNotifier + SharedPreferences。
/// 在「我的 - 音质」下方的「界面切换」入口切换，切换后所有主题感知页面实时重建。
class UiThemeService {
  UiThemeService._();
  static final UiThemeService instance = UiThemeService._();

  static const _key = 'bubble_ui_theme';
  /// 一次性强制迁移标记： Upgrade 后首次启动强制浅紫，之后尊重用户选择。
  static const _kForceLavender = 'bubble_force_lavender_v1';

  final ValueNotifier<UiTheme> notifier = ValueNotifier<UiTheme>(UiTheme.lavender);

  UiTheme get value => notifier.value;
  bool get isCyan => notifier.value == UiTheme.cyan;
  bool get isMint => notifier.value == UiTheme.mint;
  bool get isLavender => notifier.value == UiTheme.lavender;

  String get label => '浅紫灰毛玻璃';

  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      // 一次性强制迁移：所有已安装用户升级到本版本后，第一次启动都强制切到
      // 「浅紫灰毛玻璃」，并落盘 + 打标记。之后用户再手动切换则尊重其选择。
      if (sp.getBool(_kForceLavender) != true) {
        notifier.value = UiTheme.lavender;
        await sp.setString(_key, 'lavender');
        await sp.setBool(_kForceLavender, true);
        return;
      }
      notifier.value = UiTheme.lavender;
    } catch (_) {
      notifier.value = UiTheme.lavender;
    }
  }

  Future<void> set(UiTheme v) async {
    v = UiTheme.lavender;
    if (notifier.value == v) return;
    notifier.value = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, v.name);
    } catch (_) {}
  }

  /// 兼容性保留：三档顺序循环 mint → cyan → lavender → mint。
  /// 1.076：仅保留浅紫灰毛玻璃，不再切换到薄荷/淡青绿。
  Future<void> toggle() async => set(UiTheme.lavender);
}

/// 主题色板（Theme Spec）。所有主题感知页面从这里取色：
/// - mint 分支严格返回 1.06.8.1 当前色值，保证默认界面零视觉偏差；
/// - cyan 分支取自「气泡水Pro · 淡青绿」设计稿：#0b1411 底 / #3ddc97 薄荷绿 /
///   #14181a 淡黑播放菜单。
/// - lavender 分支为浅紫灰毛玻璃：#E9EEF8→#E7E4F3 低饱和浅蓝紫渐变 + 深紫灰文字。
class TS {
  TS._();

  static bool get cyan => false;
  static bool get lavender => true;

  // ---- 整页背景渐变三档（CsGreenBackdrop / _sheetWrap）----
  static Color get bgTop => lavender
      ? const Color(0xFFE9EEF8)
      : cyan
          ? const Color(0xFF123C2B)
          : const Color(0xFFF2FCF7);
  static Color get bgMid => lavender
      ? const Color(0xFFE8ECF7)
      : cyan
          ? const Color(0xFF0D2A1E)
          : const Color(0xFFE8F8F0);
  static Color get bgBot => lavender
      ? const Color(0xFFE7E4F3)
      : cyan
          ? const Color(0xFF0B1411)
          : const Color(0xFFDEF4EA);
  static List<Color> get bgGradient => [bgTop, bgMid, bgBot];

  /// Scaffold / SliverAppBar 纯色底
  static Color get pageBg => lavender
      ? const Color(0xFFE9EEF8)
      : cyan
          ? const Color(0xFF0B1411)
          : const Color(0xFFF2FCF7);

  /// 半透明毛玻璃卡底（白 50% ↔ 深青绿 62% ↔ 浅紫灰白 62%）
  static Color get glassFill => lavender
      ? const Color(0x9EFFFFFF)
      : cyan
          ? const Color(0x9E1C3327)
          : const Color(0x80FFFFFF);
  static Color get glassFillStrong => lavender
      ? const Color(0xC0FFFFFF)
      : cyan
          ? const Color(0xC01C3327)
          : const Color(0xB3FFFFFF);

  // ---- 文字（浅底深墨绿 ↔ 深底浅薄荷白 ↔ 浅紫灰底深紫灰）----
  static Color get ink => lavender
      ? const Color(0xFF2B2E42)
      : cyan
          ? const Color(0xFFEEF8F2)
          : const Color(0xFF123A2B);
  static Color get inkSoft => lavender
      ? const Color(0xFF5A5E78)
      : cyan
          ? const Color(0xFF8FB7A6)
          : const Color(0xFF3C6656);
  static Color get inkFaint => lavender
      ? const Color(0xFF868AA6)
      : cyan
          ? const Color(0xFF6E9183)
          : const Color(0xFF5E8375);

  // ---- 描边（浅底淡墨绿 ↔ 深底深青绿 ↔ 浅紫灰淡紫）----
  static Color get border => lavender
      ? const Color(0x262B2E42)
      : cyan
          ? const Color(0xFF224638)
          : const Color(0x26123A2B);

  /// 卡片实底（浅底近白 ↔ 深底深青绿卡 ↔ 浅紫灰底近白）
  static Color get card => lavender
      ? const Color(0xFFF7F8FD)
      : cyan
          ? const Color(0xFF183027)
          : Colors.white;

  /// 热歌榜聚焦大卡渐变
  static Color get spotTop => lavender
      ? const Color(0xFFF1F3FB)
      : cyan
          ? const Color(0xFF1C382C)
          : const Color(0xFFF2FCF7);
  static Color get spotBot => lavender
      ? const Color(0xFFE4E7F4)
      : cyan
          ? const Color(0xFF12261F)
          : const Color(0xFFDFF3E9);

  /// 淡墨绿卡片底
  static Color get cardSoft => lavender
      ? const Color(0x0F2B2E42)
      : cyan
          ? const Color(0x1A3DDC97)
          : const Color(0x0F123A2B);

  /// 强调色（浅底深青绿 ↔ 深底亮薄荷绿 ↔ 浅紫灰底深蓝紫）
  static Color get accent => lavender
      ? const Color(0xFF5B5FA6)
      : cyan
          ? const Color(0xFF3DDC97)
          : const Color(0xFF0E7A55);

  /// 强调色浅底（图标圆背景等）
  static Color get accentSoft => lavender
      ? const Color(0x235B5FA6)
      : cyan
          ? const Color(0x243DDC97)
          : const Color(0x23123A2B);

  // ---- 播放菜单 ----
  static Color get menuBg => lavender
      ? const Color(0xFFE9EEF8)
      : cyan
          ? const Color(0xFF14181A)
          : const Color(0xFFF2FCF7);
  static Color get menuCard => lavender
      ? const Color(0x8CFFFFFF)
      : cyan
          ? const Color(0xFF1C2224)
          : const Color(0x80FFFFFF);

  /// 播放菜单整页渐变三档
  static Color get menuBgTop => lavender
      ? const Color(0xFFE9EEF8)
      : cyan
          ? const Color(0xFF1C2224)
          : const Color(0xFFF2FCF7);
  static Color get menuBgMid => lavender
      ? const Color(0xFFE8ECF7)
      : cyan
          ? const Color(0xFF181C1E)
          : const Color(0xFFE8F8F0);
  static Color get menuBgBot => lavender
      ? const Color(0xFFE7E4F3)      : cyan
          ? const Color(0xFF14181A)
          : const Color(0xFFDEF4EA);
  static Color get menuInk => lavender
      ? const Color(0xFF2B2E42)
      : cyan
          ? const Color(0xFFEEF8F2)
          : const Color(0xFF123A2B);
  static Color get menuInkSoft => lavender
      ? const Color(0xFF5A5E78)
      : cyan
          ? const Color(0xFF8FB7A6)
          : const Color(0xFF5E8375);

  /// 点赞/收藏等图标填充
  static Color get iconTint => lavender
      ? const Color(0xFF5B5FA6)
      : cyan
          ? const Color(0xFF3DDC97)
          : const Color(0xFF3CE59B);
}

/// 暖心语（播放页左上角时段提示文字）显示开关。
/// 用户在播放页点击左上角文字弹出二选一：展示 / 不展示，结果持久化。
class GreetingPref {
  GreetingPref._();
  static final GreetingPref instance = GreetingPref._();

  static const _key = 'bubble_greeting_visible';

  /// 默认展示暖心语。
  final ValueNotifier<bool> visible = ValueNotifier<bool>(true);

  /// 关闭暖心语后保留的小图标是否临时显示（2 秒后自动隐藏，轻点屏幕唤出）。
  final ValueNotifier<bool> peek = ValueNotifier<bool>(false);
  Timer? _peekTimer;

  bool get show => visible.value;

  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      visible.value = sp.getBool(_key) ?? true;
    } catch (_) {}
    if (!visible.value) pokePeek();
  }

  Future<void> set(bool v) async {
    visible.value = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_key, v);
    } catch (_) {}
    if (!v) pokePeek();
  }

  /// 唤出小图标并 2 秒后自动隐藏。仅在暖心语关闭状态有意义。
  void pokePeek() {
    if (visible.value) return;
    peek.value = true;
    _peekTimer?.cancel();
    _peekTimer = Timer(const Duration(seconds: 2), () {
      peek.value = false;
    });
  }
}
