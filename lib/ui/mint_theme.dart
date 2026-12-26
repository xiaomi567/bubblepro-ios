/// 浅紫灰毛玻璃页面主题（发现页 / 我的页，1.076 统一浅紫色玻璃）。
///
/// 浅紫灰渐变 #E9EEF8→#E7E4F3 + 磨砂白卡 + 深紫灰文字 #2B2E42。
/// 只在 discover_page.dart / mine_page.dart 两个页面内引用，
/// 不影响播放页、弹层等其它深色界面。
import 'package:flutter/material.dart';

class Mint {
  // 背景渐变（越淡越好）
  static const Color bgTop = Color(0xFFE9EEF8);
  static const Color bgMid = Color(0xFFE8ECF7);
  static const Color bgBottom = Color(0xFFE7E4F3);
  static const Color scaffold = Color(0xFFE9EEF8);
  static const Color appBarScrolled = Color(0xFFE8ECF7);

  // 文字 / 图标：深墨绿
  static const Color ink = Color(0xFF2B2E42);
  static const Color inkSoft = Color(0xFF5A5E78);

  // 卡片 / 控件
  static const Color cardFill = Color(0x9EFFFFFF); // 磨砂半透明白卡
  static const Color cardBorder = Color(0x262B2E42);
  static const Color divider = Color(0x1F2B2E42);

  static const LinearGradient backdrop = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [bgTop, bgMid, bgBottom],
    stops: [0.0, 0.55, 1.0],
  );
}

/// 发现页 / 我的页共用的浅紫灰毛玻璃背景层。
class MintBackdrop extends StatelessWidget {
  const MintBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(decoration: BoxDecoration(gradient: Mint.backdrop));
  }
}

/// 把全局深色主题覆盖成「深紫灰字深紫灰图标」，用于浅紫玻璃页面。
/// 只改默认文字/图标/主色，容器背景由各页面自己用 Mint.* 指定。
/// 显式写了 color 的 Text/Icon 不受影响；没写 color 的全部落到深紫灰，
/// 从根本上避免「白字白底看不见」。
ThemeData mintTheme(ThemeData base) {
  final inkText = base.textTheme.apply(
    bodyColor: Mint.ink,
    displayColor: Mint.ink,
  ).copyWith(
    bodyLarge: base.textTheme.bodyLarge?.copyWith(color: Mint.ink),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(color: Mint.ink),
    bodySmall: base.textTheme.bodySmall?.copyWith(color: Mint.ink),
    titleLarge: base.textTheme.titleLarge?.copyWith(color: Mint.ink),
    titleMedium: base.textTheme.titleMedium?.copyWith(color: Mint.ink),
    titleSmall: base.textTheme.titleSmall?.copyWith(color: Mint.ink),
    labelLarge: base.textTheme.labelLarge?.copyWith(color: Mint.ink),
    labelMedium: base.textTheme.labelMedium?.copyWith(color: Mint.ink),
    labelSmall: base.textTheme.labelSmall?.copyWith(color: Mint.ink),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(color: Mint.ink),
    headlineMedium: base.textTheme.headlineMedium?.copyWith(color: Mint.ink),
    headlineLarge: base.textTheme.headlineLarge?.copyWith(color: Mint.ink),
  );
  return base.copyWith(
    textTheme: inkText,
    primaryColor: Mint.ink,
    colorScheme: base.colorScheme.copyWith(
      primary: Mint.ink,
      onSurface: Mint.ink,
      onBackground: Mint.ink,
    ),
    iconTheme: base.iconTheme.copyWith(color: Mint.ink),
    hintColor: Mint.inkSoft,
    scaffoldBackgroundColor: Mint.scaffold,
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      iconTheme: const IconThemeData(color: Mint.ink),
      titleTextStyle: const TextStyle(
        color: Mint.ink, fontSize: 20, fontWeight: FontWeight.w800),
    ),
  );
}
