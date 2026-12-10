import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'device.dart';
import 'wan_ip.dart';

/// 卡密（授权码）：一机一码。
///
/// 激活成功后服务端签发一个 7 天令牌，之后每个请求都带着它；
/// 服务端在入口处校验，没有有效令牌连推荐流都拿不到，
/// 所以旧包里没有这套逻辑的版本在服务端层面就停了。
class License {
  License._();

  static const _kCode = 'bubble_lic_code';
  static const _kToken = 'bubble_lic_token';
  static const _kExpire = 'bubble_lic_expire';
  static const _kTokenExp = 'bubble_lic_token_exp';

  static String code = '';
  static String token = '';
  static int expire = 0; // 0 = 永久
  static int tokenExp = 0; // 令牌到期（秒）
  static bool activated = false;

  /// 版本被停用（服务端 426 APP_DEPRECATED）
  static bool blocked = false;

  static String lastError = '';

  static String get deviceId => Device.id;

  static String get expireText {
    if (expire <= 0) return '永久有效';
    final left = expire - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (left <= 0) return '已到期';
    final days = (left / 86400).ceil();
    final d = DateTime.fromMillisecondsSinceEpoch(expire * 1000);
    return '${d.year}-${_two(d.month)}-${_two(d.day)} 到期（剩 $days 天）';
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      code = sp.getString(_kCode) ?? '';
      token = sp.getString(_kToken) ?? '';
      expire = sp.getInt(_kExpire) ?? 0;
      tokenExp = sp.getInt(_kTokenExp) ?? 0;
    } catch (_) {}
    // 真实公网 IP：读缓存 + 后台探测，供激活/心跳上报（管理页显示真实来源）
    try {
      await WanIp.load();
    } catch (_) {}
    activated = token.isNotEmpty &&
        (tokenExp == 0 || tokenExp > DateTime.now().millisecondsSinceEpoch ~/ 1000);
  }

  static Future<void> _persist() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kCode, code);
      await sp.setString(_kToken, token);
      await sp.setInt(_kExpire, expire);
      await sp.setInt(_kTokenExp, tokenExp);
    } catch (_) {}
  }

  static Future<void> clear() async {
    code = '';
    token = '';
    expire = 0;
    tokenExp = 0;
    activated = false;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_kCode);
      await sp.remove(_kToken);
      await sp.remove(_kExpire);
      await sp.remove(_kTokenExp);
    } catch (_) {}
  }

  static String _q(String p) {
    final sep = p.contains('?') ? '&' : '?';
    return '${Api.base}$p${sep}sharecode=${Api.sharecode}';
  }

  static Map<String, dynamic> _body() => {
        'device': deviceId,
        'hwid': Device.hwid,
        'ver': Api.versionName,
        'verCode': Api.versionCode,
        'model': 'Android',
        // 客户端自报的真实公网 IP（App 直连 IP 服务查到，不经平台隧道）
        if (WanIp.ip.isNotEmpty) 'ip': WanIp.ip,
      };

  static Future<Map<String, dynamic>?> _post(String path, Map body) async {
    try {
      final r = await http
          .post(Uri.parse(_q(path)),
              headers: {
                'Content-Type': 'application/json',
                'User-Agent': Api.ua,
              },
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 20));
      final raw = utf8.decode(r.bodyBytes);
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      if (r.statusCode == 426) {
        if ('${j['code']}' == 'APP_DEPRECATED') {
          blocked = true;
          lastError = '${j['error'] ?? '当前版本已停用，请更新到最新版'}';
          return j.cast<String, dynamic>();
        }
      }
      return j.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// 输入卡密激活。成功返回 null，失败返回提示文案。
  static Future<String?> activate(String raw) async {
    final c = raw.replaceAll(RegExp(r'\D'), '');
    if (c.length < 8) return '请输入完整卡密';
    if (Device.id.isEmpty) await Device.init();
    try {
      await WanIp.refresh();
    } catch (_) {}
    final j = await _post('/api/bubble/license/activate', {
      ..._body(),
      'code': c,
    });
    if (j == null) return '网络不可用，请检查网络后重试';
    if (blocked) return lastError;
    if (j['ok'] != true) return '${j['error'] ?? '激活失败，请稍后重试'}';
    code = '${j['code'] ?? c}';
    token = '${j['token'] ?? ''}';
    expire = (j['expire'] as num?)?.toInt() ?? 0;
    tokenExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7 * 86400;
    activated = token.isNotEmpty;
    lastError = '';
    await _persist();
    return activated ? null : '激活失败，请稍后重试';
  }

  static DateTime _lastPing = DateTime.fromMillisecondsSinceEpoch(0);

  /// 轻量在线心跳：切歌 / 自动播放 / 退出后台等动作都算一次 IP 请求。
  ///
  /// 与 refresh() 的区别：不重新探测公网 IP（用上次缓存），失败静默，
  /// 15 秒内合并成一次；只负责把服务端的「最后心跳」推到当前时间，
  /// 让管理页的在线设备实时显示，不打断播放。
  static Future<void> ping() async {
    final now = DateTime.now();
    if (now.difference(_lastPing).inSeconds < 15) return;
    _lastPing = now;
    if (token.isEmpty && Device.hwid.isEmpty) return;
    final j = await _post('/api/bubble/license/check', _body());
    if (j == null || blocked) return;
    if (j['ok'] == true && j['activated'] == true) {
      final fresh = '${j['token'] ?? ''}';
      if (fresh.isNotEmpty) token = fresh;
      expire = (j['expire'] as num?)?.toInt() ?? expire;
      tokenExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7 * 86400;
      activated = true;
      await _persist();
    }
  }

  /// 启动 / 回前台时校验。返回是否仍可用。
  ///
  /// 网络不通时保留上次的激活状态（离线也能进，反正没网也放不出歌），
  /// 但令牌过期或服务端明确说停用 / 到期 / 未绑定，就老实退回激活页。
  ///
  /// 关键：清除 App 数据后本地令牌和随机设备号都会丢，但只要硬件号还在，
  /// 这里就用它向服务端「找回」授权（服务端认得同一台设备），自动重签令牌，
  /// 用户无需重新输卡密。没有令牌也没有硬件号时才真的退回激活页。
  static Future<bool> refresh() async {
    final canRestore = token.isEmpty && Device.hwid.isNotEmpty;
    if (token.isEmpty && !canRestore) {
      activated = false;
      return false;
    }
    try {
      await WanIp.refresh();
    } catch (_) {}
    final j = await _post('/api/bubble/license/check', _body());
    if (j == null) {
      // 网络失败：沿用本地状态（找回失败时本地本就是未激活）
      return activated;
    }
    if (blocked) return false;
    if (j['ok'] == true && j['activated'] == true) {
      code = '${j['code'] ?? code}';
      token = '${j['token'] ?? token}';
      expire = (j['expire'] as num?)?.toInt() ?? 0;
      tokenExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7 * 86400;
      activated = token.isNotEmpty;
      lastError = '';
      if (activated) await _persist();
      return activated;
    }
    activated = false;
    lastError = '${j['error'] ?? ''}';
    return false;
  }
}
