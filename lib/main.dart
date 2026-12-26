import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/api.dart';
import 'core/app_theme.dart';
import 'core/device.dart';
import 'core/history_store.dart';
import 'core/ikun_key.dart';
import 'core/license.dart';
import '../core/lite_flags.dart';
import 'core/listen_cache.dart';
import 'core/listen_stats.dart';
import 'core/playlist_store.dart';
import 'core/bottom_bar_style.dart';
import 'core/lyric_size.dart';
import 'core/media_notification.dart';
import 'core/models.dart';
import 'core/sound_fx.dart';
import 'core/updater.dart';
import 'player/music_player.dart';
import 'plugin/apple_source.dart';
import 'plugin/gd_apple_source.dart';
import 'plugin/plugin_manager.dart';
import 'ui/desktop_lyrics.dart';
import 'ui/feed_screen.dart';
import 'ui/gate_screen.dart';
import 'ui/join_group_dialog.dart';
import 'ui/license_screen.dart';
import 'ui/login_screen.dart';
import 'ui/cover_color.dart';
import 'ui/theme.dart';
import 'ui/update_sheet.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 全屏沉浸：内容一直铺到状态栏 / 导航条后面（图 1 的效果）
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
    systemStatusBarContrastEnforced: false,
  ));
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('FlutterError: ${details.exceptionAsString()}');
  };
  // HxCore 引擎能力探测：必须在播放器创建之前完成。
  // 能建起系统均衡器才挂音效管线；建不起来（部分 ROM 报 Error -3）
  // 就只保留调音 UI，绝不拖累播放。
  try {
    await SoundFx.instance.probe();
  } catch (_) {}
  // 1.076：一次性强制迁移到浅紫灰毛玻璃主题。
  await UiThemeService.instance.load();
  runApp(const BubbleApp());
}

/// 全局 Navigator：登录页必须从这里 push，
/// 否则用 State 的 context（在 MaterialApp 之上）拿不到 Navigator，点「切换」没反应。
final GlobalKey<NavigatorState> appNavKey = GlobalKey<NavigatorState>();

class BubbleApp extends StatefulWidget {
  const BubbleApp({super.key});
  @override
  State<BubbleApp> createState() => _BubbleAppState();
}

class _BubbleAppState extends State<BubbleApp> with WidgetsBindingObserver {
  final PluginManager _plugins = PluginManager();
  final MusicPlayer _player = MusicPlayer.instance;

  // 首次进入主界面：显示启动转圈圈，_boot() 初始化完成后再进播放页。
  // 门禁（首次音源门禁 / 卡密 / 版本停用）依旧跳过，转圈结束直达播放页。
  bool _ready = false;
  /// 卡密门禁（1.06.8.1：按用户要求「不取消门禁在线校验」——
  /// 首帧按未激活处理，_boot() 里 License.activated 决定直达播放页还是进激活页；
  /// _verifyLicense() 在线校验链路完整保留，免激活模式下服务端签发游客令牌自动放行）。
  bool _licensed = false;
  QsAccount _account = QsAccount.guest;
  UpdateInfo? _update;
  bool _deprecated = false;

