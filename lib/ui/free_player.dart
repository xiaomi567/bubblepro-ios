import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/bottom_bar_style.dart';
import '../core/playlist_store.dart';
import '../core/sound_fx.dart';
import '../core/lite_flags.dart';
import '../player/music_player.dart';
import 'adaptive.dart';
import 'cover_color.dart';
import 'cyshine.dart';
import 'lyrics_view.dart';
import 'sheets.dart';
import 'sound_effect_sheet.dart';
import 'title_copy.dart';

/// Free 模式：整页跟着封面取色，状态栏不留白（颜色一路铺到屏幕顶端）。
///
/// 版式（参考汽水 Free 页）：
/// - 顶部：菜单键 + 「模式选择」标题 + 搜索键，直接压在取色背景上；
/// - 中部：方形封面（圆角），封面下是歌名 / 副标题 / 音质标签 / 歌手；
/// - 一条细细的进度条；
/// - 底部：左边「发现」、右边「我的」，中间一颗大圆形播放键。
class FreePlayer extends StatefulWidget {
  final Track track;
  final MusicPlayer player;
  final bool liked;

  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onMore;
  final VoidCallback onQuality;
  final VoidCallback onLyrics;
  /// 点封面打开全屏滚动歌词页（铺到状态栏后）；未提供时退回 [onLyrics]。
  final VoidCallback? onFullLyrics;
  final VoidCallback onQueue;
  final VoidCallback onCast;
  final VoidCallback onShare;
  final VoidCallback onAddPlaylist;

  /// 歌名下面第 4 颗按钮：刷新今日推荐（只换待播，不打断当前播放）
  final VoidCallback onRefreshFeed;
  final VoidCallback onMenu;
  final VoidCallback? onSearch;
  final VoidCallback onDiscover;
  final VoidCallback onMine;
  final VoidCallback? onUnlockDownload;

  /// 车机版式（由 FeedScreen 按偏好+尺寸计算）
  final bool? carMode;

  const FreePlayer({
    super.key,
    required this.track,
    required this.player,
    required this.liked,
    required this.onLike,
    required this.onDislike,
    required this.onMore,
    required this.onQuality,
    required this.onLyrics,
    this.onFullLyrics,
    required this.onQueue,
    required this.onCast,
    required this.onShare,
    required this.onAddPlaylist,
    required this.onRefreshFeed,
    required this.onMenu,
    required this.onDiscover,
    required this.onMine,
    this.onSearch,
    this.onUnlockDownload,
    this.carMode,
  });

  @override
  State<FreePlayer> createState() => _FreePlayerState();
}

class _FreePlayerState extends State<FreePlayer> {
  Color _accent = const Color(0xFF6E5A47);
  String _src = '';

  int _titleTaps = 0;
  DateTime? _lastTap;

  // 横屏「模式选择」按钮 2 秒后自动隐藏，点击屏幕任意处重新弹出
  bool _modeBtnVisible = true;
  Timer? _hideTimer;

