import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/api.dart';
import '../core/ikun_key.dart';
import '../core/models.dart';
import '../core/secrets.dart';

/// 气泡水Pro · Apple Music 客户端解密（坤音 temari 内核）。
///
/// 与服务端 srv=1 解密不同，这条链路把 FairPlay HLS 的解密放到本机做：
///   ① 用 CIT v1 HMAC 签名从 `/anime/cit/index.php/music/url` 拿到 am 的
///      FairPlay HLS（m3u8，kind=hls）;
///   ② 通过 MethodChannel 把 m3u8 + adamId + ikun key 交给 native 的
///      `AppleMusicBridge.prepare`——它用 temari 逐 sample 解、重组 moov，
///      AAC 档直接喂系统解码器 / ALAC 档解成 PCM;
///   ③ 返回 `apple-decrypt://<trackKey>` 给 just_audio，native 侧据此注入
///      解密过的 DataSource.Factory（见 AudioPlayer.buildDataSourceFactory）。
///
/// 任何一步失败都返回 null，让上层 AppleSource 回落到跨源匹配，绝不让
/// AppleMusic 播不了。
class AppleClientDecrypt {
  AppleClientDecrypt._();
  static final AppleClientDecrypt instance = AppleClientDecrypt._();

  static const MethodChannel _ch = MethodChannel('com.ryanheise.just_audio.apple');
  final http.Client _http = http.Client();

  /// 最近一次 route 说明（给 UI / 调试）。
  String lastNote = '';

  static List<int> _hexBytes(String s) {
    final out = <int>[];
    for (var i = 0; i + 1 < s.length; i += 2) {
      out.add(int.parse(s.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  static String _sign(String ts, String nonce, String songId, String quality) {
    final key = _hexBytes(Secrets.citSign);
    final msg = utf8.encode('$ts|$nonce|$songId|$quality');
    return Hmac(sha256, key).convert(msg).toString();
  }

  static String _nonce() {
    const hx = '0123456789abcdef';
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(16)).map((i) => hx[i]).join();
  }

  /// 客户端解密取流。成功返回带 `apple-decrypt://` URI 的 AudioResult，
  /// 播放器拿到后用 header `X-Apple-TrackKey` 让 native 注入解密数据源。
  Future<AudioResult?> resolve(Track t, String quality) async {
    final pureId = t.id.replaceFirst(
      RegExp(r'^(apple|am)[-_:]', caseSensitive: false),
      '',
    );
    if (pureId.isEmpty || int.tryParse(pureId) == null) return null;

    final grade = (quality == 'alac' || quality == 'flac') ? 'flac' : '320k';
    // ① CIT 签名拿 am 的 FairPlay HLS m3u8 + 配套密钥模板。
    final fetched = await _fetchM3u8(pureId, grade, t);
    if (fetched == null || (fetched['url'] as String).isEmpty) {
      lastNote = 'CIT 未返回 am HLS';
      return null;
    }
    final m3u8 = fetched['url'] as String;
    final templates = fetched['templates'];

    // ② native prepare：下载分片 + temari 解密 + moov 重组。
    // 关键：把 CIT 随 url 一起返回的 templates 原样交给 native。这些模板与
    // m3u8 是同一次请求生成的配套 ctx/state/contentKey；若丢弃后去 ikun 二次
    // 请求，两次拿到的 contentKey 不同 → 解密出噪声 → 播放不出声/几十秒就断。
    final dynamic raw = await _ch.invokeMethod('prepare', {
      'url': m3u8,
      'adamId': pureId,
      'key': IkunKeyStore.current,
      'quality': grade,
      'templates': templates,
    }).timeout(const Duration(seconds: 60), onTimeout: () {
      lastNote = 'native 解密准备超时(60s)';
      return null;
    });
    final Map<dynamic, dynamic>? r =
        raw is Map ? raw.cast<dynamic, dynamic>() : null;
    if (r == null) return null;

    final trackKey = '${r['trackKey'] ?? ''}';
    if (trackKey.isEmpty) {
      lastNote = 'native 未返回 trackKey';
      return null;
    }
    final isAlac = r['isAlac'] == true;
    lastNote = '客户端解密 · ${isAlac ? 'ALAC 无损' : 'AAC 256k'}';
    debugPrint('[AppleClientDecrypt] $lastNote trackKey=$trackKey');
    // 关键：伪 URI 必须用 file scheme。just_audio 的 UriAudioSource._onLoad
    // 对「非 file/asset 且带 headers」的源会启动本地 HTTP 代理，把 URI 改写成
    // http://127.0.0.1:port/...，代理随后会用普通 http client 去请求原始
    // apple-decrypt:// 伪协议 → 无法识别 → 报「音源连接中断」。
    // 用 file scheme 可彻底绕开代理，让 X-Apple-TrackKey 直接传到 native，
    // 由 buildDataSourceFactory 注入解密数据源（native 侧 DataSource 忽略 uri）。
    // 同时把 trackKey 编进 URI path，作为 header 丢失时的双保险。
    return AudioResult(
      'file://apple-decrypt/$trackKey',
      isAlac ? 'alac' : 'aac256',
      headers: <String, String>{'X-Apple-TrackKey': trackKey},
    );
  }

  /// 返回 {'url': m3u8, 'templates': CIT 配套密钥模板列表}。
  Future<Map<String, dynamic>?> _fetchM3u8(String adamId, String grade, Track t) async {
    final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final nonce = _nonce();
    final sign = _sign(ts, nonce, adamId, grade);
    final uri = Uri.parse('${Secrets.cit}/music/url').replace(queryParameters: {
      'key': Secrets.citKey,
      'ver': '1.5.4',
      'ts': ts,
      'nonce': nonce,
      'sign': sign,
    });
    try {
      final resp = await _http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'X-Api-Key': Secrets.citKey,
              'User-Agent': 'lx-music-request/1.5.4',
            },
            body: jsonEncode(<String, dynamic>{
              'source': 'am',
              'musicId': adamId,
              'quality': grade,
              'name': t.name,
              'singer': t.artist,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(resp.bodyBytes));
      if (j is! Map || int.tryParse('${j['code']}') != 200) return null;
      final u = '${j['url'] ?? ''}';
      final isHls = '${j['kind'] ?? ''}' == 'hls' ||
          u.toLowerCase().contains('.m3u8');
      if (!(u.startsWith('http') && isHls)) return null;
      // CIT 随 url 返回与 m3u8 配套的 templates：[{uri, tpl:{ctx,state,...}}, ...]。
      // 必须原样带下去，native 侧按 keyUri 匹配解密，杜绝二次请求导致的不配套。
      final rawTpls = j['templates'];
      return <String, dynamic>{
        'url': u,
        'templates': rawTpls is List ? rawTpls : <dynamic>[],
      };
    } catch (_) {
      return null;
    }
  }

  /// 释放 native 侧缓存的解密曲目（切歌 / 页面销毁时调用）。
  Future<void> release(String trackKey) async {
    try {
      await _ch.invokeMethod<void>('release', {'trackKey': trackKey});
    } catch (_) {}
  }
}
