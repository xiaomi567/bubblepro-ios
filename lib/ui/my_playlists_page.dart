import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/bottom_bar_style.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../player/music_player.dart';
import 'cyshine.dart';
import 'cloud_playlists_page.dart';
import 'theme.dart';

/// 歌单页分两种 scope，本机歌单与汽水账号歌单各占一个页面、互不混排：
/// - [PlaylistScope.local]：本机歌单 + 我喜欢的音乐（默认，不依赖账号）；
/// - [PlaylistScope.qishui]：汽水账号云端歌单（创建 / 收藏，需登录）。
enum PlaylistScope { local, qishui }

/// 直接打开「我喜欢的音乐」收藏歌曲列表（跳过歌单页，点一下就看到歌）。
/// 从「我的」页的收藏入口调用。
void openLikedTracks(BuildContext context, MusicPlayer player) {
  final liked = PlaylistStore.instance.liked;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => _PlaylistTracksPage(
        title: '我喜欢的音乐',
        tracks: liked,
        player: player,
        onPlay: () => Navigator.of(context).maybePop(),
      ),
    ),
  );
}

class MyPlaylistsPage extends StatefulWidget {
  final MusicPlayer player;
  final QsAccount account;
  final Future<void> Function() onLogin;
  final VoidCallback onPlayTrack;
  final PlaylistScope scope;

  const MyPlaylistsPage({
    super.key,
    required this.player,
    required this.account,
    required this.onLogin,
    required this.onPlayTrack,
    this.scope = PlaylistScope.local,
  });

  @override
  State<MyPlaylistsPage> createState() => _MyPlaylistsPageState();
}

class _MyPlaylistsPageState extends State<MyPlaylistsPage> {
  static const _ink = Color(0xFFF3F6F4);
  static const _dim = Color(0x8CFFFFFF);

  List<QsPlaylist> _cloud = const [];
  bool _loading = false;
  String? _error;
  late QsAccount _acc = widget.account;

  /// 自动同步云端歌单后，相对上次记录新增的歌曲数（>0 才展示）
  int _newCount = 0;

  /// 本次云端同步的可见反馈：首次/无新增/有新增都给出明确文案，
  /// 避免用户进来后看不到任何提示、误以为「自动同步」没生效。
  String _syncNote = '';
  static const _countsKey = 'qs_pl_counts_v1';

  @override
  void initState() {
    super.initState();
    PlaylistStore.instance.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    PlaylistStore.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  bool get _isQishui => widget.scope == PlaylistScope.qishui;

  Future<void> _load() async {
    // 本机歌单页只读本地存储，不加载汽水账号云端歌单。
    if (!_isQishui || !_acc.loggedIn) {
      setState(() {});
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final list = await Api.playlists();
    if (!mounted) return;
    setState(() {
      _cloud = list;
      _loading = false;
      if (list.isEmpty) {
        _error = '账号歌单为空或登录状态已失效';
        _syncNote = '';
        _newCount = 0;
      }
    });
    // 已取消汽水歌单自动同步：不再对比曲目数、不再写计数、不再显示同步横幅。
  }

  Future<void> _diffAndStoreCounts(List<QsPlaylist> list) async {
    if (list.isEmpty) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final uid = _acc.userId.isNotEmpty ? _acc.userId : (_acc.nickname.isNotEmpty ? _acc.nickname : 'guest');
      final raw = sp.getString(_countsKey);
      Map<String, dynamic> all = {};
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) all = decoded.cast<String, dynamic>();
        } catch (_) {}
      }
      final prevRaw = all[uid];
      final Map<String, int> prev = {};
      final bool firstTime = prevRaw == null;
      if (prevRaw is Map) {
        prevRaw.forEach((k, v) => prev['$k'] = (v is num) ? v.toInt() : 0);
      }

      int added = 0;
      final next = <String, int>{};
      int totalSongs = 0;
      for (final pl in list) {
        final c = pl.count < 0 ? 0 : pl.count;
        next[pl.id] = c;
        totalSongs += c;
        if (!firstTime) {
          final old = prev[pl.id];
          // stale 缓存可能把 count 回退成很旧的小值，忽略这种「负增长」，
          // 只用基线里的较大值，避免下次把回退值当基线导致虚报新增。
          if (old != null && c > old) added += c - old;
        }
      }
      // 合并：保留历史较大值，防止一次 stale 拉取把基线拉低。
      if (!firstTime) {
        prev.forEach((k, v) {
          if (v > (next[k] ?? 0)) next[k] = v;
        });
      }
      all[uid] = next;
      await sp.setString(_countsKey, jsonEncode(all));

