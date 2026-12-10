import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/media_notification.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../core/rec_store.dart';
import '../player/music_player.dart';
import '../plugin/plugin_manager.dart';
import 'account_page.dart';
import 'cyshine.dart';
import 'gray_songs_page.dart';
import 'my_playlists_page.dart';
import 'sheets.dart';
import 'theme.dart';

/// 我的：顶部账号卡 + 收藏的汽水歌单 + 账号歌单 + 常用入口。
///
/// 版式统一成「大圆角卡片 + 分组标题」：卡片底色比页面亮半档，
/// 内部行用圆角图标块，章节之间留 14 的空，不再是一排排 ListTile。
class MinePage extends StatefulWidget {
  final MusicPlayer player;
  final PluginManager plugins;
  final QsAccount account;
  final Future<void> Function() onLogin;
  final void Function(QsAccount) onAccountChanged;
  final Future<void> Function() onReloadFeed;
  // 从「三个点」菜单融合过来的导航入口回调（可选，缺省时不显示对应行）
  final VoidCallback? onSearch;
  final Future<void> Function()? onDouyin;
  final VoidCallback? onDiscover;

  const MinePage({
    super.key,
    required this.player,
    required this.plugins,
    required this.account,
    required this.onLogin,
    required this.onAccountChanged,
    required this.onReloadFeed,
    this.onSearch,
    this.onDouyin,
    this.onDiscover,
  });

  @override
  State<MinePage> createState() => _MinePageState();
}

class _MinePageState extends State<MinePage> {
  List<QsPlaylist> _cloud = const [];
  bool _loading = false;
  bool _btLyric = MediaNotification.bluetoothLyric;
  late QsAccount _acc = widget.account;

