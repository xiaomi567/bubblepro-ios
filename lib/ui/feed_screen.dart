import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/lite_flags.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../core/share.dart';
import '../player/music_player.dart';
import '../plugin/plugin_manager.dart';
import 'mine_page.dart';
import 'my_playlists_page.dart';
import 'discover_page.dart';
import 'listen_rank_page.dart';
import 'global_listen_rank_page.dart';
import 'download_page.dart';
import 'drive_page.dart';
import 'adaptive.dart';
import 'car_layout.dart';
import 'tablet_layout.dart';
import 'free_player.dart';
import 'full_lyrics_page.dart';
import 'immersive_player.dart';
import 'sheets.dart';
import 'theme.dart';

/// 首页 = 播放页。四种模式共用一条队列，上下滑动切歌：
/// free（默认，整页取色 + 发现·播放·我的）/ recommend（封面在上信息在下）/
/// immersive（纯净全屏）/ drive（车机 CarPlay，强制横屏）。
class FeedScreen extends StatefulWidget {
  final MusicPlayer player;
  final PluginManager plugins;
  final QsAccount account;
  final Future<void> Function() onLogin;
  final void Function(QsAccount) onAccountChanged;

  const FeedScreen({
    super.key,
    required this.player,
    required this.plugins,
    required this.account,
    required this.onLogin,
    required this.onAccountChanged,
  });

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> with WidgetsBindingObserver {
  // 初始页跟着播放器当前曲目走：被系统回收后恢复现场时，
  // 直接落在上次听的那一首上，而不是弹回队列第一首。
  late final PageController _pager =
      PageController(initialPage: widget.player.index);
  bool _boot = true;
  String? _bootError;
  String _mode = 'free';
  int _seenBatch = -1;
  DateTime? _lastBack;
  int _lastIndex = -1;
  int _lastLen = -1;
  bool _lastPlaying = false;
  bool _lastLoading = false;
  String _lastQuality = '';
  bool _lastBroken = false;
  bool _downloadUnlocked = false;

  /// 车机版式（自动 / 开启 / 关闭），与播放模式正交。
  final CarLayoutService _car = CarLayoutService.instance;
  /// 当前是否启用车机版式，由 build 计算后供 _buildPage 使用。
  bool _carMode = false;
  void _onCarChanged() {
    if (mounted) setState(() {});
  }

  /// 平板板式（自动 / 开启 / 关闭），与播放模式、车机版式都正交。
  final TabletLayoutService _tablet = TabletLayoutService.instance;
  void _onTabletChanged() {
    if (mounted) setState(() {});
  }

  /// 正在由代码主动翻页（恢复现场 / 切模式 / 跟随播放器）。
  /// 翻页过程中 PageView 会回调 onPageChanged，若不当成「用户滑到了某页」，
  /// 就会把播放器 index 拨回旧值 —— 表现就是「回前台自动跳回前面几首」。
  bool _syncingPage = true;

  /// 用户正在用手指拖动 PageView（切歌）。
  /// 拖动中绝不能让 _onPlayer 的进度通知把页面 jumpToPage 拽回原位，
  /// 否则表现就是「往下滑滑不动、松手弹回」。
  bool _pageDragging = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.player.addListener(_onPlayer);
    PlaylistStore.instance.load();
    widget.player.loadGapless();
    _loadUnlock();
    // 车机版式：读回偏好并监听开关变化（只局部刷新，不重建 PageView）。
    _car.notifier.addListener(_onCarChanged);
    _car.load();
    // 平板板式：读回偏好并监听（写入 Adapt 全局覆盖，横竖屏自动适配）。
    _tablet.notifier.addListener(_onTabletChanged);
    _tablet.load();
    // 恢复上次的播放模式：默认落地 Free 模式；用户手动选过别的模式则尊重其选择。
    // 首次安装 / 升级迁移时统一落到 Free 并写盘，之后按本地记录恢复。
    _restoreMode();
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.player.removeListener(_onPlayer);
    _car.notifier.removeListener(_onCarChanged);
    _tablet.notifier.removeListener(_onTabletChanged);
    _pager.dispose();
    _restoreOrientation();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // 后台切回来：不重新取流、不重置进度，只把当前页对齐到正在播的那一首。
      widget.player.onReturnForeground();
      _syncPage(widget.player.index);
      if (mounted) setState(() {});
    }
  }

  /// 代码主动翻页：翻页期间屏蔽 onPageChanged 的反向回写。
  void _syncPage(int i) {
    if (!mounted || !_pager.hasClients) return;
    final target = i.clamp(0, widget.player.queue.isEmpty
        ? 0
        : widget.player.queue.length - 1);
    if (_pager.page?.round() == target) return;
    _syncingPage = true;
    _pager.jumpToPage(target);
    Future<void>.delayed(const Duration(milliseconds: 420), () {
      _syncingPage = false;
    });
  }

  Future<void> _loadUnlock() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getBool('bubble_dl_unlock') ?? false;
      if (v && mounted) setState(() => _downloadUnlocked = true);
    } catch (_) {}
  }

  /// 歌名连点五下：解锁「下载歌曲」菜单项（只解锁一次，之后常驻）
  Future<void> _unlockDownload() async {
    if (_downloadUnlocked) {
      _snack('下载入口已经解锁，在「···」菜单里');
      return;
    }
    setState(() => _downloadUnlocked = true);
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool('bubble_dl_unlock', true);
    } catch (_) {}
    _snack('已解锁「下载歌曲」，可在播放页菜单使用');
  }

  /// 启动时读回本地记录的模式；首次安装 / 升级迁移统一落到默认的 Free 模式，
  /// 之后尊重用户手动选过的模式（写盘后不再强制）。
  Future<void> _restoreMode() async {
    String? saved;
    try {
      final sp = await SharedPreferences.getInstance();
      const seededKey = 'bubble_mode_seeded_v2';
      if (sp.getBool(seededKey) != true) {
        // 首次安装或从旧版升级：把默认落地模式一次性定为 Free，写盘。
        // 之后用户手动切到别的模式会更新 bubble_mode，但 seeded 保持 true，
        // 下次启动就按用户的选择恢复，不再被强制回 Free。
        saved = 'free';
        await sp.setString('bubble_mode', 'free');
        await sp.setBool(seededKey, true);
      } else {
        saved = sp.getString('bubble_mode');
      }
      // 精简版：历史保存的「推荐/纯净」模式已下线，强制回落到 Free。
      if (saved == 'recommend' || saved == 'immersive') {
        saved = 'free';
        await sp.setString('bubble_mode', 'free');
      }
    } catch (_) {}
    if (!mounted) return;
    if (saved == null || saved.isEmpty) {
      _applyOrientation(_mode);
      return;
    }
    if (saved != _mode) setState(() => _mode = saved!);
    _applyOrientation(saved);
  }

  /// 驾驶模式强制横屏（车机版式）；其他模式跟随手机方向。
  void _applyOrientation(String mode) {
    if (mode == 'drive') {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      _restoreOrientation();
    }
  }

  void _restoreOrientation() {
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<void> _setMode(String m) async {
    if (m == _mode) return;
    setState(() => _mode = m);
    _applyOrientation(m);
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString('bubble_mode', m);
    } catch (_) {}
    _syncPage(widget.player.index);
  }

  Future<void> _bootstrap({bool force = false}) async {
    // 主动刷新（菜单「刷新今日推荐」）不清空当前画面：先拉到新的一批，
    // 再整队替换，避免刷新瞬间黑一下又弹回来。
    if (!force) {
      setState(() {
        _boot = true;
        _bootError = null;
      });
    }
    try {
      // 等本地现场就绪：只有队列 / 曲目 / 进度（纯本地读写，通常几十毫秒）。
      // 有现场就直接铺出来接着放，没现场才去拉推荐流；最多等 1.2 秒，
      // 万一恢复卡住也不会让首页一直转圈。
      try {
        await widget.player.localRestoreReady
            .timeout(const Duration(milliseconds: 1200));
      } catch (_) {}
      if (force || widget.player.queue.isEmpty) {
        final tracks = await Api.feed(limit: 30);
        if (tracks.isEmpty) throw '推荐流为空，请检查网络';
        // 取推荐流这几百毫秒里，本地现场可能刚好恢复了：以现场为准，
        // 不要再用新推的一批把它盖掉（否则又变成「打开就换歌」）。
        if (!force && widget.player.queue.isNotEmpty) {
          // 什么都不做，直接用已恢复的现场
        } else {
          await widget.player.setQueue(tracks, startIndex: 0);
        }
      }
      _seenBatch = widget.player.batchNo;
      if (mounted) {
        setState(() => _boot = false);
        // 恢复现场后把视图同步到真正在播的那一首
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_pager.hasClients && widget.player.queue.isNotEmpty) {
            _syncPage(widget.player.index);
          }
          // 首屏落位完成后才允许 onPageChanged 真正驱动播放
          Future<void>.delayed(const Duration(milliseconds: 420), () {
            _syncingPage = false;
          });
        });
        if (force) _snack('已刷新今日推荐');
        _precacheNearby();
      }
    } catch (e) {
      _syncingPage = false;
      if (mounted) {
        setState(() {
          _boot = false;
          _bootError = '$e';
        });
        // 队列里还有歌时不要整屏报错：给一句提示，继续放手上的。
        if (widget.player.queue.isNotEmpty) _snack('刷新失败：$e');
      }
    }
  }

  /// 预热当前 / 前后两首封面：翻页时封面已经在内存里，
  /// 不会出现「歌名先到、封面还空着」的错位感。
  void _precacheNearby() {
    if (!mounted) return;
    final q = widget.player.queue;
    if (q.isEmpty) return;
    final i = widget.player.index;
    for (final j in <int>[i, i + 1, i - 1, i + 2]) {
      if (j < 0 || j >= q.length) continue;
      final u = q[j].cover;
      if (u.isEmpty) continue;
      precacheImage(NetworkImage(u), context)
          .then((_) {}, onError: (_) {});
    }
  }

  void _onPlayer() {
    if (!mounted) return;
    final p = widget.player;
    if (p.batchNo != _seenBatch) {
      _seenBatch = p.batchNo;
      // 换队列时落到「真正在播的那一首」：搜索里点第 3 首起播，
      // 以前这里一律跳到第 0 首，画面和声音对不上。
      if (_pager.hasClients && p.queue.isNotEmpty) {
        _syncPage(p.index);
      }
      _lastIndex = p.index;
      _lastLen = p.queue.length;
      setState(() {});
      return;
    }
    // 用户正在拖动切歌时，页面处于两首之间的小数位置，_pager.page.round()
    // 会提前跳到目标页，而播放器 index 还没更新——此时若 _syncPage(p.index)
    // 就会 jumpToPage 把手指下的页面硬拽回原位，表现为「滑不动 / 松手弹回」。
    // 拖动中一律不做跟随同步，交给 onPageChanged 在松手定页后处理。
    if (!_pageDragging && !_syncingPage) {
      final page =
          _pager.hasClients && _pager.page != null ? _pager.page!.round() : 0;
      if (page != p.index && _pager.hasClients && p.queue.isNotEmpty) {
        _syncPage(p.index);
      }
    }
    final changed = p.index != _lastIndex ||
        p.queue.length != _lastLen ||
        p.playing != _lastPlaying ||
        p.loading != _lastLoading ||
        p.quality != _lastQuality ||
        p.sourceBroken != _lastBroken;
    if (!changed) return;
    _lastIndex = p.index;
    _lastLen = p.queue.length;
    _lastPlaying = p.playing;
    _lastLoading = p.loading;
    _lastQuality = p.quality;
    _lastBroken = p.sourceBroken;
    setState(() {});
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(s), duration: const Duration(seconds: 2)));
  }

  void _openMode() {
    showModeSheet(
      context,
      current: _mode,
      carLayout: _car.value,
      onPickCar: (v) => _car.set(v),
      tabletLayout: _tablet.value,
      onPickTablet: (v) => _tablet.set(v),
      onPick: (m) async {
        await _setMode(m);
        if (!mounted) return;
        _snack(switch (m) {
          'drive' => '已切换到驾驶模式 · 已锁定横屏',
          'immersive' => '已切换到纯净模式',
          'free' => '已切换到 Free 模式',
          _ => '已切换到推荐模式',
        });
      },
    );
  }

  Future<void> _listenDouyin() async {
    _snack('正在为你换一批抖音热歌…');
    await widget.player.reloadFeed();
  }

  /// 纯净模式右上角「退出纯净」：回到默认的 Free 模式（想要别的模式就顺手弹面板）
  void _exitImmersive() {
    _setMode('free');
    if (mounted) _snack('已退出纯净模式');
  }

  Future<void> _openLogin() async {
    await widget.onLogin();
    final acc = await Api.account();
    widget.onAccountChanged(acc);
    if (mounted) setState(() {});
    // 登录 / 换账号后按新账号重新推 30 首
    if (acc.loggedIn) await _bootstrap(force: true);
  }

  /// 菜单里的「刷新今日推荐」：只换推荐列表，不打断正在播的这首。
  Future<void> _refreshFeedOnly() async {
    try {
      await widget.player.refreshFeedKeepingCurrent();
      // 当前这首继续放，待播列表已经换成新刷出来的一批。
      _snack('今日推荐已更新 · 待播列表已换新，当前播放不打断');
      if (mounted) setState(() {});
    } catch (e) {
      _snack('刷新失败：$e');
    }
  }

  /// 推荐模式底部「发现」：汽水排行榜 + 精选歌单
  void _openDiscover() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DiscoverPage(
        player: widget.player,
        onOpenPlaylists: _openMyPlaylists,
        onOpenMine: _openMine,
      ),
    ));
  }

  /// 分享当前这首：自动补齐「汽水歌曲名 + 汽水歌曲链接」再交给系统分享面板。
  ///
  /// 汽水源（qs / wx）本来就是汽水曲目，id 直接能拼分享页；其它音源（tx / kg / wy）
  /// 先拿歌名去汽水搜一遍，取最像的那首，拿到汽水自己的歌名和 track_id，
  /// 这样发出去的链接在对方手机上点开就是汽水音乐里这首歌。
  Future<void> _shareTrack(Track t) async {
    var id = t.id;
    var name = t.name;
    var artist = t.artist;
    final src = t.source;
    if (src != 'qs' && src != 'wx') {
      try {
        final hits = await Api.search('${t.name} ${t.artist}'.trim(), limit: 10);
        Track? best;
        var bestScore = 0.0;
        for (final h in hits) {
          final score = _matchScore(t, h);
          if (score > bestScore) {
            bestScore = score;
            best = h;
          }
        }
        // 分数太低说明汽水没有同一首，宁可不换成别的歌
        if (best != null && bestScore >= 0.62) {
          id = best.id;
          name = best.name;
          artist = best.artist;
        }
      } catch (_) {}
    }
    final who = artist.isEmpty ? '' : ' - $artist';
    final link = 'https://music.douyin.com/qishui/share/track?track_id=$id';
    await Share.text('《$name》$who · 汽水音乐\n$link');
  }

  /// 歌名 / 歌手的相似度：歌名占大头，歌手有交集再加分（0~1）。
  double _matchScore(Track a, Track b) {
    String norm(String v) => v
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|（.*?）|\[.*?\]|【.*?】'), '')
        .replaceAll(RegExp(r'[\s\-—_·,，.。!！?？/]'), '');
    final na = norm(a.name);
    final nb = norm(b.name);
    if (na.isEmpty || nb.isEmpty) return 0;
    double title;
    if (na == nb) {
      title = 1;
    } else if (na.contains(nb) || nb.contains(na)) {
      title = 0.85;
    } else {
      title = 0;
    }
    if (title == 0) return 0;
    final aa = norm(a.artist);
    final ab = norm(b.artist);
    final artistHit = aa.isNotEmpty &&
        ab.isNotEmpty &&
        (aa.contains(ab) || ab.contains(aa) || aa.split('/').any((x) => x.isNotEmpty && ab.contains(x)));
    return artistHit ? title : title * 0.72;
  }

  void _openMyPlaylists() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MyPlaylistsPage(
        player: widget.player,
        account: widget.account,
        onLogin: _openLogin,
        onPlayTrack: () => Navigator.of(context).maybePop(),
      ),
    ));
  }

  void _openMine() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MinePage(
        player: widget.player,
        plugins: widget.plugins,
        account: widget.account,
        onLogin: _openLogin,
        onAccountChanged: widget.onAccountChanged,
        onReloadFeed: _refreshFeedOnly,
        onSearch: () =>
            showSearchSheet(context, widget.player, widget.account, plugins: widget.plugins),
        onDouyin: Lite.douyin ? _listenDouyin : null,
        onDiscover: _openDiscover,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final queue = p.queue;
    final drive = _mode == 'drive';

    // 车机版式：按当前偏好 + 屏幕尺寸算出是否生效，写入全局覆盖，
    // 供各播放页内部所有 Adapt.of(size) 调用点自动获得车机增强参数。
    final screen = MediaQuery.sizeOf(context);
    _carMode = CarLayoutService.resolve(screen, _car.value) || drive;
    Adapt.carOverride = _carMode;
    // 平板板式：偏好写入 Adapt 全局覆盖（on/off/auto），各播放页的
    // Adapt.of(size) 自动按此套用平板布局，横竖屏切换随之重算。
    Adapt.tabletOverride = TabletLayoutService.overrideOf(_tablet.value);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final now = DateTime.now();
        if (_lastBack != null &&
            now.difference(_lastBack!) < const Duration(seconds: 2)) {
          SystemNavigator.pop();
        } else {
          _lastBack = now;
          _snack('再按一次退出气泡水');
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0C1712),
        body: Stack(
          children: [
            if (_boot)
              Center(
                  child: CircularProgressIndicator(color: Bubble.accent))
            else if (queue.isEmpty)
              _Empty(
                error: _bootError,
                onRetry: _bootstrap,
                onImport: () => showPluginSheet(context, widget.plugins),
              )
            else
              GestureDetector(
                // 非驾驶模式：PageView 是垂直切歌，横向手势空闲。
                // 左滑进「我的」页、右滑进「发现」页（进度条的局部横向手势由
                // 子节点优先消费，不会触发这里；驾驶模式本身横向切歌，故停用）。
                onHorizontalDragEnd: drive
                    ? null
                    : (details) {
                        final v = details.primaryVelocity ?? 0;
                        // 用速度阈值，避免轻微斜滑误触；left = 负，right = 正。
                        if (v < -350) {
                          _openMine();
                        } else if (v > 350) {
                          _openDiscover();
                        }
                      },
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    // 只有用户手指拖动（dragDetails 非空）才算「正在切歌」；
                    // 程序 jumpToPage 的滚动 dragDetails 为空，不该置位。
                    if (n is ScrollStartNotification && n.dragDetails != null) {
                      _pageDragging = true;
                    } else if (n is ScrollEndNotification) {
                      // 松手后给 onPageChanged → playAt 一点时间把 index 更新到新页，
                      // 再解除保护，避免这期间 position 通知把页面拽回旧首。
                      Future<void>.delayed(const Duration(milliseconds: 120), () {
                        if (mounted) _pageDragging = false;
                      });
                    }
                    return false; // 继续冒泡，不影响 PageView 自身
                  },
                  child: PageView.builder(
                    controller: _pager,
                    scrollDirection: drive ? Axis.horizontal : Axis.vertical,
                    physics: const BouncingScrollPhysics(),
                    itemCount: queue.length,
                    onPageChanged: (i) {
                      setState(() {});
                      // 程序翻页（恢复现场 / 回前台 / 跟随切歌）不是用户滑动，
                      // 绝不能回写播放器 index，否则会被拽回前面几首。
                      if (_syncingPage) return;
                      if (i != p.index) p.playAt(i);
                    },
                    itemBuilder: (context, i) => _buildPage(i, queue[i]),
                  ),
                ),
              ),
            // 当前音源（插件）连续取流失败：顶部浮出提示，点一下直接进插件导入，
            // 不挡住播放页操作，也可右滑收起。
            if (!_boot && queue.isNotEmpty && p.sourceBroken)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 8,
                left: 16,
                right: 16,
                child: _SourceBrokenBar(
                  gateReason: p.wxKeyGateBlocked ? p.gateReason : 0,
                  onImport: () => showPluginSheet(context, widget.plugins),
                  onDismiss: p.dismissSourceBroken,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPage(int i, Track t) {
    final p = widget.player;
    final liked = PlaylistStore.instance.isLiked(t.id);

    final onLike = () async {
      await PlaylistStore.instance.toggleLiked(t);
      HapticFeedback.lightImpact();
      if (mounted) setState(() {});
    };

    // 推荐模式隐藏了底部栏，听dy / 我的歌单 / 我的 统一收进「···」
    final onMore = () => showMoreSheet(
          context,
          player: p,
          track: t,
          plugins: widget.plugins,
          onReloadFeed: _refreshFeedOnly,
          onDouyin: Lite.douyin ? _listenDouyin : null,
          onPlaylists: _openMyPlaylists,
          onMine: _openMine,
          onSearch: () => showSearchSheet(context, p, widget.account, plugins: widget.plugins),
          // 播放页菜单内直达两个榜单（与我的页同源）
          onGlobalRank: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const GlobalListenRankPage())),
          onListenRank: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const ListenRankPage())),
          gapless: p.gapless,
          onGaplessChanged: (v) => p.setGapless(v),
          mixWithOthers: p.mixWithOthers,
          onMixWithOthersChanged: (v) => p.setMixWithOthers(v),
          openAutoPlay: p.openAutoPlay,
          onOpenAutoPlayChanged: (v) => p.setOpenAutoPlay(v),
          downloadUnlocked: _downloadUnlocked,
          onDownload: () {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => DownloadPage(track: t, player: p),
            ));
          },
          // CyShine 全站：三点菜单（播放页菜单）统一铺满整个屏幕
          fullScreen: true,
          // 1.04.5：free 模式三点面板顶部加智能推荐（时段文案/三模式/风格）
          smartAccount: _mode == 'free' ? widget.account : null,
          // 播放菜单内扫码登录：复用本页登录流程，成功后刷新账号并重载推荐
          onLogin: _openLogin,
          // 1.06.8.1：分享从播放页移到「···」菜单
          onShare: () => _shareTrack(t),
          onSmartPicked: (label) async {
            if (mounted) _snack(label);
          },
        );

    final onQuality = () => showQualitySheet(context, p, source: t.source);
    // 推荐模式 = AppleMusic 歌词页；纯净模式 = 星澜歌词页（都是栖音同款全屏取色）
    final onLyrics = () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FullLyricsPage(
              player: p,
              track: t,
              style: _mode == 'immersive' ? 'star' : 'apple',
            ),
          ),
        );
    // 推荐横屏底部第一个按钮：进全屏沉浸式歌词页（背景铺到状态栏后面）
    final onFullLyrics = () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FullLyricsPage(
              player: p,
              track: t,
              style: _mode == 'immersive' ? 'star' : 'apple',
            ),
          ),
        );
    final onQueue = () => showQueueSheet(context, p);

    // 驾驶模式保留车机 CarPlay 皮肤（左信息 / 右大封面），
    // 推荐 / 纯净共用全屏沉浸皮肤。
    if (_mode == 'drive') {
      return DrivePage(
        key: ValueKey('drive_${t.id}_$i'),
        track: t,
        player: p,
        liked: liked,
        onMenu: _openMode,
        onLike: onLike,
        onQuality: onQuality,
        onQueue: onQueue,
        carMode: _carMode,
      );
    }

    // Free 模式：整页封面取色 + 底部「发现 / 播放 / 我的」
    if (_mode == 'free') {
      return FreePlayer(
        key: ValueKey('free_${t.id}_$i'),
        track: t,
        player: p,
        liked: liked,
        onLike: onLike,
        onDislike: () async {
          await p.removeCurrentAndPlayNext();
          HapticFeedback.lightImpact();
          if (mounted) _snack('已移除「${t.name}」，为你播放下一首');
        },
        onMore: onMore,
        onQuality: onQuality,
        onLyrics: onLyrics,
        onFullLyrics: onFullLyrics,
        onQueue: onQueue,
        onCast: () => _snack('未发现可投屏设备，请确认与车机处于同一网络'),
        onShare: () => _shareTrack(t),
        onAddPlaylist: () => showAddToPlaylistSheet(context, t),
        onRefreshFeed: _refreshFeedOnly,
        onMenu: _openMode,
        onSearch: () =>
            showSearchSheet(context, p, widget.account, plugins: widget.plugins),
        onDiscover: _openDiscover,
        onMine: _openMine,
        onUnlockDownload: _unlockDownload,
        carMode: _carMode,
      );
    }

    return ImmersivePlayer(
      key: ValueKey('${_mode}_${t.id}_$i'),
      track: t,
      player: p,
      liked: liked,
      mode: _mode,
      onLike: onLike,
      onMore: onMore,
      onQuality: onQuality,
      onLyrics: onLyrics,
      onFullLyrics: onFullLyrics,
      onQueue: onQueue,
      onCast: () => _snack('未发现可投屏设备，请确认与车机处于同一网络'),
      onMenu: _openMode,
      onExit: () => _exitImmersive(),
      onUnlockDownload: _unlockDownload,
      onSearch: () => showSearchSheet(context, p, widget.account, plugins: widget.plugins),
      carMode: _carMode,
    );
  }
}