      if (!mounted) return;
      if (firstTime) {
        // 首次同步给明确反馈，不再静默：让用户知道已经同步过云端。
        setState(() {
          _newCount = 0;
          _syncNote = '已同步 · 共 $totalSongs 首';
        });
      } else if (added > 0) {
        setState(() {
          _newCount = added;
          _syncNote = '新增 $added 首';
        });
      } else {
        setState(() {
          _newCount = 0;
          _syncNote = '已同步 · 共 $totalSongs 首';
        });
      }
    } catch (_) {
      // 同步计数失败不影响歌单展示
      if (mounted) setState(() => _syncNote = '已同步');
    }
  }

  @override
  Widget build(BuildContext context) {
    final local = PlaylistStore.instance.lists;
    final liked = PlaylistStore.instance.liked;
    final cloud = _cloud;

    return Scaffold(
      backgroundColor: Cs.sLowest,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleSpacing: 0,
        leadingWidth: 52,
        leading: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Center(
            child: _IconBtn(
              icon: Icons.arrow_back_ios_new_rounded,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _isQishui ? '汽水账号歌单' : '本机歌单',
              style: const TextStyle(
                fontSize: 18,
                height: 1.15,
                fontWeight: FontWeight.w800,
                color: _ink,
                letterSpacing: 0.1,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _isQishui
                  ? (_acc.loggedIn
                      ? '汽水账号 · ${cloud.length} 个云端歌单'
                      : '汽水账号 · 未登录')
                  : '本机收藏与自建 · ${local.length} 个歌单',
              style: const TextStyle(
                fontSize: 10,
                height: 1.1,
                color: Color(0x80FFFFFF),
              ),
            ),
          ],
        ),
        actions: [
          if (_isQishui)
            _IconBtn(
              icon: Icons.refresh_rounded,
              busy: _loading,
              onTap: _loading ? null : _load,
            ),
          if (!_isQishui) _IconBtn(icon: Icons.add_rounded, onTap: _createLocal),
          const SizedBox(width: 12),
        ],
      ),
      body: Stack(
        children: [
          const _Backdrop(),
          RefreshIndicator(
            color: Bubble.accent,
            backgroundColor: Cs.sContainer,
            onRefresh: _load,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.of(context).padding.top + 64,
                16,
                92 + MediaQuery.of(context).padding.bottom,
              ),
              children: [
                if (_isQishui) ...[
                  // 汽水账号歌单页：只显示账号云端歌单，与本机歌单分开
                  _Summary(
                    logged: _acc.loggedIn,
                    local: 0,
                    cloud: cloud.length,
                    liked: 0,
                  ),
                  // 已取消汽水歌单自动同步横幅
                  if (!_acc.loggedIn) _loginHint(),
                  if (_acc.loggedIn && _error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 10),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 13,
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(fontSize: 11, color: _dim),
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _load,
                            child: Text(
                              '重试',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Bubble.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 6),
                  _sectionTitle('汽水账号歌单', cloud.length),
                  _grid(cloud, const [], const []),
                  if (_acc.loggedIn && cloud.isEmpty && !_loading)
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Center(
                        child: TextButton(
                          onPressed: _load,
                          style: TextButton.styleFrom(
                            foregroundColor: Bubble.accent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                              side: BorderSide(
                                color: Bubble.accent.withValues(alpha: 0.3),
                              ),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                          ),
                          child: const Text(
                            '重新加载账号歌单',
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ),
                ] else ...[
                  // 本机歌单页：只显示本机歌单 + 我喜欢的，与汽水账号歌单分开
                  _Summary(
                    logged: _acc.loggedIn,
                    local: local.length,
                    cloud: 0,
                    liked: liked.length,
                  ),
                  const SizedBox(height: 12),
                  _qishuiEntry(),
                  const SizedBox(height: 10),
                  _cloudPlatformsEntry(),
                  const SizedBox(height: 6),
                  _sectionTitle('本机歌单', local.length + (liked.isEmpty ? 0 : 1)),
                  _grid(const [], local, liked),
                ],
              ],
            ),
          ),
          // 底栏样式切换：原生底栏 / 玻璃底栏（切换后 free 播放页实时生效）
          // 必须放在 Stack 最后一层，否则会被上面的 ListView 拦截点击导致点不动。
          Positioned(
            left: 16,
            right: 16,
            bottom: 12 + MediaQuery.of(context).padding.bottom,
            child: _BottomBarStyleSwitch(),
          ),
        ],
      ),
    );
  }

  /// 汽水账号歌单入口：单独一个页面，与本机歌单分开。
  Widget _qishuiEntry() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MyPlaylistsPage(
          player: widget.player,
          account: widget.account,
          onLogin: widget.onLogin,
          onPlayTrack: widget.onPlayTrack,
          scope: PlaylistScope.qishui,
        ),
      )),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Bubble.accent.withValues(alpha: 0.16),
              Bubble.accent.withValues(alpha: 0.04),
            ],
          ),
          border: Border.all(color: Bubble.accent.withValues(alpha: 0.24)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Bubble.accent.withValues(alpha: 0.18),
              ),
              child: Icon(Icons.cloud_done_rounded, size: 21, color: Bubble.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '汽水账号歌单',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _acc.loggedIn ? '已登录 · 查看账号云端歌单' : '登录后同步创建与收藏的歌单',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.45),
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: Colors.white.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }

  /// 云端歌单入口：网易云 / 酷狗 / QQ（扫码登录同步歌单）。
  Widget _cloudPlatformsEntry() {
    final entries = [
      (k: 'wy', name: '网易云', icon: Icons.music_note_rounded, color: const Color(0xFFE8464B)),
      (k: 'kg', name: '酷狗', icon: Icons.audiotrack_rounded, color: const Color(0xFF3CA9F0)),
      (k: 'tx', name: 'QQ', icon: Icons.chat_bubble_rounded, color: const Color(0xFF31C27C)),
    ];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CloudPlaylistsPage(
          player: widget.player,
          onPlayTrack: widget.onPlayTrack,
        ),
      )),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.07),
              Colors.white.withValues(alpha: 0.02),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_queue_rounded,
                    size: 17, color: Bubble.accent),
                const SizedBox(width: 7),
                const Text(
                  '云端歌单',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                Text(
                  '扫码登录同步',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.4),
                    fontSize: 10.5,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded,
                    size: 16, color: Colors.white.withValues(alpha: 0.35)),
              ],
            ),
            const SizedBox(height: 13),
            Row(
              children: [
                for (final e in entries) ...[
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      decoration: BoxDecoration(
                        color: e.color.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: e.color.withValues(alpha: 0.26)),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: e.color.withValues(alpha: 0.18),
                            ),
                            child: Icon(e.icon, size: 17, color: e.color),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            e.name,
                            style: TextStyle(
                              color: e.color,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (e.k != entries.last.k) const SizedBox(width: 9),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String text, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 12),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF52F0A8), Bubble.accent],
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: _ink,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 7),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                fontSize: 9.5,
                height: 1.5,
                fontWeight: FontWeight.w700,
                color: _dim,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 云端同步结果横幅：有新增时绿色高亮，让用户一眼看到「新增 N 首」；
  /// 无新增时也明确告知已同步，避免误以为自动同步没生效。
  Widget _syncBanner() {
    final hasNew = _newCount > 0;
    final tint = hasNew ? const Color(0xFF5CE8A8) : Colors.white.withValues(alpha: 0.55);
    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 2),
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: hasNew
            ? const Color(0xFF5CE8A8).withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.04),
        border: Border.all(
          color: hasNew
              ? const Color(0xFF5CE8A8).withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.07),
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasNew ? Icons.cloud_download_rounded : Icons.cloud_done_rounded,
            size: 15,
            color: tint,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              hasNew ? '云端已更新 · $_syncNote' : _syncNote,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: hasNew ? FontWeight.w700 : FontWeight.w500,
                color: tint,
              ),
            ),
          ),
          if (_loading)
            SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 2, color: Bubble.accent),
            )
          else
            GestureDetector(
              onTap: _load,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.refresh_rounded, size: 14, color: tint),
              ),
            ),
        ],
      ),
    );
  }

  Widget _loginHint() {
    return Container(
      margin: const EdgeInsets.only(top: 12, bottom: 4),
      padding: const EdgeInsets.fromLTRB(13, 10, 8, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: Colors.white.withValues(alpha: 0.045),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.lock_outline_rounded,
            size: 15,
            color: Colors.white.withValues(alpha: 0.4),
          ),
          const SizedBox(width: 9),
          const Expanded(
            child: Text(
              '未登录，只显示本机歌单；登录后同步汽水账号歌单',
              style: TextStyle(
                fontSize: 11,
                height: 1.4,
                color: Color(0x99FFFFFF),
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              await widget.onLogin();
              final a = await Api.account();
              if (!mounted) return;
              setState(() {
                _acc = a;
              });
              await _load();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: Bubble.accent.withValues(alpha: 0.16),
                border: Border.all(color: Bubble.accent.withValues(alpha: 0.3)),
              ),
              child: Text(
                '登录',
                style: TextStyle(
                  color: Bubble.accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(
    List<QsPlaylist> cloud,
    List<LocalPlaylist> local,
    List<Track> liked,
  ) {
    final items = <Widget>[
      _tile(
        cover: liked.isEmpty ? '' : liked.first.cover,
        title: '我喜欢的音乐',
        count: liked.length,
        icon: Icons.favorite_rounded,
        iconColor: const Color(0xFFFF6B7A),
        onTap: () => _openTracks('我喜欢的音乐', liked),
      ),
      for (final p in cloud)
        _tile(
          cover: p.cover,
          title: p.name,
          count: p.count,
          onTap: () => _openCloud(p),
        ),
      for (final p in local)
        _tile(
          cover: p.cover,
          title: p.name,
          count: p.tracks.length,
          onLongPress: () => _localMenu(p),
          onTap: () => _openTracks(p.name, p.tracks, playlistId: p.id),
        ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 16,
        crossAxisSpacing: 11,
        childAspectRatio: 0.74,
      ),
      itemBuilder: (_, i) => items[i],
    );
  }

  Widget _tile({
    required String cover,
    required String title,
    required int count,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    IconData? icon,
    Color? iconColor,
  }) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x38000000),
                      blurRadius: 12,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (cover.isNotEmpty)
                      Image.network(
                        cover,
                        fit: BoxFit.cover,
                        cacheWidth: 400,
                        errorBuilder: (_, _, _) =>
                            const ColoredBox(color: Color(0xFF1B2420)),
                      )
                    else
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF243029), Color(0xFF151D19)],
                          ),
                        ),
                      ),
                    // 底部压暗，数字才看得清
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00000000), Color(0x99000000)],
                          stops: [0.55, 1],
                        ),
                      ),
                    ),
                    if (icon != null)
                      Center(
                        child: Icon(
                          icon,
                          size: 30,
                          color:
                              iconColor ?? Colors.white.withValues(alpha: 0.7),
                        ),
                      ),
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.38),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.play_arrow_rounded,
                              size: 11,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 1),
                            Text(
                              '$count',
                              style: const TextStyle(
                                fontSize: 9.5,
                                height: 1.3,
                                color: Colors.white,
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
            ),
          ),
          const SizedBox(height: 7),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.8,
              height: 1.3,
              color: Colors.white.withValues(alpha: 0.86),
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            count > 0 ? '$count 首' : '空歌单',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.32),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openCloud(QsPlaylist p) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Center(
        child: CircularProgressIndicator(
          color: Bubble.accent,
          strokeWidth: 2.4,
        ),
      ),
    );
    final tracks = await Api.playlistTracks(
      p.id,
      ownerId: p.ownerId,
      total: p.count,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    _openTracks(p.name, tracks);
  }

  void _openTracks(String title, List<Track> tracks, {String? playlistId}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _PlaylistTracksPage(
          title: title,
          tracks: tracks,
          player: widget.player,
          onPlay: widget.onPlayTrack,
          playlistId: playlistId,
        ),
      ),
    );
  }

  void _createLocal() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => _NameDialog(
        title: '新建歌单',
        hint: '歌单名称',
        confirm: '创建',
        ctrl: ctrl,
        onSubmit: () {
          PlaylistStore.instance.create(ctrl.text);
          Navigator.pop(ctx);
        },
      ),
    );
  }

  void _localMenu(LocalPlaylist p) {
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF1A231E),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.42),
                        ),
                      ),
                    ),
                    Text(
                      '${p.tracks.length} 首',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.3),
                      ),
                    ),
                  ],
                ),
              ),
              _menuRow(Icons.edit_outlined, '重命名', () {
                Navigator.pop(context);
                final ctrl = TextEditingController(text: p.name);
                showDialog(
                  context: context,
                  builder: (ctx) => _NameDialog(
                    title: '重命名',
                    hint: '歌单名称',
                    confirm: '保存',
                    ctrl: ctrl,
                    onSubmit: () {
                      PlaylistStore.instance.rename(p.id, ctrl.text);
                      Navigator.pop(ctx);
                    },
                  ),
                );
              }),
              _menuRow(Icons.delete_outline_rounded, '删除歌单', () {
                PlaylistStore.instance.delete(p.id);
                Navigator.pop(context);
              }, danger: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuRow(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool danger = false,
  }) {
    final c = danger ? const Color(0xFFFF7B7B) : Colors.white;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 18, color: c.withValues(alpha: 0.85)),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.withValues(alpha: 0.9),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 组件

