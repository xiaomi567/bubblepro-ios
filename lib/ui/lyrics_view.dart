import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/lyric_size.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'cover_color.dart';

/// 歌词字号缩放：统一的全局倍率，作用于所有播放页歌词文字与行高。
/// 用顶层函数而非组件字段，确保 SyncedLyrics / NowLyrics 各处一致。
double _fs(double base) => base * LyricSizeService.instance.scale;

/// 滚动歌词：当前行高亮放大，其余行渐隐；自动跟随播放进度滚动。
/// 汽水源带逐字时间轴时按字点亮（卡拉 OK 效果），有中文翻译时在下方小字显示。
class SyncedLyrics extends StatefulWidget {
  final MusicPlayer player;
  final String trackId;

  /// 曲目本身（有它就按音源取词：汽水 / 万象各走各的）。
  final Track? track;
  final bool compact;

  /// 高亮色：不传就跟着封面自动取色（所有模式的歌词面板都用同一套逻辑）。
  final Color? accent;

  /// 浅色底（旧版全屏歌词页）：文字改深色层次，不再用白色叠白字。
  final bool light;

  /// 电影模式（栖音 AppleMusic / 星澜全屏歌词）：大字号、按距离渐隐、
  /// 上下遮罩淡出，配合深色高斯模糊封面背景。
  final bool big;
  final EdgeInsets padding;

  /// 横屏 / 车机模式：在 padding 基础上额外把歌词往右中挪一点。
  final bool shiftRight;

  const SyncedLyrics({
    super.key,
    required this.player,
    required this.trackId,
    this.track,
    this.compact = false,
    this.accent,
    this.light = false,
    this.big = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
    this.shiftRight = false,
  });

