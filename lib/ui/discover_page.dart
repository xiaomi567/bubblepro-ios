import 'package:flutter/material.dart';
import 'mint_theme.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'cyshine.dart';
import 'remote_playlist_page.dart';

/// 发现：上方「汽水排行榜」，下方「汽水精选歌单」（CyShine 风格）。
/// 数据来自服务端 /api/rec/discover（汽水 PC 目录接口，免登录）。
class DiscoverPage extends StatefulWidget {
  final MusicPlayer player;
  final VoidCallback? onOpenPlaylists;
  final VoidCallback? onOpenMine;
  const DiscoverPage({
    super.key,
    required this.player,
    this.onOpenPlaylists,
    this.onOpenMine,
  });

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  List<RecBoard> _boards = const [];
  List<RecPlaylist> _playlists = const [];
  bool _loading = true;
  String? _error;
  bool _searching = false;
  String _q = '';
  final TextEditingController _qc = TextEditingController();
  final ScrollController _sc = ScrollController();
  bool _scrolled = false;

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      final on = _sc.offset > 12;
      if (on != _scrolled) setState(() => _scrolled = on);
    });
    _load();
  }

  @override
  void dispose() {
    _qc.dispose();
    _sc.dispose();
    super.dispose();
  }

  List<RecPlaylist> get _shownPlaylists {
    if (_q.trim().isEmpty) return _playlists;
    final k = _q.trim().toLowerCase();
    return _playlists
        .where((p) =>
            p.name.toLowerCase().contains(k) || p.desc.toLowerCase().contains(k))
        .toList();
  }

  List<RecBoard> get _shownBoards {
    if (_q.trim().isEmpty) return _boards;
    final k = _q.trim().toLowerCase();
    return _boards.where((b) => b.name.toLowerCase().contains(k)).toList();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final d = await Api.recDiscover();
      if (!mounted) return;
      setState(() {
        _boards = d.boards;
        _playlists = d.playlists;
        _loading = false;
        if (d.boards.isEmpty && d.playlists.isEmpty) {
          _error = '暂时没有拿到汽水推荐，请稍后重试';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  void _open(String id, String title, String cover, {bool chart = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RemotePlaylistPage(
          player: widget.player,
          id: id,
          title: title,
          cover: cover,
          isChart: chart,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boards = _shownBoards;
    final playlists = _shownPlaylists;
    // 发现页左滑回主页：与主页「右滑进发现页」配对，方向相反才跟手。
    // 用速度阈值避免轻微斜滑/列表横向惯性误触；内部列表是垂直滚动，不冲突。
    return Theme(
      data: mintTheme(Theme.of(context)),
      child: GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -350) Navigator.of(context).maybePop();
      },
      child: Scaffold(
      backgroundColor: Mint.scaffold,
      body: Stack(
        children: [
          const MintBackdrop(),
          RefreshIndicator(
            color: Mint.ink,
            backgroundColor: Mint.cardFill,
            onRefresh: _load,
            child: CustomScrollView(
              controller: _sc,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                _header(),
                if (_loading)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.2, color: Mint.ink),
                      ),
                    ),
                  )
                else if (_error != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: CsEmpty(
                      icon: Icons.cloud_off_rounded,
                      title: '没能连上汽水推荐',
                      sub: _error!,
                      action: '重试',
                      onTap: _load,
                      light: true,
                    ),
                  )
                else if (_q.trim().isNotEmpty && boards.isEmpty && playlists.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: CsEmpty(
                      icon: Icons.search_off_rounded,
                      title: '「$_q」没有匹配',
                      sub: '换个关键词，或清空搜索看看全部内容',
                      light: true,
                    ),
                  )
                else ...[
                  if (boards.isNotEmpty) ..._boardsSlivers(boards),
                  if (playlists.isNotEmpty) ..._playlistsSlivers(playlists),
                  const SliverToBoxAdapter(child: SizedBox(height: 40)),
                ],
              ],
            ),
          ),
        ],
      ),
      ),
      ),
    );
  }

  // ------------------------------------------------------------- 顶部栏
  Widget _header() {
    return SliverAppBar(
      pinned: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: _scrolled
          ? Mint.appBarScrolled.withValues(alpha: 0.92)
          : Colors.transparent,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: 64,
      leadingWidth: 52,
      leading: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: _CircleBtn(
          icon: Icons.arrow_back_ios_new_rounded,
          onTap: () => Navigator.of(context).maybePop(),
        ),
      ),
      title: _searching
          ? _SearchField(
              ctrl: _qc,
              onChanged: (v) => setState(() => _q = v),
            )
          : Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '发现',
                    style: TextStyle(
                      fontSize: 24,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: Mint.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '气泡水.懂你想听',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1,
                      color: Mint.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
      actions: [
        _CircleBtn(
          icon: _searching ? Icons.close_rounded : Icons.search_rounded,
          onTap: () {
            setState(() {
              _searching = !_searching;
              if (!_searching) {
                _qc.clear();
                _q = '';
              }
            });
          },
        ),
        const SizedBox(width: 14),
      ],
    );
  }

  // ------------------------------------------------------------- 榜单
  List<Widget> _boardsSlivers(List<RecBoard> boards) {
    final first = boards.first;
    final covers = [for (final b in boards.take(3)) b.cover];
    return [
      const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: CsSectionTitle(
            '汽水排行榜',
            icon: Icons.insights_rounded,
            sub: '实时榜 · 每小时更新',
            light: true,
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: CsSpotlight(
            title: first.name,
            subtitle: '实时热度 · 点开整榜播放',
            badge: 'HOT',
            covers: covers,
            onTap: () => _open(first.id, first.name, first.cover, chart: true),
          ),
        ),
      ),
      if (boards.length > 1) ...[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.separated(
            itemCount: boards.length - 1,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              final b = boards[i + 1];
              return _BoardRow(
                board: b,
                onTap: () => _open(b.id, b.name, b.cover, chart: true),
              );
            },
          ),
        ),
      ],
    ];
  }

  // ------------------------------------------------------------- 歌单
  List<Widget> _playlistsSlivers(List<RecPlaylist> playlists) {
    return [
      const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: CsSectionTitle(
            '精选歌单',
            icon: Icons.auto_awesome_mosaic_rounded,
            sub: '按心情与场景挑好 · 点开即整单播放',
            light: true,
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        sliver: SliverToBoxAdapter(
          child: CsMasonryGrid(
            itemCount: playlists.length,
            itemBuilder: (_, i) {
              final p = playlists[i];
              return _PlaylistTile(
                playlist: p,
                onTap: () => _open(p.id, p.name, p.cover),
              );
            },
          ),
        ),
      ),
    ];
  }
}

