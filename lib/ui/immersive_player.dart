import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../player/music_player.dart';
import 'adaptive.dart';
import 'cover_color.dart';
import 'lyrics_view.dart';
import 'sheets.dart';
import 'star_skin.dart';
import 'theme.dart';
import 'title_copy.dart';

/// 三种模式（推荐 / 纯净 / 驾驶）共用的全屏沉浸播放皮肤。
///
/// 版式参考汽水音乐：
/// - 竖屏：上半屏整幅封面（一路铺到状态栏后面，状态栏图标直接压在图上），
///   下半屏是封面取色的纯色区：歌名 + 星标 + 三点、细进度条、时间 / 音质 /
///   总时长、上一首 / 播放 / 下一首、底部歌词 / 投屏 / 播放列表三个图标。
/// - 横屏：左封面（铺满到状态栏与屏幕左缘）、右取色信息区，信息与控制竖排。
/// - 驾驶模式由 DrivePage 单独实现（车机 CarPlay 皮肤），这里只保留兼容分支。
class ImmersivePlayer extends StatefulWidget {
  final Track track;
  final MusicPlayer player;
  final bool liked;

  /// recommend / immersive / drive
  final String mode;

  final VoidCallback onLike;
  final VoidCallback onMore;
  final VoidCallback onQuality;
  final VoidCallback onLyrics;

  /// 全屏沉浸式歌词页（推荐横屏底部第一个按钮走这里）；
  /// 为空时退回 [onLyrics] 的底部歌词面板。
  final VoidCallback? onFullLyrics;
  final VoidCallback onQueue;
  final VoidCallback onCast;
  final VoidCallback onMenu;
  final VoidCallback onExit;
  final VoidCallback? onSearch;

  /// 连点歌名五下解锁「下载歌曲」入口
  final VoidCallback? onUnlockDownload;

  /// 车机版式（由 FeedScreen 按偏好+尺寸计算）；为空则用 Adapt 全局覆盖。
  final bool? carMode;

  const ImmersivePlayer({
    super.key,
    required this.track,
    required this.player,
    required this.liked,
    required this.mode,
    required this.onLike,
    required this.onMore,
    required this.onQuality,
    required this.onLyrics,
    this.onFullLyrics,
    required this.onQueue,
    required this.onCast,
    required this.onMenu,
    required this.onExit,
    this.onSearch,
    this.onUnlockDownload,
    this.carMode,
  });

  @override
  State<ImmersivePlayer> createState() => _ImmersivePlayerState();
}

class _ImmersivePlayerState extends State<ImmersivePlayer> {
  Color _accent = const Color(0xFF143024);

  // 歌名连点五下解锁下载：1.2 秒内连续点才算，中间停顿就重新计数
  int _titleTaps = 0;
  DateTime? _lastTitleTap;

