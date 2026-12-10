import 'dart:math';

import 'package:flutter/material.dart';

import '../core/listen_stats.dart';
import 'cyshine.dart';

/// 气泡水听歌榜：本机累计的收听数据（总时长 / 最常听 / 听歌时段）。
///
/// 数据全部来自本机 [ListenStats]，从第一次开始播放算起，不上传、不跨设备。
class ListenRankPage extends StatefulWidget {
  const ListenRankPage({super.key});

  @override
  State<ListenRankPage> createState() => _ListenRankPageState();
}

class _ListenRankPageState extends State<ListenRankPage> {
  static const List<String> _quotes = [
    '那些安静听歌的时刻，都是音乐在温柔陪伴你',
    '耳机一戴，世界归于旋律，感谢与气泡水相遇',
    '每一分钟的听歌时长，都是独属于你的浪漫',
    '音乐接住你的情绪，陪你走过朝暮与四季',
    '把心事交给旋律，在气泡水慢慢听喜欢的歌',
    '时光藏在音符里，继续和音乐奔赴下一程',
  ];

  final Random _rand = Random();
  int _quote = 0;

  @override
  void initState() {
    super.initState();
    _quote = _rand.nextInt(_quotes.length);
    // 进页面再补一次读取：后台统计可能刚写入
    ListenStats.instance.load();
  }

  void _nextQuote() {
    var n = _rand.nextInt(_quotes.length);
    if (n == _quote) n = (n + 1) % _quotes.length;
    setState(() => _quote = n);
  }