class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) {
    return const CsBackdrop();
  }
}

class _IconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;
  const _IconBtn({required this.icon, this.onTap, this.busy = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.07),
          border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
        ),
        child: busy
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Bubble.accent,
                ),
              )
            : Icon(icon, size: 17, color: Colors.white.withValues(alpha: 0.85)),
      ),
    );
  }
}

/// 顶部概览：三个数字
class _Summary extends StatelessWidget {
  final bool logged;
  final int local;
  final int cloud;
  final int liked;
  const _Summary({
    required this.logged,
    required this.local,
    required this.cloud,
    required this.liked,
  });

  @override
  Widget build(BuildContext context) {
    return CsGlass(
      radius: 20,
      padding: const EdgeInsets.symmetric(vertical: 14),
      fill: Colors.white.withValues(alpha: 0.05),
      border: Cs.seed.withValues(alpha: 0.16),
      child: Row(
        children: [
          _cell('${local + cloud}', '个歌单'),
          _line(),
          _cell('$liked', '首喜欢'),
          _line(),
          _cell(logged ? '已连接' : '未登录', '汽水账号', small: true),
        ],
      ),
    );
  }

  Widget _cell(String v, String label, {bool small = false}) => Expanded(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          v,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: small ? 13 : 18,
            height: 1.2,
            fontWeight: FontWeight.w800,
            color: small ? Colors.white.withValues(alpha: 0.72) : Colors.white,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            height: 1.2,
            color: Colors.white.withValues(alpha: 0.34),
          ),
        ),
      ],
    ),
  );

  Widget _line() => Container(
    width: 0.6,
    height: 24,
    color: Colors.white.withValues(alpha: 0.07),
  );
}

