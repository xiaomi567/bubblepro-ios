import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/history_store.dart';
import '../core/listen_cache.dart';
import '../core/listen_stats.dart';
import '../core/license.dart';
import '../core/models.dart';
import '../core/sound_fx.dart';

/// 播放模式：顺序（播完一批换下一批）/ 单曲循环 / 随机
enum PlayMode {
  order,
  single,
  shuffle,
}

/// 播放核心：just_audio + 队列 + 汽水推送逻辑。
/// 规则：一次推送 30 首；播完 30 首自动刷新「今日推荐」再推 30 首。
class MusicPlayer extends ChangeNotifier {
  MusicPlayer._();
  static final MusicPlayer instance = MusicPlayer._();

  /// 播放器实例。
  ///
  /// 品牌调音走 ExoPlayer 的 PCM 软件 DSP（见 packages/just_audio 的
  /// HxEqProcessor），不需要在这里挂系统 audiofx —— vivo 等 ROM 封禁
  /// 系统效果器时同样生效，也不会因为挂载失败导致整条播放链起不来。
  final AudioPlayer _player = AudioPlayer(
    // 在线播放「偶发断续」优化：显式给 ExoPlayer 配在线流缓冲参数。
    // 默认 bufferForPlayback=2.5s、rebuffer=5s、max=50s，弱网/起播抖动时
    // 很容易 buffer underrun 停一下再续，听感就是「播着播着卡一下」。
    // 这里提高起播与重缓冲门槛、拉大缓冲窗口，让网络波动被缓冲吃掉，
    // 播放更连贯；值随 just_audio 本地包下沉到 ExoPlayer，实测生效。
    audioLoadConfiguration: AudioLoadConfiguration(
      androidLoadControl: const AndroidLoadControl(
        minBufferDuration: Duration(seconds: 15),
        maxBufferDuration: Duration(seconds: 60),
        bufferForPlaybackDuration: Duration(milliseconds: 3500),
        bufferForPlaybackAfterRebufferDuration: Duration(seconds: 6),
        prioritizeTimeOverSizeThresholds: true,
        backBufferDuration: Duration(seconds: 4),
      ),
    ),
    // 关掉「音频焦点变化自动暂停」：just_audio 的 handleInterruptions 在
    // 焦点被短暂抢走（系统提示音、通知、蓝牙切换、国产 ROM 的焦点抖动）
    // 时只 pause、不会自己恢复，表现出来就是「播到一半突然没声/暂停」。
    // 通知栏与蓝牙的控制仍走 MediaSession（MiuMediaService），不受影响。
    handleInterruptions: false,
    // 1.04.6 修复「允许与其他应用一同播放」开关不生效：
    // just_audio 默认 handleAudioSessionActivation=true，每次 _play() 都会
    // audioSession.setActive(true) 去申请独占音频焦点。Android 上别的应用
    // （QQ音乐/抖音）随后申请焦点时，系统就把本 App 让出焦点并停播——这正是
    // 「打开混播开关，切到别的软件放歌，气泡水Pro自己停了」的根因。
    // 关掉它后本 App 起播不再抢焦点，配合 _applyAudioAttributes 里把音频
    // usage 设成 game（不参与焦点仲裁），即可稳定与其它 App 同时出声。
    handleAudioSessionActivation: false,
    androidApplyAudioAttributes: true,
  );

  /// 取流结果缓存：切歌/换音质直接命中，减少等待与卡顿。
  ///
  /// 但汽水 / CIT 给的都是**带短时签名的直链**（几分钟到 1 小时就失效）。
  /// 缓存没有时效的话，隔一会儿切回同一首、或很久以后才播到预取的下一首，
  /// 播放器拿到的就是一条过期链接 —— 表现正是「切歌没声音、重启 App 才好」。
  /// 所以这里一律带 TTL，过期就重新取流。
  static const Duration _urlTtl = Duration(minutes: 8);
  final Map<String, _UrlHit> _urlCache = {};

  List<Track> _queue = [];
  int _index = 0;
  bool _playing = false;
  bool _loading = false;
  bool _refreshing = false;

  /// 待播列表手动下滑加载下一批：拉推荐流并「追加」到队尾（不打断当前播放）。
  bool _loadingMore = false;
  bool get loadingMore => _loadingMore;

  bool _autoPlay = true;

  /// 队列末尾兜底：部分机型在后台 / 锁屏 / 省电策略下 just_audio 不发
  /// completed 事件，只靠事件监听会停在 30 首的最后一首不续下一批。
  /// 每秒检查一次「进度已到末尾但没切歌」，到点主动触发续批。
  DateTime? _tailAt;
  Timer? _tailTimer;

  /// 当前队列是不是「今日推荐流」：只有推荐流播完才去刷新下一批；
  /// 用户自己的歌单 / 搜索结果播完最后一首时循环回第一首，
  /// 否则「顺序播放」会莫名其妙变成一堆没听过的推荐歌。
  bool _isFeedQueue = false;

  /// 1.04.5 智能推荐：记住当前推荐流的 preference/scene，
  /// 播完一批后用同样参数续下一批（新鲜/熟悉/默认/风格保持一致）。
  String _feedPreference = 'default';
  String? _feedScene;

  /// 播放模式：顺序 / 单曲循环 / 随机。三选一，落盘后下次启动沿用。
  PlayMode _mode = PlayMode.order;

  /// 无缝切歌：默认开。播放到 10% 就预取下一首地址，切歌时不再等取流。
  bool _gapless = true;
  bool get gapless => _gapless;

  /// 打开气泡水Pro时自动播放：默认关闭。开启后启动恢复现场会接着出声；
  /// 关闭时只恢复界面与进度，不自动发声，等用户手动点播放。
  bool _openAutoPlay = false;
  bool get openAutoPlay => _openAutoPlay;
  static const String _openAutoPlayKey = 'bubble_open_autoplay_v1';

  /// 允许与其他应用一同播放（混播）：默认打开。
  /// 打开时把 Android 音频属性设成 game usage——刷抖音/发语音/来电等其它 App
  /// 出声时系统不会抢走本 App 焦点，两路声音可同时出来；关闭时回到标准 media
  /// usage + 独占焦点（其它 App 抢焦点时暂停、归还后续播，见 _onAudioInterruption）。
  /// 偏好落盘 bubble_mix_with_others_v1，下次启动沿用。
  bool _mixWithOthers = true;
  bool get mixWithOthers => _mixWithOthers;
  // 1.06.8.1 修复「混播默认开启不生效」：换新 key 避免旧版本写入的 false
  // 覆盖默认值；用户此后手动切换会落到新 key。
  static const String _mixWithOthersKey = 'bubble_mix_with_others_v2';

  Future<void> loadMixWithOthers() async {
    try {
      final sp = await SharedPreferences.getInstance();
      // 默认 true（与其它应用一同播放）。仅当用户在新 key 显式关过才为 false。
      _mixWithOthers = sp.getBool(_mixWithOthersKey) ?? true;
    } catch (_) {}
    await _applyAudioAttributes();
    notifyListeners();
  }

