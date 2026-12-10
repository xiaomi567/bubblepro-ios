import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'secrets.dart';

/// iKun 卡密（鉴权层）。
///
/// 用户从 iKun 面板导入的 `IKM-...` 卡密保存在这里，与「音源插件列表」彻底
/// 分开：卡密只负责 ikun 接口（搜索 / 歌词 / 取流鉴权）的 `X-Api-Key`，
/// 不占用插件槽位 —— 这样它和 CIT 取流插件可以同时生效、互不挤占取流。
///
/// 未导入时使用内置 key（[Secrets.ikunKey]），导入后覆盖，可随时清除恢复默认。
class IkunKeyStore {
  IkunKeyStore._();
  static final IkunKeyStore instance = IkunKeyStore._();

  static const String _kKey = 'bubble_ikun_card_key_v1';

  /// 内存里的当前 key（同步读，供各处请求头直接使用）。
  String _key = Secrets.ikunKey;

  /// 当前生效的 ikun key。
  static String get current => instance._key;

  /// 是否使用了用户导入的卡密（而非内置 key）。
  static bool get isCustom => instance._key != Secrets.ikunKey;

  /// 卡密尾号（UI 展示用，避免泄露完整卡密）。
  static String get mask {
    final k = current;
    if (k.isEmpty) return '';
    if (k.length <= 8) return k;
    return '${k.substring(0, 4)}••••${k.substring(k.length - 4)}';
  }

  bool _loaded = false;

  /// App 启动时调用一次，把已保存的卡密读进内存。
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      final saved = sp.getString(_kKey);
      if (saved != null && saved.trim().isNotEmpty) _key = saved.trim();
    } catch (_) {}
  }

  /// 校验一个卡密能否用于 ikun 接口（真实打一次 Apple 搜索）。
  static Future<bool> validate(String key) async {
    final k = key.trim();
    if (!k.startsWith('IKM-')) return false;
    try {
      final resp = await http
          .post(
            Uri.parse('${Secrets.ikunBase}/music/search'),
            headers: {
              'Content-Type': 'application/json',
              'X-Api-Key': k,
              'User-Agent': 'lx-music-request/1.5.4',
            },
            body: jsonEncode(<String, dynamic>{
              'source': 'am',
              'keyword': '晴天',
              'limit': 1,
              'offset': 0,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return false;
      final j = jsonDecode(resp.body);
      return j is Map && int.tryParse('${j['code']}') == 200;
    } catch (_) {
      return false;
    }
  }

  /// 保存卡密（调用方应先 [validate] 通过）。
  Future<void> save(String key) async {
    _key = key.trim();
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kKey, _key);
    } catch (_) {}
  }

  /// 清除卡密，恢复内置 key。
  Future<void> clear() async {
    _key = Secrets.ikunKey;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_kKey);
    } catch (_) {}
  }
}