  void _onTitleTap() {
    final now = DateTime.now();
    if (_lastTitleTap != null &&
        now.difference(_lastTitleTap!) > const Duration(milliseconds: 1200)) {
      _titleTaps = 0;
    }
    _lastTitleTap = now;
    _titleTaps++;
    if (_titleTaps >= 5) {
      _titleTaps = 0;
      HapticFeedback.heavyImpact();
      widget.onUnlockDownload?.call();
    }
  }
  String _src = '';

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant ImmersivePlayer old) {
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

  /// 下半屏 / 右侧色块：封面主色压暗成深色底（图里的墨绿效果）
  Color get _panel => Color.lerp(_accent, const Color(0xFF0A0F0C), 0.52)!;

  Color get _panelSoft => Color.lerp(_accent, const Color(0xFF0A0F0C), 0.38)!;

  /// 横屏（第一版）用的三层底色：比竖屏更暗，模糊封面只淡淡透一层
  Color get _panelTop => Color.lerp(_accent, const Color(0xFF0B0B0D), 0.46)!;
  Color get _panelMid => Color.lerp(_accent, const Color(0xFF0B0B0D), 0.58)!;
  Color get _panelBottom => Color.lerp(_accent, const Color(0xFF0B0B0D), 0.74)!;

  @override
  Widget build(BuildContext context) {
    // 纯净模式直接用栖音「星澜」皮肤（竖屏星澜 / 横屏左封面右信息）
    if (widget.mode == 'immersive') {
      return StarSkin(
        track: widget.track,
        player: widget.player,
        liked: widget.liked,
        onLike: widget.onLike,
        onMore: widget.onMore,
        onQuality: widget.onQuality,
        onLyrics: widget.onLyrics,
        onMenu: widget.onMenu,
        onExit: widget.onExit,
        onQueue: widget.onQueue,
        onSecretTap: _onTitleTap,
        onSearch: widget.onSearch,
        carMode: widget.carMode,
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      // 用实际约束判断横竖屏（比 MediaQuery 更可靠：分屏 / 折叠屏也不会错判）
      child: LayoutBuilder(
        builder: (context, cons) {
          final size = Size(cons.maxWidth, cons.maxHeight);
          final landscape = cons.maxWidth > cons.maxHeight * 1.05;
          return ColoredBox(
            color: _panel,
            child: landscape
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      _LBackdrop(
                        cover: widget.track.cover,
                        top: _panelTop,
                        mid: _panelMid,
                        bottom: _panelBottom,
                      ),
                      // 内容层限宽 + 字号随屏幕形态放大（手机 / 平板 / 车机 / TV）
                      AdaptiveStage(size: size, carMode: widget.carMode, child: _landscape(size)),
                    ],
                  )
                : AdaptiveStage(
                    size: size,
                    carMode: widget.carMode,
                    maxWidth: Adapt.of(size, carMode: widget.carMode).columnMax,
                    child: _portrait(size),
                  ),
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
        // 封面：从 y=0 开始，状态栏图标直接压在图上（沉浸）
        Expanded(
          flex: 54,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _Cover(
                url: widget.track.cover,
                fallback: _panelSoft,
                onTap: widget.onLyrics,
              ),
              // 与下方纯色区无缝衔接
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  height: 110,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [_panel.withValues(alpha: 0), _panel],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 4,
                top: topInset + 2,
                child: _TopAction(
                  icon: Icons.menu_rounded,
                  onTap: widget.onMenu,
                  visible: widget.mode != 'immersive',
                ),
              ),
              Positioned(
                right: 12,
                top: topInset + 4,
                child: _ExitPill(
                  onTap: widget.onExit,
                  visible: widget.mode == 'immersive',
                ),
              ),
            ],
          ),
        ),
        // 信息区：纯色，与封面同色系
        Expanded(
          flex: 46,
          child: ColoredBox(
            color: _panel,
            child: _InfoPanel(
              track: widget.track,
              player: widget.player,
              liked: widget.liked,
              panel: _panel,
              bottomInset: bottomInset,
              big: false,
              showQueueRow: widget.mode != 'drive',
              showLike: widget.mode == 'recommend',
              onLike: widget.onLike,
              onMore: widget.onMore,
              onQuality: widget.onQuality,
              onLyrics: widget.onLyrics,
              onQueue: widget.onQueue,
              onCast: widget.onCast,
              onSecretTap: _onTitleTap,
            ),
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ 横屏

  Widget _landscape(Size outer) {
    return LayoutBuilder(builder: (context, cons) {
      final size = Size(cons.maxWidth, cons.maxHeight);
      final a = Adapt.of(outer, carMode: widget.carMode);
      final form = a.form;
      final compact = size.height < 560 || form == FormFactor.car;
      final topInset = MediaQuery.of(context).padding.top;
      // 推荐横屏：左侧大封面约占 40%，右侧放信息 / 进度 / 控制。
      final coverRatio = switch (form) {
        FormFactor.tv => 0.42,
        FormFactor.tablet => 0.42,
        FormFactor.car => a.carMode ? 0.40 : 0.38,
        FormFactor.phone => 0.40,
      };
      final leftW = math.min(
        size.width * coverRatio,
        (size.height - 48).clamp(180.0, 680.0),
      );
      final p = widget.player;

      return Padding(
        padding: EdgeInsets.fromLTRB(
          form == FormFactor.tv ? 34 : 20,
          // 全屏沉浸式：背景铺满到状态栏后，内容从状态栏安全区下方开始，
          // 让时间/信号/电量不遮挡播放页（封面、歌名、星标、菜单）。
          topInset + (form == FormFactor.car ? 2 : 6),
          form == FormFactor.tv ? 40 : 24,
          form == FormFactor.car ? 4 : 10,
        ),
        child: Stack(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 左列：只留方形大封面（带柔和投影）
                SizedBox(
                  width: leftW,
                  child: LayoutBuilder(builder: (context, cons) {
                    final side = math.min(leftW, cons.maxHeight).clamp(160.0, 680.0);
                    return Center(
                      child: SizedBox(
                        width: side,
                        height: side,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.38),
                                blurRadius: 30,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: _Cover(
                              url: widget.track.cover,
                              fallback: _panelSoft,
                              onTap: widget.onLyrics,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
                const SizedBox(width: 24),
                // 右列：歌名/歌手 → 进度+音质 → 三键控制 → 底部三图标
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    GestureDetector(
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
                                          color: Colors.white,
                                          fontSize: compact ? 20 : 25,
                                          height: 1.2,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.3,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => showArtistSheet(
                                          context, p, widget.track.artist),
                                      child: Text(
                                        widget.track.artist.isEmpty
                                            ? '未知艺术家'
                                            : widget.track.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: compact ? 13 : 15,
                                          color: Colors.white.withValues(alpha: 0.66),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (widget.mode == 'recommend') ...[
                                const SizedBox(width: 8),
                                _BareIcon(
                                  icon: widget.liked
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  size: 24,
                                  active: widget.liked,
                                  onTap: widget.onLike,
                                ),
                              ],
                              const SizedBox(width: 8),
                              _BareIcon(
                                icon: Icons.more_vert_rounded,
                                size: 26,
                                onTap: widget.onMore,
                              ),
                            ],
                          ),
                          // 推荐横屏：歌名/歌手下方按截图显示大字歌词，
                          // 当前句深白高亮、下一句灰色，点一下进歌词页。
                          if (!compact)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: NowLyrics(
                                player: p,
                                track: widget.track,
                                big: true,
                                // 横屏 / 车机：歌词往右中放一点，不贴最左。
                                shiftRight: true,
                                onTap: widget.onLyrics,
                              ),
                            ),
                          SizedBox(height: compact ? 14 : 8),
                          AnimatedBuilder(
                            animation: p,
                            builder: (_, __) => Column(
                              children: [
                                SizedBox(
                                  height: a.progressHeight,
                                  child: _SlimProgress(player: p),
                                ),
                                Row(
                                  children: [
                                    Text(fmtDuration(p.position), style: _timeStyle),
                                    Expanded(
                                      child: Center(
                                        child: GestureDetector(
                                          onTap: widget.onQuality,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(alpha: 0.10),
                                              borderRadius: BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              Quality.labelOf(p.displayQuality),
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w500,
                                                color: Colors.white.withValues(alpha: 0.78),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Text('-${fmtDuration(p.duration - p.position)}',
                                        style: _timeStyle),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: compact ? 14 : 22),
                          _LControls(
                            player: p,
                            onQueue: widget.onQueue,
                            threeKeys: true,
                          ),
                          SizedBox(height: compact ? 14 : 24),
                          _BottomActions3(
                            onLyrics:
                                widget.onFullLyrics ?? widget.onLyrics,
                            onSound: widget.onQuality,
                            onQueue: widget.onQueue,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            // 右上：退出（纯净模式）/ 切模式菜单
            // 推荐/纯净横屏：移除右上角三条杠菜单，只保留沉浸式退出胶囊。
            Positioned(
              right: 0,
              top: 0,
              child: _ExitPill(
                onTap: widget.onExit,
                visible: widget.mode == 'immersive',
              ),
            ),
          ],
        ),
      );
    });
  }
}

// ------------------------------------------------------------------ 组件

class _Cover extends StatelessWidget {
  final String url;
  final Color fallback;
  final VoidCallback onTap;

  const _Cover({required this.url, required this.fallback, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: url.isEmpty
          ? ColoredBox(color: fallback)
          : Image.network(
              url,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              width: double.infinity,
              height: double.infinity,
              cacheWidth: 1100,
              errorBuilder: (_, _, _) => ColoredBox(color: fallback),
            ),
    );
  }
}

/// 左上角切换模式按钮（浮在封面之上，白色图标 + 淡阴影）
class _TopAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool visible;

  const _TopAction({
    required this.icon,
    required this.onTap,
    this.visible = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.18),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 22, color: Colors.white),
      ),
    );
  }
}

/// 纯净模式退出胶囊
class _ExitPill extends StatelessWidget {
  final VoidCallback onTap;
  final bool visible;

  const _ExitPill({required this.onTap, this.visible = true});

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.30),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.26)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.close_rounded, size: 16, color: Color(0xF2FFFFFF)),
            SizedBox(width: 5),
            Text(
              '退出纯净',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xF2FFFFFF),
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 信息区：歌名 / 歌手 + 星标 / 三点 + 进度 + 时间 · 音质 · 总时长 + 传输键 + 功能行
class _InfoPanel extends StatefulWidget {
  final Track track;
  final MusicPlayer player;
  final bool liked;
  final Color panel;
  final double bottomInset;
  final bool big;
  final bool horizontal;
  final bool showQueueRow;
  /// 歌名右侧是否显示收藏（爱心）按钮：推荐模式需要，纯净/驾驶另有皮肤。
  final bool showLike;
  final VoidCallback onLike;
  final VoidCallback onMore;
  final VoidCallback onQuality;
  final VoidCallback onLyrics;
  final VoidCallback onQueue;
  final VoidCallback onCast;
  final VoidCallback? onSecretTap;

  const _InfoPanel({
    required this.track,
    required this.player,
    required this.liked,
    required this.panel,
    required this.bottomInset,
    required this.onLike,
    required this.onMore,
    required this.onQuality,
    required this.onLyrics,
    required this.onQueue,
    required this.onCast,
    this.onSecretTap,
    this.big = false,
    this.horizontal = false,
    this.showQueueRow = true,
    this.showLike = false,
  });

  @override
  State<_InfoPanel> createState() => _InfoPanelState();
}

class _InfoPanelState extends State<_InfoPanel> {
  double? _drag;

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(100);
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    // 进度条与秒数必须跟着播放位置实时刷新：之前这里只在切歌 / 暂停时重建，
    // 播放中时间一直是静止的旧值。
    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) => _panel(context),
    );
  }

  Widget _panel(BuildContext context) {
    final p = widget.player;
    final total = p.duration.inMilliseconds > 0
        ? p.duration.inMilliseconds
        : widget.track.duration;
    final maxSec = total <= 0 ? 1.0 : total / 1000.0;
    final sec =
        (_drag ?? p.position.inMilliseconds / 1000.0).clamp(0.0, maxSec).toDouble();
    final remain = Duration(milliseconds: (total - sec * 1000).round());

    final horizontal = widget.horizontal;
    final leftPad = horizontal ? 26.0 : 24.0;
    final rightPad = horizontal ? 22.0 : 18.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        leftPad,
        horizontal ? 12 : 8,
        rightPad,
        (horizontal ? 12 : 10) + widget.bottomInset,
      ),
      child: LayoutBuilder(builder: (context, cons) {
        final titleSize = widget.big
            ? (horizontal ? 30.0 : 26.0)
            : (horizontal ? 24.0 : 26.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                            fontSize: titleSize,
                            height: 1.16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => showArtistSheet(
                            context, widget.player, widget.track.artist),
                        child: Text(
                          widget.track.artist.isEmpty
                              ? '未知歌手'
                              : widget.track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            height: 1.2,
                            color: Color(0xBFFFFFFF),
                            decoration: TextDecoration.underline,
                            decorationStyle: TextDecorationStyle.dotted,
                            decorationColor: Color(0x4DFFFFFF),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.showLike) ...[
                  const SizedBox(width: 10),
                  _RoundAction(
                    icon: widget.liked
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    size: widget.big ? 46 : 42,
                    active: widget.liked,
                    onTap: widget.onLike,
                  ),
                ],
                const SizedBox(width: 10),
                _RoundAction(
                  icon: Icons.more_horiz_rounded,
                  size: widget.big ? 46 : 42,
                  onTap: widget.onMore,
                ),
              ],
            ),
            const Spacer(flex: 2),
            // 进度：细轨 + 圆点，拖动时只更新本地区间
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.6,
                activeTrackColor: Colors.white,
                inactiveTrackColor: const Color(0x3DFFFFFF),
                thumbColor: Colors.white,
                overlayColor: Colors.transparent,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                overlayShape: SliderComponentShape.noOverlay,
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                min: 0,
                max: maxSec,
                value: sec,
                onChanged: (v) => setState(() => _drag = v),
                onChangeEnd: (v) {
                  p.seek(Duration(milliseconds: (v * 1000).round()));
                  setState(() => _drag = null);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                children: [
                  Text(_fmt(Duration(seconds: sec.round())),
                      style: _timeStyle),
                  const Spacer(),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onQuality,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      child: Text(
                        Quality.labelOf(p.displayQuality),
                        style: _timeStyle.copyWith(
                            color: const Color(0xD9FFFFFF)),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text('-${_fmt(remain)}', style: _timeStyle),
                ],
              ),
            ),
            const Spacer(flex: 2),
            // 传输键：纯白图标，无背景（图里的样式）
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _Transport(
                  icon: Icons.skip_previous_rounded,
                  size: widget.big ? 42 : 38,
                  onTap: p.prev,
                ),
                SizedBox(width: widget.big ? 54 : 44),
                GestureDetector(
                  onTap: p.toggle,
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox(
                    width: widget.big ? 78 : 68,
                    height: widget.big ? 78 : 68,
                    child: Icon(
                      p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: widget.big ? 66 : 58,
                      color: Colors.white,
                    ),
                  ),
                ),
                SizedBox(width: widget.big ? 54 : 44),
                _Transport(
                  icon: Icons.skip_next_rounded,
                  size: widget.big ? 42 : 38,
                  onTap: p.next,
                ),
              ],
            ),
            if (widget.showQueueRow) ...[
              const Spacer(flex: 1),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _FootAction(
                    icon: Icons.lyrics_outlined,
                    onTap: widget.onLyrics,
                  ),
                  _FootAction(
                    icon: Icons.airplay_rounded,
                    badge: true,
                    onTap: widget.onCast,
                  ),
                  _FootAction(
                    icon: Icons.queue_music_rounded,
                    onTap: widget.onQueue,
                  ),
                ],
              ),
              const SizedBox(height: 2),
            ],
          ],
        );
      }),
    );
  }
}