/// 歌单里的曲目列表
class _PlaylistTracksPage extends StatefulWidget {
  final String title;
  final List<Track> tracks;
  final MusicPlayer player;
  final VoidCallback onPlay;

  /// 非空表示这是「本机歌单」详情：长按曲目可以删掉它。
  final String? playlistId;

  const _PlaylistTracksPage({
    required this.title,
    required this.tracks,
    required this.player,
    required this.onPlay,
    this.playlistId,
  });

  @override
  State<_PlaylistTracksPage> createState() => _PlaylistTracksPageState();
}

class _PlaylistTracksPageState extends State<_PlaylistTracksPage> {
  late List<Track> _tracks = [...widget.tracks];

  Future<void> _playFrom(int i) async {
    HapticFeedback.selectionClick();
    await widget.player.setQueue(_tracks, startIndex: i);
    widget.onPlay();
  }

  /// 本机歌单：长按曲目 → 确认后从歌单里删掉
  Future<void> _removeTrack(Track t) async {
    final id = widget.playlistId;
    if (id == null) return;
    HapticFeedback.mediumImpact();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF242426),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('从歌单中删除？',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text('「${t.name}」会从「${widget.title}」里移除，不影响收藏。',
            style: const TextStyle(
                fontSize: 13, height: 1.5, color: Color(0xFFAEAEB2))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: Color(0xFFAEAEB2))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除',
                style: TextStyle(
                    color: Color(0xFFFF6B7A), fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    PlaylistStore.instance.removeTrack(id, t.id);
    if (!mounted) return;
    setState(() => _tracks = [..._tracks]..removeWhere((e) => e.id == t.id));
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _tracks;
    return Scaffold(
      backgroundColor: Cs.sLowest,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleSpacing: 0,
        leadingWidth: 52,
        leading: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Center(
            child: _IconBtn(
              icon: Icons.arrow_back_ios_new_rounded,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 16.5,
                height: 1.15,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '${tracks.length} 首',
              style: const TextStyle(
                fontSize: 10,
                height: 1.1,
                color: Color(0x80FFFFFF),
              ),
            ),
          ],
        ),
        actions: [
          if (tracks.isNotEmpty)
            _IconBtn(icon: Icons.play_arrow_rounded, onTap: () => _playFrom(0)),
          const SizedBox(width: 12),
        ],
      ),
      body: Stack(
        children: [
          const _Backdrop(),
          if (tracks.isEmpty)
            const Center(
              child: Text(
                '歌单还是空的',
                style: TextStyle(fontSize: 13, color: Color(0x66FFFFFF)),
              ),
            )
          else
            ListView.separated(
              padding: EdgeInsets.fromLTRB(
                12,
                MediaQuery.of(context).padding.top + 62,
                12,
                24,
              ),
              itemCount: tracks.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                thickness: 0.5,
                indent: 54,
                endIndent: 12,
                color: Colors.white.withValues(alpha: 0.045),
              ),
              itemBuilder: (_, i) {
                final t = tracks[i];
                return ListenableBuilder(
                  listenable: widget.player,
                  builder: (_, _) {
                    final playing = widget.player.current?.id == t.id;
                    return _row(t, i, playing);
                  },
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _row(Track t, int i, bool playing) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _playFrom(i),
      onLongPress: widget.playlistId == null ? null : () => _removeTrack(t),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
        decoration: playing
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(
                  colors: [
                    Bubble.accent.withValues(alpha: 0.10),
                    Bubble.accent.withValues(alpha: 0.01),
                  ],
                ),
              )
            : null,
        child: Row(
          children: [
            SizedBox(
              width: 26,
              child: Center(
                child: playing
                    ? Icon(
                        Icons.graphic_eq_rounded,
                        size: 15,
                        color: Bubble.accent,
                      )
                    : Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.white.withValues(alpha: 0.3),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 40,
                height: 40,
                child: t.cover.isEmpty
                    ? const ColoredBox(color: Color(0xFF1B2420))
                    : Image.network(
                        t.cover,
                        fit: BoxFit.cover,
                        cacheWidth: 120,
                        errorBuilder: (_, _, _) =>
                            const ColoredBox(color: Color(0xFF1B2420)),
                      ),
              ),
            ),
            const SizedBox(width: 11),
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
                      fontSize: 13.8,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: playing ? Bubble.accent : Colors.white,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    t.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      color: Colors.white.withValues(alpha: 0.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.play_arrow_rounded,
              size: 18,
              color: Colors.white.withValues(alpha: 0.24),
            ),
          ],
        ),
      ),
    );
  }
}

/// 新建 / 重命名歌单的输入框
class _NameDialog extends StatelessWidget {
  final String title;
  final String hint;
  final String confirm;
  final TextEditingController ctrl;
  final VoidCallback onSubmit;
  const _NameDialog({
    required this.title,
    required this.hint,
    required this.confirm,
    required this.ctrl,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF18211C),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Colors.black.withValues(alpha: 0.28),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: TextField(
                controller: ctrl,
                autofocus: true,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: const TextStyle(
                    fontSize: 13,
                    color: Color(0x59FFFFFF),
                  ),
                  border: InputBorder.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    '取消',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                TextButton(
                  onPressed: onSubmit,
                  style: TextButton.styleFrom(foregroundColor: Bubble.accent),
                  child: Text(
                    confirm,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 打开「我的」入口时用到的精致头部（头像左、昵称右、下方账号歌单）
class MineHeader extends StatelessWidget {
  final QsAccount account;
  final VoidCallback onTap;
  final Future<void> Function() onLogin;
  const MineHeader({
    super.key,
    required this.account,
    required this.onTap,
    required this.onLogin,
  });

  @override
  Widget build(BuildContext context) {
    final hasAvatar = account.loggedIn && account.avatar.isNotEmpty;
    return GestureDetector(
      onTap: account.loggedIn ? onTap : onLogin,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF23392F), Color(0xFF14211B)],
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                  width: 1.4,
                ),
                image: hasAvatar
                    ? DecorationImage(
                        image: NetworkImage(account.avatar),
                        fit: BoxFit.cover,
                      )
                    : null,
              ),
              child: hasAvatar
                  ? null
                  : Icon(
                      Icons.person_rounded,
                      size: 28,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    account.loggedIn
                        ? (account.nickname.isEmpty ? '汽水用户' : account.nickname)
                        : '未登录',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    account.loggedIn ? '汽水账号已接入 · 歌单按设备隔离' : '登录后按账号同步汽水歌单',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.52),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ],
        ),
      ),
    );
  }
}

