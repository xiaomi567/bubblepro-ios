import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../player/music_player.dart';
import 'adaptive.dart';
import 'cover_color.dart';
import 'theme.dart';
import 'title_copy.dart';

/// 纯净模式 = 栖音「星澜」皮肤。
///
/// 竖屏：上 60% 整幅封面（一路铺到状态栏后面），下 40% 取色纯色区，
/// 歌名 / 歌手 + 星标 + 三点、细进度条、时间与剩余、居中三键控制。
/// 横屏：左方封面 + 右侧信息列（歌名、歌手、进度、控制），与栖音横屏一致。
class StarSkin extends StatefulWidget {
  final Track track;
  final MusicPlayer player;
  final bool liked;

  final VoidCallback onLike;
  final VoidCallback onMore;
  final VoidCallback onQuality;
  final VoidCallback onLyrics;
  final VoidCallback onMenu;
  final VoidCallback onExit;
  final VoidCallback? onQueue;
  final VoidCallback? onSearch;

  /// 歌名连点五下（解锁下载入口）
  final VoidCallback? onSecretTap;

  /// 车机版式（透传自 ImmersivePlayer）
  final bool? carMode;

  const StarSkin({
    super.key,
    required this.track,
    required this.player,
    required this.liked,
    required this.onLike,
    required this.onMore,
    required this.onQuality,
    required this.onLyrics,
    required this.onMenu,
    required this.onExit,
    this.onQueue,
    this.onSearch,
    this.onSecretTap,
    this.carMode,
  });

  @override
  State<StarSkin> createState() => _StarSkinState();
}

