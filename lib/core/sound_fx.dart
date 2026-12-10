import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 品牌调音：一套 5 段增益曲线 + 响度补偿，近似各家「house sound」。
///
/// 曲线按低频 → 高频排列，取值 -1~1：正值抬升、负值衰减；
/// 实际 dB 由设备均衡器频段范围换算，并按频段中心频率插值，
/// 因此不同机型的听感量级一致。
///
/// 响度走 Android 原生 LoudnessEnhancer（本质是动态响度压缩）：
/// 它按节目响度动态抬升整体电平，而不是简单拉音量，所以手机音量条
/// 只开两格就能得到饱满的听感；增益限制在安全范围内，避免数字削波。
class SfxTuning {
  const SfxTuning({
    required this.name,
    required this.brand,
    required this.description,
    required this.gains,
    this.loudness = 0,
    this.cats = const <String>[],
  });

  final String name;

  /// 卡片角标里的英文品牌
  final String brand;
  final String description;

  /// 低频 → 高频，5 段
  final List<double> gains;

  /// 响度补偿 dB（LoudnessEnhancer），0 为不处理
  final double loudness;

  /// 蝰蛇面板的分类标签（官方旗舰 / 3D空间 / 复古介质 / 曲风人声）。
  /// 品牌调音方案留空即可。
  final List<String> cats;
}

/// HxAudio Pro 内置调音方案（与栖音「调音Pro」手机版一致）。
const List<SfxTuning> kSfxTunings = [
  SfxTuning(
    name: '原声直出',
    brand: 'FLAT',
    description: '不叠加任何曲线与响度补偿，保留录音原貌',
    gains: [0, 0, 0, 0, 0],
  ),
  SfxTuning(
    name: '苹果调音',
    brand: 'APPLE',
    description: '中性耐听，低频干净有弹性不轰头，人声结像清晰，高频通透不刺',
    gains: [0.10, -0.06, 0.02, 0.10, 0.04],
    loudness: 2.5,
  ),
  SfxTuning(
    name: 'Bose 调音',
    brand: 'BOSE',
    description: '低频氛围厚实但不轰头，中频略靠后，高频收敛不刺激',
    gains: [0.34, 0.10, -0.05, 0.02, -0.08],
    loudness: 3.0,
  ),
  SfxTuning(
    name: 'JBL 调音',
    brand: 'JBL',
    description: '典型 V 型：鼓点冲击足、人声靠前，高频明亮但不刺，适合流行与电音',
    gains: [0.34, 0.06, -0.10, 0.14, 0.12],
    loudness: 3.0,
  ),
  SfxTuning(
    name: 'DY 调音',
    brand: 'DOUYIN',
    description: '抖音同款味精味：低频厚实、人声前凸、高频提亮，小喇叭也饱满抓耳',
    gains: [0.30, 0.04, 0.10, 0.16, 0.10],
    loudness: 3.0,
  ),
  SfxTuning(
    name: 'Harman 调音',
    brand: 'HARMAN',
    description: '哈曼目标曲线思路：低频下潜 + 中高频适度提亮，最讨好耳朵',
    gains: [0.26, 0.02, 0.04, 0.12, 0.06],
    loudness: 2.8,
  ),
];

