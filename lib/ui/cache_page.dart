import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/listen_cache.dart';
import '../player/music_player.dart';
import 'cyshine.dart';

/// 边听边存：缓存开关、上限、占用与清单，一页管完。
class ListenCachePage extends StatefulWidget {
  final MusicPlayer player;
  const ListenCachePage({super.key, required this.player});

  @override
  State<ListenCachePage> createState() => _ListenCachePageState();
}

class _ListenCachePageState extends State<ListenCachePage> {
  bool _clearing = false;

  static const _limits = <int>[256, 512, 1024, 2048, 4096];

  @override
  void initState() {
    super.initState();
    ListenCache.instance.load();
  }

  String _size(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb < 1) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  String _limitLabel(int mb) => mb >= 1024
      ? '${(mb / 1024).toStringAsFixed(mb % 1024 == 0 ? 0 : 1)} GB'
      : '$mb MB';

  Future<void> _clearAll() async {
    final c = ListenCache.instance;
    if (c.count == 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Cs.sHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('清空听歌缓存？',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          '共 ${c.count} 首 · ${_size(c.totalBytes)}，清空后再次播放需要重新取流。',
          style: const TextStyle(fontSize: 13, height: 1.5, color: Cs.onVariant),
        ),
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
    if (ok != true) return;
    setState(() => _clearing = true);
    await ListenCache.instance.clear();
    HapticFeedback.mediumImpact();
    if (mounted) setState(() => _clearing = false);
  }

  Future<void> _playFrom(int i) async {
    final list = ListenCache.instance.entries;
    if (list.isEmpty) return;
    HapticFeedback.selectionClick();
    await widget.player
        .setQueue(list.map((e) => e.track).toList(), startIndex: i);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: ListenableBuilder(
        listenable: ListenCache.instance,
        builder: (context, _) {
          final c = ListenCache.instance;
          return Stack(
            children: [
              const Positioned.fill(child: CsBackdrop()),
              CustomScrollView(
                slivers: [
                  SliverAppBar(
                    pinned: true,
                    backgroundColor: Cs.sLowest.withValues(alpha: 0.86),
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    leading: IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new_rounded,
                          size: 18, color: Colors.white),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    title: const Text('边听边存',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.white)),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                      child: _usageCard(c),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: _switchCard(c),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: _limitCard(c),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                      child: Row(
                        children: [
                          const Text('已缓存',
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white)),
                          const SizedBox(width: 8),
                          Text('${c.count} 首',
                              style: const TextStyle(
                                  fontSize: 11.5, color: Cs.onVariant)),
                          const Spacer(),
                          Text('长按可删除单曲',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white.withValues(alpha: 0.3))),
                        ],
                      ),
                    ),
                  ),
                  if (c.count == 0)
                    SliverToBoxAdapter(child: _empty())
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                          12, 0, 12, 24 + MediaQuery.paddingOf(context).bottom),
                      sliver: SliverList.separated(
                        itemCount: c.entries.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          thickness: 0.5,
                          indent: 54,
                          endIndent: 12,
                          color: Colors.white.withValues(alpha: 0.045),
                        ),
                        itemBuilder: (_, i) => _row(c.entries[i], i),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _usageCard(ListenCache c) {
    final limitBytes = c.limitMb * 1024 * 1024;
    final ratio =
        limitBytes <= 0 ? 0.0 : (c.totalBytes / limitBytes).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: Cs.heroGradient(Cs.seed),
        border: Border.all(color: Cs.seed.withValues(alpha: 0.18)),
        boxShadow: [
          BoxShadow(
            color: Cs.seed.withValues(alpha: 0.12),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            height: 96,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(96, 96),
                  painter: _RingPainter(ratio),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${(ratio * 100).round()}%',
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.5),
                    ),
                    const SizedBox(height: 1),
                    Text('已用',
                        style: TextStyle(
                            fontSize: 10,
                            color: Colors.white.withValues(alpha: 0.6))),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_size(c.totalBytes),
                    style: const TextStyle(
                        fontSize: 26,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.6)),
                const SizedBox(height: 4),
                Text('上限 ${_limitLabel(c.limitMb)} · ${c.count} 首',
                    style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.62))),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _pill(
                      icon: Icons.cleaning_services_rounded,
                      label: _clearing ? '清理中…' : '清空缓存',
                      onTap: (_clearing || c.count == 0) ? null : _clearAll,
                      filled: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool filled = false,
  }) {
    final enabled = onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: filled
              ? (enabled
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.06))
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 14,
                color: Colors.white.withValues(alpha: enabled ? 0.92 : 0.36)),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: enabled ? 0.92 : 0.36))),
          ],
        ),
      ),
    );
  }

  Widget _switchCard(ListenCache c) {
    return _glass(
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: Cs.seed.withValues(alpha: 0.14),
            ),
            child: Icon(Icons.download_for_offline_rounded,
                size: 19, color: Cs.seed),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('边听边存',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
                SizedBox(height: 3),
                Text('播过的歌自动存一份，弱网与离线直接读本地',
                    style: TextStyle(
                        fontSize: 11, height: 1.35, color: Cs.onVariant)),
              ],
            ),
          ),
          Switch.adaptive(
            value: c.enabled,
            activeTrackColor: Cs.seed.withValues(alpha: 0.85),
            onChanged: (v) => ListenCache.instance.setEnabled(v),
          ),
        ],
      ),
    );
  }

  Widget _limitCard(ListenCache c) {
    return _glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: const Color(0xFF7CB8FF).withValues(alpha: 0.14),
                ),
                child: const Icon(Icons.tune_rounded,
                    size: 19, color: Color(0xFF7CB8FF)),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('缓存上限',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                    SizedBox(height: 3),
                    Text('超出后自动删掉最久没听的歌',
                        style: TextStyle(
                            fontSize: 11, height: 1.35, color: Cs.onVariant)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _limits.map((mb) {
              final sel = c.limitMb == mb;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  ListenCache.instance.setLimitMb(mb);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: sel
                        ? Cs.seed.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: sel
                          ? Cs.seed.withValues(alpha: 0.5)
                          : Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                  child: Text(
                    _limitLabel(mb),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                      color: sel ? Cs.seed : Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _glass({required Widget child}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: child,
    );
  }

  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 60),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            child: Icon(Icons.album_rounded,
                size: 26, color: Colors.white.withValues(alpha: 0.32)),
          ),
          const SizedBox(height: 14),
          const Text('还没有缓存任何歌曲',
              style: TextStyle(fontSize: 13, color: Color(0x99FFFFFF))),
          const SizedBox(height: 6),
          Text('打开上面的开关，听过的歌会自动存在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: Colors.white.withValues(alpha: 0.34))),
        ],
      ),
    );
  }

  Widget _row(CacheEntry e, int i) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _playFrom(i),
      onLongPress: () async {
        HapticFeedback.mediumImpact();
        final ok = await showModalBottomSheet<bool>(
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
                  leading: const Icon(Icons.play_arrow_rounded,
                      color: Colors.white),
                  title: const Text('播放这首',
                      style: TextStyle(fontSize: 14, color: Colors.white)),
                  onTap: () => Navigator.pop(ctx, false),
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded,
                      color: Color(0xFFFF6B7A)),
                  title: const Text('删除这条缓存',
                      style: TextStyle(
                          fontSize: 14, color: Color(0xFFFF6B7A))),
                  onTap: () => Navigator.pop(ctx, true),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
        if (ok == true) {
          await ListenCache.instance.removeOne(e.id);
        } else if (ok == false && mounted) {
          _playFrom(i);
        }
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 40,
                height: 40,
                child: e.cover.isEmpty
                    ? const ColoredBox(color: Cs.sContainer)
                    : Image.network(
                        e.cover,
                        fit: BoxFit.cover,
                        cacheWidth: 120,
                        errorBuilder: (_, _, _) =>
                            const ColoredBox(color: Cs.sContainer),
                      ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.8,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  const SizedBox(height: 3),
                  Text(e.artist.isEmpty ? '未知歌手' : e.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.4))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(_size(e.bytes),
                style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.32))),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double ratio;
  _RingPainter(this.ratio);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 4;
    final bg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..color = Colors.white.withValues(alpha: 0.14);
    canvas.drawCircle(c, r, bg);

    final fg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: math.pi * 1.5,
        colors: [Color(0xFFFFFFFF), Color(0xFFB9FFE3)],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      math.pi * 2 * ratio.clamp(0.0, 1.0),
      false,
      fg,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.ratio != ratio;
}
