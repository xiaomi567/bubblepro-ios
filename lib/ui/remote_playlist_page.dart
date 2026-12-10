import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../core/rec_store.dart';
import '../player/music_player.dart';
import 'batch_download_sheet.dart';
import 'cyshine.dart';
import 'theme.dart';

/// 汽水歌单 / 榜单详情：曲目列表 + 播放全部 + 收藏（收藏即导入本机歌单）。
class RemotePlaylistPage extends StatefulWidget {
  final MusicPlayer player;
  final String id;
  final String title;
  final String cover;
  final bool isChart;

  /// 外部歌单来源（wy / kg / tx / qs）；为空表示汽水推荐歌单 / 榜单
  final String source;

  const RemotePlaylistPage({
    super.key,
    required this.player,
    required this.id,
    required this.title,
    this.cover = '',
    this.isChart = false,
    this.source = '',
  });

  @override
  State<RemotePlaylistPage> createState() => _RemotePlaylistPageState();
}

class _RemotePlaylistPageState extends State<RemotePlaylistPage> {
  RecDetail? _detail;
  bool _loading = true;
  String? _error;
  /// 实际生效的榜单标记：旧收藏兜底命中榜单后会被置为 true。
  late bool _chart = widget.isChart;
  final ScrollController _sc = ScrollController();
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      final on = _sc.offset > 210;
      if (on != _collapsed) setState(() => _collapsed = on);
    });
    _load();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      RecDetail? d;
      if (widget.source.isNotEmpty) {
        d = await Api.externalPlaylist(widget.source, widget.id, count: 1000);
      } else if (widget.isChart) {
        d = await Api.recChart(widget.id);
      } else {
        d = await Api.recPlaylist(widget.id);
        // 兼容旧收藏：早期版本收藏榜单时没记 isChart，会误用歌单接口查不到。
        // 这里回退一次榜单接口，成功后就地修正本地收藏标记，下次不再试错。
        if (d == null && !_chart) {
          final c = await Api.recChart(widget.id);
          if (c != null) {
            d = c;
            _chart = true;
            unawaited(RecStore.instance.markChart(widget.id));
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
        _error = d == null ? '加载失败，请稍后重试' : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _playAll({int from = 0}) async {
    final d = _detail;
    if (d == null || d.tracks.isEmpty) return;
    await widget.player.setQueue(d.tracks, startIndex: from);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    // 点歌后跳回根播放页，直接看到正在播的这首
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _collect() async {
    final d = _detail;
    if (d == null) return;
    final meta = RecPlaylist(
      id: widget.id,
      name: d.name.isEmpty ? widget.title : d.name,
      cover: d.cover.isEmpty ? widget.cover : d.cover,
      count: d.tracks.length,
      desc: d.desc,
      owner: d.owner,
      source: widget.source,
      isChart: _chart,
    );
    final now = await RecStore.instance.toggle(meta);
    // 收藏同时导入成一份本机歌单，离线也能看到曲目
    if (now) {
      final lists = PlaylistStore.instance.lists;
      final exist = lists.where((e) => e.id == 'rec_${widget.id}');
      if (exist.isEmpty) {
        final p = PlaylistStore.instance.create(meta.name);
        PlaylistStore.instance.addTracks(p.id, d.tracks);
      }
    }
    if (!mounted) return;
    HapticFeedback.selectionClick();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(now ? '已收藏并导入到我的歌单' : '已取消收藏'),
        duration: const Duration(seconds: 2),
      ),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    // 封面优先取详情，其次用列表传入的；都为空时退回首曲封面，
    // 保证排行榜 / 歌单点进来顶部一定有清晰可显示的封面图。
    var cover = d?.cover.isNotEmpty == true ? d!.cover : widget.cover;
    if (cover.isEmpty && d != null && d.tracks.isNotEmpty) {
      cover = d.tracks.first.cover;
    }
    final title = d?.name.isNotEmpty == true ? d!.name : widget.title;
    final collected = RecStore.instance.isCollected(widget.id);

    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: CustomScrollView(
        controller: _sc,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverAppBar(
            pinned: true,
            stretch: true,
            expandedHeight: 356,
            elevation: 0,
            scrolledUnderElevation: 0,
            backgroundColor: Cs.sLowest,
            surfaceTintColor: Colors.transparent,
            leading: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Center(
                child: _Circle(
                  icon: Icons.arrow_back_ios_new_rounded,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            leadingWidth: 58,
            titleSpacing: 0,
            title: AnimatedOpacity(
              opacity: _collapsed ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: AnimatedSlide(
                offset: _collapsed ? Offset.zero : const Offset(0, 0.18),
                duration: const Duration(milliseconds: 220),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: _Header(
                cover: cover,
                title: title,
                owner: d?.owner ?? '',
                desc: d?.desc ?? '',
                count: d?.tracks.length ?? 0,
                isChart: widget.isChart,
                onPlay: () => _playAll(),
                onCollect: d == null ? null : _collect,
                collected: collected,
              ),
            ),
          ),
          if (_loading)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Bubble.accent,
                  ),
                ),
              ),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.cloud_off_rounded,
                      size: 28,
                      color: Color(0x55FFFFFF),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Bubble.textDim,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: _load,
                      style: TextButton.styleFrom(
                        foregroundColor: Bubble.accent,
                      ),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: ListenableBuilder(
                listenable: widget.player,
                builder: (_, _) => _ListHead(
                  count: d!.tracks.length,
                  totalMs: d.tracks.fold<int>(0, (s, t) => s + t.duration),
                  onPlay: () => _playAll(),
                ),
              ),
            ),
            SliverList.separated(
              itemCount: d!.tracks.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                thickness: 0.5,
                indent: 58,
                endIndent: 16,
                color: Colors.white.withValues(alpha: 0.045),
              ),
              itemBuilder: (_, i) {
                final t = d.tracks[i];
                return ListenableBuilder(
                  listenable: widget.player,
                  builder: (_, _) {
                    final playing = widget.player.current?.id == t.id;
                    return _TrackRow(
                      index: i,
                      track: t,
                      playing: playing,
                      onTap: () => _playAll(from: i),
                      onLong: () => showBatchDownloadSheet(
                        context, widget.player, d.tracks,
                        initialIndex: i,
                      ),
                    );
                  },
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 34)),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ 头部

class _Header extends StatelessWidget {
  final String cover;
  final String title;
  final String owner;
  final String desc;
  final int count;
  final bool isChart;
  final VoidCallback onPlay;
  final VoidCallback? onCollect;
  final bool collected;

  const _Header({
    required this.cover,
    required this.title,
    required this.owner,
    required this.desc,
    required this.count,
    required this.isChart,
    required this.onPlay,
    required this.onCollect,
    required this.collected,
  });

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 背景：直接铺清晰封面（不做模糊），底部压暗保证标题可读。
        const ColoredBox(color: Cs.sLowest),
        if (cover.isNotEmpty)
          Image.network(
            cover,
            fit: BoxFit.cover,
            cacheWidth: 720,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            // 清晰封面铺满后，上下都要压暗：顶部护住状态栏/返回键，
            // 底部实暗托住封面小图 / 标题 / 按钮，保证可读。
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xCC000000),
                Color(0x990B100E),
                Color(0xF20B100E),
                Cs.sLowest,
              ],
              stops: [0, 0.42, 0.86, 1],
            ),
          ),
        ),
        Positioned(
          left: 18,
          right: 18,
          bottom: 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x73000000),
                          blurRadius: 22,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: 100,
                      height: 100,
                      child: cover.isEmpty
                          ? const ColoredBox(
                              color: Color(0xFF1B2420),
                              child: Icon(
                                Icons.music_note_rounded,
                                size: 30,
                                color: Color(0x44FFFFFF),
                              ),
                            )
                          : Image.network(
                              cover,
                              fit: BoxFit.cover,
                              cacheWidth: 320,
                              errorBuilder: (_, _, _) =>
                                  const ColoredBox(color: Color(0xFF1B2420)),
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 榜单 / 歌单小标签
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: Bubble.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Bubble.accent.withValues(alpha: 0.34),
                              ),
                            ),
                            child: Text(
                              isChart ? '汽水排行榜' : '汽水精选歌单',
                              style: TextStyle(
                                fontSize: 9.5,
                                height: 1.3,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                                color: Bubble.accent,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 20,
                              height: 1.22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              shadows: [
                                Shadow(
                                  color: Color(0x66000000),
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
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _MetaChip(icon: Icons.queue_music_rounded, text: '$count 首'),
                  if (owner.isNotEmpty)
                    _MetaChip(icon: Icons.person_outline_rounded, text: owner),
                  if (desc.isNotEmpty)
                    _MetaChip(
                      icon: Icons.notes_rounded,
                      text: desc,
                      maxWidth: 170,
                      plain: true,
                    ),
                ],
              ),
              const SizedBox(height: 15),
              Row(
                children: [
                  Expanded(
                    child: _PrimaryBtn(
                      icon: Icons.play_arrow_rounded,
                      label: '播放全部',
                      onTap: count > 0 ? onPlay : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  _GhostBtn(
                    icon: collected
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    label: collected ? '已收藏' : '收藏',
                    active: collected,
                    onTap: onCollect,
                  ),
                ],
              ),
            ],
          ),
        ),
        // 顶部一层很淡的遮罩，让返回键在浅色封面上也看得清
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: top + 60,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.5),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String text;
  final double? maxWidth;
  final bool plain;
  const _MetaChip({
    required this.icon,
    required this.text,
    this.maxWidth,
    this.plain = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth ?? 150),
      padding: EdgeInsets.symmetric(horizontal: plain ? 0 : 8, vertical: 3.5),
      decoration: plain
          ? null
          : BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: Colors.white.withValues(alpha: 0.55)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.3,
                color: Colors.white.withValues(alpha: 0.62),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryBtn extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _PrimaryBtn({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_PrimaryBtn> createState() => _PrimaryBtnState();
}

class _PrimaryBtnState extends State<_PrimaryBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: on ? (_) => setState(() => _down = true) : null,
      onTapCancel: on ? () => setState(() => _down = false) : null,
      onTapUp: on
          ? (_) {
              setState(() => _down = false);
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 110),
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF52F0A8), Bubble.accent],
            ),
            boxShadow: [
              BoxShadow(
                color: Bubble.accent.withValues(alpha: on ? 0.28 : 0.1),
                blurRadius: 18,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(widget.icon, size: 21, color: const Color(0xFF06251A)),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF06251A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GhostBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;
  const _GhostBtn({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: active
              ? Bubble.accent.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.07),
          border: Border.all(
            color: active
                ? Bubble.accent.withValues(alpha: 0.4)
                : Colors.white.withValues(alpha: 0.13),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: active
                  ? Bubble.accent
                  : Colors.white.withValues(alpha: 0.9),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: active
                    ? Bubble.accent
                    : Colors.white.withValues(alpha: 0.9),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 列表

class _ListHead extends StatelessWidget {
  final int count;
  final int totalMs;
  final VoidCallback onPlay;
  const _ListHead({
    required this.count,
    required this.onPlay,
    this.totalMs = 0,
  });

  /// 总时长：「6 小时 12 分」/「48 分钟」，0 就不显示。
  String get _totalText {
    if (totalMs <= 0) return '';
    final min = totalMs ~/ 60000;
    if (min < 60) return '$min 分钟';
    final h = min ~/ 60;
    final m = min % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 14, 10),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: Bubble.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            '曲目',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '$count',
            style: const TextStyle(fontSize: 11.5, color: Color(0x66FFFFFF)),
          ),
          if (_totalText.isNotEmpty) ...[
            const SizedBox(width: 7),
            Container(
              width: 2.5,
              height: 2.5,
              decoration: const BoxDecoration(
                color: Color(0x44FFFFFF),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 7),
            Text(
              _totalText,
              style: const TextStyle(fontSize: 11.5, color: Color(0x66FFFFFF)),
            ),
          ],
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPlay,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.playlist_play_rounded,
                    size: 15,
                    color: Bubble.accent.withValues(alpha: 0.9),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '顺序播放',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Bubble.accent.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  final int index;
  final Track track;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onLong;
  const _TrackRow({
    required this.index,
    required this.track,
    required this.playing,
    required this.onTap,
    this.onLong,
  });

  String _fmt(int ms) {
    if (ms <= 0) return '';
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final numColor = index < 3
        ? Bubble.accent.withValues(alpha: 0.9)
        : Colors.white.withValues(alpha: 0.32);

    return Stack(
      children: [
        if (playing)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Bubble.accent.withValues(alpha: 0.10),
                    Bubble.accent.withValues(alpha: 0.01),
                  ],
                ),
              ),
            ),
          ),
        InkWell(
          onTap: onTap,
          onLongPress: onLong,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 14, 9),
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Center(
                    child: playing
                        ? const _EqBars()
                        : Text(
                            '${index + 1}',
                            style: TextStyle(
                              fontSize: index < 3 ? 13.5 : 12.5,
                              fontWeight: index < 3
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: numColor,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                // 每首歌自己的专辑小图（云端歌单修复后每首封面都独立）
                _TrackThumb(cover: track.cover, playing: playing),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: playing ? Bubble.accent : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          track.artist,
                          if (track.album.isNotEmpty) track.album,
                        ].where((e) => e.trim().isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    _fmt(track.duration),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                      color: Colors.white.withValues(
                        alpha: playing ? 0.55 : 0.32,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.28),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 曲目行左侧的专辑小图：44×44 圆角，正在播放的那首带主题色描边。
class _TrackThumb extends StatelessWidget {
  final String cover;
  final bool playing;
  const _TrackThumb({required this.cover, required this.playing});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: const Color(0xFF1A2320),
        border: Border.all(
          color: playing
              ? Bubble.accent.withValues(alpha: 0.85)
              : Colors.white.withValues(alpha: 0.055),
          width: playing ? 1.4 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: cover.isEmpty
          ? Center(
              child: Icon(
                Icons.music_note_rounded,
                size: 18,
                color: Colors.white.withValues(alpha: 0.22),
              ),
            )
          : Image.network(
              cover,
              fit: BoxFit.cover,
              cacheWidth: 132,
              errorBuilder: (_, _, _) => Center(
                child: Icon(
                  Icons.music_note_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.22),
                ),
              ),
            ),
    );
  }
}

/// 播放中的跳动小竖条
class _EqBars extends StatefulWidget {
  const _EqBars();

  @override
  State<_EqBars> createState() => _EqBarsState();
}

class _EqBarsState extends State<_EqBars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 14,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) {
          final t = _c.value;
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(0.35 + 0.55 * t),
              _bar(0.9 - 0.5 * t),
              _bar(0.5 + 0.4 * (1 - t).abs()),
            ],
          );
        },
      ),
    );
  }

  Widget _bar(double h) => Container(
    width: 3,
    height: 14 * h.clamp(0.25, 1.0),
    decoration: BoxDecoration(
      color: Bubble.accent,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

class _Circle extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _Circle({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.28),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Icon(icon, size: 16, color: Colors.white),
      ),
    );
  }
}