/// 蝰蛇音效 / 调音台预设（对应播放页菜单「蝰蛇音效与调音台」面板）。
///
/// 与品牌调音共用同一套 5 段 DSP，只是曲线取向不同：
/// 低频下潜、声场展宽、人声贴耳、谐波修复、3D 环绕等。
/// brand 字段作为卡片右上角角标（如「3D声场」「深沉下潜」）。
const List<SfxTuning> kVenomTunings = [
  // ── 官方旗舰 ──────────────────────────────────────────────
  SfxTuning(
    name: '3D丽音',
    brand: '3D声场',
    description: '环绕立体声场与晶莹高频泛音，给你极致听觉感受',
    gains: [0.18, -0.05, 0.0, 0.12, 0.22],
    loudness: 1.5,
    cats: ['官方旗舰', '3D空间'],
  ),
  SfxTuning(
    name: '超重低音',
    brand: '深沉下潜',
    description: '澎湃低频下潜与弹性瞬态冲击，低音浑厚不轰头',
    gains: [0.45, 0.20, -0.08, 0.0, -0.05],
    loudness: 3.5,
    cats: ['官方旗舰', '曲风人声'],
  ),
  SfxTuning(
    name: '纯净人声',
    brand: '人声贴耳',
    description: '还原音频中每个人声呼吸细节，中频温润贴耳',
    gains: [0.05, -0.12, 0.25, 0.18, 0.05],
    loudness: 1.0,
    cats: ['官方旗舰', '曲风人声'],
  ),
  SfxTuning(
    name: 'HiFi现场',
    brand: 'HiFi',
    description: '逼真丰富的现场微动态与宽阔舞台结像感',
    gains: [0.15, 0.05, 0.02, 0.10, 0.15],
    loudness: 2.0,
    cats: ['官方旗舰', '3D空间'],
  ),
  SfxTuning(
    name: '5.1全景声',
    brand: '5.1多声道',
    description: '多声道球形全景影院声场，沉浸式环绕听感',
    gains: [0.22, -0.05, 0.05, 0.15, 0.25],
    loudness: 2.0,
    cats: ['官方旗舰', '3D空间'],
  ),
  SfxTuning(
    name: '黑钻蝰蛇·母带',
    brand: '谐波修复',
    description: '多重谐波修复技术，还原黑胶母带光泽与微细节',
    gains: [0.25, 0.02, 0.08, 0.20, 0.18],
    loudness: 2.5,
    cats: ['官方旗舰', '复古介质'],
  ),
  SfxTuning(
    name: '蝰蛇·超清母带',
    brand: '192kHz感',
    description: '192kHz采样率声学补偿，展现极高频空气泛音',
    gains: [0.20, 0.0, 0.10, 0.22, 0.20],
    loudness: 2.2,
    cats: ['官方旗舰', '复古介质'],
  ),
  SfxTuning(
    name: '3D旋转',
    brand: '360°轨迹',
    description: '声源360°环绕头部动态轨迹旋转，灵动空间漫游',
    gains: [0.15, -0.08, 0.0, 0.18, 0.28],
    loudness: 1.8,
    cats: ['3D空间'],
  ),
  // ── 3D空间 ────────────────────────────────────────────────
  SfxTuning(
    name: '3D环绕',
    brand: '空间环绕',
    description: '沉浸式三维声场延展，声像脱离耳机宽阔自然',
    gains: [0.16, -0.06, 0.02, 0.16, 0.24],
    loudness: 1.7,
    cats: ['3D空间'],
  ),
  SfxTuning(
    name: '影院环绕',
    brand: '影院级',
    description: '电影原声般的大动态声场，低频震撼细节丰富',
    gains: [0.30, 0.06, 0.0, 0.16, 0.20],
    loudness: 2.6,
    cats: ['3D空间'],
  ),
  SfxTuning(
    name: '音乐厅',
    brand: '自然混响',
    description: '还原音乐厅建筑声学混响，乐器定位层次分明',
    gains: [0.12, 0.0, 0.06, 0.18, 0.20],
    loudness: 1.6,
    cats: ['3D空间'],
  ),
  // ── 复古介质 ──────────────────────────────────────────────
  SfxTuning(
    name: '黑胶唱片',
    brand: '黑胶质感',
    description: '模拟黑胶唱片的温润底噪与柔和高频，复古味十足',
    gains: [0.20, 0.10, 0.02, 0.0, -0.08],
    loudness: 1.8,
    cats: ['复古介质'],
  ),
  SfxTuning(
    name: '磁带录音',
    brand: '磁带味',
    description: '复刻磁带压缩的动态与温暖中低频，怀旧听感',
    gains: [0.18, 0.12, 0.04, -0.04, -0.10],
    loudness: 2.0,
    cats: ['复古介质'],
  ),
  SfxTuning(
    name: '电子管',
    brand: '胆机味',
    description: '电子管放大般的柔和谐波，中频醇厚耐听',
    gains: [0.14, 0.08, 0.10, 0.04, -0.02],
    loudness: 1.5,
    cats: ['复古介质'],
  ),
  // ── 曲风人声 ──────────────────────────────────────────────
  SfxTuning(
    name: '流行人声',
    brand: '流行',
    description: '优化流行乐人声前置与节奏低频，适配大众曲风',
    gains: [0.22, 0.0, 0.20, 0.12, 0.04],
    loudness: 1.8,
    cats: ['曲风人声'],
  ),
  SfxTuning(
    name: '摇滚现场',
    brand: '摇滚',
    description: '强化电吉他颗粒感与鼓点冲击，现场摇滚张力十足',
    gains: [0.32, 0.10, -0.06, 0.16, 0.14],
    loudness: 3.0,
    cats: ['曲风人声'],
  ),
  SfxTuning(
    name: '抒情慢歌',
    brand: '抒情',
    description: '柔化高频毛刺、突出中频情感，慢歌更动人',
    gains: [0.10, -0.04, 0.18, 0.10, 0.0],
    loudness: 1.2,
    cats: ['曲风人声'],
  ),
];