// ------------------------------------------------------------------ 组件

class _CircleBtn extends StatelessWidget {
  const _CircleBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Mint.cardFill,
          shape: BoxShape.circle,
          border: Border.all(color: Mint.cardBorder),
        ),
        child: Icon(icon, size: 19, color: Mint.ink),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.ctrl, required this.onChanged});
  final TextEditingController ctrl;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      margin: const EdgeInsets.only(left: 4, right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Mint.cardFill,
        borderRadius: BorderRadius.circular(Cs.rPill),
        border: Border.all(color: Mint.cardBorder),
      ),
      child: Row(
        children: [
          const Icon(Icons.search_rounded, size: 18, color: Mint.inkSoft),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: ctrl,
              autofocus: true,
              onChanged: onChanged,
              cursorColor: Mint.ink,
              style: const TextStyle(color: Mint.ink, fontSize: 14),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: '搜索榜单 / 歌单',
                hintStyle: TextStyle(color: Mint.inkSoft, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BoardRow extends StatelessWidget {
  const _BoardRow({required this.board, required this.onTap});
  final RecBoard board;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CsCard(
      onTap: onTap,
      padding: const EdgeInsets.all(10),
      radius: 18,
      fill: Mint.cardFill,
      border: Mint.cardBorder,
      child: Row(
        children: [
          CsCover(url: board.cover, size: 52, radius: 14),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  board.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Mint.ink,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  '实时榜单 · 整榜播放',
                  style: TextStyle(color: Mint.inkSoft, fontSize: 11.5),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded,
              color: Mint.inkSoft, size: 22),
        ],
      ),
    );
  }
}

class _PlaylistTile extends StatelessWidget {
  const _PlaylistTile({required this.playlist, required this.onTap});
  final RecPlaylist playlist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CsCover(url: playlist.cover, radius: 20),
                Positioned(
                  left: 10,
                  top: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.38),
                      borderRadius: BorderRadius.circular(Cs.rPill),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.play_arrow_rounded,
                            size: 13, color: Colors.white),
                        SizedBox(width: 2),
                        Text(
                          '歌单',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 9),
          // 歌名固定占两行高度、描述固定占一行高度：
          // 无论标题长短 / 有无副标题，每张卡片总高一致，两列才能逐行对齐。
          SizedBox(
            height: 34,
            child: Text(
              playlist.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Mint.ink,
                fontSize: 13.5,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 14,
            child: Text(
              playlist.desc.trim().isNotEmpty ? playlist.desc : ' ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Mint.inkSoft, fontSize: 11, height: 1.2),
            ),
          ),
        ],
      ),
    );
  }
}