  @override
  Widget build(BuildContext context) {
    final stats = ListenStats.instance;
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
          child: ListenableBuilder(
            listenable: stats,
            builder: (context, _) {
              return CustomScrollView(
                physics: const BouncingScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _header()),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        _heroCard(stats),
                        const SizedBox(height: 14),
                        _quoteCard(),
                        const SizedBox(height: 14),
                        _topSongsCard(stats),
                        const SizedBox(height: 14),
                        _hourCard(stats),
                        const SizedBox(height: 18),
                        Text(
                          '数据只保存在本机 · 从你第一次打开气泡水听歌开始累计',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.6,
                            color: Colors.white.withValues(alpha: 0.34),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 头部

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
                Text('气泡水听歌榜',
                    style: TextStyle(
                        fontSize: 19,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2)),
                SizedBox(height: 2),
                Text('你的专属收听报告',
                    style: TextStyle(
                        fontSize: 11.5, color: Color(0x8CFFFFFF), height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 总时长

  Widget _heroCard(ListenStats stats) {
    final days = _daysSince(stats.firstAt);
    final start = _dateText(stats.firstAt);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1B3A2E), Color(0xFF132420), Color(0xFF101A17)],
        ),
        border: Border.all(color: Cs.seed.withValues(alpha: 0.18)),
        boxShadow: [
          BoxShadow(
            color: Cs.seed.withValues(alpha: 0.10),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Cs.seed.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('总收听时长',
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Cs.seed,
                        letterSpacing: 0.4)),
              ),
              const Spacer(),
              if (days > 0)
                Text('已陪伴 $days 天',
                    style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.45))),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ShaderMask(
                shaderCallback: (r) => const LinearGradient(
                  colors: [Color(0xFF7BF3C0), Color(0xFF3CE59B)],
                ).createShader(r),
                child: Text(
                  stats.totalText,
                  style: const TextStyle(
                    fontSize: 34,
                    height: 1.05,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.8,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            stats.firstAt == 0 ? '还没有开始记录，先播一首吧' : '从 $start 开始，一点点攒下这些时间',
            style: TextStyle(
                fontSize: 12,
                height: 1.6,
                color: Colors.white.withValues(alpha: 0.52)),
          ),
          if (!stats.isEmpty) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                _miniStat('听过的歌', '${stats.songs.length} 首'),
                const SizedBox(width: 10),
                _miniStat('最常听时段',
                    stats.bestHour < 0 ? '—' : '${stats.bestHour} 点档'),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _miniStat(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.42))),
            const SizedBox(height: 3),
            Text(value,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 寄语

  Widget _quoteCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.045),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('“',
              style: TextStyle(
                  fontSize: 30,
                  height: 0.9,
                  fontWeight: FontWeight.w900,
                  color: Cs.seed.withValues(alpha: 0.55))),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: AnimatedSwitcher(
                duration: Cs.medium,
                switchInCurve: Cs.emphasized,
                child: Text(
                  _quotes[_quote],
                  key: ValueKey(_quote),
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.75,
                    letterSpacing: 0.2,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _nextQuote,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(Icons.refresh_rounded,
                      size: 14, color: Colors.white.withValues(alpha: 0.45)),
                  const SizedBox(width: 3),
                  Text('换一句',
                      style: TextStyle(
                          fontSize: 10.5,
                          color: Colors.white.withValues(alpha: 0.45))),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 最常听

  Widget _topSongsCard(ListenStats stats) {
    final top = stats.topSongs.take(5).toList();
    final maxSec = top.isEmpty ? 1.0 : top.first.seconds;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Cs.sLow.withValues(alpha: 0.72),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_fire_department_rounded,
                  size: 17, color: Color(0xFFFFB86B)),
              const SizedBox(width: 7),
              const Text('听得最多',
                  style:
                      TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (top.isNotEmpty)
                Text('累计时长',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.34))),
            ],
          ),
          const SizedBox(height: 10),
          if (top.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Center(
                child: Text('还没有听歌记录，播上几首就上榜了',
                    style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.36))),
              ),
            )
          else
            for (var i = 0; i < top.length; i++)
              _songRow(i, top[i], maxSec),
        ],
      ),
    );
  }

  Widget _songRow(int i, ListenSong s, double maxSec) {
    final ratio = maxSec <= 0 ? 0.0 : (s.seconds / maxSec).clamp(0.04, 1.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Text(
              '${i + 1}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: i == 0
                    ? Cs.seed
                    : Colors.white.withValues(alpha: 0.30),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _cover(s.cover),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name.isEmpty ? '未知歌曲' : s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.artist.isEmpty ? '未知歌手' : s.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.40)),
                      ),
                    ),
                    Text(
                      ListenStats.durationText(s.seconds),
                      style: TextStyle(
                          fontSize: 10.5,
                          color: Colors.white.withValues(alpha: 0.38)),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 3,
                    backgroundColor: Colors.white.withValues(alpha: 0.06),
                    valueColor: AlwaysStoppedAnimation(
                      i == 0 ? Cs.seed : Cs.seed.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cover(String url) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: SizedBox(
        width: 42,
        height: 42,
        child: url.isEmpty
            ? Container(
                color: Colors.white.withValues(alpha: 0.06),
                child: Icon(Icons.music_note_rounded,
                    size: 18, color: Colors.white.withValues(alpha: 0.3)),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: Colors.white.withValues(alpha: 0.06),
                  child: Icon(Icons.music_note_rounded,
                      size: 18, color: Colors.white.withValues(alpha: 0.3)),
                ),
              ),
      ),
    );
  }

  // ---------------------------------------------------------------- 时段

  Widget _hourCard(ListenStats stats) {
    final maxV = stats.hours.fold<double>(0, max);
    final best = stats.bestHour;
    final now = DateTime.now().hour;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Cs.sLow.withValues(alpha: 0.72),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.access_time_rounded,
                  size: 17, color: Color(0xFF8FC7FF)),
              const SizedBox(width: 7),
              const Text('听歌时段',
                  style:
                      TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (best >= 0)
                Text('最常 $best:00 - ${best + 1}:00',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: Cs.seed.withValues(alpha: 0.85))),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 74,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var h = 0; h < 24; h++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          AnimatedContainer(
                            duration: Cs.medium,
                            curve: Cs.emphasized,
                            height: maxV <= 0
                                ? 3
                                : 6 + 58 * (stats.hours[h] / maxV),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(3),
                              gradient: h == best
                                  ? LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [Color(0xFF7BF3C0), Cs.seedDeep],
                                    )
                                  : LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.white.withValues(
                                            alpha: h == now ? 0.34 : 0.18),
                                        Colors.white.withValues(alpha: 0.07),
                                      ],
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final label in const ['0', '6', '12', '18', '23'])
                Expanded(
                  child: Text(
                    label,
                    textAlign: label == '0'
                        ? TextAlign.left
                        : label == '23'
                            ? TextAlign.right
                            : TextAlign.center,
                    style: TextStyle(
                        fontSize: 9.5,
                        color: Colors.white.withValues(alpha: 0.28)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            best < 0
                ? '还没有足够的数据，多听一会儿就能看出来'
                : _hourHint(best),
            style: TextStyle(
                fontSize: 11.5,
                height: 1.6,
                color: Colors.white.withValues(alpha: 0.48)),
          ),
        ],
      ),
    );
  }

  String _hourHint(int h) {
    final s = h <= 5
        ? '夜深人静时的旋律，最懂你'
        : h <= 9
            ? '清晨的第一首歌，从这里开始'
            : h <= 12
                ? '上午的时光，音乐陪你赶路'
                : h <= 14
                    ? '午后的旋律，慢一点也没关系'
                    : h <= 18
                        ? '下午这段时间，歌听得最投入'
                        : h <= 21
                            ? '傍晚到入夜，正是听歌的好时候'
                            : '夜晚属于音乐，也属于你';
    return '你在 $h:00 - ${h + 1}:00 听得最频繁，$s';
  }

  // ---------------------------------------------------------------- 工具

  int _daysSince(int firstAt) {
    if (firstAt <= 0) return 0;
    final start = DateTime.fromMillisecondsSinceEpoch(firstAt);
    final now = DateTime.now();
    final d0 = DateTime(start.year, start.month, start.day);
    final d1 = DateTime(now.year, now.month, now.day);
    return d1.difference(d0).inDays + 1;
  }

  String _dateText(int firstAt) {
    if (firstAt <= 0) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(firstAt);
    return '${d.year}.${_two(d.month)}.${_two(d.day)}';
  }

  String _two(int v) => v.toString().padLeft(2, '0');
}
