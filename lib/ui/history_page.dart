import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/history_store.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../player/music_player.dart';
import 'cyshine.dart';

/// 播放历史：按「今天 / 昨天 / 更早」分组，点了就从那一首接着放。
class HistoryPage extends StatefulWidget {
  final MusicPlayer player;
  const HistoryPage({super.key, required this.player});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final _store = PlaylistStore.instance;

  @override
  void initState() {
    super.initState();
    HistoryStore.instance.load();
    _store.load();
  }

  Future<void> _playFrom(int i) async {
    final list = HistoryStore.instance.items;
    if (list.isEmpty) return;
    HapticFeedback.selectionClick();
    await widget.player
        .setQueue(list.map((e) => e.track).toList(), startIndex: i);
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _clear() async {
    if (HistoryStore.instance.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Cs.sHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('清空播放历史？',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: const Text('只清本机记录，不影响歌单与收藏。',
            style: TextStyle(fontSize: 13, height: 1.5, color: Cs.onVariant)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: Cs.onVariant)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空',
                style: TextStyle(
                    color: Color(0xFFFF6B7A), fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok == true) await HistoryStore.instance.clear();
  }

  String _time(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final sameDay = d.year == now.year && d.month == now.month && d.day == now.day;
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return sameDay ? '$hh:$mm' : '${d.month}/${d.day} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 背景与 CsBackdrop 渐变顶色一致，状态栏那条不留纯色空条。
      backgroundColor: Cs.backdropTop,
      // 播放历史：AppBar 铺满状态栏，顶部不留空白
      extendBodyBehindAppBar: true,
      body: ListenableBuilder(
        listenable: HistoryStore.instance,
        builder: (context, _) {
          final items = HistoryStore.instance.items;
          // 按日期分组（相邻同组才合并标题）
          final rows = <Widget>[];
          String? lastLabel;
          for (var i = 0; i < items.length; i++) {
            final e = items[i];
            final label = HistoryStore.dayLabel(e.at);
            if (label != lastLabel) {
              lastLabel = label;
              rows.add(_section(label, i));
            }
            rows.add(_row(e, i));
          }
          return Stack(
            children: [
              const Positioned.fill(child: CsBackdrop()),
              CustomScrollView(
                slivers: [
                  SliverAppBar(
                    pinned: true,
                    // 播放历史：状态栏区域也要铺满，背景与渐变顶一致、与标题栏连续。
                    backgroundColor: Cs.backdropTop,
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    systemOverlayStyle: const SystemUiOverlayStyle(
                      statusBarColor: Colors.transparent,
                      statusBarIconBrightness: Brightness.light,
                      statusBarBrightness: Brightness.dark,
                    ),
                    leading: IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new_rounded,
                          size: 18, color: Colors.white),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    title: const Text('播放历史',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.white)),
                    actions: [
                      if (items.isNotEmpty)
                        TextButton(
                          onPressed: _clear,
                          child: const Text('清空',
                              style: TextStyle(
                                  fontSize: 13, color: Color(0xFFFF8A95))),
                        ),
                      const SizedBox(width: 6),
                    ],
                  ),
                  if (items.isEmpty)
                    const SliverToBoxAdapter(child: _EmptyHistory())
                  else
                    SliverList(
                      delegate: SliverChildListDelegate([
                        ...rows,
                        SizedBox(
                            height:
                                28 + MediaQuery.paddingOf(context).bottom),
                      ]),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _section(String label, int count) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, count == 0 ? 8 : 18, 20, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              color: Cs.seed,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(label,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: Colors.white)),
        ],
      ),
    );
  }

  Widget _row(HistoryEntry e, int i) {
    final t = e.track;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _playFrom(i),
      onLongPress: () => _actions(t, i),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 2),
        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 44,
                height: 44,
                child: t.cover.isEmpty
                    ? const ColoredBox(color: Cs.sContainer)
                    : Image.network(
                        t.cover,
                        fit: BoxFit.cover,
                        cacheWidth: 130,
                        errorBuilder: (_, _, _) =>
                            const ColoredBox(color: Cs.sContainer),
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
                      style: const TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  const SizedBox(height: 3),
                  Text(t.artist.isEmpty ? '未知歌手' : t.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11.5,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.42))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(_time(e.at),
                style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.3))),
          ],
        ),
      ),
    );
  }

  Future<void> _actions(Track t, int i) async {
    HapticFeedback.mediumImpact();
    final liked = _store.isLiked(t.id);
    final act = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Cs.sHigh,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 4),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded, color: Colors.white),
              title: const Text('播放这首',
                  style: TextStyle(fontSize: 14, color: Colors.white)),
              onTap: () => Navigator.pop(ctx, 'play'),
            ),
            ListTile(
              leading: Icon(
                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: const Color(0xFFFF6B7A),
              ),
              title: Text(liked ? '取消收藏' : '收藏这首',
                  style: const TextStyle(fontSize: 14, color: Colors.white)),
              onTap: () => Navigator.pop(ctx, 'like'),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_remove_rounded,
                  color: Color(0x99FFFFFF)),
              title: const Text('从历史中移除',
                  style: TextStyle(fontSize: 14, color: Color(0x99FFFFFF))),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || act == null) return;
    if (act == 'play') {
      await _playFrom(i);
    } else if (act == 'like') {
      await _store.toggleLiked(t);
      HapticFeedback.lightImpact();
    } else if (act == 'remove') {
      await HistoryStore.instance.removeAt(i);
    }
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 90, 28, 0),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            child: Icon(Icons.history_rounded,
                size: 30, color: Colors.white.withValues(alpha: 0.34)),
          ),
          const SizedBox(height: 16),
          const Text('还没有播放记录',
              style: TextStyle(fontSize: 14, color: Color(0xCCFFFFFF))),
          const SizedBox(height: 7),
          Text('听过的歌会自动出现在这里，方便回头找',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: Colors.white.withValues(alpha: 0.34))),
        ],
      ),
    );
  }
}