  /// 版本状态轮询间隔：2 秒一次。用于检测「本版本是否被停用」（整屏拦截），
  /// 与在线更新弹窗无关——用户已要求取消在线更新弹窗，不再推送更新提示。
  static const Duration _deprecatePolling = Duration(seconds: 2);
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    // 切后台 / 被系统回收前把播放现场存下来，下次打开接着放
    WidgetsBinding.instance.addObserver(this);
    // 卡密门禁（仅气泡水 Pro）：未激活进入激活页；激活 / 覆盖安装后凭本机
    // 令牌直接进主界面，令牌过期但卡密仍有效时会自动就地续签。
    Api.tokenProvider = () => License.token;
    Api.onLicenseLost = () {
      if (!mounted) return;
      // 先退回激活页，再后台跟服务端续一次：设备没换、卡密没过期就能自动恢复
      setState(() => _licensed = false);
      unawaited(_verifyLicense());
    };
    // 插件开关 / 增删插件后重建：关闭总开关即时回到门禁页
    _plugins.onChanged = () {
      if (mounted) setState(() {});
    };
    // 运行中网关回 426（管理端刚停用本版本）→ 立刻整屏拦截
    Api.onDeprecated = () async {
      if (!mounted || _deprecated) return;
      final info = await Updater.check();
      if (!mounted) return;
      setState(() {
        _deprecated = true;
        _update = info ??
            const UpdateInfo(
              latestCode: 0,
              latestName: '',
              url: '',
              size: 0,
              md5: '',
              notes: '',
              minCode: 1,
              enabled: true,
            );
      });
    };
    _boot();
    // 每 5 秒问一次版本状态：后台一停用，旧版在 5 秒内被整屏拦住，
    // 不用等下次冷启动或触发其它接口。
    _pollTimer = Timer.periodic(_deprecatePolling, (_) => _pollDeprecated());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // paused：退到后台；detached：进程即将结束。两种都立刻落盘。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _player.onEnterBackground();
      _player.persistNow();
      unawaited(ListenStats.instance.flush());
      // 退出后台也算一次 IP 请求：推一次在线心跳，管理页在线设备实时更新
      unawaited(License.ping());
    } else if (state == AppLifecycleState.resumed) {
      // 回来时若后台把这首放完了，退回原进度、留在同一首，不自动跳歌
      _player.onReturnForeground();
      // 顺手续一次卡密（长时间挂后台令牌可能过期，卡密有效就自动续签）
      if (License.token.isNotEmpty) {
        unawaited(_verifyLicense());
      } else {
        // 免激活 / 游客态也记一次 IP 请求，在线设备同样实时
        unawaited(License.ping());
      }
      // 回到前台立即复查版本放行状态：管理网页刚改过放行版本时，
      // 无需重启 APP、也不用等 5 秒轮询，直接恢复播放页。
      unawaited(_pollDeprecated());
      // 用户在系统设置里给了悬浮窗权限后回到 App：刷新授权并重新拉起系统窗
      unawaited(() async {
        await DesktopLyricsBridge.refresh();
        await DesktopLyricsBridge.sync();
      }());
    }
  }

  /// 只关心「本版本是否被停用」：命中就整屏拦截；管理端一旦改回放行，
  /// 下次轮询立即自动解锁、回到播放页，无需重启 APP。
  Future<void> _pollDeprecated() async {
    if (!mounted) return;
    final info = await Updater.check();
    if (!mounted || info == null) return;
    if (!info.banned) {
      // 管理端已把放行版本调低 / 重新放行：自动从停用页恢复播放。
      if (_deprecated) {
        setState(() {
          _deprecated = false;
          _update = info;
        });
        return;
      }
      // 有新版但没被停用：用户已要求取消在线更新弹窗，不再柔性推送更新提示。
      // 仅静默记录版本信息，绝不弹窗打扰；版本被停用仍走下方整屏拦截。
      if (info.hasUpdate) {
        setState(() => _update = info);
      }
      return;
    }
    // 仍被停用：仅首次命中时整屏拦截，已拦截则不重复 setState。
    if (!_deprecated) {
      setState(() {
        _update = info;
        _deprecated = true;
      });
    }
  }

  /// 播放器初始化：订阅位置/状态流 + 恢复上次现场 + 起媒体通知。
  /// 老用户走 _boot（启动时卡密就通过）；新用户在激活页现输卡密走
  /// _onLicensed。两条路径都必须初始化——漏掉的话 positionStream 没订阅，
  /// 进度条冻结；没有 audioSource，中间播放键也像点不动。
  /// 用标志保证只跑一次（init 内部虽有 ??= 保护，restoreState 不能重复）。
  bool _playbackInited = false;

  Future<void> _initPlayback() async {
    if (_playbackInited) return;
    _playbackInited = true;
    try {
      _player.init();
      // 播放模式（顺序 / 单曲 / 随机）先读出来，界面一进来就是上次的模式
      unawaited(_player.loadPlayMode());
      // 播放历史 / 边听边存的上限与索引先读进内存，打开页面就是真实数据
      unawaited(HistoryStore.instance.load());
      unawaited(ListenCache.instance.load());
      // 听歌统计（气泡水听歌榜）：本机累计时长 / 最常听 / 时段
      unawaited(ListenStats.instance.load());
      // Free 模式底栏样式（原生 / 玻璃），默认原生
      unawaited(BottomBarStyleService.instance.load());
      // 播放页歌词字号档位（大 / 中 / 小），默认中
      unawaited(LyricSizeService.instance.load());
      // 桌面歌词配置（启用 / 锁定 / 多行 / 位置宽度），随后接系统悬浮窗桥
      unawaited(() async {
        await DesktopLyrics.load();
        await DesktopLyricsBridge.init();
      }());
      // 「打开App时自动播放」开关要先于恢复现场读出，否则恢复时读不到开关值。
      // 只是本地读，几十毫秒；随后再恢复现场（队列/进度本地读、取流后台）。
      unawaited(() async {
        await _player.loadOpenAutoPlay();
        await _player.loadGapless();
        await _player.loadMixWithOthers();
        await _player.loadQualityBySource();
        await _player.restoreOnce();
      }());
    } catch (e) {
      debugPrint('播放器初始化失败: $e');
    }
    try {
      // 原生媒体通知：异常不得影响启动
      await MediaNotification.init(_player);
    } catch (e) {
      debugPrint('媒体通知初始化失败（已忽略）: $e');
    }
  }

  Future<void> _boot() async {
    // 设备标识最先就绪：账号 / 歌单都按 did 隔离（只读本地，几十毫秒）
    try {
      await Device.init();
    } catch (e) {
      debugPrint('设备标识初始化失败: $e');
    }
    // 播放器订阅 / 恢复现场 / 媒体通知：全部后台跑，不再挡首屏
    unawaited(_initPlayback());
    // 卡密：先读本机令牌（覆盖安装沿用，有效期内不用重新激活）
    try {
      await License.load();
    } catch (e) {
      debugPrint('卡密读取失败: $e');
    }
    unawaited(_verifyLicense());
    // 恢复用户导入的 iKun 卡密（独立于音源插件，供搜索/歌词/取流鉴权）
    unawaited(IkunKeyStore.instance.load());
    // 恢复用户上次在音效面板里选中的项（只影响按钮/面板显示与偏好持久化；
    // 本设备不支持原生音效引擎，不会触碰均衡器，见 sound_fx.dart 的说明）。
    if (Lite.soundEffectSheet) {
      try {
        await SoundFx.instance.restore();
      } catch (e) {
        debugPrint('音效恢复失败: $e');
      }
    }
    try {
      await _plugins.load();
    } catch (e) {
      debugPrint('插件加载失败: $e');
    }
    // 云更新下发音源脚本：服务端 /api/app/version 带 cloudSource，启动时下载
    // 并自动导入（按版本去重，不动用户自己导入的插件）。走脚本自己的后端取流，
    // 不依赖 CIT key / 卡密。失败静默，绝不挡首屏。
    unawaited(() async {
      try {
        final info = await Updater.check();
        final cs = info?.cloudSource;
        if (cs != null && cs.valid) {
          await _plugins.ensureCloudScript(cs.url, cs.version, cs.name);
        }
      } catch (e) {
        debugPrint('云音源脚本导入失败: $e');
      }
    }());
    // 音源插件取流：播放时把「已启用插件的 pid」交给服务端，由服务端的
    // 插件宿主真正跑脚本取流（网易云 / 酷狗 / QQ / 汽水都走这条路），
    // 服务端不必再逐个平台维护 key。这里先预热登记，别等到点了播放才传脚本。
    Api.pluginPidsProvider = () => _plugins.pidsForPlayback();
    // 汽水门禁放行判断：没导入万象 Key 时，只要还开着其它导入插件
    // （落雪 lx-cit / MusicFree 等，能正常取汽水流）就放行，避免误伤。
    Api.qishuiPluginProvider = () async => _plugins.activePlugins.isNotEmpty;
    // 本地插件搜索：导入的 MusicFree 插件若声明了对应音源，先在本机跑它的
    // search（含汽水），让「导入的插件」真正参与搜索，而不只是显示图标。
    Api.searchPluginProvider = (source, kw) =>
        _plugins.searchViaMusicFree(source, kw);
    // 客户端本地取流：导入的落雪脚本在手机上自己跑，先于服务端链路尝试。
    // 脚本里的接口 / key 原样生效，服务端侧 key 过期也不影响播放。
    Api.localResolveProvider = ({
      required String source,
      required Map<String, dynamic> musicInfo,
      required String quality,
    }) => _plugins.resolveLocally(
      source: source,
      musicInfo: musicInfo,
      quality: quality,
    );
    // Apple Music 备用音源：搜索走 iTunes 官方接口，播放交给本机插件。
    AppleSource.instance.pluginProvider =
        () => _plugins.clientDeclaring(const ['am', 'apple']);
    // 没有 Apple 专用通道的插件（如 ikun 音源）也别闲着：Apple 曲目交给
    // 它用自己的 tx / wy / kg / kw 通道代取同一首歌，备用音源不参与。
    AppleSource.instance.anyPluginProvider = () => _plugins.anyStreamClient();
    AppleSource.instance.crossResolve = (track, quality) =>
        Api.resolveAudio(track, quality);
    // 备用音源开关默认关闭，懒加载一次本地偏好
    unawaited(AppleSource.instance.ensureLoaded());
    // 独立「GD 音乐台 Apple」插件：默认开启，懒加载本地开关（与其它 Apple 插件独立）
    unawaited(GdAppleSource.instance.ensureLoaded());
    unawaited(() async {
      try {
        await _plugins.ensurePids();
      } catch (_) {}
    }());
    // 后台预热本机音源沙箱：第一次播放 / 下载就能直接用插件取流。
    unawaited(() async {
      try {
        await _plugins.warmUp();
      } catch (_) {}
    }());
    unawaited(Api.loadWxKey());
    // 首屏立刻放出来：歌曲列表自己会先铺本地现场，再补网络数据
    if (mounted) {
      setState(() {
        _ready = true;
        _licensed = Lite.noLicense || License.activated;
      });
    }
    // 后面这些都不影响进入速度：账号、版本检查、公告
    unawaited(_loadAccount());
    unawaited(_checkUpdate());
    unawaited(_maybeShowNotice());
  }

  /// 卡密校验：有本机令牌就跟服务端对一次。
  /// 网络失败时沿用本地激活状态（离线也能进）；服务端明确说没绑定 / 到期 /
  /// 停用才清掉令牌回到激活页。
  Future<void> _verifyLicense() async {
    // 精简版免卡密：直接放行，不进激活页、不做在线卡密门禁。
    if (Lite.noLicense) {
      License.activated = true;
      if (mounted) setState(() => _licensed = true);
      return;
    }
    // 清数据后本地令牌会丢，但只要硬件号在，就交给 refresh 凭 hwid 向服务端
    // 找回授权（自动重签令牌），无需重新输卡密。两者都没有才退回激活页。
    if (License.token.isEmpty && Device.hwid.isEmpty) {
      if (mounted) setState(() => _licensed = false);
      return;
    }
    final ok = await License.refresh();
    if (!mounted) return;
    if (!ok) await License.clear();
    setState(() => _licensed = ok);
  }

  /// 账号变化时，把「气泡水听歌榜」数据切到该账号名下：
  /// 不同账号各看各的，登录账号还会与云端快照合并（换设备可同步）。
  void _syncListenAccount(QsAccount acc) {
    final uid = acc.loggedIn ? acc.userId : '';
    unawaited(ListenStats.instance.setAccount(
      uid,
      nick: acc.nickname,
      avatar: acc.avatar,
    ));
    // 本地歌单也跟随账号：登录后拉取云端合并、变更时推送，实现手机/车机跨设备同步。
    unawaited(PlaylistStore.instance.setAccount(uid));
  }

  /// 账号信息：先用本地缓存立即铺出登录态/头像（版本更新、云更新后网络未就绪
  /// 或 session 抖动时头像不再消失），再后台拉网络刷新并自动同步最新头像。
  Future<void> _loadAccount() async {
    // 第一步：本地缓存秒显，保持状态不丢（云更新 / 版本更新时不闪成游客）。
    try {
      final cached = await Api.accountCached();
      if (cached.loggedIn && mounted) {
        setState(() => _account = cached);
        _syncListenAccount(cached);
      }
    } catch (_) {}
    // 第二步：网络为准（每次都是实时请求，云更新后头像升级 URL 会自然刷新），
    // 成功后写缓存并同步听歌榜账号。
    try {
      final acc = await Api.account();
      if (mounted) setState(() => _account = acc);
      _syncListenAccount(acc);
    } catch (_) {}
  }

  /// 内测招募公告：恢复为「每次进入软件都弹」，确保用户能看到内测群号。
  bool _noticeChecked = false;

  Future<void> _maybeShowNotice() async {
    if (_noticeChecked) return;
    _noticeChecked = true;
    // 等主界面把首帧铺好再弹，避免压住启动过渡
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    final ctx = appNavKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (_) => const JoinGroupDialog(),
    );
  }

  /// 版本检测：仅静默记录版本信息，不再弹窗（用户已要求取消在线更新弹窗）。
  /// - 低于服务端 minVersionCode → 整屏拦截（由 _pollDeprecated 负责）
  /// - 有新版本 → 只更新 _update，绝不弹窗打扰
  Future<void> _checkUpdate() async {
    final info = await Updater.check();
    if (!mounted || info == null) return;
    setState(() => _update = info);
    // 不弹窗：用户要求取消在线更新弹窗。
    return;
  }

  Future<void> _forceUpdate() async {
    final info = _update;
    if (info == null) return;
    final ctx = appNavKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showUpdateDialog(ctx, info, force: true);
  }

  Future<void> _openLogin() async {
    final nav = appNavKey.currentState;
    if (nav == null) return;
    await nav.push(
      MaterialPageRoute(
        builder: (_) => LoginScreen(
          onLoggedIn: (acc) async {
            if (mounted) setState(() => _account = acc);
            _syncListenAccount(acc);
            if (nav.canPop()) nav.pop();
            // 登录成功：按账号推送 30 首
            try {
              await _player.pushInitialFeed(limit: 30);
            } catch (_) {}
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '气泡水音乐',
      navigatorKey: appNavKey,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        physics: const BouncingScrollPhysics(),
      ),
      builder: (context, child) => _LyricsOverlayHost(
        player: _player,
        child: child ?? const SizedBox.shrink(),
      ),
      // 1.06.8.1：修复打开软件黑屏——启动转圈页背景由近黑 0xFF0D0806 改为青绿渐变，
      // 与发现页 CsGreenBackdrop 一致，indicator 用亮青绿，消除启动 2-3 秒纯黑。
      // 卡密门禁在线校验保留：_boot() 里 License.activated 决定是否直达播放页；
      // 未激活进 LicenseScreen，校验通过后直达 FeedScreen（顶栏「模式选择」）。
      // 首次音源门禁（GateScreen）与版本停用拦截仍跳过；内测招募弹窗保留。
      // 版本停用拦截：服务端把本版本停用（minVersionCode 抬高）后，
      // _pollDeprecated / Api.onDeprecated 会置 _deprecated=true，这里整屏拦截，
      // 只剩「下载最新版本」一条路。此前该分支被误删，导致服务端明明下发了
      // 停用信号，客户端却不拦截，表现为「版本没停」。
      home: (_deprecated || (_update?.banned ?? false))
          ? DeprecatedScreen(
              info: _update ??
                  const UpdateInfo(
                    latestCode: 0,
                    latestName: '',
                    url: '',
                    size: 0,
                    md5: '',
                    notes: '',
                    minCode: 1,
                    enabled: true,
                  ),
              onInstall: _forceUpdate,
            )
          : !_ready
          ? Scaffold(
              body: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF1B5741),
                      Color(0xFF174A38),
                      Color(0xFF2B2E42),
                    ],
                  ),
                ),
                child: Center(
                  child: CircularProgressIndicator(
                    color: Color(0xFF8B8FE0),
                    strokeWidth: 3,
                  ),
                ),
              ),
            )
          : !_licensed
          ? LicenseScreen(
              onActivated: () {
                if (mounted) setState(() => _licensed = true);
                unawaited(_loadAccount());
              },
            )
          : FeedScreen(
              player: _player,
              plugins: _plugins,
              account: _account,
              onLogin: _openLogin,
              onAccountChanged: (acc) {
                if (mounted) setState(() => _account = acc);
                _syncListenAccount(acc);
              },
            ),
    );
  }
}

/// 桌面歌词悬浮层宿主：挂在 MaterialApp.builder，把歌词窗直接叠在整页之上。
///
/// 用 Stack 而不是 Overlay：builder 的 context 在 Navigator 之上，拿不到
/// Overlay；直接叠层最稳，且 ValueListenableBuilder 会监听 revision 即时显示。
class _LyricsOverlayHost extends StatelessWidget {
  final MusicPlayer player;
  final Widget child;
  const _LyricsOverlayHost({required this.player, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        // 悬浮歌词窗：未启用时是 SizedBox.shrink 不拦截任何点击；
        // 启用时只有歌词窗那一小块区域接收拖拽，其余区域照常点击底层页面。
        DesktopLyricsLayer(player: player),
      ],
    );
  }
}