  @override
  void initState() {
    super.initState();
    RecStore.instance.load();
    RecStore.instance.addListener(_refresh);
    _load();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    RecStore.instance.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _load() async {
    if (!_acc.loggedIn) {
      if (mounted) setState(() => _cloud = const []);
      return;
    }
    setState(() => _loading = true);
    final l = await Api.playlists();
    if (!mounted) return;
    setState(() {
      _cloud = l;
      _loading = false;
    });
  }

  Future<void> _openAccount() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => QsAccountPage(
        account: widget.account,
        onLogin: widget.onLogin,
        onChanged: (a) {
          widget.onAccountChanged(a);
          if (mounted) setState(() => _acc = a);
          _load();
        },
      ),
    ));
    _load();
  }


  void _openQishui() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MyPlaylistsPage(
        player: widget.player,
        account: widget.account,
        onLogin: widget.onLogin,
        onPlayTrack: () => Navigator.of(context).maybePop(),
        scope: PlaylistScope.qishui,
      ),
    ));
  }

  // 本机歌单入口：打开不依赖账号的本机歌单列表。
  void _openLocal() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MyPlaylistsPage(
        player: widget.player,
        account: widget.account,
        onLogin: widget.onLogin,
        onPlayTrack: () => Navigator.of(context).maybePop(),
        scope: PlaylistScope.local,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final liked = PlaylistStore.instance.liked;
    final local = PlaylistStore.instance.lists;

    // 我的页右滑回主页：与主页「左滑进我的」配对，方向相反才跟手。
    // 速度阈值避免列表横向惯性误触；内部列表为垂直滚动，不冲突。
    return GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 350) Navigator.of(context).maybePop();
      },
      child: Scaffold(
      backgroundColor: const Color(0xFF123A2B),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: const Text('我的',
            style: TextStyle(
                fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.2)),
        centerTitle: false,
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: CsGreenBackdrop()),
          RefreshIndicator(
            color: Cs.seed,
            backgroundColor: Cs.sContainer,
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: EdgeInsets.fromLTRB(
                  16, MediaQuery.of(context).padding.top + 58, 16,
                  120 + MediaQuery.of(context).padding.bottom),
              children: [
                _hero(liked.length, _cloud.length, local.length),
                const SizedBox(height: 16),
                _section(
                  title: '我的歌单',
                  sub: '汽水 ${_cloud.length} · 本机 ${local.length}',
                  child: Column(
                    children: [
                      _row(Icons.library_music_rounded, '我的汽水歌单',
                          _acc.loggedIn ? '${_cloud.length} 个 · 创建 / 收藏' : '未登录',
                          _openQishui,
                          tint: const Color(0xFF8CD6B4)),
                      _divider(),
                      _row(Icons.folder_special_rounded, '我的本机歌单',
                          '${local.length} 个 · 本地创建 / 导入',
                          _openLocal,
                          tint: const Color(0xFF7CB8FF)),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // 原「三个点」菜单里的导航/工具入口统一收进这里，避免两处重复
                _section(
                  title: '工具与发现',
                  child: Column(
                    children: [
                      _row(Icons.high_quality_rounded, '音质',
                          Quality.labelOf(widget.player.displayQuality),
                          () => showQualitySheet(context, widget.player),
                          tint: const Color(0xFFFFC46B)),
                      _divider(),
                      _switchRow(
                        Icons.bluetooth_audio_rounded,
                        '蓝牙歌词',
                        '手机蓝牙 / 车机连接时同步显示逐行歌词',
                        _btLyric,
                        (v) async {
                          setState(() => _btLyric = v);
                          await MediaNotification.setBluetoothLyric(v);
                        },
                        tint: const Color(0xFF0A84FF),
                      ),
                      _divider(),
                      _row(Icons.extension_rounded, '音源插件',
                          '${widget.plugins.plugins.length} 个已导入',
                          () => showPluginSheet(context, widget.plugins),
                          tint: const Color(0xFFB18CFF)),
                      _divider(),
                      _row(Icons.backup_rounded, '备份与还原',
                          '导出歌单 / 设置，换机不丢',
                          () => showBackupSheet(context),
                          tint: const Color(0xFF9AA6A0)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }

  // ------------------------------------------------------------ 卡片组件

  Widget _hero(int likedCount, int cloudCount, int localCount) {
    final name = _acc.loggedIn
        ? (_acc.nickname.isEmpty ? '汽水用户' : _acc.nickname)
        : '未登录汽水账号';
    final hasAvatar = _acc.loggedIn && _acc.avatar.isNotEmpty;
    return GestureDetector(
      onTap: _acc.loggedIn ? _openAccount : _openAccount,
      behavior: HitTestBehavior.opaque,
      // 长按头像：汽水里灰掉、收藏着却放不动的那些歌
      onLongPress: () {
        HapticFeedback.mediumImpact();
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => GraySongsPage(
            player: widget.player,
            account: _acc,
            onLogin: widget.onLogin,
          ),
        ));
      },
    child: CsGlass(
      radius: 26,
      padding: const EdgeInsets.fromLTRB(18, 18, 16, 16),
      fill: Cs.greenGlass,
      border: Cs.seed.withValues(alpha: 0.28),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Bubble.accent.withValues(alpha: 0.85),
                        Bubble.accent.withValues(alpha: 0.25),
                      ],
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF14201A),
                      image: hasAvatar
                          ? DecorationImage(
                              image: NetworkImage(_acc.avatar),
                              fit: BoxFit.cover)
                          : null,
                    ),
                    child: hasAvatar
                        ? null
                        : Icon(Icons.person_rounded,
                            size: 28,
                            color: Colors.white.withValues(alpha: 0.5)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 18,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _acc.loggedIn
                            ? '汽水账号已接入 · 歌单按设备隔离'
                            : '登录后可拉取账号里的全部歌单',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.white.withValues(alpha: 0.55)),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.08),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  child: Icon(Icons.chevron_right_rounded,
                      size: 18, color: Colors.white.withValues(alpha: 0.7)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(height: 0.6, color: Colors.white.withValues(alpha: 0.08)),
            const SizedBox(height: 14),
            Row(
              children: [
                _stat('$likedCount', '我喜欢', () =>
                    openLikedTracks(context, widget.player)),
                _statDivider(),
                _stat('$cloudCount', '汽水歌单', _openQishui),
                _statDivider(),
                _stat('$localCount', '本机歌单', _openLocal),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label, VoidCallback onTap) => Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(
            children: [
              Text(value,
                  style: const TextStyle(
                      fontSize: 17,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: Colors.white)),
              const SizedBox(height: 4),
              Text(label,
                  style: const TextStyle(fontSize: 10.5, color: Color(0x8CFFFFFF))),
            ],
          ),
        ),
      );

  Widget _statDivider() => Container(
        width: 0.6,
        height: 24,
        color: Colors.white.withValues(alpha: 0.08),
      );

  Widget _section({
    required String title,
    String? sub,
    Widget? action,
    required Widget child,
  }) {
    return CsGlass(
      radius: 22,
      fill: Cs.greenGlass,
      border: Cs.greenGlassBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
            child: Row(
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 14.5,
                        height: 1.2,
                        fontWeight: FontWeight.w700)),
                if (sub != null) ...[
                  const SizedBox(width: 8),
                  Text(sub,
                      style: const TextStyle(
                          fontSize: 10.5, color: Color(0x73FFFFFF))),
                ],
                const Spacer(),
                if (action != null) action,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: child,
          ),
        ],
      ),
    );
  }


  Widget _row(IconData icon, String title, String sub, VoidCallback onTap,
      {Color? tint}) {
    final color = tint ?? const Color(0xFFB7C6BF);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                color: color.withValues(alpha: 0.14),
                border: Border.all(color: color.withValues(alpha: 0.22)),
              ),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 14, height: 1.25, fontWeight: FontWeight.w600)),
            ),
            if (sub.isNotEmpty)
              Text(sub,
                  style: const TextStyle(fontSize: 11, color: Color(0x8CFFFFFF))),
            const SizedBox(width: 2),
            const Icon(Icons.chevron_right_rounded,
                size: 17, color: Color(0x40FFFFFF)),
          ],
        ),
      ),
    );
  }

  /// 带开关的设置行（用于蓝牙歌词这类即时开关）。
  Widget _switchRow(IconData icon, String title, String sub, bool value,
      ValueChanged<bool> onChanged, {Color? tint}) {
    final color = tint ?? const Color(0xFFB7C6BF);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                color: color.withValues(alpha: 0.14),
                border: Border.all(color: color.withValues(alpha: 0.22)),
              ),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 14, height: 1.25, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0x8CFFFFFF))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch.adaptive(
              value: value,
              activeTrackColor: Cs.seed.withValues(alpha: 0.85),
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _divider() => Divider(
        height: 0.6,
        thickness: 0.6,
        indent: 52,
        endIndent: 6,
        color: Colors.white.withValues(alpha: 0.055),
      );



}