/// 供「我的」页复用的歌单行（只显示前 4 个 + 查看全部）
class MinePlaylistsPreview extends StatelessWidget {
  final List<QsPlaylist> playlists;
  final VoidCallback onMore;
  final void Function(QsPlaylist) onTap;
  const MinePlaylistsPreview({
    super.key,
    required this.playlists,
    required this.onMore,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (playlists.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: Text(
            '暂无汽水歌单',
            style: TextStyle(fontSize: 12, color: Color(0x66FFFFFF)),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final p in playlists.take(4))
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            onTap: () => onTap(p),
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 42,
                height: 42,
                child: p.cover.isEmpty
                    ? const ColoredBox(color: Color(0xFF2A332E))
                    : Image.network(
                        p.cover,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            const ColoredBox(color: Color(0xFF2A332E)),
                      ),
              ),
            ),
            title: Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5),
            ),
            subtitle: Text(
              '${p.count} 首',
              style: const TextStyle(fontSize: 10.5, color: Bubble.textDim),
            ),
            trailing: const Icon(
              Icons.play_circle_outline_rounded,
              size: 20,
              color: Color(0x66FFFFFF),
            ),
          ),
        TextButton(
          onPressed: onMore,
          child: Text(
            '查看全部歌单',
            style: TextStyle(fontSize: 12, color: Bubble.accent),
          ),
        ),
      ],
    );
  }
}

