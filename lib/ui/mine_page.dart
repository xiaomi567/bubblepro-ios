import 'package:flutter/material.dart';
import 'mint_theme.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/app_theme.dart';
import '../core/lite_flags.dart';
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
    return Theme(
      data: mintTheme(Theme.of(context)),
      child: GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 350) Navigator.of(context).maybePop();
      },
      child: Scaffold(
      backgroundColor: Mint.scaffold,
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
          const Positioned.fill(child: MintBackdrop()),
          RefreshIndicator(
            color: Mint.ink,
            backgroundColor: Mint.cardFill,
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
                _iosGroupTitle('设置'),
                _iosFoldGroup(
                  icon: Icons.palette_rounded,
                  title: '外观与音质',
                  summary: '${UiThemeService.instance.label} · ${Quality.labelOf(widget.player.displayQuality)}',
                  tint: const Color(0xFF3DDC97),
                  children: [
                    _row(Icons.high_quality_rounded, '音质',
                        Quality.labelOf(widget.player.displayQuality),
                        () => showQualitySheet(context, widget.player),
                        tint: const Color(0xFFFFC46B)),
                    _divider(),
                    _row(Icons.color_lens_rounded, '界面切换',
                        UiThemeService.instance.label,
                        _openThemeSheet,
                        tint: const Color(0xFFB18CFF)),
                  ],
                ),
                _iosFoldGroup(
                  icon: Icons.extension_rounded,
                  title: '工具与发现',
                  summary: '${widget.plugins.plugins.length} 个插件',
                  tint: const Color(0xFF7CB8FF),
                  children: [
                    // 1.073：移除蓝牙歌词设置行。
                    if (Lite.bluetoothLyric) ...[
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
                    ],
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
              ],
            ),
          ),
        ],
      ),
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
      fill: Mint.cardFill,
      border: Mint.cardBorder,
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
                      color: const Color(0xFFE7E4F3),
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
                            color: Mint.inkSoft),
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
                            color: Mint.inkSoft),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Mint.cardFill,
                    border:
                        Border.all(color: Mint.cardBorder),
                  ),
                  child: Icon(Icons.chevron_right_rounded,
                      size: 18, color: Mint.inkSoft),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(height: 0.6, color: Mint.divider),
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
                      color: Mint.ink)),
              const SizedBox(height: 4),
              Text(label,
                  style: const TextStyle(fontSize: 10.5, color: Mint.inkSoft)),
            ],
          ),
        ),
      );

  Widget _statDivider() => Container(
        width: 0.6,
        height: 24,
        color: Mint.divider,
      );

  /// iOS HIG 分组卡片：分组标题在卡片外，白色圆角 14 卡片，行间细分隔线
  Widget _section({
    required String title,
    String? sub,
    Widget? action,
    required Widget child,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
          child: Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF6E6E73),
                ),
              ),
              if (sub != null) ...[
                const SizedBox(width: 8),
                Text(sub,
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF8E8E93))),
              ],
              const Spacer(),
              if (action != null) action,
            ],
          ),
        ),
        _iosCard(child: child),
      ],
    );
  }

  Widget _iosGroupTitle(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 2),
        child: Text(title,
            style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1C1C1E))),
      );

  /// iOS 圆角白卡片（inset grouped list）
  Widget _iosCard({required Widget child}) => Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: const Color(0x12000000),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: child,
        ),
      );

  /// iOS 折叠分组：标题行即分组入口，展开后子行在同一张白卡片内
  Widget _iosFoldGroup({
    required IconData icon,
    required String title,
    required String summary,
    required Color tint,
    required List<Widget> children,
  }) {
    return _IosFoldTile(
      icon: icon,
      title: title,
      summary: summary,
      tint: tint,
      children: children,
    );
  }

  /// 把浅色调 tint 转为 iOS 实心图标饱和色（白图标保证可读性）
  Color _iosTint(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withLightness((hsl.lightness * 0.62).clamp(0.36, 0.60))
        .withSaturation((hsl.saturation * 1.25).clamp(0.55, 1.0))
        .toColor();
  }

  Widget _iosIcon(IconData icon, Color tint) => Container(
        width: 29,
        height: 29,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _iosTint(tint),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Icon(icon, size: 17, color: Colors.white),
      );

  /// 界面切换：1.076 固定浅紫灰毛玻璃，不再提供淡清薄荷色。
  void _openThemeSheet() {
    UiThemeService.instance.set(UiTheme.lavender);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已切换：浅紫灰毛玻璃')),
    );
  }
  /// iOS 分组列表行：实心彩色圆角图标 + 16px 标题 + 右侧浅灰副标题 + 箭头
  Widget _row(
    IconData icon,
    String title,
    String sub,
    VoidCallback onTap, {
    Color? tint,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
        child: Row(
          children: [
            _iosIcon(icon, tint ?? const Color(0xFF8CD6B4)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.2,
                  fontWeight: FontWeight.w400,
                  color: Color(0xFF1C1C1E),
                ),
              ),
            ),
            if (sub.isNotEmpty)
              Flexible(
                child: Text(sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, color: Color(0xFF8E8E93))),
              ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded,
                size: 20, color: Color(0xFFC7C7CC)),
          ],
        ),
      ),
    );
  }

  /// iOS 分组列表开关行
  Widget _switchRow(
    IconData icon,
    String title,
    String sub,
    bool value,
    ValueChanged<bool> onChanged, {
    Color? tint,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
        child: Row(
          children: [
            _iosIcon(icon, tint ?? const Color(0xFF8CD6B4)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.2,
                      color: Color(0xFF1C1C1E),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(sub,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF8E8E93))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch.adaptive(
              value: value,
              activeTrackColor: const Color(0xFF34C759),
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  /// iOS 分组行间细分隔线（从标题左边开始）
  Widget _divider() => const Divider(
        height: 0.5,
        thickness: 0.5,
        indent: 57,
        endIndent: 0,
        color: Color(0xFFE5E5EA),
  );
}

/// iOS HIG 折叠分组：白卡片内首行可点开/收起，子行沿用同一卡片与分隔线
class _IosFoldTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String summary;
  final Color tint;
  final List<Widget> children;
  const _IosFoldTile({
    required this.icon,
    required this.title,
    required this.summary,
    required this.tint,
    required this.children,
  });

  @override
  State<_IosFoldTile> createState() => _IosFoldTileState();
}

class _IosFoldTileState extends State<_IosFoldTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final hsl = HSLColor.fromColor(widget.tint);
    final solid = hsl
        .withLightness((hsl.lightness * 0.62).clamp(0.36, 0.60))
        .withSaturation((hsl.saturation * 1.25).clamp(0.55, 1.0))
        .toColor();
    return Container(
      margin: const EdgeInsets.only(top: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: const Color(0x12000000),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
                child: Row(
                  children: [
                    Container(
                      width: 29,
                      height: 29,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: solid,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Icon(widget.icon, size: 17, color: Colors.white),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.2,
                          color: Color(0xFF1C1C1E),
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        widget.summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            fontSize: 13, color: Color(0xFF8E8E93)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(Icons.chevron_right_rounded,
                          size: 20, color: Color(0xFFC7C7CC)),
                    ),
                  ],
                ),
              ),
            ),
            ClipRect(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: _open
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Divider(
                              height: 0.5,
                              thickness: 0.5,
                              indent: 57,
                              endIndent: 0,
                              color: Color(0xFFE5E5EA)),
                          ..._divided(widget.children),
                        ],
                      )
                    : const SizedBox(width: double.infinity, height: 0),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _divided(List<Widget> rows) {
    final out = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      out.add(rows[i]);
      if (i != rows.length - 1) {
        out.add(const Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 57,
            endIndent: 0,
            color: Color(0xFFE5E5EA)));
      }
    }
    return out;
  }
}
