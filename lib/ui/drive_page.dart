import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'cover_color.dart';
import 'sheets.dart';
import 'title_copy.dart';
import 'theme.dart';

/// 驾驶模式：车机 CarPlay 版播放页（原版皮肤，保持不动）。
///
/// 左侧：歌名 / 歌手 / 专辑 + 上一首·播放·下一首；右侧：大尺寸圆角封面。
/// 底部一行：细进度条 + 时间，再一行循环 / 随机 / 收藏 / 音质 / 列表。
/// 背景是整幅封面 + 取色压暗，从状态栏一路铺到底（全屏沉浸）。
class DrivePage extends StatefulWidget {
  final Track track;
  final MusicPlayer player;
  final VoidCallback onMenu;
  final VoidCallback onLike;
  final bool liked;
  final VoidCallback onQuality;
  final VoidCallback? onQueue;

  /// 车机版式（驾驶模式天然车机；保留字段以便统一传参）
  final bool? carMode;

  const DrivePage({
    super.key,
    required this.track,
    required this.player,
    required this.onMenu,
    required this.onLike,
    required this.liked,
    required this.onQuality,
    this.onQueue,
    this.carMode,
  });

  @override
  State<DrivePage> createState() => _DrivePageState();
}

class _DrivePageState extends State<DrivePage> {
  Color _accent = const Color(0xFF4E7D63);
  String _src = '';

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant DrivePage old) {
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

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height * 1.05;
    // 平板 / 车机等大屏等比放大：小屏（height<=700 的车机）保持 1.0，原版式不变
    final scale = wide
        ? (size.height / 700).clamp(1.0, 1.55)
        : (size.shortestSide / 420).clamp(1.0, 1.55);
    final deep = Color.lerp(_accent, Colors.black, 0.58)!;

    final titleSize = wide
        ? (size.height * 0.062).clamp(26.0, 58.0)
        : 28.0 * scale;
    final subSize = wide
        ? (size.height * 0.028).clamp(14.0, 24.0)
        : 17.0 * scale;
    final coverSize = wide
        ? (size.height * 0.50).clamp(160.0, 520.0)
        : (size.shortestSide * 0.60).clamp(160.0, 520.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 驾驶模式全屏淡色：整屏都是封面取色淡化后的柔和底色，
          // 不再出现「左边有取色、右边压成深色」的割裂感（用户要求）。
          const ColoredBox(color: Color(0xFF0B0F0D)),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(_accent, Colors.white, 0.16)!,
                    Color.lerp(_accent, const Color(0xFF0B0F0D), 0.12)!,
                    Color.lerp(_accent, const Color(0xFF0B0F0D), 0.26)!,
                  ],
                  stops: const [0, 0.55, 1],
                ),
              ),
            ),
          ),
          // 极淡的一层柔和暗角保证白字可读，但不再把右半屏压成深色。
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.5, 0.35),
                  radius: 1.3,
                  colors: [
                    deep.withValues(alpha: 0.0),
                    deep.withValues(alpha: 0.10),
                    const Color(0x1A080B0A),
                  ],
                  stops: const [0, 0.6, 1],
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              // 顶部不再让出状态栏高度：封面/背景直接铺到屏幕顶端
              padding: EdgeInsets.fromLTRB(
                wide ? 40 * scale : 22,
                wide ? 6 : 4,
                wide ? 40 * scale : 22,
                wide ? 20 : 16,
              ),
              child: Center(
                child: ConstrainedBox(
                  // 超宽大屏（平板横屏 / 大车机）限宽居中，避免元素被拉得过散
                  constraints: const BoxConstraints(maxWidth: 1600),
                  child: wide
                      ? _wide(size, titleSize, subSize, coverSize, scale)
                      : _tall(size, coverSize, scale),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _wide(
    Size size,
    double titleSize,
    double subSize,
    double coverSize,
    double scale,
  ) {
    return LayoutBuilder(
      builder: (context, c) {
        // 车机版式：右侧只留一枚小封面（约 24%），把宽度让给歌名与控制键
        final cs = math.min(coverSize, c.maxWidth * 0.24);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: _info(titleSize, subSize, scale)),
            SizedBox(width: 20 * scale),
            SizedBox(width: cs, height: cs, child: _cover()),
          ],
        );
      },
    );
  }

  Widget _tall(Size size, double coverSize, double scale) {
    return Column(
      children: [
        // 封面吃满剩余高度，按 1:1 收缩，绝不把信息区顶出屏幕
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: coverSize,
                maxHeight: coverSize,
              ),
              child: AspectRatio(aspectRatio: 1, child: _cover()),
            ),
          ),
        ),
        const SizedBox(height: 8),
        _info(28 * scale, 17 * scale, scale),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _cover() {
    final t = widget.track;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 42,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: t.cover.isEmpty
          ? ColoredBox(color: const Color(0xFF2A3A32))
          : Image.network(
              t.cover,
              fit: BoxFit.cover,
              cacheWidth: 900,
              errorBuilder: (_, _, _) =>
                  ColoredBox(color: const Color(0xFF2A3A32)),
            ),
    );
  }

  Widget _info(double titleSize, double subSize, double scale) {
    final p = widget.player;
    final t = widget.track;
    return AnimatedBuilder(
      animation: p,
      builder: (context, _) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 车机版式顶部：返回箭头 + 模式名
            GestureDetector(
              onTap: widget.onMenu,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: EdgeInsets.only(bottom: 10 * scale),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.chevron_left_rounded,
                      size: 26 * scale,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '车机模式',
                      style: TextStyle(
                        fontSize: 17 * scale,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () => copyTrackName(context, t.name, artist: t.artist),
              child: Text(
              t.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: titleSize,
                height: 1.16,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
            ),
            const SizedBox(height: 8),
            // 车机版式：歌名下方不再单列歌手 / 专辑，改成「歌手 · 当前歌词」
            // 一条横向滚动的歌词行（长句自动向左滚动，不再竖排换行）。
            _DriveLyric(
              player: p,
              track: t,
              // 歌词字号比原来的专辑信息稍大一档，字重与歌名拉齐
              fontSize: subSize * 1.12,
              scale: scale,
              accent: _accent,
            ),
            const SizedBox(height: 14),
            // 传输键
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  _BigBtn(
                    icon: Icons.skip_previous_rounded,
                    onTap: p.prev,
                    scale: scale,
                  ),
                  SizedBox(width: 18 * scale),
                  GestureDetector(
                    onTap: p.toggle,
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(
                      width: 78 * scale,
                      height: 78 * scale,
                      child: Icon(
                        p.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 66 * scale,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  SizedBox(width: 18 * scale),
                  _BigBtn(
                    icon: Icons.skip_next_rounded,
                    onTap: p.next,
                    scale: scale,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _Progress(player: p, track: t, scale: scale),
            const SizedBox(height: 14),
            // 功能行
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  _MiniBtn(
                    icon: modeIcon(p.playMode),
                    active: p.playMode != PlayMode.order,
                    onTap: p.cyclePlayMode,
                    scale: scale,
                  ),
                  SizedBox(width: 16 * scale),
                  _MiniBtn(
                    icon: widget.liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    active: widget.liked,
                    onTap: widget.onLike,
                    scale: scale,
                  ),
                  SizedBox(width: 22 * scale),
                  GestureDetector(
                    onTap: widget.onQuality,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12 * scale,
                        vertical: 7 * scale,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      child: Text(
                        Quality.labelOf(p.displayQuality),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12.5 * scale,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 14 * scale),
                  _MiniBtn(
                    icon: Icons.queue_music_rounded,
                    onTap: widget.onQueue ?? () {},
                    scale: scale,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Progress extends StatefulWidget {
  final MusicPlayer player;
  final Track track;
  final double scale;
  const _Progress({required this.player, required this.track, this.scale = 1});

  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  double? _drag;

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(100);
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final total = p.duration.inMilliseconds > 0
        ? p.duration.inMilliseconds
        : widget.track.duration;
    final maxSec = total <= 0 ? 1.0 : total / 1000.0;
    final sec = (_drag ?? p.position.inMilliseconds / 1000.0)
        .clamp(0.0, maxSec)
        .toDouble();

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.6,
            activeTrackColor: Colors.white,
            inactiveTrackColor: const Color(0x40FFFFFF),
            thumbColor: Colors.white,
            overlayColor: Colors.transparent,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            overlayShape: SliderComponentShape.noOverlay,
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
              Text(
                _fmt(Duration(seconds: sec.round())),
                style: _timeStyle(widget.scale),
              ),
              const Spacer(),
              Text(
                '-${_fmt(Duration(milliseconds: (total - sec * 1000).round()))}',
                style: _timeStyle(widget.scale),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

TextStyle _timeStyle(double scale) => TextStyle(
  fontSize: 12 * scale,
  height: 1.1,
  fontWeight: FontWeight.w500,
  color: const Color(0xA6FFFFFF),
  fontFeatures: const [ui.FontFeature.tabularFigures()],
);

class _BigBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double scale;
  const _BigBtn({required this.icon, required this.onTap, this.scale = 1});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 62 * scale,
        height: 62 * scale,
        alignment: Alignment.center,
        child: Icon(icon, size: 44 * scale, color: Colors.white),
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final double scale;
  const _MiniBtn({
    required this.icon,
    required this.onTap,
    this.active = false,
    this.scale = 1,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 38 * scale,
        height: 38 * scale,
        child: Icon(
          icon,
          size: 21 * scale,
          color: active ? const Color(0xFF8FE3BC) : const Color(0xE6FFFFFF),
        ),
      ),
    );
  }
}

/// 车机模式的横排歌词：歌手名 + 当前这一句，单行横向滚动。
class _DriveLyric extends StatefulWidget {
  final MusicPlayer player;
  final Track track;
  final double fontSize;
  final double scale;

  final Color accent;
  const _DriveLyric({
    required this.player,
    required this.track,
    required this.fontSize,
    required this.scale,
    required this.accent,
  });

  @override
  State<_DriveLyric> createState() => _DriveLyricState();
}

class _DriveLyricState extends State<_DriveLyric> {
  final ScrollController _sc = ScrollController();
  Lyrics? _lyrics;
  String _loadedId = '';
  int _index = -1;

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_tick);
    _load();
  }

  @override
  void didUpdateWidget(covariant _DriveLyric old) {
    super.didUpdateWidget(old);
    if (old.track.id != widget.track.id ||
        old.track.source != widget.track.source) {
      _load();
    }
  }

  @override
  void dispose() {
    widget.player.removeListener(_tick);
    _sc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = widget.track.id;
    _loadedId = id;
    setState(() {
      _lyrics = null;
      _index = -1;
    });
    var parsed = const Lyrics([]);
    try {
      final rich = await Api.lyricRich(widget.track);
      parsed = rich.content.trim().isEmpty
          ? Lyrics.parse(await Api.lyricFor(widget.track))
          : Lyrics.parseRich(rich.content, rich.translation);
    } catch (_) {}
    if (!mounted || _loadedId != id) return;
    setState(() => _lyrics = parsed);
    _tick(force: true);
  }

  void _tick({bool force = false}) {
    final l = _lyrics;
    if (l == null || l.isEmpty || !mounted) return;
    final i = l.indexAt(widget.player.position);
    if (i == _index && !force) return;
    setState(() => _index = i);
    // 换句时把这一行横向滚一遍：句子比屏幕宽也能完整看到。
    WidgetsBinding.instance.addPostFrameCallback((_) => _marquee());
  }

  void _marquee() {
    if (!_sc.hasClients) return;
    final max = _sc.position.maxScrollExtent;
    if (max <= 0) return;
    _sc.jumpTo(0);
    final ms = (max * 26).clamp(900, 14000).toInt();
    _sc.animateTo(
      max,
      duration: Duration(milliseconds: ms),
      curve: Curves.linear,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final l = _lyrics;
    final hasLyric = l != null && l.lines.isNotEmpty;
    final text = hasLyric && _index >= 0 && _index < l.lines.length
        ? l.lines[_index].text
        : (hasLyric ? '♪' : (t.album.isNotEmpty ? t.album : ''));
    final artist = t.artist.isEmpty ? '未知歌手' : t.artist;

    return Row(
      children: [
        Flexible(
          flex: 2,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showArtistSheet(context, widget.player, artist),
            child: Text(
              artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xE6FFFFFF),
                fontSize: widget.fontSize,
                height: 1.18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
        ),
        if (text.isNotEmpty) ...[
          Text(
            ' · ',
            style: TextStyle(
              color: const Color(0x88FFFFFF),
              fontSize: widget.fontSize,
              height: 1.18,
              fontWeight: FontWeight.w800,
            ),
          ),
          Flexible(
            flex: 3,
            child: ClipRect(
              child: SingleChildScrollView(
                controller: _sc,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 320),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.06, 0),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: Text(
                    text,
                    key: ValueKey('$text-$_index'),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      // 当前歌词统一纯白粗体大字（其余行保持半透明白）
                      color: const Color(0xFFFFFFFF),
                      fontSize: widget.fontSize * 0.94,
                      // 字体与歌名保持一致（同字重 / 同行高 / 同字距）
                      fontWeight: FontWeight.w800,
                      height: 1.18,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