/// 大师调音 · OPPO Enco Air5 Pro 同款（Co-Created with DynAudio）。
///
/// 与蝰蛇 / 品牌调音共用同一套 5 段 DSP，曲线取向按官方描述调校：
/// 至臻原音（均衡耐听）、高清解析（中高频细节）、纯享人声（中频贴耳）、
/// 澎湃低音（低频量感）、丹拿特调（丹拿原生音色）。brand 用作卡片角标。
const List<SfxTuning> kMasterTunings = [
  SfxTuning(
    name: '至臻原音',
    brand: 'DYN AUDIO',
    description: '音色均衡自然，久听不刺耳，适配各类曲风。',
    gains: [0.12, 0.02, 0.0, 0.06, 0.08],
    loudness: 1.5,
  ),
  SfxTuning(
    name: '高清解析',
    brand: 'DYN AUDIO',
    description: '捕捉器乐层次，交响乐、钢琴曲氛围感拉满。',
    gains: [0.02, -0.02, 0.06, 0.16, 0.20],
    loudness: 0.5,
  ),
  SfxTuning(
    name: '纯享人声',
    brand: 'DYN AUDIO',
    description: '人声温润突出，气息与咬字清晰，适配流行金曲。',
    gains: [-0.06, 0.04, 0.24, 0.12, 0.0],
    loudness: 1.0,
  ),
  SfxTuning(
    name: '澎湃低音',
    brand: 'DYN AUDIO',
    description: '低频扎实富有弹性，爆发力十足，适合摇滚、电子曲目。',
    gains: [0.42, 0.18, -0.06, 0.02, 0.0],
    loudness: 2.5,
  ),
  SfxTuning(
    name: '丹拿特调',
    brand: 'DYN AUDIO',
    description: '还原经典丹拿音响的原生音色',
    gains: [0.16, 0.04, 0.0, 0.08, 0.10],
    loudness: 1.2,
  ),
];

/// 苹果耳机调音 · AirPods Pro 3 同款调音方案。
///
/// 与大师调音 / 蝰蛇 / 品牌调音共用同一套 5 段 DSP。曲线按 AirPods Pro 3
/// 的听感取向调校：原声平衡、通透人声、低频增强、空间音频、自适应均衡。
const List<SfxTuning> kAppleTunings = [
  SfxTuning(
    name: 'AirPods 原声',
    brand: 'AIRPODS PRO 3',
    description: '苹果原生的平衡调音，三频均衡、自然耐听',
    gains: [0.06, 0.0, 0.02, 0.06, 0.04],
    loudness: 1.0,
  ),
  SfxTuning(
    name: '通透人声',
    brand: 'AIRPODS PRO 3',
    description: '通透模式取向，人声清晰靠前、贴近自然对话',
    gains: [-0.04, 0.04, 0.20, 0.12, 0.0],
    loudness: 0.8,
  ),
  SfxTuning(
    name: '低频增强',
    brand: 'AIRPODS PRO 3',
    description: '强化低频量感与下潜，鼓点更有冲击力',
    gains: [0.36, 0.16, -0.04, 0.0, 0.0],
    loudness: 2.2,
  ),
  SfxTuning(
    name: '空间音频',
    brand: 'AIRPODS PRO 3',
    description: '展宽声场与高频泛音，营造沉浸式环绕听感',
    gains: [0.10, -0.04, 0.0, 0.14, 0.24],
    loudness: 1.2,
  ),
  SfxTuning(
    name: '自适应均衡',
    brand: 'AIRPODS PRO 3',
    description: '按环境自动平衡三频，随身听感始终一致',
    gains: [0.14, 0.02, 0.04, 0.10, 0.08],
    loudness: 1.5,
  ),
];

