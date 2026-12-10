import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'cyshine.dart';
import 'download_page.dart';

/// 汽水灰歌曲。
///
/// 两个明确的层级，避免一进来就狂扫几百首：
///   ① 歌单层：只列「自己建的」汽水歌单（收藏别人的不出现），不做任何探测；
///   ② 歌单内：点进去才拉这个歌单的曲目，分批探测哪些已经灰掉。
/// 顶部搜索框跨全部自有歌单找灰歌（同样只在用户主动搜索时才扫）。
class GraySongsPage extends StatefulWidget {
  final MusicPlayer player;
  final QsAccount account;
  final Future<void> Function()? onLogin;

  const GraySongsPage({
    super.key,
    required this.player,
    required this.account,
    this.onLogin,
  });

  @override
  State<GraySongsPage> createState() => _GraySongsPageState();
}

class _GraySongsPageState extends State<GraySongsPage> {
  final _ctrl = TextEditingController();

  bool _loading = true;
  String _err = '';
  List<QsPlaylist> _lists = const [];

  // 搜索模式
  bool _searching = false;
  List<Track>? _results;
  int _scanDone = 0;
  int _scanTotal = 0;
  String _stage = '';

  @override
  void initState() {
    super.initState();
    _loadLists();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadLists() async {
    if (!widget.account.loggedIn) {
      setState(() {
        _loading = false;
        _err = '需要先登录汽水账号，才能读取你收藏的灰歌';
      });
      return;
    }
    setState(() {
      _loading = true;
      _err = '';
      _searching = false;
      _results = null;
    });
    try {
      final all = await Api.playlists();
      // 只留自己建的：收藏来的别人歌单在灰歌场景里没意义
      final mine = all.where((e) => e.owned).toList();
      if (!mounted) return;
      setState(() {
        _lists = mine;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _err = '$e';
      });
    }
  }

  /// 全汽水搜灰歌：两路一起要
  ///   ① 汽水全库搜索（不受「自己建的歌单」限制，别人的 / 公开的也能搜到）；
  ///   ② 自有歌单里的曲目（补齐搜不到的私藏，比如下架但还在歌单里的）。
  /// 合并去重后统一探测，只留下真的灰掉、播不了的那些。
  Future<void> _search() async {
    final kw = _ctrl.text.trim();
    if (kw.isEmpty) {
      setState(() {
        _searching = false;
        _results = null;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _results = null;
      _scanDone = 0;
      _scanTotal = 0;
      _stage = '正在搜索全汽水…';
    });
    try {
      // ① 汽水全库：走服务端网关的搜索，不依赖账号歌单
      final onlineF = Api.search(kw, limit: 40).catchError((_) => <Track>[]);

      // ② 自有歌单：并发读取，边读边更新进度
      final mineF = () async {
        final out = <Track>[];
        final seen = <String>{};
        for (final p in _lists) {
          if (!mounted) break;
          setState(() => _stage = '正在读取「${p.name}」…');
          try {
            final ts = await Api.playlistTracks(p.id, total: p.count);
            for (final t in ts) {
              if (t.id.isNotEmpty && seen.add(t.id)) out.add(t);
            }
          } catch (_) {}
        }
        return out;
      }();

      final online = await onlineF;
      if (!mounted) return;
      if (online.isNotEmpty) {
        setState(() => _stage = '全汽水搜到 ${online.length} 首，正在读取歌单…');
      }
      final mine = await mineF;
      if (!mounted) return;

      final all = <Track>[];
      final seen = <String>{};
      for (final t in [...online, ...mine]) {
        if (t.id.isNotEmpty && seen.add(t.id)) all.add(t);
      }

      setState(() {
        _stage = '正在检测 ${all.length} 首…';
        _scanTotal = all.length;
      });
      final gray = await _probeGray(all);
      if (!mounted) return;
      final q = kw.toLowerCase();
      final hit = gray.where((t) {
        return t.name.toLowerCase().contains(q) ||
            t.artist.toLowerCase().contains(q) ||
            t.album.toLowerCase().contains(q);
      }).toList();
      setState(() {
        _results = hit;
        _searching = false;
        _stage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _stage = '';
        _err = '$e';
      });
    }
  }

  /// 探测并挑出灰掉的曲目；带进度回调。
  Future<List<Track>> _probeGray(List<Track> tracks) async {
    final ok = await Api.probePlayable(
      [for (final t in tracks) t.id],
      onProgress: (done, total) {
        if (!mounted) return;
        setState(() {
          _scanDone = done;
          _scanTotal = total;
          _stage = '已检测 $done / $total';
        });
      },
    );
    return [
      for (final t in tracks)
        if (ok[t.id] == false)
          Track(
            id: t.id,
            name: t.name,
            artist: t.artist,
            album: t.album,
            cover: t.cover,
            duration: t.duration,
            source: 'qs',
          ),
    ];
  }

  void _openList(QsPlaylist p) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GrayPlaylistPage(player: widget.player, list: p),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: Stack(
        children: [
          const Positioned.fill(child: CsBackdrop(tint: Color(0xFF7C8A96))),
          SafeArea(
            child: Column(
              children: [
                _bar(),
                if (!_loading && _err.isEmpty) _searchBar(),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar() => Padding(
        padding: const EdgeInsets.fromLTRB(6, 2, 16, 2),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
              color: const Color(0xE6FFFFFF),
            ),
            const Text('汽水灰歌曲',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2)),
            const Spacer(),
            if (!_loading)
              GestureDetector(
                onTap: () {
                  _ctrl.clear();
                  _loadLists();
                },
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.refresh_rounded,
                          size: 14,
                          color: Colors.white.withValues(alpha: 0.7)),
                      const SizedBox(width: 5),
                      Text('刷新',
                          style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.7))),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: Container(
                height: 42,
                padding: const EdgeInsets.only(left: 12, right: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(13),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded,
                        size: 18, color: Colors.white.withValues(alpha: 0.45)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _search(),
                        style: const TextStyle(fontSize: 13.5),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: '搜索所有歌单里的灰歌',
                          hintStyle: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.32)),
                        ),
                      ),
                    ),
                    if (_ctrl.text.isNotEmpty)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _ctrl.clear();
                          setState(() {
                            _results = null;
                            _searching = false;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(Icons.close_rounded,
                              size: 16,
                              color: Colors.white.withValues(alpha: 0.4)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _searching ? null : _search,
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 15),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Cs.seed.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(13),
                  border:
                      Border.all(color: Cs.seed.withValues(alpha: 0.35)),
                ),
                child: Text('搜索',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Cs.seed)),
              ),
            ),
          ],
        ),
      );

  Widget _body() {
    if (_loading) return _loadingBody();
    if (_err.isNotEmpty) return _errBody();
    if (_searching) return _searchingBody();
    if (_results != null) return _resultBody();
    return _listBody();
  }

  Widget _loadingBody() => Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2.4, color: Cs.seed),
        ),
      );

  Widget _searchingBody() {
    final p = _scanTotal <= 0 ? null : _scanDone / _scanTotal;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 44),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                  strokeWidth: 2.4, color: Cs.seed),
            ),
            const SizedBox(height: 16),
            Text(_stage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12.5, color: Color(0xA6FFFFFF))),
            if (p != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: p,
                  minHeight: 4,
                  backgroundColor: const Color(0x1FFFFFFF),
                  valueColor: AlwaysStoppedAnimation(Cs.seed),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text('只读探测，不取流也不会产生播放记录',
                style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.34))),
          ],
        ),
      ),
    );
  }

  Widget _errBody() => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded,
                  size: 38, color: Colors.white.withValues(alpha: 0.22)),
              const SizedBox(height: 14),
              Text(_err,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13, height: 1.5, color: Color(0xB3FFFFFF))),
              const SizedBox(height: 16),
              if (!widget.account.loggedIn && widget.onLogin != null)
                FilledButton(
                  onPressed: () async {
                    await widget.onLogin!();
                    if (!mounted) return;
                    _loadLists();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: Cs.seed,
                    foregroundColor: const Color(0xFF06251A),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('去登录',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                )
              else
                OutlinedButton(
                  onPressed: _loadLists,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Cs.seed,
                    side: BorderSide(color: Cs.seed.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('重试'),
                ),
            ],
          ),
        ),
      );

  /// 歌单层：只列歌单，不做任何检测。
  Widget _listBody() {
    if (_lists.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.queue_music_rounded,
                size: 40, color: Colors.white.withValues(alpha: 0.2)),
            const SizedBox(height: 14),
            const Text('没有找到你自建的歌单',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('收藏别人的歌单不在这里显示',
                style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.4))),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline_rounded,
                  size: 15, color: Colors.white.withValues(alpha: 0.5)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '点进歌单才会检测灰歌；只列你自己建的 ${_lists.length} 个歌单',
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.45,
                      color: Colors.white.withValues(alpha: 0.5)),
                ),
              ),
            ],
          ),
        ),
        for (final p in _lists) _listTile(p),
      ],
    );
  }

  Widget _listTile(QsPlaylist p) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openList(p),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: Colors.white.withValues(alpha: 0.055)),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  width: 50,
                  height: 50,
                  child: p.cover.isEmpty
                      ? const ColoredBox(color: Color(0xFF232326))
                      : Image.network(p.cover,
                          fit: BoxFit.cover,
                          cacheWidth: 150,
                          errorBuilder: (_, _, _) =>
                              const ColoredBox(color: Color(0xFF232326))),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14,
                            height: 1.25,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text('${p.count} 首 · 点进去检测灰歌',
                        style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.34))),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 19, color: Colors.white.withValues(alpha: 0.24)),
            ],
          ),
        ),
      );

  /// 搜索结果层
  Widget _resultBody() {
    final list = _results ?? const <Track>[];
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified_rounded,
                size: 38, color: Cs.seed.withValues(alpha: 0.6)),
            const SizedBox(height: 12),
            const Text('没搜到灰歌',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('扫了 $_scanTotal 首，没有匹配「${_ctrl.text.trim()}」的灰歌',
                style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.4))),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
          child: Text(
            '在 $_scanTotal 首里找到 ${list.length} 首灰歌',
            style: TextStyle(
                fontSize: 11, color: Colors.white.withValues(alpha: 0.4)),
          ),
        ),
        for (final t in list) GrayRow(track: t, player: widget.player),
      ],
    );
  }
}