const _timeStyle = TextStyle(
  fontSize: 12,
  height: 1.1,
  fontWeight: FontWeight.w500,
  color: Color(0x99FFFFFF),
  letterSpacing: 0.1,
);

class _RoundAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final double size;

  const _RoundAction({
    required this.icon,
    required this.onTap,
    this.active = false,
    this.size = 42,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: active ? 0.20 : 0.12),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Icon(
          icon,
          size: size * 0.5,
          color: active ? const Color(0xFFFFD54A) : Colors.white,
        ),
      ),
    );
  }
}

/// 歌名右侧的「歌曲封面」缩略图（替代原收藏星标按钮）。
/// 点一下进歌词大图页；玻璃圆角边框，CyShine 风格。
class _NameCover extends StatelessWidget {
  const _NameCover({
    required this.url,
    required this.onTap,
    this.size = 44,
  });
  final String url;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: url.isEmpty
              ? Icon(Icons.music_note_rounded,
                  color: Colors.white70, size: size * 0.5)
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  cacheWidth: 180,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.music_note_rounded,
                    color: Colors.white70,
                    size: size * 0.5,
                  ),
                ),
        ),
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  const _Transport({
    required this.icon,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: size + 22,
        height: size + 22,
        child: Icon(icon, size: size, color: Colors.white),
      ),
    );
  }
}