/// 曲线采样点的标称中心频率（Hz），与原生 HxEqProcessor 一一对应。
const List<double> kSfxAnchors = [60, 230, 910, 3600, 14000];

/// 音效生效层：HxCore 软件音频引擎。
///
/// 早期实现把曲线写进系统 Equalizer / LoudnessEnhancer，但 vivo / iQOO
/// （OriginOS、Funtouch）以及部分华为机型对第三方 App 关闭了 audiofx，
/// `new Equalizer()` 直接抛 `Cannot initialize effect engine, Error -3`，
/// 于是这些机器上点了调音「一点变化都没有」。
///
/// 现在改成纯软件 DSP：原生侧把 [HxEqProcessor] 插进 ExoPlayer 的
/// AudioSink，在解码后的 PCM 上做 5 段参数均衡 + 前级增益 + 软限幅。
/// 不依赖系统效果器，所有机型都能生效，也不存在「引擎未开放」。
class SoundFx extends ChangeNotifier {
  SoundFx._();
  static final SoundFx instance = SoundFx._();

  static const String _kIndex = 'sfx.index';
  static const String _kStrength = 'sfx.strength';
  /// 用户是否「主动固定」过调音。未固定 → 启动强制原声（忽略历史残留的
  /// master/apple/venom 状态，杜绝「打开默认丹拿」）；用户选过任意音效后
  /// 写入 true，之后启动即恢复其固定的调音。
  static const String _kUserFixed = 'sfx.user.fixed';
  /// 一次性迁移：1.06.8.1 起强制把历史残留的「丹拿 / 大师调音」重置为原声。
  /// 只执行一次；之后用户主动点选的音效正常保留，不再干预。
  static const String _kResetOriginal = 'sfx.reset.original.10681';
  // 「气泡水Pro音频输出」引擎配置（对齐栖音手机版 SP 音频输出）
  static const String _kEngineEnabled = 'sp.engine.enabled';
  static const String _kEngineGain = 'sp.engine.gain';
  static const String _kEngineOutput = 'sp.engine.output';
  static const String _kBitDepth = 'sp.engine.bitdepth';
  static const String _kSampleRate = 'sp.engine.samplerate';
  static const MethodChannel _ch = MethodChannel('bubble/sfx');

  /// 曲线最大抬升/衰减：±12dB（与面板上的强度滑块对应）。
  static const double curveRangeDb = 12;

  /// 响度增强增益上限（dB），与栖音 SP 音频输出一致。
  static const double maxGainDb = 12;
  static const String engineVersion = 'Bubble SP Output';
  static const String engineBuild = '3.0.0';

  /// 输出通路选项（偏好设置，切换后下一首生效）。
  static const Map<String, String> outputOptions = {
    'auto': '自动',
    'audiotrack': 'AudioTrack',
    'aaudio': 'AAudio',
    'opensl': 'OpenSL ES',
    'direct': '直通',
  };

  int _index = 0;
  double _strength = 1.0;

  // ---- 蝰蛇音效 / 调音台（与品牌调音共存，互不干扰）----
  /// 当前蝰蛇音效（非空且 _venomEnabled 时优先生效）。
  SfxTuning? _venomTuning;
  bool _venomEnabled = false;

