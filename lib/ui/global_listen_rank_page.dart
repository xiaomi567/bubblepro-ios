import 'dart:math';

import 'package:flutter/material.dart';

import '../core/api.dart';
import 'cyshine.dart';

/// 「大家都在听」全服榜单。
///
/// 云更新自动同步全服：服务端把每个账号的听歌快照实时落盘并软链到静态目录，
/// 本页拉取原始数据后在客户端聚合——按「在线听歌时长」从高到低排序，展示
/// 带头像的账号、累计时长、该账号听得最多的一首歌，并配一句音乐小寄语。
class GlobalListenRankPage extends StatefulWidget {
  const GlobalListenRankPage({super.key});

  @override
  State<GlobalListenRankPage> createState() => _GlobalListenRankPageState();
}

class _GlobalListenRankPageState extends State<GlobalListenRankPage> {
  static const List<String> _quotes = [
    '把心事交给旋律，在音乐里慢慢喜欢这个世界',
    '耳机一戴，世界归于旋律，愿你也遇到同频的人',
    '每一分钟的听歌时长，都是独属于你的浪漫',
    '音乐接住情绪，陪你走过朝暮与四季',
    '时光藏在音符里，继续和音乐奔赴下一程',
    '那些安静听歌的时刻，都是音乐在温柔陪伴',
    '此刻你听的这首歌，也许正有人和你一起循环',
    '用一首歌的时间，和自己好好相处一会儿',
  ];

