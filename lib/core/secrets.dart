import 'dart:convert';

/// 核心配置的轻量混淆层。
///
/// 域名、分享码、UA 这类「一眼就懂、改一行就能白嫖」的信息如果以明文常量
/// 躺在 so 里，`strings libapp.so` 就能捞出来。这里改成 base64 + XOR 存储，
/// 运行时才还原：拿到的只是乱码字节，逆向门槛从「搜字符串」抬到「跟进
/// 解码函数」。配合 Dart 混淆（--obfuscate）与 R8，静态分析成本显著上升。
///
/// 说明：这不是密码学意义上的加密（密钥就在本地），只是提高逆向门槛，
/// 真正的鉴权仍在服务端（版本闸 + 设备维度限制）。
class Secrets {
  Secrets._();

  static const List<int> _k = [0x5A, 0x31, 0x7C, 0x23, 0x6E, 0x45, 0x19, 0x2B];

  static String _d(String b64) {
    final raw = base64.decode(b64);
    final out = List<int>.generate(
        raw.length, (i) => raw[i] ^ _k[i % _k.length], growable: false);
    return utf8.decode(out);
  }

  /// 服务端网关（2026-12-05 切回主沙箱 a27：气泡水Pro 走主沙箱，
  /// 主沙箱卡密门禁已开启，全部业务接口需激活卡密才放行）
  static final String base =
      _d('MkUIUx1/NgQ7A01AXiAhTWtUShdYJHtJbx8dUx5rbkQoWh5WCiFgBTJeD1c=');

  /// 分发分享码（主沙箱 a27 sharecode）
  static final String share = _d('bmkpZVp2XW0Cew==');

  /// 统一 UA（服务端据此识别气泡水请求）
  static final String ua = _d('GEQeQQIgTkouVA4MX2spC3JwEkccKnBPYRE6TxsxbU4oGA==');

  /// CIT 聚合音源网关（多平台取流，酷狗 QQ 网易云 / 汽水无损超高）
  /// 2026-11-26 换新：旧 /cit/v1/index.php + 旧 key 已停用，
  /// 新接口 /anime/cit/index.php 走 HMAC-SHA256 签名，支持 qs flac/hires/atmos。
  static final String cit = _d('MkUIUx1/NgQ7XxVOC2thQilTUkAAanhFM1wZDA0sbQQzXxhGFmtpQyo=');

  /// CIT 网关 Key（2026-11-27 换新：旧 key 已达调用上限、取不到汽水真无损，
  /// 表现为下载无损档 FLAC 错误；新 key 实测 flac/320k/128k 三档均可取整首）
  static final String citKey = _d('OVgIfBQ/ekM0Vg9RIgAuTBlzSFkPcFZbMXg0UCA=');

  /// CIT 网关签名密钥（hex 字符串，请求 HMAC-SHA256 时按 hex 解码为 key）
  static final String citSign = _d('bFNJEQxwLxtvBRhAWicvH2IJHxRfdCsSbAZOFF1zIRI4BkVAXXEhG2MCHRFbIC5POwNLRgp8fx1sVRkUW3cuSA==');

  /// qps 开发者取流接口（白名单制，用 citKey 鉴权；普通平台明文直链，
  /// am 只返回 FairPlay HLS + 解密模板，**qps 接口不支持 srv**）。
  static final String qpsBase = _d('MkUIUx1/NgQ7XxVOC2thQilTUkAAamhbKQ==');

  /// CIT 服务端解密接口（/anime/cit/）。Apple Music 走这里的 `srv=1`：
  /// CIT 用 Temari+ffmpeg 在服务端把 FairPlay 解好，直接返回明文可播直链。
  /// 注意与 qpsBase 区分：只有这个接口认 srv，且必须带 ver 过版本闸。
  static final String citSrvBase = _d('MkUIUx1/NgQ7XxVOC2thQilTUkAAanhFM1wZDA0sbQQ=');

  /// CIT 插件脚本版本（srv=1 接口的版本闸要求 >= 1.4.1，随 lx-cit 脚本同步）。
  static const String citPluginVer = '1.5.4';

  /// ikun 音源 API（Apple Music 搜索 / 歌词 / 取流，key 为 IKM- 开头）。
  static final String ikunBase = _d('MkUIUx1/NgQ5HwtUGTJ8SXRFE1M=');
  static final String ikunKey = _d('E3oxDj50LxtqAUwTX2hRTxBDEWUPdnp/bn4EWVhzNB8i');

  /// 完整性校验盐：客户端据此给每个 API 请求签一个头，服务端只放行
  /// 带正确签名的请求；逆向 / 脚本直接调接口时签名不对，拿到的是乱码数据。
  static final String seal = _d('OEQeQQIgNFg/UBAOXHUrHXdTGE8dKmtdLFcL');
}