  @override
  State<SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends State<SyncedLyrics> {
  final ScrollController _scroll = ScrollController();
  Lyrics? _lyrics;
  bool _loading = true;
  int _index = -1;
  String _loadedId = '';
  Timer? _wordTimer;
  late Color _accent =
      widget.accent ?? CoverColors.of(widget.track?.cover ?? '');

  // 单句歌词最多拆成两行显示：行高按「两行字号 + 行距」预留，
  // 长句不再被 ellipsis 截掉半句；有翻译时整体再放大 1.5 倍。
  double get _lineH {
    final s = LyricSizeService.instance.scale;
    if (widget.big) {
      return (_bigWide ? 78.0 : 70.0) *
          (_lyrics?.hasTranslation == true ? 1.28 : 1.0) * s;
    }
    return (widget.compact ? 50.0 : 68.0) *
        (_lyrics?.hasTranslation == true ? 1.5 : 1.0) * s;
  }

  bool _bigWide = false;

  @override
  void initState() {
    super.initState();
    _load();
    _syncAccent();
    widget.player.addListener(_tick);
    // 歌词字号档位变化 → 立即重建（所有播放页共用此组件）
    LyricSizeService.instance.notifier.addListener(_onLyricSize);
    // 逐字歌词需要比 500ms 的位置回调更细的节拍
    _wordTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final l = _lyrics;
      if (l == null || !l.hasWords || !mounted) return;
      setState(() {});
    });
  }

  void _onLyricSize() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant SyncedLyrics old) {
    super.didUpdateWidget(old);
    if (old.trackId != widget.trackId) {
      _load();
      _syncAccent();
    }
  }

  /// 高亮色跟着封面走：没显式指定时自动取封面主色，取到后重建。
  void _syncAccent() {
    if (widget.accent != null) {
      _accent = widget.accent!;
      return;
    }
    final url = widget.track?.cover ?? '';
    _accent = CoverColors.of(url);
    CoverColors.ensure(url).then((_) {
      if (!mounted || widget.accent != null) return;
      setState(() => _accent = CoverColors.of(url));
    });
  }

  @override
  void dispose() {
    _wordTimer?.cancel();
    widget.player.removeListener(_tick);
    LyricSizeService.instance.notifier.removeListener(_onLyricSize);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = widget.trackId;
    _loadedId = id;
    setState(() {
      _loading = true;
      _lyrics = null;
      _index = -1;
    });
    Lyrics? parsed;
    // 四个音源都走 lyricRich：逐字时间轴 + 接口给的中文翻译
    if (widget.track != null) {
      try {
        final rich = await Api.lyricRich(widget.track!);
        if (rich.content.trim().isNotEmpty) {
          parsed = Lyrics.parseRich(rich.content, rich.translation);
        }
      } catch (_) {}
    }
    if (parsed == null || parsed.isEmpty) {
      parsed = Lyrics.parse(await Api.lyric(id));
    }
    if (!mounted || _loadedId != id) return;
    setState(() {
      _lyrics = parsed;
      _loading = false;
    });
    _tick(force: true);
    // 刚打开时 ScrollView 可能还没拿到 viewport，下一帧再定位一次当前句
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _jumpToCurrent();
    });
  }

  void _tick({bool force = false}) {
    final l = _lyrics;
    if (l == null || l.isEmpty || !mounted) return;
    final i = l.indexAt(widget.player.position);
    final first = _index < 0;
    if (i == _index && !force) return;
    setState(() => _index = i);
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final target =
        (i.clamp(0, l.lines.length - 1)) * _lineH -
        viewport * 0.42 +
        widget.padding.top;
    final max = _scroll.position.maxScrollExtent;
    final to = target.clamp(0.0, max);
    if (first) {
      // 面板刚打开：直接落到当前播放的那一句，不从第一行滑下来
      _scroll.jumpTo(to);
      return;
    }
    _scroll.animateTo(
      to,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  /// 面板打开后布局稳定时再校正一次位置（首次拿不到 viewport 时兜底）。
  void _jumpToCurrent() {
    final l = _lyrics;
    if (l == null || l.isEmpty || !_scroll.hasClients) return;
    final i = l.indexAt(widget.player.position);
    if (i != _index && mounted) setState(() => _index = i);
    final viewport = _scroll.position.viewportDimension;
    final target = (i.clamp(0, l.lines.length - 1)) * _lineH -
        viewport * 0.42 +
        widget.padding.top;
    final max = _scroll.position.maxScrollExtent;
    _scroll.jumpTo(target.clamp(0.0, max));
  }

  @override
  Widget build(BuildContext context) {
    _bigWide = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height * 1.05;
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: widget.light ? Colors.black38 : Colors.white38,
          ),
        ),
      );
    }
    final l = _lyrics;
    if (l == null || l.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 30,
              color: widget.light
                  ? Colors.black.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.28),
            ),
            const SizedBox(height: 10),
            Text(
              '暂无歌词',
              style: TextStyle(
                fontSize: 13,
                color: widget.light
                    ? Colors.black.withValues(alpha: 0.45)
                    : Colors.white.withValues(alpha: 0.45),
              ),
            ),
          ],
        ),
      );
    }
    if (widget.big) return _bigList(l);
    return ListView.builder(
      controller: _scroll,
      padding: widget.padding,
      itemExtent: _lineH,
      itemCount: l.lines.length,
      itemBuilder: (_, i) {
        final active = i == _index;
        final line = l.lines[i];
        final elapsed = active ? widget.player.position - line.time : null;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.player.seek(line.time),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 220),
                  style: TextStyle(
                    fontSize: _fs(active
                        ? (widget.compact ? 18 : 23)
                        : (widget.compact ? 15 : 17)),
                    height: 1.3,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                    color: active
                        ? (widget.light
                            ? const Color(0xFF14171B)
                            : Colors.white)
                        : (widget.light
                            ? Colors.black.withValues(alpha: 0.28)
                            : Colors.white.withValues(alpha: 0.30)),
                    // 当前播放行加粗 + 轻阴影，任何背景都突出；
                    // 浅色底不加阴影（深字在浅底上已经够清楚，阴影只会发灰）
                    shadows: active && !widget.light
                        ? const [
                            Shadow(
                              color: Color(0x66000000),
                              blurRadius: 10,
                              offset: Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: line.hasWords
                      ? _karaoke(line, elapsed, active)
                      : Text(
                          line.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
                if (line.translation.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      line.translation,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: _fs(widget.compact ? 11 : 12),
                        height: 1.2,
                        color: widget.light
                            ? (active
                                ? Colors.black.withValues(alpha: 0.62)
                                : Colors.black.withValues(alpha: 0.26))
                            : (active
                                ? Colors.white.withValues(alpha: 0.85)
                                : Colors.white.withValues(alpha: 0.24)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 电影模式歌词列表：栖音 AppleMusic / 星澜同款——大字号左对齐，
  /// 当前行纯白加粗，其余按与当前行的距离渐隐，顶部/底部用遮罩淡出。
                  Widget _bigList(Lyrics l) {
    final scale = (_bigWide ? 1.0 : 0.86) * LyricSizeService.instance.scale;
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, 0.14, 0.86, 1.0],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        controller: _scroll,
        physics: const BouncingScrollPhysics(),
        padding: widget.padding,
        itemExtent: _lineH,
        itemCount: l.lines.length,
        itemBuilder: (_, i) {
          final active = i == _index;
          final distance = (i - _index).abs();
          final opacity = active
              ? 1.0
              : (0.52 - distance * 0.09).clamp(0.12, 0.52).toDouble();
          final line = l.lines[i];
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.player.seek(line.time),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: opacity),
                      fontSize: (active ? 34 : 32) * scale,
                      height: 1.16,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      letterSpacing: -0.4,
                    ),
                    child: Text(
                      line.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (line.translation.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        line.translation,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.62 * (active ? 1 : 0.7)),
                          fontSize: 16 * scale,
                          height: 1.25,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 浅色底上用的深色主调：把封面主色压到亮度 0.42，白底上依然清晰。
  static Color _ink(Color c) {
    final h = HSLColor.fromColor(c);
    return HSLColor.fromAHSL(
      1,
      h.hue,
      (h.saturation * 0.95).clamp(0.25, 0.85),
      0.40,
    ).toColor();
  }

  /// 逐字点亮：已唱过的字用主色，当前字最亮，未唱的字保持半透明
  Widget _karaoke(LyricLine line, Duration? elapsed, bool active) {
    final ms = elapsed?.inMilliseconds ?? -1;
    final spans = <TextSpan>[];
    for (final w in line.words) {
      final start = w.time.inMilliseconds;
      final end = start + w.dur.inMilliseconds;
      final passed = active && ms >= start;
      final singing = active && ms >= start && ms < end;
      spans.add(
        TextSpan(
          text: w.text,
          style: TextStyle(
            color: widget.light
                ? (!active
                    ? Colors.black.withValues(alpha: 0.32)
                    : singing
                    ? const Color(0xFF101317)
                    : passed
                    ? _ink(_accent)
                    : Colors.black.withValues(alpha: 0.34))
                : (!active
                    ? Colors.white.withValues(alpha: 0.38)
                    : singing
                    ? Colors.white
                    : passed
                    // 当前歌词统一纯白：已唱过的逐字段也用白色，不再带封面取色
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.42)),
          ),
        ),
      );
    }
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 播放页上方的「当前歌词」：只显示正在唱的那一句，下面跟中文翻译。
/// 取词走和滚动歌词完全相同的链路（汽水/万象优先拿逐字歌词与翻译），
/// 歌词文字也跟随封面取色，保证任何封面下都是同一套配色。
class NowLyrics extends StatefulWidget {
  final MusicPlayer player;
  final Track track;
  final bool compact;

  /// 竖屏 Free 页再小一号：歌词只做点缀，不抢歌名和封面的注意力
  final bool small;

  /// 推荐横屏大字歌词：当前句深白大字高亮 + 下一句灰色大字，按参考图排版。
  final bool big;
  final VoidCallback? onTap;

  /// 横屏 / 车机模式：把大字歌词整体往右、往中间挪一点（不再贴最左）。
  /// 只有横屏播放页传 true，竖屏全屏歌词页不传，保持原样。
  final bool shiftRight;

  const NowLyrics({
    super.key,
    required this.player,
    required this.track,
    this.compact = false,
    this.small = false,
    this.big = false,
    this.onTap,
    this.shiftRight = false,
  });

  @override
  State<NowLyrics> createState() => _NowLyricsState();
}

class _NowLyricsState extends State<NowLyrics> {
  Lyrics? _lyrics;
  int _index = -1;
  String _loadedId = '';

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_tick);
    LyricSizeService.instance.notifier.addListener(_onLyricSize);
    _load();
  }

  void _onLyricSize() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant NowLyrics old) {
    super.didUpdateWidget(old);
    if (old.track.id != widget.track.id) _load();
  }

  @override
  void dispose() {
    widget.player.removeListener(_tick);
    LyricSizeService.instance.notifier.removeListener(_onLyricSize);
    super.dispose();
  }

  Future<void> _load() async {
    final id = widget.track.id;
    _loadedId = id;
    if (mounted) {
      setState(() {
        _lyrics = null;
        _index = -1;
      });
    }
    Lyrics? parsed;
    try {
      final rich = await Api.lyricRich(widget.track);
      if (rich.content.trim().isNotEmpty) {
        parsed = Lyrics.parseRich(rich.content, rich.translation);
      }
    } catch (_) {}
    if (parsed == null || parsed.isEmpty) {
      parsed = Lyrics.parse(await Api.lyricFor(widget.track));
    }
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
  }


  /// Free 竖屏的五行动态歌词：上两句压暗、当前句最亮（带翻译）、下两句预告。
  Widget _fiveLines(BuildContext context, Lyrics? l, LyricLine? line) {
    if (line == null || line.text.trim().isEmpty) {
      return const SizedBox(height: 0, width: double.infinity);
    }
    final index = _index;
    LyricLine? at(int i) =>
        (l != null && i >= 0 && i < l.lines.length) ? l.lines[i] : null;
    final prev2 = at(index - 2);
    final prev = at(index - 1);
    final next = at(index + 1);
    final next2 = at(index + 2);
    final trans = line.translation.trim();

    const dim = Color(0x59FFFFFF);
    Widget side(String text) => Text(
          text.isEmpty ? ' ' : text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: _fs(13),
            height: 1.32,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.1,
            color: dim,
            shadows: const [
              Shadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 1)),
            ],
          ),
        );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox(
        height: trans.isEmpty ? 128 : 146,
        width: double.infinity,
        child: Align(
          alignment: Alignment.centerLeft,
          child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          layoutBuilder: (cur, olds) => Stack(
            alignment: Alignment.centerLeft,
            children: [...olds, if (cur != null) cur],
          ),
          child: Column(
            key: ValueKey<int>(line.time.inMilliseconds),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              side((prev2?.text ?? '').trim()),
              const SizedBox(height: 1),
              side((prev?.text ?? '').trim()),
              const SizedBox(height: 2),
              Text(
                line.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: _fs(16),
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                  color: const Color(0xF2FFFFFF),
                  shadows: const [
                    Shadow(
                        color: Color(0x66000000),
                        blurRadius: 10,
                        offset: Offset(0, 2)),
                  ],
                ),
              ),
              if (trans.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  trans,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _fs(10.5),
                    height: 1.25,
                    color: const Color(0x99FFFFFF),
                  ),
                ),
              ],
              const SizedBox(height: 2),
              side((next?.text ?? '').trim()),
              const SizedBox(height: 1),
              side((next2?.text ?? '').trim()),
            ],
          ),
        ),
      ),
      ),
    );
  }

  /// 推荐横屏：当前句深白大字 + 下一句灰色大字（仅两行，按截图排版）。
  Widget _bigLines(Lyrics? l) {
    final idx = _index;
    LyricLine? cur;
    LyricLine? next;
    if (l != null && l.lines.isNotEmpty) {
      final safe = idx.clamp(0, l.lines.length - 1);
      cur = l.lines[safe];
      if (safe + 1 < l.lines.length) next = l.lines[safe + 1];
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox(
        height: 118,
        width: double.infinity,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          child: Padding(
            // 横屏 / 车机：歌词从贴左往右中挪一点，留出左侧呼吸感。
            padding: EdgeInsets.only(left: widget.shiftRight ? 26 : 0),
            child: Column(
            key: ValueKey('big_${cur?.time.inMilliseconds ?? -1}'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cur?.text ?? '♪',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: _fs(28),
                  height: 1.22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                  // 当前播放歌词统一深白色高亮
                  color: const Color(0xFFF7F8FA),
                  shadows: [
                    Shadow(
                      color: Color(0x55000000),
                      blurRadius: 10,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              if (next != null)
                Text(
                  next.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _fs(28),
                    height: 1.22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                    color: Colors.white.withValues(alpha: 0.34),
                    shadows: const [
                      Shadow(
                        color: Color(0x44000000),
                        blurRadius: 10,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
            ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _lyrics;
    LyricLine? line;
    if (l != null && _index >= 0 && _index < l.lines.length) {
      line = l.lines[_index];
    }
    // 推荐横屏大字歌词（当前白 / 下一句灰）
    if (widget.big) return _bigLines(l);
    // 竖屏 Free 页：五行歌词（上两句 / 当前句 / 下两句）
    if (widget.small) return _fiveLines(context, l, line);
    final h = widget.compact ? 46.0 : 92.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox(
        height: h,
        width: double.infinity,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            // 横屏 / 车机：当前句歌词整体往右中挪，不贴最左。
            padding: EdgeInsets.only(left: widget.shiftRight ? 26 : 0),
            child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (cur, prev) => Stack(
              alignment: Alignment.centerLeft,
              children: [...prev, if (cur != null) cur],
            ),
            child: line == null || line.text.trim().isEmpty
                ? const SizedBox.shrink()
                : Column(
                    key: ValueKey('${line.time.inMilliseconds}_${line.text}'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        line.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: _fs(widget.compact
                              ? 17
                              : (widget.small ? 15.5 : 24)),
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.1,
                          color: Colors.white.withValues(alpha: 0.94),
                          shadows: const [
                            Shadow(
                              color: Color(0x55000000),
                              blurRadius: 10,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                      if (line.translation.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            line.translation,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: _fs(widget.compact
                                  ? 12
                                  : (widget.small ? 11 : 17)),
                              height: 1.25,
                              color: Colors.white.withValues(alpha: 0.66),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
            ),
          ),
        ),
    );
  }
}