  bool _loading = true;
  String? _error;
  List<_Row> _rows = const [];
  int _totalListeners = 0;
  final Random _rand = Random();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final data = await Api.listenBoard();
    if (!mounted) return;
    if (data == null || data.isEmpty) {
      setState(() {
        _loading = false;
        _error = '暂时拿不到全服榜单，稍后再试';
      });
      return;
    }
    final rows = <_Row>[];
    for (final e in data.entries) {
      if (e.value is! Map) continue;
      final m = e.value as Map;
      final total = (m['total'] as num?)?.toDouble() ?? 0;
      if (total <= 0) continue; // 没听过的不上榜
      final nick = '${m['nick'] ?? ''}';
      final avatar = '${m['avatar'] ?? ''}';
      // 听得最多的一首歌：songs 里 s（累计秒数）最大的那首。
      String topName = '';
      String topArtist = '';
      var topSec = 0.0;
      final songs = m['songs'];
      if (songs is Map) {
        for (final se in songs.entries) {
          if (se.value is! Map) continue;
          final sm = se.value as Map;
          final s = (sm['s'] as num?)?.toDouble() ?? 0;
          if (s > topSec) {
            topSec = s;
            topName = '${sm['n'] ?? ''}';
            topArtist = '${sm['a'] ?? ''}';
          }
        }
      }
      rows.add(_Row(
        uid: '${e.key}',
        nick: nick.isEmpty ? '匿名听众' : nick,
        avatar: avatar,
        total: total,
        songName: topName,
        songArtist: topArtist,
        songSec: topSec,
      ));
    }
    rows.sort((a, b) => b.total.compareTo(a.total));
    setState(() {
      _loading = false;
      _rows = List.unmodifiable(rows.take(50));
      _totalListeners = rows.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: Stack(
        children: [
          // 当前播放封面模糊图背景（无封面时露出底层渐变兜底）
          const Positioned.fill(child: CsBackdrop(tint: Color(0xFF16A97A))),
          Positioned.fill(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x6E10231C), Color(0x8E0C1210), Color(0xCC08090A)],
                  stops: [0, 0.42, 1],
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _header(),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 16, 12),
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.maybePop(context),
            child: Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: const Icon(Icons.arrow_back_ios_new_rounded,
                  size: 16, color: Colors.white),
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('大家都在听',
                    style: TextStyle(
                        fontSize: 19,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2)),
                SizedBox(height: 2),
                Text('全服在线听歌时长榜 · 自动同步',
                    style: TextStyle(
                        fontSize: 11.5, color: Color(0x8CFFFFFF), height: 1.4)),
              ],
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _loading ? null : _load,
            child: Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
              child: Icon(Icons.refresh_rounded,
                  size: 18, color: Colors.white.withValues(alpha: 0.8)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: Cs.seed),
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded,
                size: 38, color: Colors.white.withValues(alpha: 0.3)),
            const SizedBox(height: 12),
            Text(_error!,
                style: TextStyle(
                    fontSize: 13, color: Colors.white.withValues(alpha: 0.55))),
            const SizedBox(height: 14),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_rows.isEmpty) {
      return Center(
        child: Text('还没有全服听歌数据，先播一首吧',
            style: TextStyle(
                fontSize: 13, color: Colors.white.withValues(alpha: 0.5))),
      );
    }
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 28),
      itemCount: _rows.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) return _summary();
        return _rowCard(i - 1, _rows[i - 1]);
      },
    );
  }

  Widget _summary() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1B3A2E), Color(0xFF132420)],
        ),
        border: Border.all(color: Cs.seed.withValues(alpha: 0.18)),
      ),
      child: Row(
        children: [
          Icon(Icons.groups_rounded, size: 18, color: Cs.seed),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '全服 $_totalListeners 位听众正在用气泡水听歌',
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          Text('实时',
              style: TextStyle(
                  fontSize: 10.5, color: Cs.seed.withValues(alpha: 0.85))),
        ],
      ),
    );
  }

  Widget _rowCard(int rank, _Row r) {
    final medal = <Color>[
      const Color(0xFFFFD54F),
      const Color(0xFFCFD8DC),
      const Color(0xFFD19A66),
    ];
    final rankColor = rank < 3 ? medal[rank] : Colors.white.withValues(alpha: 0.34);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: rank < 3
            ? Cs.seed.withValues(alpha: 0.07)
            : Colors.white.withValues(alpha: 0.04),
        border: Border.all(
          color: rank < 3
              ? Cs.seed.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${rank + 1}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: rankColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _avatar(r.avatar, r.nick),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.nick,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '累计在线听歌 ${_duration(r.total)}',
                      style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.5)),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: Cs.seed.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _duration(r.total),
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Cs.seedSoft),
                ),
              ),
            ],
          ),
          if (r.songName.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.035),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.equalizer_rounded,
                      size: 15, color: Cs.seed.withValues(alpha: 0.8)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('听得最多',
                            style: TextStyle(
                                fontSize: 9.5,
                                color: Colors.white.withValues(alpha: 0.4))),
                        const SizedBox(height: 2),
                        Text(
                          '${r.songName}${r.songArtist.isEmpty ? '' : ' - ${r.songArtist}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '“${_quotes[(rank + _rand.nextInt(_quotes.length)) % _quotes.length]}”',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.5,
              color: Colors.white.withValues(alpha: 0.42),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatar(String url, String nick) {
    return ClipOval(
      child: SizedBox(
        width: 34,
        height: 34,
        child: url.isEmpty
            ? Container(
                color: Cs.seed.withValues(alpha: 0.2),
                alignment: Alignment.center,
                child: Text(
                  nick.isEmpty ? '听' : nick.substring(0, 1),
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Cs.seedSoft),
                ),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: Cs.seed.withValues(alpha: 0.2),
                  alignment: Alignment.center,
                  child: Text(
                    nick.isEmpty ? '听' : nick.substring(0, 1),
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Cs.seedSoft),
                  ),
                ),
              ),
      ),
    );
  }

  static String _duration(double seconds) {
    final t = seconds.round();
    if (t < 60) return '$t 秒';
    final h = t ~/ 3600;
    final m = (t % 3600) ~/ 60;
    if (h <= 0) return '$m 分钟';
    return m == 0 ? '$h 小时' : '$h 小时 $m 分';
  }
}

class _Row {
  final String uid;
  final String nick;
  final String avatar;
  final double total;
  final String songName;
  final String songArtist;
  final double songSec;

  const _Row({
    required this.uid,
    required this.nick,
    required this.avatar,
    required this.total,
    required this.songName,
    required this.songArtist,
    required this.songSec,
  });
}