  /// 滑杆 / 参量均衡实时合成的曲线：非空时覆盖预设，下次 selectVenom 采用。
  SfxTuning? venomTuningOverride;

  /// 是否正在使用蝰蛇音效（供 UI 标签显示）。
  bool get venomEnabled => _venomEnabled && _venomTuning != null;
  SfxTuning? get venomTuning => _venomTuning;

  // ---- 大师调音（DynAudio）/ 调音台（与品牌、蝰蛇三者互斥）----
  /// 当前大师调音（非空且 _masterEnabled 时优先生效）。
  SfxTuning? _masterTuning;
  bool _masterEnabled = false;
  /// 大师调音面板选中的索引（即便总开关关闭也记住）。
  int _masterIndex = 0;
  /// BassWave 动态低音：开关 + 强度（0~100，图中默认 0）。
  bool _bassWaveOn = false;
  double _bassWaveLevel = 0;

  /// 是否正在使用大师调音（供 UI 标签显示）。
  bool get masterEnabled => _masterEnabled && _masterTuning != null;
  SfxTuning? get masterTuning => _masterTuning;
  int get masterIndex => _masterIndex;
  bool get bassWaveOn => _bassWaveOn;
  double get bassWaveLevel => _bassWaveLevel;

  // ---- 苹果耳机调音（AirPods Pro 3）----
  SfxTuning? _appleTuning;
  bool _appleEnabled = false;
  int _appleIndex = 0;
  bool get appleEnabled => _appleEnabled && _appleTuning != null;
  SfxTuning? get appleTuning => _appleTuning;
  int get appleIndex => _appleIndex;

  // ---- SP 音频输出引擎状态 ----
  /// 引擎总开关：关闭时 DSP 链旁路（曲线与响度全部归零，音频直出）。
  bool _engineEnabled = true;
  /// 响度增强增益（dB），独立于品牌调音叠加。
  double _engineGainDb = 0;
  /// 输出通路偏好。
  String _engineOutput = 'auto';
  /// 位深 / 采样率偏好（引擎信息展示用）。
  String _outputBitDepth = 'auto';
  String _outputSampleRate = 'auto';

  /// 参数已经下发到原生 DSP
  bool _engineAttached = false;

  int get index => _index;
  double get strength => _strength;
  /// 优先级：大师调音 > 苹果耳机调音 > 蝰蛇 > 品牌调音。
  SfxTuning get current =>
      (_masterEnabled && _masterTuning != null)
          ? _masterTuning!
          : (_appleEnabled && _appleTuning != null)
              ? _appleTuning!
              : (_venomEnabled && _venomTuning != null)
                  ? _venomTuning!
                  : kSfxTunings[_index.clamp(0, kSfxTunings.length - 1)];
  bool get enabled =>
      (_masterEnabled && _masterTuning != null) ||
      (_appleEnabled && _appleTuning != null) ||
      (_venomEnabled && _venomTuning != null) ||
      _index > 0;

  // ---- SP 音频输出引擎 getter ----
  bool get engineEnabled => _engineEnabled;
  double get engineGainDb => _engineGainDb;
  String get engineOutput => _engineOutput;
  String get outputBitDepth => _outputBitDepth;
  String get outputSampleRate => _outputSampleRate;

  /// 软件引擎不存在「本机不支持」，恒为 false（保留给旧 UI 判断）。
  bool get engineBlocked => false;

  /// 曲线是否已经真正下发到音频管线
  bool get engineActive => _engineAttached;

  /// 兼容旧启动流程：软件 DSP 无需探测，直接标记可用。
  Future<void> probe() async {}