class _FootAction extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool badge;

  const _FootAction({
    required this.icon,
    required this.onTap,
    this.badge = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 64,
        height: 42,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, size: 23, color: const Color(0xF2FFFFFF)),
            if (badge)
              Positioned(
                right: 14,
                bottom: 8,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: Color(0xFFFF5A5F),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}


/// 横屏底：取色渐变 + 一层很淡的模糊封面（第一版背景）
class _LBackdrop extends StatelessWidget {
  final String cover;
  final Color top, mid, bottom;
  const _LBackdrop({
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
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [top, mid, bottom],
            ),
          ),
        ),
        if (cover.isNotEmpty)
          Opacity(
            opacity: 0.16,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 60, sigmaY: 60),
              child: Image.network(
                cover,
                fit: BoxFit.cover,
                cacheWidth: 240,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
      ],
    );
  }
}

/// 横屏控制键：默认 5 键（随机/上一首/播放/下一首/循环）；
/// threeKeys=true 时只留 上一首/播放/下一首（推荐横屏用）。
class _LControls extends StatelessWidget {
  final MusicPlayer player;
  final VoidCallback onQueue;
  final bool threeKeys;
  const _LControls({
    required this.player,
    required this.onQueue,
    this.threeKeys = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = player;
    final s = Adapt.carOverride ? 1.35 : 1.0;
    final keyBox = (48 * s).round().toDouble();
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (!threeKeys)
          _BareIcon(
              icon: modeIcon(p.playMode),
              size: 19,
              active: p.playMode != PlayMode.order,
              onTap: () {
                HapticFeedback.selectionClick();
                p.cyclePlayMode();
              }),
        _BareIcon(
            icon: Icons.skip_previous_rounded, size: 34, onTap: p.prev),
        GestureDetector(
          onTap: p.toggle,
          child: Container(
            width: keyBox,
            height: keyBox,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.94),
              shape: BoxShape.circle,
            ),
            child: Icon(
              p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 28 * s,
              color: const Color(0xFF141416),
            ),
          ),
        ),
        _BareIcon(icon: Icons.skip_next_rounded, size: 34, onTap: p.next),
        if (!threeKeys)
          _BareIcon(
              icon: Icons.queue_music_rounded,
              size: 19,
              onTap: onQueue),
      ],
    );
  }
}