  Future<void> setMixWithOthers(bool v) async {
    if (_mixWithOthers == v) return;
    _mixWithOthers = v;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_mixWithOthersKey, v);
    } catch (_) {}
    await _applyAudioAttributes();
  }

  /// 把混播偏好落到音频会话配置上（1.06.8 恢复混播，默认开）。
  ///
  /// 混播开：usage=game（不参与媒体焦点仲裁）+ AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
  ///   + 不主动申请焦点 + 不订阅中断 → 刷抖音/发语音/来电时两路声音同时出来。
  /// 混播关：usage=media + AUDIOFOCUS_GAIN 独占焦点 + 订阅中断 → 别的 App 抢焦点
  ///   时暂停、归还后续播（见 _onAudioInterruption）。
  /// just_audio 构造时订阅 configurationStream，configure 后自动同步到 player。
  Future<void> _applyAudioAttributes() async {
    // 1.06.8.1 修复「混播默认开启不生效」：
    // 回到旧版已验证有效的路径——直接给 just_audio 播放器设 Android 音频属性，
    // usage=game 让本 App 不参与媒体焦点仲裁，两路声音可同时出来。
    // 不再用 AudioSession.configure 的 focusGainType（gainTransientMayDuck 仍会
    // 向系统申请焦点，正是它导致「开了混播切到抖音还是被停」）。
    // 焦点不申请靠两处保证：构造 handleAudioSessionActivation=false +
    // 混播路径全程不调 AudioSession.setActive(true)。
    try {
      await _player.setAndroidAudioAttributes(
        AndroidAudioAttributes(
          contentType: AndroidAudioContentType.music,
          usage: _mixWithOthers ? AndroidAudioUsage.game : AndroidAudioUsage.media,
        ),
      );
    } catch (_) {}
    try {
      final session = await AudioSession.instance;
      if (_mixWithOthers) {
        // 混播：取消任何焦点中断订阅，彻底不参与焦点仲裁、不暂停。
        await _focusSub?.cancel();
        _focusSub = null;
        _stopFocusResumeWatch();
        _pausedByFocus = false;
        // 主动释放可能已持有的焦点，避免残留独占。
        try { await session.setActive(false); } catch (_) {}
      } else {
        // 独占：订阅焦点中断，起播时申请焦点。
        _focusSub ??= session.interruptionEventStream.listen(_onAudioInterruption);
        if (_player.playing) {
          try { await session.setActive(true); } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// 启动时读取「打开时自动播放」开关。
  Future<void> loadOpenAutoPlay() async {
    try {
      final sp = await SharedPreferences.getInstance();
      _openAutoPlay = sp.getBool(_openAutoPlayKey) ?? false;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setOpenAutoPlay(bool v) async {
    _openAutoPlay = v;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_openAutoPlayKey, v);
    } catch (_) {}
  }

  String _quality = 'highest';

  /// 每个平台独立音质：QQ / 酷狗 / Apple Music / 汽水各自记住用户选的档位。
  /// 从某平台跳到汽水播放、再切音质时，回到该平台仍用它自己的档位。
  final Map<String, String> _qualityBySource = {};
  static const String _qualityBySourceKey = 'bubble_quality_by_source_v1';

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  int _batchNo = 0;
  int _consecutiveFail = 0;

  /// 连续取流 / 播放失败次数达到阈值后置 true：说明当前音源（插件）已失效，
  /// 播放页据此提示「导入其它插件」。等到任意一首歌成功出声自动复位。
  bool _sourceBroken = false;

  /// 汽水播放被门禁拦下：顶部提示条改用专门文案。成功出声后自动复位。
  /// 0=无 / 1=未导入万象 Key / 2=汽水源总开关已关闭。
  bool _wxKeyGateBlocked = false;
  bool get wxKeyGateBlocked => _wxKeyGateBlocked;
  int _gateReason = 0;
  /// 0=普通连接中断 / 1=未配置汽水音源 / 2=汽水源总开关已关闭。
  int get gateReason => _gateReason;

  /// 播放现场（队列 / 当前曲 / 进度 / 音质 / 随机循环）落盘，
  /// 进程被系统回收后再打开能接着上一次的位置继续听。
  static const String _stateKey = 'bubble_player_state_v1';
  Timer? _saveTimer;
  bool _restoring = false;

  /// -------- 睡眠定时 --------
  /// 两种模式：倒计时到点停止（_sleepAt），或「播完当前这首」后停止（_sleepAfterTrack）。
  DateTime? _sleepAt;
  Timer? _sleepTick;
  bool _sleepAfterTrack = false;
  Duration _sleepTotal = Duration.zero;

  /// 定时触发（到点 / 播完本曲）时回调一次，播放页据此弹提示。
  VoidCallback? onSleepFired;

  DateTime? get sleepAt => _sleepAt;
  bool get sleepAfterTrack => _sleepAfterTrack;
  bool get hasSleepTimer => _sleepAt != null || _sleepAfterTrack;

  /// 倒计时剩余时间（未开启 / 播完本曲模式返回 null）。
  Duration? get sleepRemaining {
    final at = _sleepAt;
    if (at == null) return null;
    final d = at.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  /// 倒计时进度 0..1（用于环形进度），无倒计时返回 null。
  double? get sleepProgress {
    final r = sleepRemaining;
    if (r == null || _sleepTotal.inMilliseconds <= 0) return null;
    final v = 1 - r.inMilliseconds / _sleepTotal.inMilliseconds;
    return v.clamp(0.0, 1.0);
  }

  /// 菜单右侧展示的一行状态文案。
  String get sleepLabel {
    if (_sleepAfterTrack) return '播完本曲停止';
    final r = sleepRemaining;
    if (r == null) return '未开启';
    final m = r.inMinutes;
    final s = r.inSeconds % 60;
    return m >= 1 ? '$m 分钟后停止' : '${s.toString().padLeft(2, '0')} 秒后停止';
  }

  /// 开始倒计时睡眠定时（到点自动暂停播放）。
  void startSleepTimer(Duration d) {
    _sleepTick?.cancel();
    _sleepAfterTrack = false;
    _sleepTotal = d;
    _sleepAt = DateTime.now().add(d);
    _sleepTick = Timer.periodic(const Duration(seconds: 1), (t) {
      final at = _sleepAt;
      if (at == null) {
        t.cancel();
        return;
      }
      if (!DateTime.now().isBefore(at)) {
        t.cancel();
        _sleepTick = null;
        _sleepAt = null;
        _sleepAfterTrack = false;
        _sleepTotal = Duration.zero;
        unawaited(pause());
        _playing = false;
        notifyListeners();
        onSleepFired?.call();
      } else {
        // 每秒刷新一次，让面板上的倒计时实时走动。
        notifyListeners();
      }
    });
    notifyListeners();
  }

  /// 播完当前这首后停止（不自动切下一首）。
  void startSleepAfterTrack() {
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleepAt = null;
    _sleepAfterTrack = true;
    _sleepTotal = Duration.zero;
    notifyListeners();
  }

  void cancelSleepTimer({bool notify = true}) {
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleepAt = null;
    _sleepAfterTrack = false;
    _sleepTotal = Duration.zero;
    if (notify) notifyListeners();
  }


  /// 取流 / 装载的序号：快速连点切歌时，先发出的请求可能后回来，
  /// 旧结果绝不能覆盖新歌的音频源（否则封面是新的、声音还是上一首）。
  int _loadSeq = 0;

  /// 当前音频源对应的歌曲（source:id）。用来判断「是不是换歌了」。
  String? _loadedKey;

  /// 本地现场（队列 / 曲目 / 进度）已经就绪：首页据此决定要不要自己去拉推荐流。
  /// 它只依赖 SharedPreferences，通常几十毫秒就好，不需要等网络取流。
  bool _localRestoreDone = false;
  final _localRestore = Completer<void>();
  Future<void> get localRestoreReady => _localRestore.future;
  bool get localRestored => _localRestoreDone;

  void _markLocalRestore() {
    if (_localRestoreDone) return;
    _localRestoreDone = true;
    if (!_localRestore.isCompleted) _localRestore.complete();
  }

  Future<bool>? _restoreFuture;

  /// 启动时只恢复一次现场（重复调用拿到同一个 Future）
  Future<bool> restoreOnce() => _restoreFuture ??= restoreState();

  List<Track> get queue => List.unmodifiable(_queue);
  int get index => _index;
  Track? get current => (_index >= 0 && _index < _queue.length) ? _queue[_index] : null;
  bool get playing => _playing;
  bool get loading => _loading;
  bool get autoPlay => _autoPlay;
  PlayMode get playMode => _mode;
  bool get shuffle => _mode == PlayMode.shuffle;
  bool get repeat => _mode == PlayMode.single;
  String get quality => _quality;

  /// 当前这首歌实际会用到的档位：全局选了汽水的全景声，切到 QQ 的歌
  /// 就自动落到 QQ 支持的档位（音质面板 / 播放页标签都显示这个）。
  String get effectiveQuality =>
      Api.normalizeQuality(current?.source ?? 'qs', _quality);

  /// 服务端实际给出的档位（要无损但只拿到 320K 时会不一样）
  String _actualQuality = '';

  /// 播放页显示用的档位：跟随用户所选（音质面板勾选哪一档就显示哪一档），
  /// 避免「选了无损、顶部却写较高」这种自相矛盾。服务端实际降级仍保留在
  /// _actualQuality 里，供降级诊断使用，但不覆盖用户可见的档位显示。
  String get displayQuality => effectiveQuality;

  /// 服务端实际下发档位（诊断用：所选档位拿不到时可据此判断降级）。
  String get resolvedQuality => _actualQuality;
  Duration get position => _position;
  Duration get duration => _duration;
  String? get error => _error;
  bool get sourceBroken => _sourceBroken;
  int get batchNo => _batchNo;

  /// 用户已看过「导入其它插件」提示：先收起提示条，下次失败再出现。
  void dismissSourceBroken() {
    if (!_sourceBroken) return;
    _sourceBroken = false;
    _wxKeyGateBlocked = false;
    _gateReason = 0;
    notifyListeners();
  }

  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<PlaybackEvent>? _errSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  // 音频焦点中断监听：固定独占焦点。别的 App 抢焦点（刷抖音/发语音/来电）时
  // 暂停本 App，焦点归还后自动续播。混播开关已废弃。
  StreamSubscription<AudioInterruptionEvent>? _focusSub;
  /// 是否因「音频焦点被抢」而暂停（区别于用户手动暂停）。
  /// 只有焦点暂停才在焦点归还后自动续播；手动暂停不会被误恢复。
  bool _pausedByFocus = false;
  /// 焦点归还轮询：audio_session 在 AUDIOFOCUS_LOSS 时会自行 abandonAudioFocus，
  /// 导致焦点归还的 AUDIOFOCUS_GAIN(begin:false) 不再回调（微信语音/抖音常见）。
  /// 因此暂停后额外用定时器反复申请焦点，申请成功即视为焦点已归还 → 续播。
  Timer? _focusResumeTimer;
  int _focusResumeTries = 0;

  /// 系统音频焦点变化回调。
  ///  - 焦点被抢（begin）：暂停，但保留播放意图（_wantPlaying 不动），打标记并起轮询；
  ///  - 焦点归还（!begin）：若确因焦点暂停过且用户仍想听，立即续播。
  void _onAudioInterruption(AudioInterruptionEvent e) {
    // 混播模式：与其它 App 一同出声，忽略任何焦点中断，绝不暂停。
    if (_mixWithOthers) return;
    if (e.begin) {
      if (_player.playing) {
        _pausedByFocus = true;
        try {
          // 只暂停底层播放器，不改 _wantPlaying：用户本意还在听，只是被打断。
          _player.pause();
        } catch (_) {}
        notifyListeners();
        _startFocusResumeWatch();
      }
      return;
    }
    // 焦点归还事件（若系统有发）：停轮询、立即续播。
    if (!_pausedByFocus) return;
    _stopFocusResumeWatch();
    _pausedByFocus = false;
    // 期间用户可能已手动暂停（_wantPlaying=false）或队列已空：不强行续播。
    if (_wantPlaying && !_player.playing && _queue.isNotEmpty) {
      unawaited(_fadeInPlay());
    }
  }

  /// 焦点归还兜底轮询：每 1.5 秒尝试重新申请独占焦点。
  /// setActive(true) 返回 true 表示拿到了焦点（别的 App 已释放）；
  /// 返回 false 说明焦点还在别人手里，继续等，最多试 40 轮（约 60 秒）。
  void _startFocusResumeWatch() {
    _focusResumeTimer?.cancel();
    _focusResumeTries = 0;
      _focusResumeTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      // 记下本轮的意图代次：setActive(true) 是异步的，看视频时用户很可能
      // 就在这几百毫秒里点了通知栏暂停（pause 会让 gen+1）。await 回来
      // 必须校验，否则会把已暂停的音乐重新播起来。
      final gen = _playIntentGen;
      if (!_pausedByFocus) {
        _stopFocusResumeWatch();
        return;
      }
      // 用户已手动暂停 / 队列空 / 已在播放：停止轮询，不续播。
      if (!_wantPlaying || _player.playing || _queue.isEmpty) {
        _stopFocusResumeWatch();
        return;
      }
      _focusResumeTries++;
      if (_focusResumeTries > 40) {
        _stopFocusResumeWatch();
        return;
      }
      bool gotFocus = false;
      try {
        gotFocus = await (await AudioSession.instance).setActive(true);
      } catch (_) {}
      // 用户点暂停后 gen 变了 → 放弃续播；同时再确认焦点/意图仍成立。
      if (gen != _playIntentGen) return;
      if (!gotFocus || !_pausedByFocus || !_wantPlaying || _player.playing) return;
      // 拿到焦点：停轮询、清标记、续播（_fadeInPlay 会再 setActive 一次无妨）。
      _stopFocusResumeWatch();
      _pausedByFocus = false;
      unawaited(_fadeInPlay());
    });
  }

  void _stopFocusResumeWatch() {
    _focusResumeTimer?.cancel();
    _focusResumeTimer = null;
  }

  /// 上一次喂给听歌统计的进度位置（用于算增量，过滤 seek 跳变）
  Duration _lastTick = Duration.zero;

  // ------------------------------------------------------------ 前后台

  /// 退后台时只落盘现场，不做任何「回滚」标记。
  ///
  /// 历史版本在后台播完一首后会记 `_completedInBackground`，回到前台再
  /// seek 回退、强制 pause、把 index 拨回退后台前那一首。用户在车上/锁屏
  /// 听歌时表现为三个连续 bug：
  ///   1) 后台播完不切下一首（被这里拦掉了）；
  ///   2) 点回前台被自动暂停（这里主动 pause）；
  ///   3) 回前台后高亮的不是正在播的那首（index 被拨回旧值）。
  /// 现在统一改成「后台照常自动切歌、回前台保持当前曲目和进度继续播」。
  bool _inBackground = false;

  /// 用户「想听」的意图（最近一次操作是播放而非暂停）。
  /// 回到前台时用它判断：后台被系统掐了播放，但用户没按暂停 → 自动续上，
  /// 避免出现「打开软件看着在播放页，按播放键却没反应」。
  bool _wantPlaying = true;

  /// 播放意图代次（通知栏暂停竞态修复，1.06.1）：
  /// 每次「用户手动暂停」都会 +1。焦点探针 `_startFocusResumeWatch`、淡入起播
  /// `_fadeInPlay` 里都有多处 `await`（setVolume / setActive），看视频时用户
  /// 点通知栏暂停，若这些在途续播已经过了 intent 判断、停在 await 上，
  /// await 回来后会无条件 `play()`，表现为「点了暂停没反应、音乐又自己响」。
  /// 续播方在首个 await 前记下 gen，每个 await 后校验 gen 是否变化，
  /// 变了就立刻放弃本次续播——用户手动暂停拥有最高优先级。
  int _playIntentGen = 0;

  void onEnterBackground() {
    if (_inBackground) return;
    _inBackground = true;
    persistNow();
  }

  /// 回到前台：不 seek、不跳歌、不重置进度。
  /// 唯一要做的是兜底：后台被系统掐掉播放时，按用户上次的意图续上。
  void onReturnForeground() {
    _inBackground = false;
    // 因焦点被抢（抖音/语音/来电）暂停：回到前台时重启焦点探针轮询，
    // 让「焦点是否已归还」由探针判断，避免在焦点仍被占用时盲目续播串音。
    if (_pausedByFocus) {
      _startFocusResumeWatch();
      return;
    }
    if (_wantPlaying && !_player.playing && _queue.isNotEmpty) {
      unawaited(resume());
    }
  }

  /// 起播淡入：音量从 0 抬到 1（约 150ms），避免起播第一帧的「啪」爆音。
  ///
  /// ⚠️ 关键：just_audio 的 `play()` 返回的 Future 要等到「暂停 / 停止 /
  /// 播放结束」才 complete，**不是**「开始播放就返回」。所以绝不能
  /// `await _player.play()`——否则后面的淡入循环永远等不到执行，音量会
  /// 一直停在 0，表现就是「进了播放页在放、进度条在走，但一点声音都没有」，
  /// 通知栏切歌同理。这里改成 `unawaited(_player.play())` 立即返回。
  /// 用户设定的音量（0~1），横屏音量条直接写这里
  double _volume = 1;
  double get volume => _volume;

  Future<void> setUserVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    try {
      await _player.setVolume(_volume);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _fadeInPlay() async {
    // 记下进入时的意图代次：中途用户点了暂停（pause 会让 gen+1），
    // 下面任何一个 await 之后都要重新校验，绝不能把音乐又播起来。
    final gen = _playIntentGen;
    final target = _volume <= 0.01 ? 1.0 : _volume;
    final watchKey = _loadedKey;
    try {
      // 已经播到结尾（completed）时，just_audio 的 play() 是空操作：
      // 声音不会再出来，进度条也停住 —— 用户看到的就是「播完后点播放没反应」。
      // 所以先把光标拨回这一首的开头，再正常起播。
      final total = _duration.inMilliseconds > 0
          ? _duration
          : (_player.duration ?? Duration.zero);
      final atEnd = _player.processingState == ProcessingState.completed ||
          (total.inMilliseconds > 0 &&
              _player.position.inMilliseconds >= total.inMilliseconds - 300);
      if (atEnd) {
        try {
          await _player.seek(Duration.zero);
        } catch (_) {}
        if (gen != _playIntentGen) return; // 用户中途暂停，放弃续播
        _position = Duration.zero;
      }
      // ⚠️ 不再做 setVolume(0) + 6 级淡入！
      // 那套逻辑里只要任意一次 await setVolume 卡住/失败（国产 ROM、蓝牙、
      // Android 14+ 上很常见），音量就永远停在 0 或极低——用户看到的就是
      // 「进度条在走但一点声音没有 / 点播放像没反应」。起播稳定性优先于
      // 那 150ms 的爆音保护：直接把音量设到目标值再 play。
      try {
        await _player.setVolume(target);
      } catch (_) {}
      if (gen != _playIntentGen) return; // 用户中途暂停，放弃续播
      _wantPlaying = true;
      // 关闭混播（独占焦点）时起播要主动申请音频焦点：本 App 必须从系统拿到
      // 焦点，别的 App 随后放歌才会触发中断事件让我们暂停。混播开则不申请。
      if (!_mixWithOthers) {
        try {
          await (await AudioSession.instance).setActive(true);
        } catch (_) {}
      }
      // 申请焦点可能耗时几百毫秒（看视频切焦点尤甚），回来必须再校验一次。
      if (gen != _playIntentGen) return; // 用户点通知栏暂停，放弃本次起播
      // play() 的 Future 要等到暂停/结束才 complete（见类注释），绝不能 await。
      unawaited(_player.play());
      _watchPlay(watchKey);
    } catch (e) {
      if (gen != _playIntentGen) return; // 用户中途暂停，连兜底起播都不要做
      // 兜底：即使 setVolume / play 抛错，也再试一次满音量起播，并上报真因。
      unawaited(Api.reportPlayError('fadeInPlay', e));
      try {
        await _player.setVolume(target);
      } catch (_) {}
      if (gen != _playIntentGen) return;
      _wantPlaying = true;
      if (!_mixWithOthers) {
        try {
          await (await AudioSession.instance).setActive(true);
        } catch (_) {}
      }
      if (gen != _playIntentGen) return;
      unawaited(_player.play());
      _watchPlay(watchKey);
    }
  }

  /// 起播看门狗：点播放 2 秒后若仍未真正出声，悄悄上报现场状态。
  /// 这是定位「点了播放没反应 / 卡 0:00」的关键——这类卡死往往发生在
  /// setAudioSource 挂起或 play() 空转，playbackEventStream 未必会报 error，
  /// 只有主动巡检才能拿到 processingState / audioSource 这些现场。
  void _watchPlay(String? key) {
    Future<void>.delayed(const Duration(milliseconds: 2000), () {
      // 这两秒里已经换歌 / 已经正常出声 / 已有其它错误在报，就别重复打扰。
      if (!identical(_loadedKey, key)) return;
      if (_player.playing) return;
      if (_error != null) return;
      final ps = _player.processingState;
      final hasSrc = _player.audioSource != null;
      unawaited(Api.reportPlayError(
        'play-noop',
        '点播放2s仍未起播 state=$ps audioSource=$hasSrc '
        'src=${current?.source ?? '?'} name=${current?.name ?? ''} q=$_quality',
      ));
    });
  }

  void init() {
    // 重建播放器后会再次调用，先掐掉旧实例的所有订阅
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _errSub?.cancel();
    _stateSub = _player.playerStateStream.listen((s) {
      final completed = s.processingState == ProcessingState.completed;
      // 播完的那一瞬间不能把状态翻成「已暂停」：通知栏 / 锁屏会闪一下暂停键，
      // 而后台又没切歌时，用户点那颗键就变成「点不动」。这里在自动续播开启时
      // 继续按「播放中」上报，真正切完歌后由新的播放状态覆盖。
      _playing = completed
          ? (s.playing && _autoPlay)
          : (s.playing && s.processingState != ProcessingState.idle);
      if (completed) {
        _onCompleted();
      }
      notifyListeners();
    });
    _posSub = _player.positionStream.listen((p) {
      // 听歌统计：按 position 的真实增量累加（seek / 切歌的跳变会被过滤）
      _tickListening(p);
      // 时长以播放器实际解出来的为准（汽水·气泡水源的搜索结果没有时长，
      // 元数据是 0；不纠正的话进度条会往回蹦、时间和剩余时间都不对）。
      final d = _player.duration;
      if (d != null && d.inMilliseconds > 0) {
        if ((_duration - d).inMilliseconds.abs() > 1200) _duration = d;
        _position = p > d ? d : p;
      } else {
        _position = p;
      }
      // 粗筛：位置每 500ms 才回来一次，这里只做「过了 10% 就预摇下一首」
      if (_gapless) _maybePrefetchAt10(_position);
      notifyListeners();
    });
    _durSub = _player.durationStream.listen((d) {
      if (d != null && d.inMilliseconds > 0) _duration = d;
      notifyListeners();
    });
    _errSub = _player.playbackEventStream.listen((_) {},
        onError: (Object e, StackTrace st) {
      // just_audio 底层异常（解码失败 / 音源 403 / 音频焦点 / 音效初始化失败）
      // 直接上报，否则「有链接没声音」在服务端永远只是一堆 200，查不到真因。
      unawaited(Api.reportPlayError('playback', e));
      _handleError('$e');
    });
    // 兜底轮询：completed 丢失时仍能续下一批（每秒一次，开销可忽略）
    _tailTimer?.cancel();
    _tailTimer = Timer.periodic(const Duration(seconds: 1), (_) => _checkTailStuck());
  }

  // ------------------------------------------------------------ 现场保存 / 恢复

  /// 5 秒节流写盘：进度每秒都在变，不能每帧都序列化 30 首队列。
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 5), () => persistNow());
  }

  /// 立即把当前播放现场写盘（切后台 / 退出前调用）。
  Future<void> persistNow() async {
    if (_restoring) return;
    final t = current;
    if (t == null || _queue.isEmpty) return;
    // 停在结尾几秒内就按「这首已经听完」记 0 秒：否则下次打开一进去
    // 就立刻播完、自动跳到下一首，看着像「打开软件自己切歌了」。
    final totalMs =
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds : t.duration;
    var pos = _position.inMilliseconds;
    if (totalMs > 0 && pos > totalMs - 5000) pos = 0;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
        _stateKey,
        jsonEncode({
          'queue': _queue.map((e) => e.toJson()).toList(),
          'index': _index,
          'pos': pos,
          'quality': _quality,
          'mode': _mode.name,
          'isFeed': _isFeedQueue,
          'shuffle': _mode == PlayMode.shuffle,
          'repeat': _mode == PlayMode.single,
          'playing': _playing,
          'savedAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  /// 启动时恢复上一次的队列与进度。返回 true 表示成功接管。
  /// 只有「上次确实停在某首歌上」才恢复，避免把过期现场强塞给用户。
  Future<bool> restoreState() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_stateKey);
      if (raw == null || raw.isEmpty) {
        _markLocalRestore();
        return false;
      }
      final j = jsonDecode(raw);
      if (j is! Map) {
        _markLocalRestore();
        return false;
      }
      final list = ((j['queue'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Track.fromJson(e.cast<String, dynamic>()))
          .toList();
      if (list.isEmpty) {
        _markLocalRestore();
        return false;
      }
      // 超过 3 天的现场直接丢弃：当天推荐早换了，留着反而奇怪。
      final at = (j['savedAt'] as num?)?.toInt() ?? 0;
      if (at > 0 &&
          DateTime.now().difference(
                  DateTime.fromMillisecondsSinceEpoch(at)) >
              const Duration(days: 3)) {
        _markLocalRestore();
        return false;
      }
      _restoring = true;
      _queue = list;
      _index = ((j['index'] as num?)?.toInt() ?? 0).clamp(0, list.length - 1);
      _quality = '${j['quality'] ?? _quality}';
      _mode = _modeFrom(j);
      _isFeedQueue = j['isFeed'] == true;
      _batchNo++;
      _prefetchedFor = -1;
      _actualQuality = '';
      _loadedKey = null;
      final pos0 = (j['pos'] as num?)?.toInt() ?? 0;
      final total0 = current?.duration ?? 0;
      _position = Duration(
          milliseconds: (total0 > 0 && pos0 > total0 - 5000) ? 0 : pos0);
      _duration = Duration(milliseconds: total0);
      notifyListeners();
      // 队列已经就绪：让首屏先把封面 / 歌名铺出来，网络取流放到后面等你，
      // 不要卡在「转圈」上（这一步只等本地读写，通常几十毫秒）。
      _markLocalRestore();
      // 先装载但不自动出声，seek 到上次位置后再按上次的播放状态决定。
      await _load(autoplay: false)
          .timeout(const Duration(seconds: 8), onTimeout: () {});
      if (current == null) {
        _restoring = false;
        return false;
      }
      final pos = (j['pos'] as num?)?.toInt() ?? 0;
      final total = current?.duration ?? 0;
      // 停在结尾 5 秒内：从这一首的开头重放，而不是「一进去就播完跳下一首」。
      final safePos = (total > 0 && pos > total - 5000) ? 0 : pos;
      if (safePos > 0) {
        try {
          await _player.seek(Duration(milliseconds: safePos));
        } catch (_) {}
        _position = Duration(milliseconds: safePos);
      } else {
        _position = Duration.zero;
      }
      _restoring = false;
      notifyListeners();
      // 是否「打开App时自动播放」由菜单开关决定（默认关闭）：
      // 关闭时只恢复界面与进度，不自动出声；开启后才接着放上次那一首。
      if (_openAutoPlay) await _fadeInPlay();
      return true;
    } catch (_) {
      _restoring = false;
      _markLocalRestore();
      return false;
    }
  }

  /// 完成事件防抖：部分机型 / 部分流一次播完会连发两三个 completed，
  /// 不防抖会连着跳好几首，表现就是「播完突然跳过好几首」。
  bool _completing = false;

  Future<void> _onCompleted() async {
    // 恢复过程中音频源刚装载完的空跑完成事件，不能当成「这首听完了」
    if (_restoring || _completing) return;
    if (_queue.isEmpty) return;
    // 睡眠定时「播完本曲」：停在当前这首结尾，不自动切下一首。
    if (_sleepAfterTrack) {
      _sleepAfterTrack = false;
      unawaited(pause());
      _playing = false;
      notifyListeners();
      onSleepFired?.call();
      return;
    }
    _completing = true;
    try {
      if (_mode == PlayMode.single) {
        // 单曲循环：回到开头重放。play() 的 Future 要等到暂停/结束才
        // complete，这里必须 unawaited，否则会卡住后面的逻辑。
        try {
          await _player.seek(Duration.zero);
        } catch (_) {}
        unawaited(_fadeInPlay());
        return;
      }
      // 顺序 / 随机：后台、锁屏、通知栏里播完同样要自动切下一首。
      await next(auto: true);
      // 兜底：后台网络偶尔会被系统掐断，取流失败时别停在原地
      // （以前停在原地 + 播完后按播放键无效，就是用户看到的那个现象）。
      var tries = 0;
      while (tries < 3 && _error != null) {
        tries++;
        await Future<void>.delayed(Duration(milliseconds: 800 * tries));
        if (_error == null) break;
        await _load(autoplay: true, seamless: false);
      }
    } finally {
      // next() 内部已经 await 完整取流 / 装载；这里必须立刻解锁。
      // 以前延迟 700ms 解锁，弱网下 _load 还没回来就解锁了，
      // 第二个 completed 趁机重入，表现为「续批时跳过新一批第一首 / 卡住」。
      _completing = false;
    }
  }

  /// 队列末尾兜底：部分机型在后台 / 锁屏 / 省电策略下 just_audio 不发
  /// completed 事件，只靠事件监听会停在 30 首最后一首不续下一批。
  /// 进度到末尾且 3 秒没切歌时主动 next()，把新一批推荐拉下来。
  void _checkTailStuck() {
    if (_queue.isEmpty || _mode == PlayMode.single || _sleepAfterTrack) return;
    if (_restoring || _completing || _refreshing || _error != null) return;
    final d = _duration;
    if (d <= Duration.zero) {
      _tailAt = null;
      return;
    }
    if (_position < d - const Duration(milliseconds: 700)) {
      _tailAt = null;
      return;
    }
    final now = DateTime.now();
    _tailAt ??= now;
    if (now.difference(_tailAt!).inSeconds < 3) return;
    _tailAt = null;
    unawaited(next(auto: true));
  }

  /// 播放模式（顺序 / 单曲 / 随机）：点一下循环切换，立刻落盘，
  /// 下次打开软件还是这个模式。
  static const String _modeKey = 'bubble_play_mode_v2';

  static PlayMode _parseMode(String? s) => switch (s) {
        'single' => PlayMode.single,
        'shuffle' => PlayMode.shuffle,
        _ => PlayMode.order,
      };

  /// 老版本的现场只有 shuffle / repeat 两个布尔，平滑迁移到三态
  static PlayMode _modeFrom(Map j) {
    final m = j['mode'];
    if (m is String && m.isNotEmpty) return _parseMode(m);
    if (j['repeat'] == true) return PlayMode.single;
    if (j['shuffle'] == true) return PlayMode.shuffle;
    return PlayMode.order;
  }

  Future<void> setPlayMode(PlayMode m) async {
    if (_mode == m) return;
    _mode = m;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_modeKey, m.name);
    } catch (_) {}
    _scheduleSave();
  }

  /// 顺序 → 单曲 → 随机 → 顺序
  Future<void> cyclePlayMode() => setPlayMode(switch (_mode) {
        PlayMode.order => PlayMode.single,
        PlayMode.single => PlayMode.shuffle,
        PlayMode.shuffle => PlayMode.order,
      });

  /// 启动时先读模式：即使没有播放现场也要记住
  Future<void> loadPlayMode() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getString(_modeKey);
      if (v != null) _mode = _parseMode(v);
    } catch (_) {}
    notifyListeners();
  }

  void toggleShuffle() {
    setPlayMode(_mode == PlayMode.shuffle ? PlayMode.order : PlayMode.shuffle);
  }

  void toggleRepeat() {
    setPlayMode(_mode == PlayMode.single ? PlayMode.order : PlayMode.single);
  }

  /// 听歌统计：position 每次前进多少就记多少。
  /// 暂停 / 拖动进度条 / 切歌归零都会让增量为 0 或负数或大跳，这些一律不计，
  /// 保证「总时长」是真实的收听时间，而不是把拖动也算进去。
  void _tickListening(Duration p) {
    final deltaMs = (p - _lastTick).inMilliseconds;
    _lastTick = p;
    final t = current;
    if (t == null) return;
    if (!_player.playing) return;
    if (deltaMs <= 0 || deltaMs > 2500) return;
    ListenStats.instance.add(t, Duration(milliseconds: deltaMs));
  }

  void _handleError(String msg) {
    _error = msg;
    _loading = false;
    // 把失败阶段连同当前曲目 / 音源一起上报，方便远程定位「有链接没声音」。
    final cur = current;
    unawaited(Api.reportPlayError(
      'load:${cur?.source ?? '?'}',
      '$msg | ${cur?.name ?? ''} / ${cur?.artist ?? ''} | q=$_quality',
    ));
    // 失败的那条直链立刻作废：多半是签名过期或上游临时抽风，
    // 留着它下次还会命中同一颗雷。
    if (cur != null) _urlCache.remove(_cacheKey(cur.id, cur.source));
    // 恢复现场时取流失败：留在当前这首并如实提示，
    // 绝不自动跳下一首（否则一打开 App 就「自己换了首歌」）。
    if (_restoring) {
      notifyListeners();
      return;
    }
    _consecutiveFail++;
    // 连续三首以上都失败：才认定当前音源不可用，播放页顶部浮出提示条。
    // 阈值太低会把「换歌时偶发一次取流失败」误判成插件失效。
    if (_consecutiveFail >= 3 && !_sourceBroken) {
      _sourceBroken = true;
      // 关键：不逼用户重启 App —— 后台隔几秒自己重试当前这首。
      _scheduleRecover();
    }
    notifyListeners();
    if (_consecutiveFail <= 2 && _autoPlay && !_completing) {
      // 「固定 CIT 源播完整歌曲不掉线」：直链带临时签名，插播/锁屏/弱网后
      // 最容易过期，表现为播着播着停住。以前这里直接跳下一首，用户就觉得
      // 「这首歌没播完就掉线了」。改成先原地重取当前这首、seek 回进度续播；
      // 重取仍失败（真·坏曲）才在下一轮继续往下走。
      Future.delayed(const Duration(milliseconds: 600), () {
        if (_error == null || !_autoPlay || _completing) return;
        if (!identical(current, cur)) return;
        unawaited(_load(autoplay: true));
      });
    }
  }

  Timer? _recoverTimer;
  int _recoverTries = 0;

  /// 音源连续失败后的自愈：每 7 秒静默重取一次当前曲的直链，
  /// 拿到新链就自动接着播、提示条自己收起，全程不需要退出 App。
  /// 最多试 6 轮（约 40 秒），没网时不做无意义的空转。
  void _scheduleRecover() {
    _recoverTimer?.cancel();
    if (_recoverTries >= 6) return;
    _recoverTries++;
    _recoverTimer = Timer(const Duration(seconds: 7), () async {
      if (!_sourceBroken || _queue.isEmpty) return;
      final t = current;
      if (t == null) return;
      _urlCache.remove(_cacheKey(t.id, t.source));
      await _load(autoplay: true);
      if (_sourceBroken) _scheduleRecover();
    });
  }

  /// 设置整条队列并从 startIndex 播放
  /// 队列上限：播放列表最多支持一千首
  static const int maxQueue = 1000;

  Future<void> setQueue(List<Track> tracks, {int startIndex = 0, bool play = true, bool feed = false}) async {
    if (tracks.isEmpty) return;
    _isFeedQueue = feed;
    _queue = List.of(tracks.take(maxQueue));
    _shufflePlayed.clear();
    _actualQuality = '';
    _batchNo++;
    _index = startIndex.clamp(0, _queue.length - 1);
    notifyListeners();
    await _load(autoplay: play);
  }

  /// 1.04.5 智能推荐：按 preference（fresh/familiar/default）+ scene（场景 id）
  /// 拉 30 首并设置成推荐队列；记住参数，播完自动续同类型下一批。
  Future<List<Track>> setSmartFeed({
    required String preference,
    String? scene,
    int limit = 30,
  }) async {
    _feedPreference = preference;
    _feedScene = (scene == null || scene.isEmpty) ? null : scene;
    final tracks = await Api.feedSmart(
      preference: preference,
      scene: _feedScene,
      limit: limit,
      refresh: true,
    );
    if (tracks.isEmpty) return const [];
    await setQueue(tracks, startIndex: 0, feed: true);
    return tracks;
  }

  /// 登录成功后：按登录账号拉取并推送 30 首
  Future<List<Track>> pushInitialFeed({int limit = 30}) async {
    _feedPreference = 'default';
    _feedScene = null;
    final tracks = await Api.feed(limit: limit);
    if (tracks.isEmpty) return const [];
    await setQueue(tracks, startIndex: 0, feed: true);
    return tracks;
  }

  /// 强制刷新推荐流（换一批 30 首）
  Future<void> reloadFeed({int limit = 30}) async {
    final tracks = await Api.feed(limit: limit);
    if (tracks.isEmpty) return;
    await setQueue(tracks, startIndex: 0, feed: true);
  }

  /// 菜单里的「刷新今日推荐」。
  ///
  /// 目标行为：正在播的这首**一点不打断**（不暂停、不 seek、不重新取流，
  /// 进度与播放状态原样保留），只是把「待播列表」换成新刷出来的一批推荐。
  ///
  /// 以前这里直接 setQueue(startIndex: 0)，正在听歌单 / 搜索结果里某一首时
  /// 一点刷新就被顶回今日推荐的第一首，用户以为「播到一半自己跳歌了」。
  /// 现在做法：
  ///   · 队首放当前这首歌（不重新装载，播放器根本不知道队列变了）；
  ///   · 其后接新一批推荐（去重掉当前这首），待播列表立刻能看到新歌；
  ///   · 播到这批末尾再自动续下一批。
  Future<void> refreshFeedKeepingCurrent({int limit = 30}) async {
    final fresh = await Api.feed(limit: limit);
    if (fresh.isEmpty) return;
    final t = current;
    if (t == null) {
      // 还没开始播：等同于正常换一批推荐并起播。
      await setQueue(fresh, startIndex: 0, feed: true);
      return;
    }
    final rest = fresh
        .where((e) => !(e.id == t.id && e.source == t.source))
        .toList();
    // 关键：只改内存里的队列 / 索引，不碰 _player，也不走 _load()。
    // 播放器手上的音频源没变，声音自然一直连着。
    _queue = <Track>[t, ...rest].take(maxQueue).toList();
    _index = 0;
    _isFeedQueue = true;
    _shufflePlayed
      ..clear()
      ..add(0);
    _prefetchedFor = -1;
    _batchNo++;
    notifyListeners();
    _scheduleSave();
    // 新队列的下一首还没预取过，顺手把直链缓存热一下，切歌才无缝。
    _prefetchNext();
  }

  /// 待播列表滑到队尾时「下滑加载下一批」：拉一批新推荐，去重后追加到队尾。
  ///
  /// 与 _refreshFeedAndPlay 的区别：那个是播完 30 首「替换整批」并起播；
  /// 这里是用户主动下滑「继续往后加」，正在播的这首一点不打断（不动 index、
  /// 不碰 _player、不走 _load），只是待播列表往后变长。
  /// 返回实际追加的歌曲数（0 表示没拉到或全部重复）。
  Future<int> loadMoreFeed({int limit = 30}) async {
    if (_loadingMore) return 0;
    _loadingMore = true;
    notifyListeners();
    try {
      final useSmart = _feedPreference != 'default' || _feedScene != null;
      List<Track> fresh = const <Track>[];
      for (var i = 0; i < 3 && fresh.isEmpty; i++) {
        try {
          fresh = useSmart
              ? await Api.feedSmart(
                  preference: _feedPreference,
                  scene: _feedScene,
                  limit: limit,
                  refresh: true,
                )
              : await Api.feed(limit: limit, refresh: true);
        } catch (e) {
          unawaited(Api.reportPlayError('loadmore-feed', e));
        }
        if (fresh.isEmpty && i < 2) {
          await Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)));
        }
      }
      if (fresh.isEmpty) return 0;
      // 按 source:id 去重：已在队列里的不再追加，避免同一个首重复出现。
      final seen = _queue.map((e) => '${e.source}:${e.id}').toSet();
      final add = fresh.where((t) => seen.add('${t.source}:${t.id}')).toList();
      if (add.isEmpty) return 0;
      _queue = <Track>[..._queue, ...add].take(maxQueue).toList();
      _batchNo++;
      notifyListeners();
      _scheduleSave();
      return add.length;
    } finally {
      _loadingMore = false;
      notifyListeners();
    }
  }

  /// 播到 10% 时预取下一首（每个 index 只触发一次）
  int _prefetchedFor = -1;
  void _maybePrefetchAt10(Duration pos) {
    if (_queue.isEmpty) return;
    final t = current;
    if (t == null) return;
    final totalMs =
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds : t.duration;
    if (totalMs <= 0) return;
    if (pos.inMilliseconds < totalMs * 0.1) return;
    if (_prefetchedFor == _index) return;
    _prefetchedFor = _index;
    _prefetchNext();
  }

  /// 无缝切歌开关（落盘，下次启动沿用）
  Future<void> setGapless(bool v) async {
    if (_gapless == v) return;
    _gapless = v;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool('bubble_gapless', v);
    } catch (_) {}
  }

  Future<void> loadGapless() async {
    try {
      final sp = await SharedPreferences.getInstance();
      _gapless = sp.getBool('bubble_gapless') ?? true;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _persistQualityBySource() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_qualityBySourceKey, jsonEncode(_qualityBySource));
    } catch (_) {}
  }

  /// 启动时读取各平台独立音质。
  Future<void> loadQualityBySource() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_qualityBySourceKey);
      if (raw != null && raw.isNotEmpty) {
        final m = jsonDecode(raw);
        if (m is Map) {
          m.forEach((k, v) => _qualityBySource['$k'] = '$v');
        }
      }
    } catch (_) {}
  }

  final _random = Random();

  /// 本轮随机已经放过的下标（随机模式记忆，避免连续重复）
  final Set<int> _shufflePlayed = <int>{};

  String _cacheKey(String id, [String source = 'qs']) =>
      '$source:$id|$_quality';

  /// 取缓存里还新鲜的直链；过期的顺手丢掉，避免拿旧签名去起播。
  AudioResult? _freshUrl(String key) {
    final hit = _urlCache[key];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.at) > _urlTtl) {
      _urlCache.remove(key);
      return null;
    }
    return hit.result;
  }

  /// 预取下一首地址，滑动切歌时无需再等后端取流
  void _prefetchNext() {
    final n = _index + 1;
    if (n < 0 || n >= _queue.length) return;
    final t = _queue[n];
    final k = _cacheKey(t.id, t.source);
    if (_freshUrl(k) != null) return;
    Future(() async {
      try {
        final r = await Api.resolveAudio(t, _quality);
        if (r != null) _urlCache[k] = _UrlHit(r);
      } catch (_) {}
    });
  }

  Future<void> _load({bool autoplay = true, bool seamless = false}) async {
    final t = current;
    if (t == null) return;
    _tailAt = null; // 已经真正切歌，取消末尾卡住计时
    // 每一次换歌 / 自动续播都算一次 IP 请求：推一次轻量心跳，
    // 服务端据此刷新「最后在线」，管理页在线设备实时显示。
    unawaited(License.ping());
    final seq = ++_loadSeq;
    final key = '${t.source}:${t.id}';
    // 换歌了（不是同一首的重新取流）：立刻掐掉上一首的声音、进度归零。
    // 否则封面 / 歌名已经翻到新的一页，耳朵里还是上一首的副歌，
    // 用户看到的就是「音画不同步」。
    final switching = _loadedKey != key;
    // 平台独立音质：换到新歌时，按它所在平台恢复用户为该平台选的档位。
    // 没有记忆过的平台沿用当前 _quality（首次使用体验不变）。
    if (switching) {
      final remembered = _qualityBySource[t.source];
      if (remembered != null && remembered.isNotEmpty) {
        _quality = remembered;
      }
    }
    // 上一首是带着错误结束的：ExoPlayer 停在错误态时直接换源可能整条链
    // 都不响应（表现就是后面每首都放不了、只能重启）。这里先记下来，
    // 走一次 stop 把播放器拉回 Idle。
    final hadError = _error != null;
    _loading = true;
    _error = null;
    // 同一首重取（CIT 直链签名过期 / 自愈续播）：记住重取前进度，
    // 装载成功后 seek 回去，避免「播到一半掉线又从头开始」——这是
    // 「固定 CIT 源播完整歌曲不掉线」体验的关键一环。
    // 换歌（switching）或恢复现场（_restoring 自己会 seek）时不在这里处理。
    final resumePos = (!switching && !_restoring && _position > Duration.zero)
        ? _position
        : Duration.zero;
    if (switching) {
      // 恢复现场时进度条保留上次的位置（后面会 seek 回去），避免闪一下 0:00
      if (!_restoring) {
        _position = Duration.zero;
        // 元数据时长为 0 的源（汽水·气泡水搜索结果）先别把时长清空，
        // 否则进度条会瞬间跳到最右再弹回来 —— 这就是「进度乱跳」。
        if (t.duration > 0) _duration = Duration(milliseconds: t.duration);
      }
    }
    notifyListeners();
    // 无缝切歌：自动续播时不再 pause + stop，直接把新地址换上去，
    // 中间不留「先静音、再起播」的空档；但上一首报过错时必须先 stop，
    // 否则播放器卡在错误态，新地址也装不进去。
    if (switching && (!seamless || hadError)) {
      try {
        await _player.pause();
      } catch (_) {}
      try {
        await _player.stop();
      } catch (_) {}
    }
    try {
      final k = _cacheKey(t.id, t.source);
      var r = _freshUrl(k);
      if (r == null) {
        // 取流失败先原地重试：换歌时偶发失败多半是网络抖动 / 服务端正在
        // 生成直链，直接报「音源失效」会让用户以为插件坏了。
        for (var i = 0; i < 3; i++) {
          r = await Api.resolveAudio(t, _quality).timeout(
            const Duration(seconds: 12),
            onTimeout: () => null,
          );
          if (r != null) break;
          if (seq != _loadSeq || !identical(current, t)) return;
          await Future<void>.delayed(
            Duration(milliseconds: i == 0 ? 450 : 900),
          );
          if (seq != _loadSeq || !identical(current, t)) return;
        }
        // 首选档彻底拿不到：退一档再要一次，先保证出声（播放页按真实档位显示）
        if (r == null && _quality != 'standard') {
          r = await Api.resolveAudio(t, 'standard').timeout(
            const Duration(seconds: 12),
            onTimeout: () => null,
          );
          if (seq != _loadSeq || !identical(current, t)) return;
        }
        if (r != null) _urlCache[k] = _UrlHit(r);
      }
      // 取流是异步的：连点切歌时旧请求可能后回来。序号变了 / 当前歌变了
      // 就整包丢弃，绝不把上一首的音频塞给新封面。
      if (seq != _loadSeq || !identical(current, t)) return;
      if (r == null) {
        // 汽水源总开关已关闭（服务端 /lx/gate 确认）：立即浮出顶部提示，
        // 不再自动重试取流——总开关关着，重试也取不到，只会被反复拦。
        if (Api.consumeQishuiGateClosed()) {
          _sourceBroken = true;
          _wxKeyGateBlocked = true;
          _gateReason = 2;
          throw '汽水源额度已达上限，晚点再试，请联系管理员开启汽水源';
        }
        // 2026-11-28 万象 key 门禁：汽水没导入万象 Key 被拦，给明确提示，
        // 并立即浮出顶部提示条（不等连续失败 3 次），引导用户去导入 Key。
        if (Api.consumeWxKeyGateHit()) {
          _sourceBroken = true;
          _wxKeyGateBlocked = true;
          _gateReason = 1;
          throw '未配置汽水音源（请导入汽水插件或填入万象 Key）';
        }
        throw '取流失败（${Quality.labelOf(effectiveQuality)}）';
      }
      _actualQuality = r.quality;
      // 通知栏信息改由原生 MiuMediaService 接管（栖音同款），
      // 这里只要一个纯音频源即可。
      // just_audio 的 setAudioSource 对网络流会等到「可起播」才返回，
      // 上游抽风 / ExoPlayer 卡住时可能永远挂起——既不成功也不抛错，
      // 表现就是进度条卡在 0:00、点播放没反应，且底层流抓不到任何异常。
      // 加 10s 超时把它变成一次可重试的明确失败。
      try {
        await _player
            .setAudioSource(AudioSource.uri(
              Uri.parse(r.url),
              headers: r.headers,
            ))
            .timeout(const Duration(seconds: 10), onTimeout: () {
          throw '音源装载超时(10s)';
        });
      } on TimeoutException {
        if (seq != _loadSeq || !identical(current, t)) return;
        throw '音源装载超时(10s)，已自动换源重试';
      }
      if (seq != _loadSeq || !identical(current, t)) return;
      _loadedKey = key;
      // 音源装好、会话 id 确定：把品牌曲线与响度再写一次，保证
      // 「切换调音 / 重启后第一首」都落到手机音频引擎上。
      unawaited(SoundFx.instance.apply());
      if (!_restoring) _position = Duration.zero;
      // 同一首重取：seek 回掉线前的进度，接着往下放（无缝续播）。
      // 必须在新音源装载完成、时长确定之后做，seek 才有正确的边界。
      if (resumePos > Duration.zero) {
        final upper = _duration > resumePos ? _duration : resumePos;
        final target = resumePos < upper ? resumePos : Duration.zero;
        try {
          await _player.seek(target);
          _position = target;
        } catch (_) {}
      }
      _consecutiveFail = 0;
      // 能取到流并装载成功：说明音源恢复，收起失败提示、停掉自愈重试。
      if (_sourceBroken) _sourceBroken = false;
      if (_wxKeyGateBlocked) _wxKeyGateBlocked = false;
      if (_gateReason != 0) _gateReason = 0;
      _recoverTries = 0;
      _recoverTimer?.cancel();
      // 时长优先用播放器真实解出来的；元数据（搜索结果）可能是 0 或不准。
      final actual = _player.duration;
      if (actual != null && actual.inMilliseconds > 0) {
        _duration = actual;
      } else if (t.duration > 0) {
        _duration = Duration(milliseconds: t.duration);
      }
      if (autoplay && _autoPlay) {
        // 记录切歌起播时的意图代次：无缝分支的 setActive 是异步的，
        // 用户若在这几百毫秒里点了暂停，await 回来后不能再把新歌播起来。
        final loadGen = _playIntentGen;
        if (seamless) {
          // 无缝：直接满音量起播，不做淡入（淡入本身就是一段静音空档）。
          try {
            await _player.setVolume(_volume <= 0.01 ? 1.0 : _volume);
          } catch (_) {}
          if (loadGen != _playIntentGen) return; // 用户中途暂停，放弃起播
          _wantPlaying = true;
          // 独占模式（关闭混播）起播要申请焦点，否则别的 App 放歌不触发中断。
          if (!_mixWithOthers) {
            try {
              await (await AudioSession.instance).setActive(true);
            } catch (_) {}
          }
          if (loadGen != _playIntentGen) return; // 用户中途暂停，放弃起播
          unawaited(_player.play());
          _watchPlay(key);
        } else {
          unawaited(_fadeInPlay());
        }
      }
      _loading = false;
      notifyListeners();
      _scheduleSave();
      _prefetchNext();
      // 记录播放历史 + 边听边存（后台跑，不挡起播）
      unawaited(HistoryStore.instance.record(t));
      unawaited(ListenCache.instance.touch(t, r.quality));
      // 真实起播才上报监控台动态：与播放历史一一对应，取流探测/试听不报
      unawaited(Api.reportPlayed(t.name, t.artist, r.quality, t.source));
    } catch (e) {
      if (seq != _loadSeq || !identical(current, t)) return;
      _loading = false;
      _handleError('$e');
    }
  }

  Future<void> playAt(int i) async {
    if (i < 0 || i >= _queue.length) return;
    _index = i;
    _actualQuality = '';
    notifyListeners();
    await _load();
  }

  Future<void> next({bool auto = false}) async {
    if (_queue.isEmpty) return;
    _actualQuality = '';
    // 自动续播时开无缝：不再 pause/stop，直接换源起播，几乎听不到空档。
    final seamless = auto && _gapless;
    if (_mode == PlayMode.shuffle && _queue.length > 1) {
      // 随机也要「记得住」：本轮已经随机过的曲目不再重复，
      // 走完一整轮（队列里每首都听过一次）才重新洗牌。
      _shufflePlayed.add(_index);
      var pool = <int>[
        for (var i = 0; i < _queue.length; i++)
          if (!_shufflePlayed.contains(i)) i,
      ];
      if (pool.isEmpty) {
        _shufflePlayed
          ..clear()
          ..add(_index);
        pool = [
          for (var i = 0; i < _queue.length; i++)
            if (i != _index) i,
        ];
      }
      if (pool.isEmpty) {
        await _load(autoplay: true, seamless: seamless);
        return;
      }
      _index = pool[_random.nextInt(pool.length)];
      await _load(autoplay: true, seamless: seamless);
      return;
    }
    final n = _index + 1;
    if (n >= _queue.length) {
      // 用户自己的歌单 / 搜索结果：顺序播放播完最后一首，回到第一首继续，
      // 不要换成「今日推荐」（否则会被当成顺序播放失效）。
      if (!_isFeedQueue) {
        _index = 0;
        await _load(autoplay: true, seamless: seamless);
        return;
      }
      // 推荐流：一轮 30 首播完，刷新下一批
      await _refreshFeedAndPlay();
      return;
    }
    _index = n;
    await _load(autoplay: true, seamless: seamless);
  }

  /// 「不喜欢」：从队列移除当前这首，并自动接着播下一首。
  /// 移除后原 _index 位置就是下一首；若删的是最后一首则回退到新的队尾。
  Future<void> removeCurrentAndPlayNext() async {
    if (_queue.isEmpty) return;
    final removing = _index;
    if (removing < 0 || removing >= _queue.length) return;
    _urlCache.remove(_cacheKey(_queue[removing].id, _queue[removing].source));
    _queue.removeAt(removing);
    _actualQuality = '';
    if (_queue.isEmpty) {
      await _player.stop();
      notifyListeners();
      return;
    }
    if (_index >= _queue.length) _index = _queue.length - 1;
    await _load(autoplay: true);
  }

  Future<void> prev() async {
    if (_queue.isEmpty) return;
    if (_position.inSeconds > 4) {
      await seek(Duration.zero);
      return;
    }
    _index = (_index - 1).clamp(0, _queue.length - 1);
    _actualQuality = '';
    await _load(autoplay: true);
  }

  Future<void> _refreshFeedAndPlay() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      // 部分手机后台弱网 / 网关抖动会让一次 feed 请求失败或返回空，
      // 以前直接掉回旧队列循环播放，用户看到的就是「播完 30 首不换批」。
      // 这里最多重试 3 次，并带随机参数破 CDN / 网关缓存。
      List<Track> fresh = const <Track>[];
      for (var i = 0; i < 3 && fresh.isEmpty; i++) {
        try {
          // 1.04.5：模式/风格队列用记住的 preference+scene 续同类型下一批；
          // 普通今日推荐（default 且无 scene）仍走原 Api.feed 兼容老逻辑。
          final useSmart = _feedPreference != 'default' || _feedScene != null;
          fresh = useSmart
              ? await Api.feedSmart(
                  preference: _feedPreference,
                  scene: _feedScene,
                  limit: 30,
                  refresh: true,
                )
              : await Api.feed(limit: 30, refresh: i > 0);
        } catch (e) {
          unawaited(Api.reportPlayError('feed-refresh', e));
        }
        if (fresh.isEmpty && i < 2) {
          await Future<void>.delayed(Duration(milliseconds: 500 * (i + 1)));
        }
      }
      if (fresh.isNotEmpty) {
        _isFeedQueue = true;
        _queue = List.of(fresh.take(maxQueue));
        _shufflePlayed.clear();
        _actualQuality = '';
        _batchNo++;
        _index = 0;
        _tailAt = null;
        notifyListeners();
        await _load(autoplay: true, seamless: _gapless);
      } else if (_queue.isNotEmpty) {
        _tailAt = null;
        _index = 0;
        await _load(autoplay: true, seamless: _gapless);
      }
    } catch (e) {
      unawaited(Api.reportPlayError('feed-refresh', e));
    } finally {
      _refreshing = false;
      _tailAt = null;
    }
  }

  Future<void> toggle() async {
    try {
      // 播完停在结尾时，内部 playing 仍是 true，直接 pause() 会让「播放键」
      // 看起来完全没反应；这里先识别「已播完」，一律回到开头重新起播。
      final atEnd = _player.processingState == ProcessingState.completed;
      if (atEnd) {
        await _player.seek(Duration.zero);
        _position = Duration.zero;
        unawaited(License.ping());
        await _fadeInPlay();
      } else if (_player.playing) {
        // 手动暂停（含锁屏/通知栏/线控点暂停）：递增意图代次，
        // 作废所有在途的焦点续播，避免暂停后又自己响起来。
        _playIntentGen++;
        _wantPlaying = false;
        _pausedByFocus = false;
        _stopFocusResumeWatch();
        await _player.pause();
      } else {
        if (_player.audioSource == null) {
          await _load();
        } else {
          unawaited(License.ping());
          await _fadeInPlay();
        }
      }
    } catch (_) {}
    notifyListeners();
    _scheduleSave();
  }

  Future<void> pause() async {
    // 手动暂停（通知栏暂停按钮走这里）：递增意图代次。
    // 这是修复「看视频点通知栏暂停没反应」的关键——1.5 秒焦点探针和
    // _fadeInPlay 里停在 await 上的在途续播，看到 gen 变了会立即放弃，
    // 不再把已经暂停的音乐重新 play() 起来。
    _playIntentGen++;
    _wantPlaying = false;
    // 用户手动暂停：清掉焦点暂停标记并停轮询，避免之后被自动续播。
    _pausedByFocus = false;
    _stopFocusResumeWatch();
    try {
      await _player.pause();
    } catch (_) {}
    _scheduleSave();
  }

  Future<void> resume() async {
    // 通知栏 / 蓝牙点播放也算一次 IP 请求
    unawaited(License.ping());
    try {
      if (_player.audioSource == null) {
        await _load();
      } else if (_player.processingState == ProcessingState.completed) {
        // 后台播完但没续上时，通知栏的播放键会走到这里：
        // 先把光标拨回 0 再起播，否则 play() 无效（点了没声音）。
        await _player.seek(Duration.zero);
        _position = Duration.zero;
        await _fadeInPlay();
      } else {
        await _fadeInPlay();
      }
    } catch (_) {}
    _scheduleSave();
  }

  Future<void> seek(Duration d) async {
    try {
      await _player.seek(d);
    } catch (_) {}
    _position = d;
    notifyListeners();
    _scheduleSave();
  }

  Future<void> seekToRatio(double r) async {
    final total = _player.duration ?? _duration;
    if (total.inMilliseconds <= 0) return;
    await seek(Duration(milliseconds: (total.inMilliseconds * r).toInt()));
  }

  /// 切换音质：重新取流当前歌曲，保持播放状态。
  /// 同一档位但上次取流失败过（录音室解密失败等）允许重试，
  /// 否则用户再点一次"录音室"毫无反应。
  Future<void> setQuality(String q) async {
    // 平台独立音质：把这次选择记到当前曲所在平台，下次回到该平台沿用。
    final src = current?.source;
    if (src != null && src.isNotEmpty) {
      _qualityBySource[src] = q;
      unawaited(_persistQualityBySource());
    }
    if (q == _quality && _error == null && !_sourceBroken) return;
    _quality = q;
    _error = null;
    _consecutiveFail = 0;
    notifyListeners();
    final wasPlaying = _player.playing;
    await _load(autoplay: wasPlaying);
  }

  /// 把歌曲加入当前队列尾部（"加歌单"按钮）
  void addToQueue(Track t) {
    if (_queue.any((e) => e.id == t.id)) return;
    if (_queue.length >= maxQueue) return;
    _queue = [..._queue, t];
    notifyListeners();
    _scheduleSave();
  }

  void setAutoPlay(bool v) {
    _autoPlay = v;
    notifyListeners();
  }

  @override
  void dispose() {
    _tailTimer?.cancel();
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _errSub?.cancel();
    _focusSub?.cancel();
    _focusResumeTimer?.cancel();
    _sleepTick?.cancel();
    _recoverTimer?.cancel();
    _player.dispose();
    super.dispose();
  }
}

/// 一条带时间戳的取流结果（直链有签名时效，缓存必须能判过期）
class _UrlHit {
  _UrlHit(this.result) : at = DateTime.now();
  final AudioResult result;
  final DateTime at;
}