  Future<void> restore() async {
    try {
      final sp = await SharedPreferences.getInstance();
      _strength = (sp.getDouble(_kStrength) ?? 1.0).clamp(0.3, 1.0);
      _engineEnabled = sp.getBool(_kEngineEnabled) ?? true;
      _engineGainDb = (sp.getDouble(_kEngineGain) ?? 0).clamp(0, maxGainDb);
      _engineOutput = sp.getString(_kEngineOutput) ?? 'auto';
      _outputBitDepth = sp.getString(_kBitDepth) ?? 'auto';
      _outputSampleRate = sp.getString(_kSampleRate) ?? 'auto';

      // 一次性迁移：清掉历史残留的「用户已固定丹拿 / 大师调音」状态，
      // 保证本次升级后打开软件默认就是原声（只执行一次，之后尊重用户选择）。
      if (sp.getBool(_kResetOriginal) != true) {
        await sp.setBool(_kUserFixed, false);
        await sp.setBool(_kResetOriginal, true);
      }
      // 是否由用户主动固定过调音。没有 → 一律原声，忽略历史残留状态，
      // 解决「打开软件默认就是丹拿调音」的问题。
      final userFixed = sp.getBool(_kUserFixed) ?? false;
      if (!userFixed) {
        _index = 0; // kSfxTunings[0] = 原声直出
        _venomEnabled = false;
        _venomTuning = null;
        _masterEnabled = false;
        _masterTuning = null;
        _masterIndex = 0;
        _appleEnabled = false;
        _appleTuning = null;
        _appleIndex = 0;
        _bassWaveOn = false;
        _bassWaveLevel = 0;
      } else {
        _index = (sp.getInt(_kIndex) ?? 0).clamp(0, kSfxTunings.length - 1);
        // 蝰蛇音效状态：与品牌调音一起恢复，开启时优先生效。
        final venomOn = sp.getBool(_kVenomOn) ?? false;
        final venomIdx = sp.getInt(_kVenomIndex) ?? -1;
        if (venomOn && venomIdx >= 0 && venomIdx < kVenomTunings.length) {
          _venomTuning = kVenomTunings[venomIdx];
          _venomEnabled = true;
        }
        // 大师调音状态：优先级最高，开启时覆盖蝰蛇与品牌调音。
        _masterIndex = (sp.getInt(_kMasterIndex) ?? 0)
            .clamp(0, kMasterTunings.length - 1);
        final masterOn = sp.getBool(_kMasterOn) ?? false;
        if (masterOn) {
          _masterTuning = kMasterTunings[_masterIndex];
          _masterEnabled = true;
        }
        _bassWaveOn = sp.getBool(_kBassWaveOn) ?? false;
        _bassWaveLevel = (sp.getDouble(_kBassWaveLevel) ?? 0).clamp(0, 100);
        // 苹果耳机调音状态：优先级次于大师调音。
        _appleIndex = (sp.getInt(_kAppleIndex) ?? 0)
            .clamp(0, kAppleTunings.length - 1);
        final appleOn = sp.getBool(_kAppleOn) ?? false;
        if (appleOn) {
          _appleTuning = kAppleTunings[_appleIndex];
          _appleEnabled = true;
        }
      }
      notifyListeners();
      await apply();
    } catch (_) {}
  }