/// 推荐横屏底部三图标：歌词页 / 音效 / 播放列表
class _BottomActions3 extends StatelessWidget {
  final VoidCallback onLyrics;
  final VoidCallback onSound;
  final VoidCallback onQueue;
  const _BottomActions3({
    required this.onLyrics,
    required this.onSound,
    required this.onQueue,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.50);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _BareIcon(
            icon: Icons.lyrics_outlined,
            size: 22,
            onTap: onLyrics,
            active: false,
            color: muted),
        _BareIcon(
            icon: Icons.graphic_eq_rounded,
            size: 22,
            onTap: onSound,
            active: false,
            color: muted),
        _BareIcon(
            icon: Icons.queue_music_rounded,
            size: 22,
            onTap: onQueue,
            active: false,
            color: muted),
      ],
    );
  }
}

/// 横屏音量条：喇叭图标 + 细滑杆，随手指实时改播放器音量
class _VolumeBar extends StatelessWidget {
  final MusicPlayer player;
  const _VolumeBar({required this.player});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: player,
      builder: (context, _) {
        final v = player.volume.clamp(0.0, 1.0);
        return Row(
          children: [
            Icon(Icons.volume_mute_rounded,
                size: 15, color: Colors.white.withValues(alpha: 0.45)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.4,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: Colors.white.withValues(alpha: 0.72),
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
                  thumbColor: Colors.white,
                  overlayColor: Colors.white.withValues(alpha: 0.10),
                ),
                child: Slider(
                  value: v,
                  onChanged: (x) => player.setUserVolume(x),
                ),
              ),
            ),
            Icon(Icons.volume_up_rounded,
                size: 15, color: Colors.white.withValues(alpha: 0.45)),
          ],
        );
      },
    );
  }
}