/// 从别的页面（搜索等）直接打开一张本机歌单。
void openLocalPlaylistPage(
  BuildContext context, {
  required String title,
  required List<Track> tracks,
  required MusicPlayer player,
  String? playlistId,
  VoidCallback? onPlay,
}) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => _PlaylistTracksPage(
        title: title,
        tracks: tracks,
        player: player,
        onPlay: onPlay ?? () {},
        playlistId: playlistId,
      ),
    ),
  );
}

/// 底栏样式切换条：原生底栏（默认） / 玻璃底栏。
/// 放在「我的歌单」页底部，切换后 Free 播放页底栏实时生效。
class _BottomBarStyleSwitch extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BottomBarStyle>(
      valueListenable: BottomBarStyleService.instance.notifier,
      builder: (context, style, _) {
        final isGlass = style == BottomBarStyle.glass;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Cs.sContainer.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(Cs.rPill),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.dashboard_customize_rounded,
                  size: 16, color: Colors.white.withValues(alpha: 0.55)),
              const SizedBox(width: 8),
              const Text('播放页底栏',
                  style: TextStyle(
                      fontSize: 12, color: Colors.white70)),
              const Spacer(),
              _seg(context, '原生', false, isGlass),
              const SizedBox(width: 4),
              _seg(context, '玻璃', true, isGlass),
            ],
          ),
        );
      },
    );
  }

  Widget _seg(BuildContext context, String label, bool glass, bool isGlass) {
    final selected = isGlass == glass;
    return GestureDetector(
      onTap: () => BottomBarStyleService.instance
          .set(glass ? BottomBarStyle.glass : BottomBarStyle.native),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Bubble.accent : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(Cs.rPill),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : Colors.white.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }
}