  /// 记录「用户主动固定过调音」。所有由用户点选的音效入口都会调用。
  Future<void> _markUserFixed() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kUserFixed, true);
    } catch (_) {}
  }

  /// 引擎总开关：关闭时通知原生旁路（曲线与响度归零）。
  Future<void> setEngineEnabled(bool v) async {
    _engineEnabled = v;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kEngineEnabled, v);
    } catch (_) {}
  }

  /// 响度增强增益（dB）：叠加到品牌调音响度之上。
  Future<void> setEngineGain(double v) async {
    _engineGainDb = v.clamp(0, maxGainDb).toDouble();
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setDouble(_kEngineGain, _engineGainDb);
    } catch (_) {}
  }

  /// 输出通路偏好。
  Future<void> setEngineOutput(String v) async {
    _engineOutput = outputOptions.containsKey(v) ? v : 'auto';
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kEngineOutput, _engineOutput);
    } catch (_) {}
  }

  /// 位深 / 采样率偏好（偏好设置，不影响 DSP 计算）。
  Future<void> setOutputFormat({String? bitDepth, String? sampleRate}) async {
    if (bitDepth != null) _outputBitDepth = bitDepth;
    if (sampleRate != null) _outputSampleRate = sampleRate;
    notifyListeners();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kBitDepth, _outputBitDepth);
      await sp.setString(_kSampleRate, _outputSampleRate);
    } catch (_) {}
  }

  Future<void> select(int index, {double? strength}) async {
    // 品牌调音与蝰蛇 / 大师 / 苹果调音互斥：切回品牌时清掉其它。
    _venomEnabled = false;
    _venomTuning = null;
    _masterEnabled = false;
    _masterTuning = null;
    _appleEnabled = false;
    _appleTuning = null;
    _index = index.clamp(0, kSfxTunings.length - 1);
    if (strength != null) _strength = strength.clamp(0.3, 1.0);
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kIndex, _index);
      await sp.setDouble(_kStrength, _strength);
    } catch (_) {}
    await _markUserFixed();
  }

  Future<void> setStrength(double v) async {
    _strength = v.clamp(0.3, 1.0);
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setDouble(_kStrength, _strength);
    } catch (_) {}
  }

  // ---- 蝰蛇音效 / 调音台 ------------------------------------------------

  /// 选择一款蝰蛇音效（即时下发 DSP）。索引落在 [kVenomTunings]。
  Future<void> selectVenom(int index) async {
    // 蝰蛇与大师 / 苹果调音互斥。
    _masterEnabled = false;
    _masterTuning = null;
    _appleEnabled = false;
    _appleTuning = null;
    _venomEnabled = true;
    // 有实时合成曲线时优先用它，否则用预设。
    _venomTuning = venomTuningOverride ??
        kVenomTunings[index.clamp(0, kVenomTunings.length - 1)];
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kVenomIndex, index.clamp(0, kVenomTunings.length - 1));
      await sp.setBool(_kVenomOn, true);
    } catch (_) {}
    await _markUserFixed();
  }

  /// 蝰蛇音效总开关。关掉后回落到品牌调音曲线。
  Future<void> setVenomEnabled(bool v) async {
    _venomEnabled = v && _venomTuning != null;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kVenomOn, _venomEnabled);
    } catch (_) {}
    await _markUserFixed();
  }

  /// 从持久化恢复蝰蛇状态（启动时调用一次）。
  Future<void> restoreVenom() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final on = sp.getBool(_kVenomOn) ?? false;
      final idx = sp.getInt(_kVenomIndex) ?? -1;
      if (on && idx >= 0 && idx < kVenomTunings.length) {
        _venomTuning = kVenomTunings[idx];
        _venomEnabled = true;
      }
    } catch (_) {}
  }

  static const String _kVenomIndex = 'venom.index';
  static const String _kVenomOn = 'venom.on';

  // ---- 大师调音（DynAudio）/ BassWave 动态低音 --------------------------

  static const String _kMasterIndex = 'master.index';
  static const String _kMasterOn = 'master.on';
  static const String _kBassWaveOn = 'master.basswave.on';
  static const String _kBassWaveLevel = 'master.basswave.level';

  /// 选择一款大师调音并即时下发。索引落在 [kMasterTunings]。
  /// 与蝰蛇 / 品牌调音互斥。
  Future<void> selectMaster(int index) async {
    final i = index.clamp(0, kMasterTunings.length - 1);
    _venomEnabled = false;
    _venomTuning = null;
    _appleEnabled = false;
    _appleTuning = null;
    _masterIndex = i;
    _masterTuning = kMasterTunings[i];
    _masterEnabled = true;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kMasterIndex, i);
      await sp.setBool(_kMasterOn, true);
    } catch (_) {}
    await _markUserFixed();
  }

  /// 大师调音总开关。关掉后回落到品牌 / 蝰蛇曲线。
  Future<void> setMasterEnabled(bool v) async {
    _masterEnabled = v && _masterTuning != null;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kMasterOn, _masterEnabled);
    } catch (_) {}
    await _markUserFixed();
  }

  /// BassWave 动态低音总开关（仅大师调音生效时叠加到低频段）。
  Future<void> setBassWaveEnabled(bool v) async {
    _bassWaveOn = v;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kBassWaveOn, v);
    } catch (_) {}
  }

  /// BassWave 强度（0~100）。
  Future<void> setBassWaveLevel(double v) async {
    _bassWaveLevel = v.clamp(0, 100).toDouble();
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setDouble(_kBassWaveLevel, _bassWaveLevel);
    } catch (_) {}
  }

  // ---- 苹果耳机调音（AirPods Pro 3）------------------------------------
  static const String _kAppleIndex = 'apple.index';
  static const String _kAppleOn = 'apple.on';

  /// 选择一款苹果耳机调音并即时下发。索引落在 [kAppleTunings]。
  /// 与大师 / 蝰蛇 / 品牌调音互斥。
  Future<void> selectApple(int index) async {
    final i = index.clamp(0, kAppleTunings.length - 1);
    _masterEnabled = false;
    _masterTuning = null;
    _venomEnabled = false;
    _venomTuning = null;
    _appleIndex = i;
    _appleTuning = kAppleTunings[i];
    _appleEnabled = true;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_kAppleIndex, i);
      await sp.setBool(_kAppleOn, true);
    } catch (_) {}
    await _markUserFixed();
  }

  /// 苹果耳机调音总开关。关掉后回落到其它曲线。
  Future<void> setAppleEnabled(bool v) async {
    _appleEnabled = v && _appleTuning != null;
    notifyListeners();
    await apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kAppleOn, _appleEnabled);
    } catch (_) {}
    await _markUserFixed();
  }

  /// 把当前品牌曲线 + 响度下发到原生 DSP。
  ///
  /// 与播放器会话无关，随时可调；切歌、切音质都不会中断。
  Future<bool> apply() async {
    if (!Platform.isAndroid) return false;
    final t = current;
    final gains = <double>[];
    for (var i = 0; i < kSfxAnchors.length; i++) {
      final hz = kSfxAnchors[i];
      // 引擎关闭时 DSP 链旁路：曲线全部归零，音频直出。
      var db = _engineEnabled ? t.gains[i] * _strength * curveRangeDb : 0.0;
      // 安全上限：低频 +9dB、中频 +6.5dB、高频 +5dB，衰减 -6dB；
      // 原生侧还有一级软限幅，双重保险避免数字削波。
      if (hz <= 300) {
        db = db.clamp(-6.0, 9.0);
      } else if (hz >= 4000) {
        db = db.clamp(-6.0, 5.0);
      } else {
        db = db.clamp(-6.0, 6.5);
      }
      if (db > 0 && t.loudness > 0) db *= 0.88;
      // BassWave 动态低音：大师调音开启且开关打开时，对低频两段叠加
      // 最多 +5dB 的量感（0~100 → 0~5dB），模拟动态低音增强；
      // 两段按 1.0 / 0.45 加权，只动低频、不糊中频人声。
      if (_masterEnabled && _bassWaveOn && _engineEnabled && i < 2) {
        final boost = (_bassWaveLevel / 100) * 5.0 * (i == 0 ? 1.0 : 0.45);
        db = (db + boost).clamp(-6.0, 9.0);
      }
      gains.add(db);
    }
    // 响度 = 品牌调音自带补偿 + SP 独立响度增益；引擎关闭时为 0。
    var pre = _engineEnabled
        ? ((t.loudness * _strength) + _engineGainDb).clamp(0.0, maxGainDb)
        : 0.0;
    // BassWave 强度较高时补一点前级响度，让低频下潜更有力度（不超上限）。
    if (_masterEnabled && _bassWaveOn && _engineEnabled) {
      pre = (pre + (_bassWaveLevel / 100) * 1.5).clamp(0.0, maxGainDb);
    }
    try {
      await _ch.invokeMethod<void>('setCurve', {
        'gains': gains,
        'preGain': pre,
      });
      _engineAttached = true;
      return true;
    } catch (_) {
      _engineAttached = false;
      return false;
    }
  }
}