class _Empty extends StatelessWidget {
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback onImport;
  const _Empty({this.error, required this.onRetry, required this.onImport});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('🫧', style: TextStyle(fontSize: 44)),
            const SizedBox(height: 14),
            Text(error ?? '暂时没有取到推荐',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: Color(0xCCFFFFFF))),
            const SizedBox(height: 18),
            OutlinedButton(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                foregroundColor: Bubble.accent,
                side: BorderSide(color: Bubble.accent.withValues(alpha: 0.5)),
                shape:
                    RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('重新加载'),
            ),
            const SizedBox(height: 10),
            // 取不到歌多半是音源（插件）失效：直接给一条导入其它插件的路。
            TextButton(
              onPressed: onImport,
              child: Text('导入其它插件',
                  style: TextStyle(fontSize: 13, color: Bubble.accent)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 音源失效提示条：连续取流失败时浮在播放页顶部。
/// 文案直白一点——用户此刻只知道「放不出声」，要告诉他下一步能做什么。
class _SourceBrokenBar extends StatelessWidget {
  final VoidCallback onImport;
  final VoidCallback onDismiss;
  /// 门禁原因：0=普通连接中断 / 1=未配置汽水音源 / 2=汽水源总开关已关闭。
  final int gateReason;
  const _SourceBrokenBar({
    required this.onImport,
    required this.onDismiss,
    this.gateReason = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: const Color(0xF01A2420),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Bubble.accent.withValues(alpha: 0.35)),
          boxShadow: const [
            BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 6)),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: Bubble.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(Icons.extension_off_rounded,
                  size: 17, color: Bubble.accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(gateReason == 2
                          ? '汽水源额度已达上限'
                          : gateReason == 1
                              ? '未配置汽水音源，无法播放'
                              : '当前音源连接中断',
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                  const SizedBox(height: 2),
                  Text(gateReason == 2
                          ? '晚点再试，请联系管理员开启汽水源'
                          : gateReason == 1
                              ? '请导入汽水插件或填入万象 Key 后即可播放'
                              : '正在自动重试，几秒后会自动接着播',
                      style: const TextStyle(fontSize: 11, color: Color(0x99FFFFFF))),
                ],
              ),
            ),
            GestureDetector(
              onTap: onImport,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Bubble.accent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Text('去导入',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF07120D))),
              ),
            ),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close_rounded, size: 16),
              color: const Color(0x88FFFFFF),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            ),
          ],
        ),
      ),
    );
  }
}

