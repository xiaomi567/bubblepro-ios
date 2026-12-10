import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/playlist_store.dart';
import '../player/music_player.dart';
import 'cover_color.dart';
import 'lyrics_view.dart';

/// 全屏沉浸式歌词页（栖音同款，深色高斯模糊封面 + 自动取色）。
///
/// 两种风格：
///   · style = 'apple'（推荐模式）：AppleMusic 歌词页 —— 封面高斯模糊铺底，
///     黑色/主色渐变遮罩，大字号左对齐、当前行纯白加粗、上下遮罩淡出；
///   · style = 'star'（纯净模式）：星澜歌词页 —— 封面高斯模糊 + 主色纯色渐变，
///     同款大字号高亮，整体是主色氛围而非灰黑。
/// 一路铺到状态栏后面（不留白），顶部只留返回 + 歌名/歌手 + 收藏，
/// 主体是可滚动的整页歌词，铺满整个页面 —— 不再有进度条与三键控制。
class FullLyricsPage extends StatefulWidget {
  final MusicPlayer player;
  final Track track;

  /// 'apple' = AppleMusic 风格（推荐模式）；'star' = 星澜风格（纯净模式）。
  final String style;

  const FullLyricsPage({
    super.key,
    required this.player,
    required this.track,
    this.style = 'apple',
  });

  @override
  State<FullLyricsPage> createState() => _FullLyricsPageState();
}

class _FullLyricsPageState extends State<FullLyricsPage> {
  Color _accent = const Color(0xFF7A4B33);

  bool get _star => widget.style == 'star';

  @override
  void initState() {
    super.initState();
    _syncAccent();
    PlaylistStore.instance.addListener(_onStore);
  }

  @override
  void dispose() {
    PlaylistStore.instance.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  void _syncAccent() {
    final url = widget.track.cover;
    if (url.isEmpty) return;
    _accent = CoverColors.of(url);
    CoverColors.ensure(url).then((_) {
      if (!mounted) return;
      setState(() => _accent = CoverColors.of(url));
    });
  }

  /// 封面高斯模糊背景：栖音歌词页同款，铺满整屏，主色氛围。
  Widget _background(String cover) {
    if (cover.isEmpty) return const SizedBox.shrink();
    return Positioned.fill(
      child: Image.network(
        cover,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final liked = PlaylistStore.instance.isLiked(t.id);
    final top = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // AppleMusic：黑 → 主色 → 深黑（对角）；星澜：主色纯色渐变（纵向）。
    final overlay = _star
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _accent.withValues(alpha: 0.42),
              _accent.withValues(alpha: 0.76),
              const Color(0xFF0B0B0D),
            ],
            stops: const [0.0, 0.55, 1.0],
          )
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.black.withValues(alpha: 0.42),
              _accent.withValues(alpha: 0.46),
              Colors.black.withValues(alpha: 0.88),
            ],
            stops: const [0.0, 0.48, 1.0],
          );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        body: Stack(
          fit: StackFit.expand,
          children: [
            _background(t.cover),
            // 高斯模糊层：用 BackdropFilter 把封面糊成氛围底
            if (t.cover.isNotEmpty)
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                  child: const SizedBox.expand(),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(gradient: overlay),
            ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(10, top > 0 ? 6 : 10, 14, 4),
                    child: Row(
                      children: [
                        _GlassIcon(
                          icon: Icons.keyboard_arrow_down_rounded,
                          size: 24,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                t.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white.withValues(alpha: 0.94),
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                t.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white.withValues(alpha: 0.62),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 歌词铺满剩余整页：电影模式，没有进度条、没有三键控制
                  Expanded(
                    child: SyncedLyrics(
                      player: widget.player,
                      trackId: t.id,
                      track: t,
                      big: true,
                      padding: EdgeInsets.fromLTRB(26, 90, 26, 120 + bottomInset),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 歌名右侧的歌曲封面缩略图（替代原爱心按钮），CyShine 玻璃圆角。
/// 点一下切换收藏，长按复制歌名。
class _NameCoverLocal extends StatelessWidget {
  const _NameCoverLocal({
    required this.url,
    required this.onTap,
    required this.onLongPress,
    this.size = 38,
  });
  final String url;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final double size;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
          ),
          child: url.isEmpty
              ? const Icon(Icons.music_note_rounded,
                  color: Colors.white70, size: 20)
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  cacheWidth: 160,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.music_note_rounded,
                    color: Colors.white70,
                    size: 20,
                  ),
                ),
        ),
      ),
    );
  }
}

class _GlassIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color color;
  final VoidCallback onTap;
  const _GlassIcon({
    required this.icon,
    required this.size,
    required this.onTap,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
          ),
        ),
        child: Icon(icon, size: size, color: color),
      ),
    );
  }
}
