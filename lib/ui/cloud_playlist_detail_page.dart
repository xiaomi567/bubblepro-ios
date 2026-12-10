import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../core/rec_store.dart';
import '../player/music_player.dart';
import 'platform_icon.dart';
import 'theme.dart';

/// 云端歌单详情页（网易云 / 酷狗 / QQ）。
///
/// 视觉思路：整页只有「一张虚化封面 + 一条主色渐隐」两层光，不叠卡片、
/// 不做多色描边；信息按 封面 → 标题 → 统计 → 操作 → 曲目 单列排布，
/// 每个元素都落在同一条 20px 网格上，避免小药丸压在封面上的突兀感。
class CloudPlaylistDetailPage extends StatefulWidget {
  final MusicPlayer player;
  final String id;
  final String title;
  final String cover;
  final String source; // wy / kg / tx

  const CloudPlaylistDetailPage({
    super.key,
    required this.player,
    required this.id,
    required this.title,
    this.cover = '',
    required this.source,
  });

  @override
  State<CloudPlaylistDetailPage> createState() =>
      _CloudPlaylistDetailPageState();
}

class _CloudPlaylistDetailPageState extends State<CloudPlaylistDetailPage> {
  RecDetail? _detail;
  bool _loading = true;
  String? _error;
  final ScrollController _sc = ScrollController();
  bool _collapsed = false;

  static const Map<String, String> _names = {
    'wy': '网易云音乐',
    'kg': '酷狗音乐',
    'tx': 'QQ 音乐',
  };
  static const Map<String, Color> _colors = {
    'wy': Color(0xFFF0484E),
    'kg': Color(0xFF3AA9F0),
    'tx': Color(0xFF2EC27E),
  };

  Color get _accent => _colors[widget.source] ?? Bubble.accent;

