import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

/// 封面取色缓存：每张封面只算一次，主色用于整屏渐变。
class CoverColors {
  static final Map<String, Color> _cache = {};

  /// 兜底色（封面还没取到时用）：1.06.8 改为深墨绿，切歌时不再闪青绿色。
  static const Color fallback = Color(0xFF143024);

  static Color of(String url) => _cache[url] ?? fallback;

  static Future<void> ensure(String url) async {
    if (url.isEmpty || _cache.containsKey(url)) return;
    _cache[url] = fallback; // 占位，避免重复计算（深墨绿，不再闪青绿）
    try {
      final p = await PaletteGenerator.fromImageProvider(
        ResizeImage(NetworkImage(url), width: 160),
        maximumColorCount: 12,
        timeout: const Duration(seconds: 8),
      );
      final c = p.vibrantColor?.color ??
          p.dominantColor?.color ??
          p.mutedColor?.color;
      if (c != null) _cache[url] = c;
    } catch (_) {}
  }
}