class _StarSkinState extends State<StarSkin> {
  Color _accent = const Color(0xFF2F7A5E);
  String _src = '';
  double? _drag;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant StarSkin old) {
    super.didUpdateWidget(old);
    if (old.track.cover != widget.track.cover) _sync();
  }

  void _sync() {
    final url = widget.track.cover;
    if (url == _src) return;
    _src = url;
    _accent = CoverColors.of(url);
    if (!mounted) return;
    setState(() {});
    CoverColors.ensure(url).then((_) {
      if (!mounted || _src != url) return;
      setState(() => _accent = CoverColors.of(url));
    });
  }

  /// 星澜的主色底：封面色压 12% 黑，和栖音一致
  Color get _bg => Color.alphaBlend(Colors.black.withValues(alpha: 0.12), _accent);

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: LayoutBuilder(builder: (context, cons) {
        final landscape = cons.maxWidth > cons.maxHeight * 1.05;
        // 平板 / TV 上按屏幕形态整体放大字号（版式本身已按比例自适应）
        final a = Adapt.of(Size(cons.maxWidth, cons.maxHeight));
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(
              (mq.textScaler.scale(1) * a.textScale).clamp(0.8, 2.0),
            ),
          ),
          child: ColoredBox(
            color: _bg,
            child: landscape ? _landscape(cons) : _portrait(),
          ),
        );
      }),
    );
  }

  // ------------------------------------------------------------------ 竖屏

  Widget _portrait() {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Stack(
      children: [
        Column(
          children: [
            // 封面：从 y=0 起铺满，状态栏图标直接压在图上
            Expanded(
              flex: 60,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onLyrics,
                    child: widget.track.cover.isEmpty
                        ? ColoredBox(color: _bg)
                        : Image.network(
                            widget.track.cover,
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            cacheWidth: 1100,
                            errorBuilder: (_, __, ___) => ColoredBox(color: _bg),
                          ),
                  ),
                  // 与下方纯色区无缝衔接
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: 90,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [_bg.withValues(alpha: 0), _bg],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 40,
              child: Container(
                width: double.infinity,
                color: _bg,
                padding: EdgeInsets.fromLTRB(24, 10, 24, 12 + bottomInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                // 只做「连点五下解锁下载」的计数：
                                // 以前这里顺带开歌词，点第一下就被歌词页挡住，
                                // 后面的点击全落在新页面上，自然凑不满五下。
                                onTap: widget.onSecretTap,
                                onLongPress: () => copyTrackName(
                                    context, widget.track.name,
                                    artist: widget.track.artist),
                                child: Text(
                                  widget.track.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.track.artist.isEmpty
                                    ? '未知歌手'
                                    : widget.track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xCCFFFFFF),
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _StarBtn(
                          icon: widget.liked
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          active: widget.liked,
                          onTap: widget.onLike,
                        ),
                        const SizedBox(width: 10),
                        _StarBtn(
                          icon: Icons.more_vert_rounded,
                          onTap: widget.onMore,
                        ),
                      ],
                    ),
                    const Spacer(),
                    _slider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Row(
                        children: [
                          Text(fmtDuration(_shown), style: _starTime),
                          const Spacer(),
                          GestureDetector(
                            onTap: widget.onQuality,
                            behavior: HitTestBehavior.opaque,
                            child: Text(
                              Quality.labelOf(widget.player.displayQuality),
                              style: _starTime.copyWith(
                                  color: const Color(0xD9FFFFFF)),
                            ),
                          ),
                          const Spacer(),
                          Text('-${fmtDuration(_remain)}', style: _starTime),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _FlatBtn(
                            icon: Icons.skip_previous_rounded,
                            size: 34,
                            onTap: widget.player.prev),
                        _FlatBtn(
                            icon: widget.player.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 56,
                            onTap: widget.player.toggle),
                        _FlatBtn(
                            icon: Icons.skip_next_rounded,
                            size: 34,
                            onTap: widget.player.next),
                      ],
                    ),
                    const SizedBox(height: 2),
                  ],
                ),
              ),
            ),
          ],
        ),
        // 顶栏：只留左上切换模式（右上「退出纯净」已去掉）
        Positioned(
          left: 6,
          top: topInset + 2,
          child: Row(
            children: [
              _GlassIcon(icon: Icons.menu_rounded, onTap: widget.onMenu),
            ],
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ 横屏

  Widget _landscape(BoxConstraints cons) {
    final size = Size(cons.maxWidth, cons.maxHeight);
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final p = widget.player;
    final compact = size.height < 540;

    final padX = (size.width * 0.045).clamp(18.0, 54.0);
    // 左侧方形封面上限：占屏高 62%、屏宽 36%，两头都不溢出
    final side = math.min(size.height * 0.62, size.width * 0.36);
    final gap = (size.width * 0.048).clamp(20.0, 48.0);

    return Stack(
      children: [
        // 底色：取色渐变（顶部略亮 → 底部压深），像纯净模式那种整屏纯色，不放封面
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(_accent, Colors.white, 0.10)!,
                  _bg,
                  Color.lerp(_accent, Colors.black, 0.26)!,
                ],
                stops: const [0, 0.52, 1],
              ),
            ),
          ),
        ),
        // 左上柔光
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.55, -0.85),
                  radius: 1.15,
                  colors: [
                    Colors.white.withValues(alpha: 0.10),
                    Colors.white.withValues(alpha: 0),
                  ],
                  stops: const [0, 0.72],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
              padX, math.max(topInset + 10, 18), padX * 0.92, 12 + bottomInset),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 左：方形圆角封面，竖向居中
              SizedBox(
                width: side,
                height: side,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onLyrics,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: widget.track.cover.isEmpty
                        ? ColoredBox(color: _bg)
                        : Image.network(
                            widget.track.cover,
                            fit: BoxFit.cover,
                            cacheWidth: 900,
                            errorBuilder: (_, __, ___) => ColoredBox(color: _bg),
                          ),
                  ),
                ),
              ),
              SizedBox(width: gap),
              // 右：信息列
              Expanded(
                child: AnimatedBuilder(
                  animation: p,
                  builder: (_, __) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 顶部细横条：点它切换模式（代替原来那枚「退出纯净」胶囊）
                        Center(
                          child: GestureDetector(
                            onTap: widget.onMenu,
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              width: 46,
                              height: 4,
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.42),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 8 : 18),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onSecretTap,
                          onLongPress: () => copyTrackName(
                              context, widget.track.name,
                              artist: widget.track.artist),
                          child: Text(
                            widget.track.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: compact ? 22 : 26,
                              height: 1.15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.1,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: compact ? 12.5 : 14,
                          ),
                        ),
                        const Spacer(),
                        _slider(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Row(
                            children: [
                              Text(fmtDuration(_shown), style: _starTime),
                              const Spacer(),
                              Text(fmtDuration(_total), style: _starTime),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _FlatBtn(
                                icon: Icons.skip_previous_rounded,
                                size: compact ? 30 : 34,
                                onTap: p.prev),
                            SizedBox(width: compact ? 26 : 40),
                            _FlatBtn(
                                icon: p.playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: compact ? 50 : 58,
                                onTap: p.toggle),
                            SizedBox(width: compact ? 26 : 40),
                            _FlatBtn(
                                icon: Icons.skip_next_rounded,
                                size: compact ? 30 : 34,
                                onTap: p.next),
                          ],
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _FlatBtn(
                                icon: Icons.lyrics_rounded,
                                size: 21,
                                onTap: widget.onLyrics),
                            _FlatBtn(
                                icon: widget.liked
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 21,
                                onTap: widget.onLike),
                            _FlatBtn(
                                icon: Icons.graphic_eq_rounded,
                                size: 21,
                                onTap: widget.onQuality),
                            _FlatBtn(
                                icon: Icons.queue_music_rounded,
                                size: 21,
                                onTap: widget.onQueue ?? widget.onMore),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 横屏副标题：歌手 · 专辑（没有专辑就只显示歌手）
  String get _subtitle {
    final t = widget.track;
    final artist = t.artist.isEmpty ? '未知歌手' : t.artist;
    return t.album.isEmpty ? artist : '$artist · ${t.album}';
  }

  // ------------------------------------------------------------------ 公用

  Duration get _total {
    final p = widget.player;
    return p.duration.inMilliseconds > 0
        ? p.duration
        : Duration(milliseconds: widget.track.duration);
  }

  double get _maxSec {
    final ms = _total.inMilliseconds;
    return ms <= 0 ? 1.0 : ms / 1000.0;
  }

  Duration get _shown {
    final sec = (_drag ?? widget.player.position.inMilliseconds / 1000.0)
        .clamp(0.0, _maxSec)
        .toDouble();
    return Duration(milliseconds: (sec * 1000).round());
  }

  Duration get _remain {
    final left = _total.inMilliseconds - _shown.inMilliseconds;
    return Duration(milliseconds: left < 0 ? 0 : left);
  }

  Widget _slider() {
    return AnimatedBuilder(
      animation: widget.player,
      builder: (_, __) {
        final sec = (_drag ?? widget.player.position.inMilliseconds / 1000.0)
            .clamp(0.0, _maxSec)
            .toDouble();
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: Colors.white,
            inactiveTrackColor: const Color(0x40FFFFFF),
            thumbColor: Colors.white,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            overlayShape: SliderComponentShape.noOverlay,
            overlayColor: Colors.transparent,
          ),
          child: Slider(
            min: 0,
            max: _maxSec,
            value: sec,
            onChanged: (v) => setState(() => _drag = v),
            onChangeEnd: (v) {
              widget.player.seek(Duration(milliseconds: (v * 1000).round()));
              setState(() => _drag = null);
            },
          ),
        );
      },
    );
  }
}

const _starTime = TextStyle(
  color: Color(0xB3FFFFFF),
  fontSize: 11.5,
  fontWeight: FontWeight.w500,
);

/// 星标 / 三点：圆形浅底（星澜同款）
class _StarBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  const _StarBtn({required this.icon, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    // 车机版式：按钮与点击区放大（从全局覆盖读取，无需改调用点）
    final s = Adapt.carOverride ? 1.35 : 1.0;
    final box = (44 * s).round().toDouble();
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: box,
        height: box,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.16),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Icon(icon,
            size: 21 * s, color: active ? const Color(0xFF5CE8A8) : Colors.white),
      ),
    );
  }
}

/// 传输键：纯白图标无底
class _FlatBtn extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;
  const _FlatBtn({required this.icon, required this.size, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = Adapt.carOverride ? 1.35 : 1.0;
    final sz = size * s;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: sz + 26,
        height: sz + 22,
        child: Icon(icon, size: sz, color: Colors.white),
      ),
    );
  }
}

class _GlassIcon extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _GlassIcon({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = Adapt.carOverride ? 1.35 : 1.0;
    final box = (42 * s).round().toDouble();
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: box,
        height: box,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.18),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 22 * s, color: Colors.white),
      ),
    );
  }
}