  MusicPlatform get _platform => switch (widget.source) {
        'wy' => MusicPlatform.netease,
        'kg' => MusicPlatform.kugou,
        'tx' => MusicPlatform.qq,
        _ => MusicPlatform.unknown,
      };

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
      final d =
          await Api.externalPlaylist(widget.source, widget.id, count: 1000);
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
    // setQueue 会同步地把队列 / 当前索引写进播放器并通知 UI，取流在之后
    // 异步进行；这里不 await，先立刻跳回播放页，别让用户干等取流。
    unawaited(widget.player.setQueue(d.tracks, startIndex: from));
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    // 播起来后直接回到播放页：歌单是从「我的 → 云端歌单」一层层点进来的，
    // 播了还停在列表页，用户得手动返回好几下才能看到正在播的歌。
    // 根路由就是播放页（FeedScreen 跟随 player.queue / index 切页），
    // popUntil 一次到位；若本页已是根（极端情况）则不动。
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.popUntil((r) => r.isFirst);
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
    );
    final now = await RecStore.instance.toggle(meta);
    if (now) {
      final lists = PlaylistStore.instance.lists;
      if (lists.where((e) => e.id == 'rec_${widget.id}').isEmpty) {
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

  static String _totalText(int ms) {
    if (ms <= 0) return '--';
    final min = ms ~/ 60000;
    if (min < 60) return '$min 分钟';
    final h = min ~/ 60;
    final m = min % 60;
    return m == 0 ? '$h 小时' : '$h 小时 $m 分';
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    var cover = d?.cover.isNotEmpty == true ? d!.cover : widget.cover;
    if (cover.isEmpty && d != null && d.tracks.isNotEmpty) {
      cover = d.tracks.first.cover;
    }
    final title = d?.name.isNotEmpty == true ? d!.name : widget.title;
    final collected = RecStore.instance.isCollected(widget.id);
    final totalMs = d == null
        ? 0
        : d.tracks.fold<int>(0, (s, t) => s + t.duration);

    return Scaffold(
      backgroundColor: const Color(0xFF0A0B0E),
      body: Stack(
        children: [
          // 背景：封面虚化 + 主色渐隐，只做氛围，不抢内容
          Positioned.fill(
            child: IgnorePointer(
              child: _Backdrop(cover: cover, accent: _accent),
            ),
          ),
          RefreshIndicator(
            color: _accent,
            backgroundColor: const Color(0xFF16191F),
            onRefresh: _load,
            child: CustomScrollView(
              controller: _sc,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                // 顶栏：滚动前透明，滚动后毛玻璃 + 标题淡入
                SliverAppBar(
                  pinned: true,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  leadingWidth: 60,
                  leading: _GlassIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  titleSpacing: 0,
                  title: AnimatedOpacity(
                    opacity: _collapsed ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  actions: [
                    if (d != null)
                      _GlassIconButton(
                        icon: collected
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: collected ? _accent : Colors.white,
                        onTap: _collect,
                      ),
                    const SizedBox(width: 14),
                  ],
                  flexibleSpace: _collapsed
                      ? ClipRect(
                          child:
                              BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22), child: Container(color: const Color(0xFF0A0B0E).withValues(alpha: 0.78))),
                        )
                      : null,
                ),

                if (_loading)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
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
                          Icon(Icons.cloud_off_rounded,
                              size: 30,
                              color: Colors.white.withValues(alpha: 0.4)),
                          const SizedBox(height: 12),
                          Text(_error!,
                              style: const TextStyle(
                                  fontSize: 12, color: Bubble.textDim)),
                          const SizedBox(height: 10),
                          TextButton(
                            onPressed: _load,
                            style:
                                TextButton.styleFrom(foregroundColor: _accent),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  SliverToBoxAdapter(
                    child: _Hero(
                      cover: cover,
                      title: title,
                      owner: d!.owner,
                      desc: d.desc,
                      accent: _accent,
                      platform: _platform,
                      platformName: _names[widget.source] ?? '云端歌单',
                      count: d.tracks.length,
                      totalText: _totalText(totalMs),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: _Actions(
                      accent: _accent,
                      collected: collected,
                      enabled: d.tracks.isNotEmpty,
                      onPlay: () => _playAll(),
                      onCollect: _collect,
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: _SectionHead(
                      count: d.tracks.length,
                      accent: _accent,
                      onPlay: () => _playAll(),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: d.tracks.length,
                    itemBuilder: (_, i) {
                      final t = d.tracks[i];
                      return ListenableBuilder(
                        listenable: widget.player,
                        builder: (_, _) => _TrackRow(
                          index: i,
                          track: t,
                          accent: _accent,
                          playing: widget.player.current?.id == t.id,
                          onTap: () => _playAll(from: i),
                        ),
                      );
                    },
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 36)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ 背景

class _Backdrop extends StatelessWidget {
  final String cover;
  final Color accent;
  const _Backdrop({required this.cover, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        if (cover.isNotEmpty)
          Positioned(
            top: -60,
            left: -40,
            right: -40,
            height: 470,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 64, sigmaY: 64),
              child: Opacity(
                opacity: 0.42,
                child: Image.network(
                  cover,
                  fit: BoxFit.cover,
                  cacheWidth: 320,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 560,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.34, 0.62, 1],
                colors: [
                  accent.withValues(alpha: 0.22),
                  accent.withValues(alpha: 0.05),
                  const Color(0xFF0A0B0E).withValues(alpha: 0.72),
                  const Color(0xFF0A0B0E),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ 头部

class _Hero extends StatelessWidget {
  final String cover;
  final String title;
  final String owner;
  final String desc;
  final Color accent;
  final MusicPlatform platform;
  final String platformName;
  final int count;
  final String totalText;

  const _Hero({
    required this.cover,
    required this.title,
    required this.owner,
    required this.desc,
    required this.accent,
    required this.platform,
    required this.platformName,
    required this.count,
    required this.totalText,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Cover(cover: cover),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SourceTag(
                      platform: platform,
                      name: platformName,
                      accent: accent,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        height: 1.26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                    if (owner.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        owner,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.white.withValues(alpha: 0.48),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 统计信息只占一行纯文字：不用药丸、不压图
          Row(
            children: [
              Text(
                '$count 首',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xCCFFFFFF),
                ),
              ),
              if (totalText != '--') ...[
                _dot(),
                Text(
                  totalText,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.46),
                  ),
                ),
              ],
            ],
          ),
          if (desc.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              desc.trim(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.6,
                color: Colors.white.withValues(alpha: 0.42),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _dot() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Container(
          width: 2.5,
          height: 2.5,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.28),
            shape: BoxShape.circle,
          ),
        ),
      );
}

/// 封面：单层圆角方块，只有一层柔和投影，不描边、不叠卡。
class _Cover extends StatelessWidget {
  final String cover;
  const _Cover({required this.cover});

  @override
  Widget build(BuildContext context) {
    const size = 108.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: const Color(0xFF16191F),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: cover.isEmpty
          ? Center(
              child: Icon(Icons.album_rounded,
                  size: 38, color: Colors.white.withValues(alpha: 0.28)),
            )
          : Image.network(
              cover,
              fit: BoxFit.cover,
              cacheWidth: 320,
              errorBuilder: (_, _, _) => Center(
                child: Icon(Icons.album_rounded,
                    size: 38, color: Colors.white.withValues(alpha: 0.28)),
              ),
            ),
    );
  }
}

/// 平台来源：一颗小图标 + 名称，装在极淡的主色底上。
class _SourceTag extends StatelessWidget {
  final MusicPlatform platform;
  final String name;
  final Color accent;
  const _SourceTag({
    required this.platform,
    required this.name,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 4, 9, 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlatformIcon(platform: platform, size: 13),
          const SizedBox(width: 5),
          Text(
            name,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.1,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ 操作区

class _Actions extends StatelessWidget {
  final Color accent;
  final bool collected;
  final bool enabled;
  final VoidCallback onPlay;
  final VoidCallback onCollect;
  const _Actions({
    required this.accent,
    required this.collected,
    required this.enabled,
    required this.onPlay,
    required this.onCollect,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: enabled ? onPlay : null,
                  borderRadius: BorderRadius.circular(24),
                  child: Ink(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      color: accent,
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.28),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.play_arrow_rounded,
                              size: 24, color: Colors.white),
                          SizedBox(width: 4),
                          Text(
                            '播放全部',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _IconAction(
            icon: collected
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            active: collected,
            accent: accent,
            onTap: onCollect,
          ),
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  final IconData icon;
  final bool active;
  final Color accent;
  final VoidCallback onTap;
  const _IconAction({
    required this.icon,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: 21,
          color: active ? accent : Colors.white.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 曲目区

class _SectionHead extends StatelessWidget {
  final int count;
  final Color accent;
  final VoidCallback onPlay;
  const _SectionHead({
    required this.count,
    required this.accent,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 6),
      child: Row(
        children: [
          const Text(
            '歌曲',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count 首',
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.36),
            ),
          ),
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPlay,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.play_circle_outline_rounded,
                      size: 16, color: accent.withValues(alpha: 0.9)),
                  const SizedBox(width: 5),
                  Text(
                    '顺序播放',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: accent.withValues(alpha: 0.9),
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
  final Color accent;
  final VoidCallback onTap;
  const _TrackRow({
    required this.index,
    required this.track,
    required this.playing,
    required this.accent,
    required this.onTap,
  });

  static String _fmtDur(int ms) {
    if (ms <= 0) return '--:--';
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final sub = [
      track.artist,
      if (track.album.isNotEmpty) track.album,
    ].where((e) => e.trim().isNotEmpty).join(' · ');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
          child: Row(
            children: [
              SizedBox(
                width: 22,
                child: Center(
                  child: playing
                      ? _EqBars(accent: accent)
                      : Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            fontFeatures:
                                const [ui.FontFeature.tabularFigures()],
                            color: Colors.white.withValues(alpha: 0.28),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              _TrackThumb(cover: track.cover),
              const SizedBox(width: 12),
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
                        fontSize: 14.5,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: playing ? accent : const Color(0xF2FFFFFF),
                      ),
                    ),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.4),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                _fmtDur(track.duration),
                style: TextStyle(
                  fontSize: 11,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                  color: Colors.white.withValues(alpha: playing ? 0.5 : 0.3),
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.more_horiz_rounded,
                  size: 18, color: Colors.white.withValues(alpha: 0.22)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrackThumb extends StatelessWidget {
  final String cover;
  const _TrackThumb({required this.cover});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: const Color(0xFF171A20),
      ),
      clipBehavior: Clip.antiAlias,
      child: cover.isEmpty
          ? Icon(Icons.music_note_rounded,
              size: 18, color: Colors.white.withValues(alpha: 0.25))
          : Image.network(
              cover,
              fit: BoxFit.cover,
              cacheWidth: 132,
              errorBuilder: (_, _, _) => Icon(
                Icons.music_note_rounded,
                size: 18,
                color: Colors.white.withValues(alpha: 0.25),
              ),
            ),
    );
  }
}

class _EqBars extends StatefulWidget {
  final Color accent;
  const _EqBars({required this.accent});

  @override
  State<_EqBars> createState() => _EqBarsState();
}

class _EqBarsState extends State<_EqBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 15,
      height: 14,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(3, (i) {
            final h =
                5 + (6 * (0.5 + 0.5 * _c.value)) * ((i == 1) ? 1.0 : 0.6);
            return Container(
              width: 2.4,
              height: h,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: widget.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        ),
      ),
    );
  }
}

/// 顶栏玻璃圆形按钮：半透明黑底，压在虚化封面上仍然清晰。
class _GlassIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _GlassIconButton({
    required this.icon,
    required this.onTap,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.22),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}