/// 单个歌单的灰歌：点进来才检测，只扫这一张。
class GrayPlaylistPage extends StatefulWidget {
  final MusicPlayer player;
  final QsPlaylist list;

  const GrayPlaylistPage({
    super.key,
    required this.player,
    required this.list,
  });

  @override
  State<GrayPlaylistPage> createState() => _GrayPlaylistPageState();
}

class _GrayPlaylistPageState extends State<GrayPlaylistPage> {
  final _ctrl = TextEditingController();

  bool _loading = true;
  String _err = '';
  String _stage = '正在读取歌单…';
  int _done = 0;
  int _total = 0;
  List<Track> _gray = const [];

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _err = '';
      _done = 0;
      _total = 0;
      _stage = '正在读取「${widget.list.name}」…';
    });
    try {
      final tracks = await Api.playlistTracks(
        widget.list.id,
        total: widget.list.count,
      );
      if (!mounted) return;
      if (tracks.isEmpty) {
        setState(() {
          _loading = false;
          _gray = const [];
        });
        return;
      }
      setState(() {
        _total = tracks.length;
        _stage = '正在检测 ${tracks.length} 首…';
      });
      final ok = await Api.probePlayable(
        [for (final t in tracks) t.id],
        onProgress: (d, total) {
          if (!mounted) return;
          setState(() {
            _done = d;
            _total = total;
            _stage = '已检测 $d / $total';
          });
        },
      );
      final gray = <Track>[
        for (final t in tracks)
          if (ok[t.id] == false)
            Track(
              id: t.id,
              name: t.name,
              artist: t.artist,
              album: t.album,
              cover: t.cover,
              duration: t.duration,
              source: 'qs',
            ),
      ];
      if (!mounted) return;
      setState(() {
        _gray = gray;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _err = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: Stack(
        children: [
          const Positioned.fill(child: CsBackdrop(tint: Color(0xFF7C8A96))),
          SafeArea(
            child: Column(
              children: [
                _bar(),
                if (!_loading && _err.isEmpty && _gray.isNotEmpty)
                  _filterBar(),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar() => Padding(
        padding: const EdgeInsets.fromLTRB(6, 2, 16, 2),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
              color: const Color(0xE6FFFFFF),
            ),
            Expanded(
              child: Text(widget.list.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2)),
            ),
            if (!_loading)
              GestureDetector(
                onTap: _scan,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.refresh_rounded,
                          size: 14,
                          color: Colors.white.withValues(alpha: 0.7)),
                      const SizedBox(width: 5),
                      Text('重测',
                          style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.7))),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );

  /// 本歌单内的关键词过滤（本地过滤，不重新探测）
  Widget _filterBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.055),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded,
                  size: 17, color: Colors.white.withValues(alpha: 0.45)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '在这个歌单的灰歌里搜',
                    hintStyle: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.32)),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _body() {
    if (_loading) {
      final p = _total <= 0 ? null : _done / _total;
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 44),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                    strokeWidth: 2.4, color: Cs.seed),
              ),
              const SizedBox(height: 16),
              Text(_stage,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 12.5, color: Color(0xA6FFFFFF))),
              if (p != null) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: p,
                    minHeight: 4,
                    backgroundColor: const Color(0x1FFFFFFF),
                    valueColor: AlwaysStoppedAnimation(Cs.seed),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (_err.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded,
                  size: 36, color: Colors.white.withValues(alpha: 0.22)),
              const SizedBox(height: 12),
              Text(_err,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 12.5, height: 1.5, color: Color(0xB3FFFFFF))),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _scan,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Cs.seed,
                  side: BorderSide(color: Cs.seed.withValues(alpha: 0.4)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_gray.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified_rounded,
                size: 40, color: Cs.seed.withValues(alpha: 0.6)),
            const SizedBox(height: 14),
            const Text('这个歌单没有灰掉的歌',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('扫了 $_total 首，全部都能播',
                style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.4))),
          ],
        ),
      );
    }
    final q = _ctrl.text.trim().toLowerCase();
    final list = q.isEmpty
        ? _gray
        : _gray
            .where((t) =>
                t.name.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.album.toLowerCase().contains(q))
            .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline_rounded,
                  size: 15, color: Colors.white.withValues(alpha: 0.5)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '共 ${_gray.length} 首灰歌（扫了 $_total 首）。'
                  '下载会去其它音源找同一首，音质可自选',
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.45,
                      color: Colors.white.withValues(alpha: 0.5)),
                ),
              ),
            ],
          ),
        ),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(
              child: Text('没有匹配的灰歌',
                  style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.white.withValues(alpha: 0.36))),
            ),
          )
        else
          for (final t in list) GrayRow(track: t, player: widget.player),
      ],
    );
  }
}

