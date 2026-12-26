/// 气泡水Pro 功能开关（1.075 咪咕包）。
///
/// 全部为编译期常量：设为 false 的入口会被 Dart 编译器内联消除，
/// 不引入任何运行时判断开销，也不改动底层引擎/播放链路。
///
/// 1.075 改动（2026-12-21 修订）：
/// - 内置 CIT 音源插件（含 key），安装即用、免导入（见 plugin_manager）
/// - 默认开启「汽水·万象」内置音源，取流走服务端 /lx/url（见 plugin_manager）
/// - 恢复 JBL 调音 / 蝰蛇音效 / 按风格漫游
///
/// 仍下线：音频输出 / 大师调音 / 苹果耳机调音 / 其它音效 / 无缝切歌 /
/// 星文音源 / 内置 AppleMusic / 听dy / 推荐模式 / 纯净模式 / 驾驶模式 /
/// 早上好 / 大家都在听 / 蓝牙歌词。
///
/// 需要恢复某项时，把对应常量改回 true 重新打包即可。
class Lite {
  static const bool audioOutput = false;
  static const bool masterTuning = false;
  static const bool appleTuning = false;
  /// 1.075：恢复蝰蛇音效（播放菜单「蝰蛇音效与调音台」入口）。
  static const bool venom = false;
  /// 品牌调音面板：1.075 起恢复「原声直出 / 苹果调音 / JBL 调音」三项。
  static const bool soundEffectSheet = true;

  /// 品牌调音面板允许展示的 kSfxTunings 索引（0=原声 1=苹果 3=JBL）。
  /// 1.075：加回 3=JBL 调音。
  static const List<int> sfxBrandIndexes = [0, 1, 3];
  static const bool gapless = false;
  static const bool xingwen = false;
  static const bool appleMusic = false;
  static const bool douyin = false;
  static const bool recommendMode = false;
  static const bool immersiveMode = false;

  /// 发现页 / 我的页使用浅薄荷绿背景（浅底 + 深色字）。
  static const bool mintPages = false;

  /// 免卡密激活：精简版直接放行，启动不进激活页、不做在线卡密门禁。
  /// 编译期常量，置 true 后 LicenseScreen 分支与校验链路被内联消除。
  static const bool noLicense = true;

  // ---- 1.073 新增下线开关 ----
  /// 驾驶模式：1.073 移除（showModeSheet 里的 drive 入口）。
  static const bool driveMode = false;
  /// 账号昵称栏：1.073 在智能推荐卡顶部新增独立昵称栏。
  static const bool accountNicknameBar = true;
  /// 时段问候（早上好/中午好…）：1.073 移除，只保留昵称栏。
  static const bool greeting = false;
  /// 按风格漫游（场景风格网格）：1.075 恢复。
  static const bool styleRoam = false;
  /// 大家都在听（播放菜单入口）：1.073 移除。
  static const bool globalRank = false;
  /// 蓝牙歌词（我的页开关 + 通知栏推送）：1.073 移除。
  static const bool bluetoothLyric = false;
}
