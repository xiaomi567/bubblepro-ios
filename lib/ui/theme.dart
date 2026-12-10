import 'package:flutter/material.dart';

import '../player/music_player.dart';
import 'cyshine.dart';

/// 气泡水音乐 · 设计系统
class Bubble {
  /// 品牌强调色（CyShineMusic UI 固定青绿）。
  static const Color accent = Color(0xFF3CE59B);
  static const Color accentDim = Color(0xFF1FBF80);

  /// 默认暖棕底（与播放页封面取色前的兜底一致）
  static const Color baseBg = Color(0xFF17100D);
  static const Color baseBg2 = Color(0xFF241713);
  static const Color card = Color(0xFF241A16);
  static const Color textDim = Color(0xB3FFFFFF);

  static const LinearGradient appGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF3A241D), Color(0xFF23160F), Color(0xFF120C09)],
  );
}

ThemeData buildTheme() {
  // CyShine 风格：中性深色表面 + 品牌青绿强调 + M3 Expressive 大圆角。
  final scheme = ColorScheme.fromSeed(
    seedColor: Bubble.accent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: Cs.surface,
    surfaceDim: Cs.sLowest,
    surfaceBright: Cs.sHighest,
    surfaceContainerLowest: Cs.sLowest,
    surfaceContainerLow: Cs.sLow,
    surfaceContainer: Cs.sContainer,
    surfaceContainerHigh: Cs.sHigh,
    surfaceContainerHighest: Cs.sHighest,
    onSurface: Cs.onSurface,
    onSurfaceVariant: Cs.onVariant,
    outline: const Color(0xFF8E8E93),
    outlineVariant: Cs.outline,
    surfaceTint: Colors.transparent,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Cs.sLowest,
    fontFamilyFallback: const [
      'Noto Sans CJK SC',
      'Source Han Sans SC',
      'HarmonyOS Sans SC',
      'PingFang SC',
      'Microsoft YaHei',
    ],
    visualDensity: VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
    textTheme: const TextTheme(
      titleLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      headlineSmall: TextStyle(fontWeight: FontWeight.w700),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: Cs.onSurface,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: const TextStyle(
        color: Cs.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Cs.sContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Cs.rCard)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: Cs.onVariant,
      textColor: Cs.onSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.06),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: Cs.seed, width: 1.6),
      ),
      hintStyle: const TextStyle(color: Cs.onVariant),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: Cs.sHigh,
      contentTextStyle: const TextStyle(color: Cs.onSurface, fontSize: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Cs.sLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: Cs.onVariant.withValues(alpha: 0.4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Cs.rSheet)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Cs.sHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(72, 46),
        shape: const StadiumBorder(),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(72, 46),
        shape: const StadiumBorder(),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: const CircleBorder()),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: Cs.seed),
  );
}

/// 把封面主色压成适合做背景的深色渐变
List<Color> gradientFromColor(Color seed) {
  final hsl = HSLColor.fromColor(seed);
  final h = hsl.hue;
  final top = HSLColor.fromAHSL(1, h, (hsl.saturation * 0.85).clamp(0.25, 0.72),
          0.26)
      .toColor();
  final mid = HSLColor.fromAHSL(1, h, (hsl.saturation * 0.7).clamp(0.18, 0.6), 0.13)
      .toColor();
  final bottom = HSLColor.fromAHSL(1, h, (hsl.saturation * 0.55).clamp(0.12, 0.45), 0.055)
      .toColor();
  return [top, mid, bottom];
}

String fmtDuration(Duration d) {
  // 负数（比如 current > duration 的瞬间）一律按 0 显示，
  // 否则 Dart 的取余会把 -3 秒算成 "-1:57" 这种鬼数字。
  var sec = d.inSeconds;
  if (sec < 0) sec = 0;
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String fmtCount(int n) {
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}w';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
  return '$n';
}

// ---------------------------------------------------------------- 播放模式

/// 三态播放模式的图标：顺序（列表）/ 单曲循环 / 随机
IconData modeIcon(PlayMode m) => switch (m) {
      PlayMode.single => Icons.repeat_one_rounded,
      PlayMode.shuffle => Icons.shuffle_rounded,
      PlayMode.order => Icons.repeat_rounded,
    };

String modeLabel(PlayMode m) => switch (m) {
      PlayMode.single => '单曲循环',
      PlayMode.shuffle => '随机播放',
      PlayMode.order => '顺序播放',
    };