/// 灰歌行：点「下载」进下载页（灰歌固定走其它音源 + 可选音质）。
class GrayRow extends StatelessWidget {
  final Track track;
  final MusicPlayer player;

  const GrayRow({super.key, required this.track, required this.player});

  @override
  Widget build(BuildContext context) {
    final t = track;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DownloadPage(
            track: t,
            player: player,
            fallback: true,
          ),
        ));
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 46,
                height: 46,
                child: t.cover.isEmpty
                    ? const ColoredBox(color: Color(0xFF232326))
                    : ColorFiltered(
                        colorFilter: const ColorFilter.matrix([
                          0.42, 0.42, 0.42, 0, 12,
                          0.42, 0.42, 0.42, 0, 12,
                          0.42, 0.42, 0.42, 0, 12,
                          0, 0, 0, 1, 0,
                        ]),
                        child: Image.network(t.cover,
                            fit: BoxFit.cover,
                            cacheWidth: 140,
                            errorBuilder: (_, _, _) =>
                                const ColoredBox(color: Color(0xFF232326))),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13.8,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.72))),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text('灰',
                            style: TextStyle(
                                fontSize: 8.5,
                                height: 1.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white.withValues(alpha: 0.62))),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          t.artist.isEmpty ? '未知歌手' : t.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withValues(alpha: 0.34)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(
                color: Cs.seed.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: Cs.seed.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Icon(Icons.download_rounded, size: 13, color: Cs.seed),
                  SizedBox(width: 4),
                  Text('下载',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Cs.seed)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
