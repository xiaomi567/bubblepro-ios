import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 真实公网 IP 探测。
///
/// 关键点：App 直连公网 IP 查询服务时，查询服务看到的是用户真实出口 IP
/// （不经过 WorkBuddy 平台隧道），把它上报给服务端后，管理页才能显示真实
/// 运营商 / 省市，而不是云机房出口（日本 / 北京那种假 IP）。
///
/// - 多服务容错，任一成功即用
/// - 后台异步刷新，不阻塞启动
/// - 本地缓存 + TTL，避免每次开 App 都打外部接口
class WanIp {
  WanIp._();

  static const _pref = 'bubble_wan_ip';
  static const _ttl = 6 * 3600; // 6 小时刷新一次

  static String ip = '';
  static int _checkedAt = 0;

  static final RegExp _re = RegExp(r'(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})');

  /// 启动时调用：读缓存后立即返回，后台异步探测更新。
  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      ip = (sp.getString(_pref) ?? '').trim();
      _checkedAt = sp.getInt('${_pref}_at') ?? 0;
    } catch (_) {}
    unawaited(refresh());
  }

  /// 探测公网 IP；命中缓存(TTL 内)直接返回，否则依次尝试多个服务。
  static Future<String> refresh() async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (ip.isNotEmpty && now - _checkedAt < _ttl) return ip;

    // 国内可访问优先：myip.ipip.net 返回「当前 IP：1.2.3.4 来自于：…」
    const urls = [
      'https://myip.ipip.net',
      'https://api.ipify.org',
      'https://ipapi.co/ip',
      'https://www.icanhazip.com',
    ];
    for (final url in urls) {
      try {
        final r = await http
            .get(Uri.parse(url), headers: {'User-Agent': 'Mozilla/5.0'})
            .timeout(const Duration(seconds: 3));
        if (r.statusCode != 200) continue;
        final text = utf8.decode(r.bodyBytes, allowMalformed: true);
        final m = _re.firstMatch(text);
        if (m == null) continue;
        final v = m.group(1)!;
        if (!_isPublic(v)) continue;
        ip = v;
        _checkedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        try {
          final sp = await SharedPreferences.getInstance();
          await sp.setString(_pref, v);
          await sp.setInt('${_pref}_at', _checkedAt);
        } catch (_) {}
        return v;
      } catch (_) {
        // 单个服务失败（超时 / 无网络 / 被墙）继续下一个
      }
    }
    return ip;
  }

  /// 只接受合法公网 IPv4，排除内网 / 回环 / 保留段，防止把假 IP 报上去。
  static bool _isPublic(String v) {
    final parts = v.split('.');
    if (parts.length != 4) return false;
    final n = <int>[];
    for (final p in parts) {
      final x = int.tryParse(p);
      if (x == null || x < 0 || x > 255) return false;
      n.add(x);
    }
    if (n[0] == 0 || n[0] == 10 || n[0] == 127) return false;
    if (n[0] == 192 && n[1] == 168) return false;
    if (n[0] == 172 && n[1] >= 16 && n[1] <= 31) return false;
    if (n[0] == 169 && n[1] == 254) return false;
    if (n[0] >= 224) return false; // 组播 / 保留
    return true;
  }
}
