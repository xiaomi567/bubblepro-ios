import 'package:flutter/material.dart';

/// 音源平台。图标使用各平台官方应用图标，风格统一、开箱可辨。
/// apple：Apple Music（ikun / CIT 等插件通过 am 通道支持），用官方苹果标。
enum MusicPlatform { netease, qq, kugou, soda, apple, unknown }

/// 平台图标：官方 PNG + 统一圆角裁切，四家等高同宽，并排时严格对齐。
class PlatformIcon extends StatelessWidget {
  const PlatformIcon({
    super.key,
    required this.platform,
    this.size = 22,
    // 历史参数，保留以兼容旧调用；官方图标自带底色，无需再画底板
    this.showTile = true,
  });

  final MusicPlatform platform;
  final double size;
  final bool showTile;

  static const _assets = {
    MusicPlatform.netease: 'assets/platform_icons/netease.png',
    MusicPlatform.qq: 'assets/platform_icons/qq.png',
    MusicPlatform.kugou: 'assets/platform_icons/kugou.png',
    MusicPlatform.soda: 'assets/platform_icons/soda.png',
    MusicPlatform.apple: 'assets/platform_icons/apple.png',
  };

  @override
  Widget build(BuildContext context) {
    final path = _assets[platform];
    // 官方图标是直角方图，统一裁成 27% 圆角，与系统应用图标观感一致
    final radius = BorderRadius.circular(size * 0.27);
    if (path == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF2A2F38),
          borderRadius: radius,
        ),
        child: Icon(
          Icons.music_note_rounded,
          size: size * 0.6,
          color: Colors.white.withValues(alpha: 0.5),
        ),
      );
    }
    return ClipRRect(
      borderRadius: radius,
      child: Image.asset(
        path,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
      ),
    );
  }
}