/// 无底色图标键
class _BareIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;
  final bool active;
  final Color? color;
  const _BareIcon({
    required this.icon,
    required this.onTap,
    this.size = 22,
    this.active = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final s = Adapt.carOverride ? 1.35 : 1.0;
    final pad = 7.0 * s;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Icon(
          icon,
          size: size * s,
          color: color ?? (active ? const Color(0xFF3CE59B) : Colors.white),
        ),
      ),
    );
  }
}

/// 细进度条：拖动跳转（只重绘自己）
class _SlimProgress extends StatefulWidget {
  final MusicPlayer player;
  const _SlimProgress({required this.player});

  @override
  State<_SlimProgress> createState() => _SlimProgressState();
}

class _SlimProgressState extends State<_SlimProgress> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final total = widget.player.duration.inMilliseconds;
    final cur = widget.player.position.inMilliseconds;
    final ratio = total <= 0 ? 0.0 : (cur / total).clamp(0.0, 1.0);
    final shown = _drag ?? ratio;

    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      void update(double dx) =>
          setState(() => _drag = (dx / w).clamp(0.0, 1.0));
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => update(d.localPosition.dx),
        onHorizontalDragUpdate: (d) => update(d.localPosition.dx),
        onHorizontalDragEnd: (_) {
          if (_drag != null) {
            widget.player.seekToRatio(_drag!);
            Future.delayed(const Duration(milliseconds: 400), () {
              if (mounted) setState(() => _drag = null);
            });
          }
        },
        onTapDown: (d) =>
            widget.player.seekToRatio((d.localPosition.dx / w).clamp(0, 1)),
        child: SizedBox(
          height: Adapt.carOverride ? 34 : 18,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 2.5,
                width: w,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Container(
                height: 2.5,
                width: w * shown,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Positioned(
                left: (w * shown - 4).clamp(0.0, w - 8),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                      color: Colors.white, shape: BoxShape.circle),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