  void _armHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _modeBtnVisible = false);
    });
  }

  void _reveal() {
    if (!mounted || _modeBtnVisible) return;
    setState(() => _modeBtnVisible = true);
    _armHide();
  }

  @override
  void initState() {
    super.initState();
    _sync();
    _armHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FreePlayer old) {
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

  void _onTitleTap() {
    final now = DateTime.now();
    if (_lastTap != null &&
        now.difference(_lastTap!) > const Duration(milliseconds: 1200)) {
      _titleTaps = 0;
    }
    _lastTap = now;
    _titleTaps++;
    if (_titleTaps >= 5) {
      _titleTaps = 0;
      HapticFeedback.heavyImpact();
      widget.onUnlockDownload?.call();
    }
  }

  /// 顶部浅、底部深的取色渐变：白字压得住，又整页都是封面色。
  Color get _top => Color.lerp(_accent, const Color(0xFFF2F4F6), 0.34)!;
  Color get _mid => Color.lerp(_accent, const Color(0xFF22262B), 0.34)!;
  Color get _bottom => Color.lerp(_accent, const Color(0xFF14171A), 0.62)!;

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
      child: LayoutBuilder(
        builder: (context, cons) {
          final size = Size(cons.maxWidth, cons.maxHeight);
          final landscape = cons.maxWidth > cons.maxHeight * 1.05;
          return Stack(
            fit: StackFit.expand,
            children: [
              _Backdrop(
                cover: widget.track.cover,
                top: _top,
                mid: _mid,
                bottom: _bottom,
              ),
              // 手机 / 平板 / 车机 / TV 统一走自适应内容层（限宽 + 字号缩放）
              // 稳定 key：横竖屏切换 / 窗口缩放时保留 State，歌词与拖动进度不跳动
              // 横屏下点击任意空白处重新唤起「模式选择」按钮
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: landscape ? _reveal : null,
                child: AdaptiveStage(
                  key: const ValueKey('free_player_stage'),
                  size: size,
                  carMode: widget.carMode,
                  maxWidth: landscape
                      ? Adapt.of(size, carMode: widget.carMode).stageMax
                      : Adapt.of(size, carMode: widget.carMode).columnMax,
                  child: landscape ? _landscape(size) : _portrait(size),
                ),
              ),
              // 横屏左上「模式选择」胶囊：2 秒后淡出，点击屏幕重新弹出
              if (landscape)
                Positioned(
                  top: MediaQuery.of(context).padding.top + 12,
                  left: 20,
                  child: AnimatedOpacity(
                    opacity: _modeBtnVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 250),
                    child: IgnorePointer(
                      ignoring: !_modeBtnVisible,
                      child: _LandscapeModePill(onTap: widget.onMenu),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------------ 竖屏

  Widget _portrait(Size size) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Column(
      children: [
        SizedBox(height: topInset),
        _Header(onMenu: widget.onMenu, onSearch: widget.onSearch),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 6),
            child: LayoutBuilder(
              builder: (context, box) {
                final side =
                    box.maxWidth < box.maxHeight ? box.maxWidth : box.maxHeight;
                return Align(
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: side,
                    height: side,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: _Cover(
                        url: widget.track.cover,
                        onTap: () => widget.player.toggle(), // 点封面播放/暂停
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
          child: _Info(
            track: widget.track,
            player: widget.player,
            liked: widget.liked,
            onTitleTap: _onTitleTap,
            onLike: widget.onLike,
            onDislike: widget.onDislike,
            onMore: widget.onMore,
            onQuality: widget.onQuality,
            onLyrics: widget.onFullLyrics ?? widget.onLyrics,
            onQueue: widget.onQueue,
            onCast: widget.onCast,
            onShare: widget.onShare,
            onAddPlaylist: widget.onAddPlaylist,
            onRefreshFeed: widget.onRefreshFeed,
            accent: _accent,
          ),
        ),
        _BottomBar(
          player: widget.player,
          bottomInset: bottomInset,
          onDiscover: widget.onDiscover,
          onMine: widget.onMine,
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ 横屏

  /// 横屏：只留「封面 + 信息 + 播放键」三段，顶部/底部导航全部收起，
  /// 内容整体垂直居中，左右留白按屏幕形态收紧。
  Widget _landscape(Size size) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final a = Adapt.of(size);
    final car = a.form == FormFactor.car;
    final tv = a.form == FormFactor.tv;
    final padX = tv ? 40.0 : (car ? 18.0 : 26.0);
    final gap = tv ? 40.0 : (car ? 22.0 : 30.0);
    final artist = widget.track.artist.isEmpty ? '未知歌手' : widget.track.artist;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        padX,
        topInset + (car ? 6 : 10),
        padX,
        bottomInset + (car ? 6 : 10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 左列：还原图1信息区——封面 / 歌名+音质 / 歌手 / 四颗按钮 /
          // 居中播放键 / 进度条（进度条在播放键下方）。歌名下方不再显示歌词。
          Expanded(
            flex: 4,
            child: LayoutBuilder(
              builder: (context, box) {
                // 手机横屏高度很有限：固定列宽、封面按可用高度取值；
                // 外层再套 FittedBox，极端小屏整体等比缩小，保证永不溢出。
                final colW = math.min(box.maxWidth, 460.0);
                final coverSide = (box.maxHeight * 0.44).clamp(96.0, 300.0);
                return Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: colW,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: coverSide,
                            height: coverSide,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: _Cover(
                                url: widget.track.cover,
                                onTap: () => widget.player.toggle(), // 点封面播放/暂停
                              ),
                            ),
                          ),
                          SizedBox(height: car ? 7 : 10),
                          // 歌名 + 实际音质档 + 音效标签（可点切换）
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                    maxWidth: box.maxWidth - 132),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _onTitleTap,
                                  onLongPress: () => copyTrackName(
                                      context, widget.track.name,
                                      artist: widget.track.artist),
                                  child: Text(
                                    widget.track.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: car ? 19 : 23,
                                      height: 1.2,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      shadows: const [
                                        Shadow(
                                          color: Color(0x55000000),
                                          blurRadius: 12,
                                          offset: Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _Tag(
                                text: Quality.labelOf(
                                    widget.player.displayQuality),
                                onTap: widget.onQuality,
                              ),
                              const SizedBox(width: 5),
                              if (Lite.soundEffectSheet)
                              ListenableBuilder(
                                listenable: SoundFx.instance,
                                builder: (context, _) {
                                  final fx = SoundFx.instance;
                                  return _Tag(
                                    text: fx.enabled ? fx.current.name : '原声',
                                    onTap: () => showSoundEffectSheet(context),
                                  );
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          // 歌手 | 专辑
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: box.maxWidth),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => showArtistSheet(context,
                                      widget.player, widget.track.artist),
                                  child: Text(
                                    artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: car ? 12 : 14,
                                      fontWeight: FontWeight.w600,
                                      color:
                                          Colors.white.withValues(alpha: 0.9),
                                    ),
                                  ),
                                ),
                                if (widget.track.album.trim().isNotEmpty)
                                  Flexible(
                                    child: Text(
                                      '  |  ${widget.track.album}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: car ? 12 : 14,
                                        color: Colors.white
                                            .withValues(alpha: 0.68),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          SizedBox(height: car ? 8 : 11),
                          // 四颗按钮：收藏 / 待播 / 刷新今日推荐 / 菜单（已移除分享）
                          ListenableBuilder(
                            listenable: PlaylistStore.instance,
                            builder: (context, _) {
                              Widget cell(Widget child) =>
                                  Expanded(child: Center(child: child));
                              return SizedBox(
                                width: math.min(coverSide + 40, 360),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: [
                                    cell(_Act(
                                      icon: widget.liked
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      label: '收藏',
                                      count:
                                          PlaylistStore.instance.liked.length,
                                      active: widget.liked,
                                      accent: const Color(0xFFFF5C6E),
                                      onTap: widget.onLike,
                                    )),
                                    cell(_Act(
                                      icon: Icons.queue_music_rounded,
                                      label: '待播',
                                      count: widget.player.queue.length,
                                      accent: _accent,
                                      onTap: widget.onQueue,
                                    )),
                                    cell(_Act(
                                      icon: Icons.auto_awesome_rounded,
                                      label: '刷新推荐',
                                      accent: _accent,
                                      onTap: widget.onRefreshFeed,
                                    )),
                                    cell(_Act(
                                      icon: Icons.more_horiz_rounded,
                                      label: '菜单',
                                      accent: _accent,
                                      onTap: widget.onMore,
                                    )),
                                  ],
                                ),
                              );
                            },
                          ),
                          SizedBox(height: car ? 8 : 12),
                          // 控制行：上一首 | 播放/暂停 | 下一首（三键水平对齐、播放键居中）
                          SizedBox(
                            width: math.min(coverSide + 60, 420),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                // 上一首
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => widget.player.prev(),
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Icon(
                                      Icons.skip_previous_rounded,
                                      size: car ? 32 : (tv ? 34 : 30),
                                      color:
                                          Colors.white.withValues(alpha: 0.92),
                                    ),
                                  ),
                                ),
                                // 播放/暂停（居中，图1白色描边圆环样式）
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => widget.player.toggle(),
                                  child: _PlayKey(
                                    player: widget.player,
                                    size: car ? 56 : (tv ? 64 : 58),
                                  ),
                                ),
                                // 下一首
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => widget.player.next(),
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Icon(
                                      Icons.skip_next_rounded,
                                      size: car ? 32 : (tv ? 34 : 30),
                                      color:
                                          Colors.white.withValues(alpha: 0.92),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: car ? 5 : 8),
                          // 进度条移到播放按钮行下方
                          SizedBox(
                            width: math.min(coverSide + 60, 420),
                            child: _Progress(player: widget.player),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SizedBox(width: gap),
          // 右列：滚动歌词页，铺满整个右半屏（点任意一句可跳转进度）
          Expanded(
            flex: 6,
            child: SyncedLyrics(
              player: widget.player,
              trackId: widget.track.id,
              track: widget.track,
              compact: false,
              // 横屏 / 车机：歌词整体往右中放一点，不贴最左。
              shiftRight: true,
              padding: EdgeInsets.symmetric(
                horizontal: tv ? 22 : 16,
                vertical: 28,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ 背景

/// 取色渐变 + 一层很淡的模糊封面，保证任意封面下白字都清晰。
class _Backdrop extends StatelessWidget {
  final String cover;
  final Color top, mid, bottom;
  const _Backdrop({
    required this.cover,
    required this.top,
    required this.mid,
    required this.bottom,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [top, mid, bottom],
              stops: const [0.0, 0.52, 1.0],
            ),
          ),
        ),
        if (cover.isNotEmpty)
          Opacity(
            opacity: 0.20,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 54, sigmaY: 54),
              child: Image.network(
                cover,
                fit: BoxFit.cover,
                cacheWidth: 260,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
      ],
    );
  }
}

class _Cover extends StatelessWidget {
  final String url;
  final VoidCallback onTap;
  const _Cover({required this.url, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: url.isEmpty
          ? const ColoredBox(color: Color(0x33000000))
          : Image.network(
              url,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              cacheWidth: 1100,
              errorBuilder: (_, __, ___) =>
                  const ColoredBox(color: Color(0x33000000)),
            ),
    );
  }
}

// ------------------------------------------------------------------ 顶部

class _Header extends StatelessWidget {
  final VoidCallback onMenu;
  final VoidCallback? onSearch;
  const _Header({required this.onMenu, this.onSearch});

  @override
  Widget build(BuildContext context) {
    const side = 40.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Row(
        children: [
          // 三条横线（原来是一竖排三点）：和「模式选择」标题组成一条轻量标题栏
          _GlassIcon(
            icon: Icons.menu_rounded,
            onTap: onMenu,
            size: side,
            iconSize: 24,
          ),
          const SizedBox(width: 6),
          // 1.04.5：「模式选择」从正中移到左边，与菜单键（三个点）对齐成一组。
          const Text(
            '模式选择',
            textAlign: TextAlign.left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              letterSpacing: 0.2,
              shadows: [
                Shadow(
                  color: Color(0x66000000),
                  blurRadius: 10,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
          const Spacer(),
          if (onSearch != null)
            _GlassIcon(
              icon: Icons.search_rounded,
              onTap: onSearch!,
              size: side,
              iconSize: 23,
            )
          else
            SizedBox(width: side),
        ],
      ),
    );
  }
}

/// 横屏左上「模式选择」胶囊：汉堡图标 + 文字，点开模式面板。
class _LandscapeModePill extends StatelessWidget {
  final VoidCallback onTap;
  const _LandscapeModePill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_rounded, size: 20, color: Colors.white),
            const SizedBox(width: 6),
            const Text(
              '模式选择',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                shadows: [
                  Shadow(
                    color: Color(0x66000000),
                    blurRadius: 8,
                    offset: Offset(0, 1),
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

class _GlassIcon extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  const _GlassIcon({
    required this.icon,
    required this.onTap,
    this.size = 38,
    this.iconSize = 24,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        child: Icon(icon, size: iconSize, color: Colors.white),
      ),
    );
  }
}

// ------------------------------------------------------------------ 信息区

class _Info extends StatelessWidget {
  final Track track;
  final MusicPlayer player;
  final bool liked;
  final VoidCallback onTitleTap;
  final VoidCallback onLike;
  final VoidCallback onDislike;
  final VoidCallback onMore;
  final VoidCallback onQuality;
  final VoidCallback onLyrics;
  final VoidCallback onQueue;
  final VoidCallback onCast;
  final VoidCallback onShare;
  final VoidCallback onAddPlaylist;
  final VoidCallback onRefreshFeed;

  /// 封面主色：按钮激活态跟着它走，和整页取色保持一致
  final Color accent;

  const _Info({
    required this.track,
    required this.player,
    required this.liked,
    required this.onTitleTap,
    required this.onLike,
    required this.onDislike,
    required this.onMore,
    required this.onQuality,
    required this.onLyrics,
    required this.onQueue,
    required this.onCast,
    required this.onShare,
    required this.onAddPlaylist,
    required this.onRefreshFeed,
    this.accent = const Color(0xFF8B8FE0),
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final q = Quality.labelOf(player.displayQuality);
        final artist = track.artist.isEmpty ? '未知歌手' : track.artist;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 歌曲名上方是歌词：当前一句 + 中文翻译，随播放进度滚动
            // 竖屏用小一号（small）：歌词是点缀，把版面让给完整歌名。
            NowLyrics(
              player: player,
              track: track,
              small: true,
              onTap: onLyrics,
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Flexible(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTitleTap,
                    // 长按出菜单：看当前音源 / 换 Apple Music 播 / 复制歌名
                    onLongPress: () =>
                        showFreeLongPressMenu(context, player, track),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          track.name,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 30,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: -0.2,
                            shadows: const [
                              Shadow(
                                color: Color(0x55000000),
                                blurRadius: 12,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // 「无损 / 320K」用的是服务端实际给出的档位，点一下直接换音质
                _Tag(text: q, onTap: onQuality),
                const SizedBox(width: 6),
                // 品牌调音：精简版下线（只保留原声）
                if (Lite.soundEffectSheet)
                ListenableBuilder(
                  listenable: SoundFx.instance,
                  builder: (context, _) {
                    final fx = SoundFx.instance;
                    final label = fx.enabled ? fx.current.name : '原声';
                    return _Tag(
                      text: label,
                      onTap: () => showSoundEffectSheet(context),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 7),
            // 歌手名可以点：进这位歌手的全部汽水歌曲
            Row(
              children: [
                Flexible(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => showArtistSheet(context, player, track.artist),
                    child: Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.92),
                        decoration: TextDecoration.underline,
                        decorationStyle: TextDecorationStyle.dotted,
                        decorationColor: Colors.white.withValues(alpha: 0.30),
                      ),
                    ),
                  ),
                ),
                if (track.album.trim().isNotEmpty)
                  Flexible(
                    child: Text(
                      '  |  ${track.album}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // 五颗纯图标玻璃按钮：收藏 / 不喜欢 / 待播 / 刷新今日推荐 / 菜单
            // （分享已收进「···」菜单；不喜欢会移除当前歌曲并自动切下一首）
            ListenableBuilder(
              listenable: PlaylistStore.instance,
              builder: (context, _) {
                final likeCount = PlaylistStore.instance.liked.length;
                Widget cell(Widget child) =>
                    Expanded(child: Center(child: child));
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    cell(_Act(
                      icon: liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      label: '收藏',
                      count: likeCount,
                      active: liked,
                      accent: const Color(0xFFFF5C6E),
                      onTap: onLike,
                      // Apple Music 备用音源入口：精简版下线
                      onLongPress: Lite.appleMusic
                          ? () => showAppleSourceEntry(context)
                          : null,
                    )),
                    cell(_Act(
                      icon: Icons.thumb_down_off_alt_rounded,
                      label: '不喜欢',
                      accent: const Color(0xFF9AA6A0),
                      onTap: onDislike,
                    )),
                    cell(_Act(
                      icon: Icons.queue_music_rounded,
                      label: '待播',
                      count: player.queue.length,
                      accent: accent,
                      onTap: onQueue,
                    )),
                    cell(_Act(
                      icon: Icons.auto_awesome_rounded,
                      label: '刷新推荐',
                      accent: accent,
                      onTap: onRefreshFeed,
                    )),
                    cell(_Act(
                      icon: Icons.more_horiz_rounded,
                      label: '菜单',
                      accent: accent,
                      onTap: onMore,
                    )),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            _Progress(player: player),
          ],
        );
      },
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  const _Tag({required this.text, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 10.5,
            height: 1.1,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.92),
          ),
        ),
      ),
    );
  }
}

class _Act extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;
  final bool compact;

  /// 图标右上角的小计数（收藏数 / 评论数 / 待播数），null 或 0 就不显示
  final int? count;

  /// 高亮色：默认跟随封面主色，收藏用固定粉红（和汽水一致）
  final Color accent;

  const _Act({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.compact = false,
    this.count,
    this.accent = const Color(0xFF8B8FE0),
  });

  @override
  State<_Act> createState() => _ActState();
}

/// 五颗等宽玻璃按钮：只留一颗圆角方块图标（不再带文字说明）。
/// 按下轻微缩小 + 轻震动；激活态（已收藏）整块染成主色。
class _ActState extends State<_Act> {
  bool _down = false;

  String? get _countText {
    final c = widget.count;
    if (c == null || c <= 0) return null;
    if (c > 9999) return '9k+';
    if (c > 999) return '${(c / 1000).toStringAsFixed(1)}k';
    return '$c';
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final box = widget.compact ? 38.0 : 46.0;
    final iconSize = widget.compact ? 20.0 : 23.0;
    final fg = active
        ? widget.accent
        : Colors.white.withValues(alpha: _down ? 1.0 : 0.92);
    final countText = _countText;

    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) {
          setState(() => _down = false);
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                setState(() => _down = false);
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: AnimatedScale(
          scale: _down ? 0.92 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: widget.compact ? 2 : 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: box,
                      height: box,
                      decoration: BoxDecoration(
                        color: active
                            ? widget.accent.withValues(alpha: 0.20)
                            : Colors.white
                                .withValues(alpha: _down ? 0.22 : 0.11),
                        borderRadius:
                            BorderRadius.circular(widget.compact ? 10 : 12),
                        border: Border.all(
                          color: active
                              ? widget.accent.withValues(alpha: 0.48)
                              : Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Icon(widget.icon, size: iconSize, color: fg),
                    ),
                    if (countText != null)
                      Positioned(
                        right: -8,
                        top: -6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                          ),
                          child: Text(
                            countText,
                            style: const TextStyle(
                              fontSize: 8.5,
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 细进度条：拖动时只更新本地区间，松手才 seek。
class _Progress extends StatefulWidget {
  final MusicPlayer player;
  const _Progress({required this.player});

  @override
  State<_Progress> createState() => _ProgressState();
}

/// 平滑进度条。
///
/// 播放器每 ~500ms 才回报一次 position，直接用会「一格一格跳」。
/// 这里用两层修正：先按「锚点位置 + 流逝时间」推算真实目标，再用一阶低通
/// 把画面值慢慢追上去；只有在 seek / 切歌这种大跳变时才瞬间对齐。
/// 60fps 由 Ticker 驱动，不依赖播放器的通知频率，所以看起来始终匀速。
class _ProgressState extends State<_Progress>
    with SingleTickerProviderStateMixin {
  /// 画面上的位置（毫秒）
  final ValueNotifier<double> _shownMs = ValueNotifier<double>(0);

  /// 左边时间文字（只按整秒变化，避免每帧重建文本）
  final ValueNotifier<int> _curSec = ValueNotifier<int>(0);

  final Stopwatch _clock = Stopwatch()..start();

  /// 播放器最近一次上报的位置，以及收到它时的时钟读数
  double _anchorMs = 0;
  Duration _anchorAt = Duration.zero;
  bool _playing = false;
  double _totalMs = 0;

  double? _drag;
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  /// seek 保护：松手跳转后，just_audio 在缓冲完成前会把 position 报回旧位置。
  /// 这段时间内不让 _onPlayer 用它覆盖落点锚点，否则进度条会「弹回去」，
  /// 表现为「往后拖老是失败」。等 position 追上落点（或超时）再解除。
  bool _seekGuard = false;
  Timer? _seekGuardTimer;

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    if (s < 0) return '00:00';
    final m = s ~/ 60;
    final sec = s % 60;
    final h = m ~/ 60;
    if (h > 0) {
      return '$h:${(m % 60).toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _anchorAt = _clock.elapsed;
    _readPlayer();
    _shownMs.value = _anchorMs;
    _curSec.value = (_anchorMs / 1000).floor();
    widget.player.addListener(_onPlayer);
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    widget.player.removeListener(_onPlayer);
    _seekGuardTimer?.cancel();
    _ticker.dispose();
    _shownMs.dispose();
    _curSec.dispose();
    super.dispose();
  }

  void _readPlayer() {
    _anchorMs = widget.player.position.inMilliseconds.toDouble();
    _anchorAt = _clock.elapsed;
    _playing = widget.player.playing;
    final t = widget.player.duration.inMilliseconds.toDouble();
    if (t > 0) _totalMs = t;
  }

  void _onPlayer() {
    final before = _totalMs;
    final t = widget.player.duration.inMilliseconds.toDouble();
    if (t > 0) _totalMs = t;
    _playing = widget.player.playing;
    // seek 保护期内：只更新时长/播放态，绝不把播放器尚未跟上的 position
    // 写回锚点。position 追上落点（误差 < 1.5s）即自动解除保护。
    if (_seekGuard) {
      final pos = widget.player.position.inMilliseconds.toDouble();
      if ((pos - _anchorMs).abs() < 1500) {
        _seekGuard = false;
        _seekGuardTimer?.cancel();
      }
      return;
    }
    _readPlayer();
    // 切歌 / 时长校正：位置需要整体重排，直接对齐
    if ((_totalMs - before).abs() > 900) {
      _shownMs.value = _targetMs();
      _curSec.value = (_targetMs() / 1000).floor();
    }
  }

  double _targetMs() {
    var v = _anchorMs;
    if (_playing) {
      v += (_clock.elapsed - _anchorAt).inMilliseconds.toDouble();
    }
    if (_totalMs > 0 && v > _totalMs) v = _totalMs;
    return v < 0 ? 0 : v;
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _lastTick).inMicroseconds / 1000.0).clamp(0.0, 64.0);
    _lastTick = elapsed;
    if (_drag != null) return;
    final target = _targetMs();
    final diff = target - _shownMs.value;
    if (diff.abs() > 1500) {
      _shownMs.value = target;
    } else if (diff.abs() > 0.01) {
      // 180ms 时间常数：跟得上真实进度，又看不出抖动
      final k = 1 - math.exp(-dt / 180.0);
      _shownMs.value += diff * k;
    }
    final sec = (_shownMs.value / 1000).floor();
    if (sec != _curSec.value) _curSec.value = sec;
  }

  void _beginDrag(double dx, double w) {
    setState(() => _drag = (dx / w).clamp(0.0, 1.0));
  }

  void _armSeekGuard(double targetMs) {
    _anchorMs = targetMs;
    _anchorAt = _clock.elapsed;
    _seekGuard = true;
    _seekGuardTimer?.cancel();
    // 兜底：真机极端情况下 position 迟迟追不上（如切歌中 seek），
    // 最多保护 3 秒后强制解除，避免永久停住。
    _seekGuardTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        _seekGuard = false;
        _readPlayer();
      }
    });
  }

  void _endDrag() {
    final d = _drag;
    if (d == null) return;
    widget.player.seekToRatio(d);
    // 松手后先对齐到落点，避免进度条「弹回去再走出来」
    final ms = _totalMs * d;
    _shownMs.value = ms;
    _curSec.value = (ms / 1000).floor();
    _armSeekGuard(ms);
    Future<void>.delayed(const Duration(milliseconds: 260), () {
      if (mounted) setState(() => _drag = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    const timeStyle = TextStyle(
      fontSize: 11,
      height: 1.0,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.2,
      color: Color(0xB3FFFFFF),
      fontFeatures: [ui.FontFeature.tabularFigures()],
    );

    return Row(
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _curSec,
          builder: (_, sec, __) {
            final shown = _drag == null
                ? Duration(seconds: sec)
                : Duration(milliseconds: (_totalMs * _drag!).round());
            return Text(_fmt(shown), style: timeStyle);
          },
        ),
        const SizedBox(width: 9),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final w = box.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (d) => _beginDrag(d.localPosition.dx, w),
                onHorizontalDragUpdate: (d) =>
                    _beginDrag(d.localPosition.dx, w),
                onHorizontalDragEnd: (_) => _endDrag(),
                onTapDown: (d) {
                  final r = (d.localPosition.dx / w).clamp(0.0, 1.0);
                  widget.player.seekToRatio(r);
                  final ms = _totalMs * r;
                  _shownMs.value = ms;
                  _curSec.value = (ms / 1000).floor();
                  _armSeekGuard(ms);
                },
                child: SizedBox(
                  height: 18,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _shownMs,
                    builder: (_, ms, __) {
                      final ratio = _drag ??
                          (_totalMs <= 0
                              ? 0.0
                              : (ms / _totalMs).clamp(0.0, 1.0));
                      final barW = w * ratio;
                      return Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 3,
                            width: w,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          Container(
                            height: 3,
                            width: barW,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          Positioned(
                            left: (barW - 5).clamp(0.0, w - 10),
                            child: Container(
                              width: 10,
                              height: 10,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                      color: Color(0x33000000), blurRadius: 4),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 9),
        Text(
          _fmt(Duration(milliseconds: _totalMs.round())),
          style: timeStyle,
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ 播放键

/// 圆形播放/暂停键：竖屏底栏和横屏信息区共用，只按尺寸区分。
class _PlayKey extends StatelessWidget {
  final MusicPlayer player;
  final double size;
  const _PlayKey({required this.player, this.size = 64});

  @override
  Widget build(BuildContext context) {
    // 车机版式：播放键与图标放大
    final s = Adapt.carOverride ? 1.35 : 1.0;
    final sz = size * s;
    return Container(
      width: sz,
      height: sz,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.9),
          width: 1.6,
        ),
      ),
      child: AnimatedBuilder(
        animation: player,
        builder: (_, __) => Icon(
          player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: sz * 0.55,
          color: Colors.white,
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 底部

/// 底部：发现 · 播放键 · 我的
class _BottomBar extends StatelessWidget {
  final MusicPlayer player;
  final double bottomInset;
  final VoidCallback onDiscover;
  final VoidCallback onMine;

  const _BottomBar({
    required this.player,
    required this.bottomInset,
    required this.onDiscover,
    required this.onMine,
  });

  @override
  Widget build(BuildContext context) {
    // 底栏样式可在「我的歌单」页切换：默认原生底栏，可选 CyShine 玻璃胶囊。
    return ValueListenableBuilder<BottomBarStyle>(
      valueListenable: BottomBarStyleService.instance.notifier,
      builder: (context, style, _) => style == BottomBarStyle.glass
          ? _glassBar(context)
          : _nativeBar(context),
    );
  }

  /// 原生底栏（默认）：朴素文字 + 中间播放键，不加玻璃胶囊。
  Widget _nativeBar(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(26, 6, 26, 6 + bottomInset),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onDiscover,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '发现',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: player.toggle,
            child: _PlayKey(player: player, size: 40),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMine,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '我的',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// CyShine 玻璃底栏：中性深色玻璃胶囊 + 青绿强调中间播放键。
  Widget _glassBar(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 6, 20, 8 + bottomInset),
      child: CsGlass(
        radius: Cs.rPill,
        blur: 24,
        fill: Colors.white.withValues(alpha: 0.09),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDiscover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.explore_rounded, size: 19, color: Cs.onVariant),
                      const SizedBox(width: 7),
                      const Text(
                        '发现',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: player.toggle,
              child: _PlayKey(player: player, size: 42),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onMine,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        '我的',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          letterSpacing: 0.4,
                        ),
                      ),
                      SizedBox(width: 7),
                      Icon(Icons.person_rounded, size: 19, color: Cs.onVariant),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
