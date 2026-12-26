import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../plugin/apple_source.dart';
import 'device.dart';
import 'ikun_key.dart';
import 'models.dart';
import 'secrets.dart';
import 'updater.dart';
import 'wan_ip.dart';

/// 气泡水音乐网络层。
/// 复用汽水车机 SDK 后端能力：今日推荐流、搜索、取流、扫码登录、账号、歌词。
class Api {
  // 域名 / 分享码 / UA 不在源码里以明文出现，统一由 Secrets 解码得到，
  // 避免反编译后直接 strings 出关键配置（见 core/secrets.dart）。
  static String get base => Secrets.base;
  static String get sharecode => Secrets.share;
  static String get ua => Secrets.ua;

  /// 客户端版本（与 android/app/build.gradle.kts 保持一致）
  static const int versionCode = 1132;
  static const String versionName = '1.076';

  /// 汽水·万象 API Key（用户在音源插件里配置，持久化在 prefs）。
  /// 2026-11-28：没导入万象 Key 时，汽水播放一律拦死（不放行官方/CIT 通道）。
  /// 只有导入了有效 Key 才允许播放汽水。
  static String wxKey = '';
  static const String _wxKeyPref = 'bubble_wx_apikey';

  /// 汽水播放被「未导入万象 Key」门禁拦下的标志。播放器据此给出明确提示。
  /// 每次 resolveAudio 入口会先清掉，拦死时置位；播放器取流为 null 时消费。
  static bool wxKeyGateHit = false;
  static bool consumeWxKeyGateHit() {
    final v = wxKeyGateHit;
    wxKeyGateHit = false;
    return v;
  }

  /// 汽水源总开关已关闭的门禁标志。服务端 /lx/gate 探针确认关闭时置位，
  /// 播放器取流为 null 时消费，给出「汽水源额度已达上限」提示。
  /// 与 wxKeyGateHit 独立，避免两种门禁的提示串台。
  static bool qishuiGateClosed = false;
  static bool consumeQishuiGateClosed() {
    final v = qishuiGateClosed;
    qishuiGateClosed = false;
    return v;
  }

  /// 总开关探针：客户端起播前问服务端 /lx/gate?consume=0（只读、不计数）。
  /// CIT / kfz / 本地插件直连都绕过了服务端 /lx/url 闸门，必须在取流前统一过闸。
  /// - 服务端明确 enabled=false（过宽限期）→ 返回 false，拦死汽水取流。
  /// - 网络失败 / 读不懂 → 默认 true 放行，绝不因一次抖动误伤正常播放。
  /// - 短 TTL 缓存：切歌 / 多档探测不必每首都问，2 秒内复用结果。
  static DateTime? _gateCheckedAt;
  static bool _gateOpenCache = true;
  static Future<bool> qishuiGateOpen() async {
    final now = DateTime.now();
    final c = _gateCheckedAt;
    if (c != null && now.difference(c).inMilliseconds < 2000) {
      return _gateOpenCache;
    }
    try {
      // 带上客户端自报的真实公网 IP：服务端白名单识别优先读自报 IP，
      // 隧道里 did 反查取不到时也能命中白名单（关总开关后白名单 IP 仍可播）。
      final ipArg = WanIp.ip.isEmpty ? '' : '&ip=${Uri.encodeComponent(WanIp.ip)}';
      final raw = await _get('/lx/gate?consume=0&q=320k$ipArg');
      if (raw != null) {
        final j = jsonDecode(raw);
        if (j is Map) {
          final open = j['enabled'] != false;
          _gateOpenCache = open;
          _gateCheckedAt = now;
          return open;
        }
      }
    } catch (_) {}
    // 网络抖动 / 读不懂：默认放行，不误伤播放
    return true;
  }

  /// 是否存在「其它能取汽水流的已启用插件」（落雪 lx-cit / MusicFree 等）。
  /// 万象 key 门禁据此判断：没导入万象 key 时，只要还开着其它汽水插件就放行，
  /// 由插件 / CIT / 服务端网关正常取流（用户诉求：关闭万象、开其他汽水插件能播）。
  static Future<bool> Function()? qishuiPluginProvider;

  static Future<bool> _hasQishuiPlugin() async {
    final fn = qishuiPluginProvider;
    if (fn == null) return false;
    try {
      return await fn();
    } catch (_) {
      return false;
    }
  }

  static Future<void> loadWxKey() async {
    try {
      final sp = await SharedPreferences.getInstance();
      wxKey = sp.getString(_wxKeyPref) ?? '';
    } catch (_) {}
  }

  static Future<void> setWxKey(String v) async {
    wxKey = v.trim();
    try {
      final sp = await SharedPreferences.getInstance();
      if (wxKey.isEmpty) {
        await sp.remove(_wxKeyPref);
      } else {
        await sp.setString(_wxKeyPref, wxKey);
      }
    } catch (_) {}
  }

  static final http.Client _client = http.Client();

  /// 服务端把最低可用版本抬高后，网关会回 426：这里抛给上层渲染「版本已停用」
  static void Function()? onDeprecated;

  /// 卡密失效（被解绑 / 到期 / 停用）：上层退回激活页
  static void Function()? onLicenseLost;

  /// 卡密令牌提供者（License 初始化后注入，避免循环依赖）
  static String Function() tokenProvider = () => '';

  static String _url(String path) {
    final sep = path.contains('?') ? '&' : '?';
    final did = Device.id.isEmpty ? '' : '&did=${Device.id}';
    final tok = tokenProvider();
    final lt = tok.isEmpty ? '' : '&lt=${Uri.encodeComponent(tok)}';
    // 带上版本号与产品线：后端可据此停用低于 minVersionCode 的旧版本，
    // 并把「气泡水Pro」与「气泡水」的停用线分开管理。
    final app = path.contains('app=') ? '' : '&app=pro';
    return '$base$path${sep}sharecode=$sharecode&ver=$versionCode$did$lt$app';
  }

  /// 外链封面图统一走服务端代理：客户端直连 http 图床常被明文流量限制 /
  /// 证书 / 防盗链拦截（网易云 p1.music.126.net 尤其明显）。代理接口在
  /// 服务端用 https 拉图并转发，且只放行已知图床域名。
  static String coverUrl(String url) {
    if (url.isEmpty) return url;
    // 已经是自家代理地址就不重复包
    if (url.contains('/api/cover')) return url;
    return '$base/api/cover?sharecode=$sharecode&url=${Uri.encodeComponent(url)}';
  }

  /// 把插件脚本登记到服务端，返回 pid（脚本 sha1 前 16 位）。
  ///
  /// 插件脚本正文里常有 btoa / encodeURIComponent / decodeURIComponent 这类
  /// 编解码特征，公网 WAF 会把它当成 XSS 攻击载荷直接 403（这也是之前
  /// 「导入 JS 生成二维码提示上传失败」的根因），所以统一 base64 再传，
  /// 服务端按 enc=base64 解回原文。脚本几百 KB，超时放宽到 90 秒。
  static Future<String?> registerPlugin(String script) async {
    if (script.trim().length < 32) return null;
    try {
      final b64 = base64Encode(utf8.encode(script));
      final r = await _client
          .post(
            Uri.parse(_url('/api/plugin/register')),
            headers:
                _headers({'Content-Type': 'application/json; charset=utf-8'}),
            body: jsonEncode(
                {'name': 'bubble-plugin', 'script': b64, 'enc': 'base64'}),
          )
          .timeout(const Duration(seconds: 90));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final pid = j is Map ? '${j['pid'] ?? ''}' : '';
      return pid.isEmpty ? null : pid;
    } catch (_) {
      return null;
    }
  }

  /// 相对地址补全为公网绝对地址（音频直链必须带 sharecode）
  static String absolute(String url) {
    if (url.isEmpty) return url;
    if (url.startsWith('http')) {
      // 只给自家网关补分享码；用 host 比对而不是写死域名前缀，
      // 避免明文域名后缀残留在 libapp.so 里被 strings 捞到。
      if (_sameHost(url, base) && !url.contains('sharecode')) {
        final sep = url.contains('?') ? '&' : '?';
        return '$url${sep}sharecode=$sharecode';
      }
      return url;
    }
    final sep = url.contains('?') ? '&' : '?';
    return '$base$url${sep}sharecode=$sharecode';
  }

  static bool _sameHost(String a, String b) {
    try {
      return Uri.parse(a).host == Uri.parse(b).host;
    } catch (_) {
      return false;
    }
  }

  /// 426 分两种：版本被停用（APP_DEPRECATED）/ 卡密无效（NEED_LICENSE）
  static void _on426(String body) {
    final s = body.toLowerCase();
    if (s.contains('need_license')) {
      onLicenseLost?.call();
    } else {
      onDeprecated?.call();
    }
  }

  /// 完整性签名：用混淆盐 + UA + 版本算一个 FNV-1a 指纹。
  /// 官方包每次请求都带 X-BW-Sig；逆向者脱离 App 直接调接口时算不出/懒得算，
  /// 服务端据此把「数据接口」的返回值换成乱码，误导抓包分析。
  /// 注意：这不是鉴权（盐在本地），只是抬高逆向门槛、给逆向者喂假数据。
  static String get _sealSig {
    const salt = 'bubble-seal-2026-bdlsorvvfw';
    final raw = '$salt|$versionCode|$ua';
    int h = 0x811c9dc5;
    for (int i = 0; i < raw.length; i++) {
      h ^= raw.codeUnitAt(i);
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static Map<String, String> _headers([Map<String, String>? extra]) => {
        'User-Agent': ua,
        'X-BW-Sig': _sealSig,
        ...?extra,
      };

  static Future<String?> _get(String path) async {
    try {
      final r = await _client
          .get(Uri.parse(_url(path)), headers: _headers())
          .timeout(const Duration(seconds: 25));
      if (r.statusCode == 200) return utf8.decode(r.bodyBytes);
      if (r.statusCode == 426) _on426(utf8.decode(r.bodyBytes));
      return null;
    } catch (_) {
      return null;
    }
  }

  /// AppleMusic 全局调用次数（服务端轻量接口）：音源页进入即自动拉取，
  /// 显示所有设备累计的真实调用数。返回原始 JSON 字符串，解析由调用方负责。
  static Future<String?> getAppleCalls() async {
    return _get('/api/apple/calls');
  }

  static Future<String?> _post(String path) async {
    try {
      final r = await _client
          .post(Uri.parse(_url(path)), headers: _headers())
          .timeout(const Duration(seconds: 25));
      if (r.statusCode == 200) return utf8.decode(r.bodyBytes);
      if (r.statusCode == 426) _on426(utf8.decode(r.bodyBytes));
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 灰歌下载：汽水没版权取不到流，服务端按「歌名 + 歌手」去
  /// 网易云 / 酷狗 / QQ 找同一首的整首直链（也带回真实来源与档位）。
  /// [prefer] = m4a 时服务端优先选 QQ（整首多为 m4a/AAC），
  /// 灰歌因此能拿到 m4a 而不是被转成 mp3。
  static Future<({
    String url,
    String source,
    String songId,
    String name,
    String artist,
    String quality,
    String lyric,
    String translation,
  })?> fallbackAudio({
    required String name,
    required String artist,
    String quality = 'highest',
    String prefer = 'm4a',
    int timeoutSec = 90,
  }) async {
    if (name.trim().isEmpty) return null;
    try {
      final uri = Uri.parse(_url(
        '/lx/fallback?name=${Uri.encodeComponent(name)}'
        '&artist=${Uri.encodeComponent(artist)}'
        '&quality=$quality'
        '&prefer=$prefer',
      ));
      final r = await _client
          .get(uri, headers: _headers())
          .timeout(Duration(seconds: timeoutSec));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is! Map) return null;
      final u = '${j['url'] ?? ''}';
      if (!u.startsWith('http')) return null;
      return (
        url: u,
        source: '${j['source'] ?? ''}',
        songId: '${j['songId'] ?? ''}',
        name: '${j['name'] ?? name}',
        artist: '${j['artist'] ?? artist}',
        quality: '${j['quality'] ?? ''}',
        lyric: '${j['lyric'] ?? ''}',
        translation: '${j['translation'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }

  /// 星海酷狗兜底：灰歌（汽水无版权/下架，连试听片段都没有）专用。
  /// 全程走我方网关，脚本里不出现任何第三方地址：
  ///   1) /lx/search?source=kg  按「歌名 + 歌手」拿本曲酷狗 FileHash
  ///   2) /lx/url?source=kg&quality=320k& songId=<hash>  网关内部走星海后端
  ///      签出本曲完整版 mp3（via=xinghai-kg-lossless）
  /// 只接受 http(s) 直链里的 mp3/aac —— 绝不返回 flac：ExoPlayer 解不了
  /// 带临时签名的 flac（表现是「有链接但进度不动」）。酷狗失败再退网易。
  /// 搜索偶发空结果重试 3 次、取流偶发 403 重试 4 次，抗抖动。
  static Future<AudioResult?> xinghaiFallback({
    required String name,
    required String artist,
  }) async {
    final title = name.trim();
    if (title.isEmpty) return null;
    final artistName = artist.trim();
    final kw = artistName.isEmpty ? title : '$title $artistName';

    // 从 /lx/url 返回里挑一个可播直链（只 mp3/aac，拒 flac）
    AudioResult? pick(dynamic j) {
      if (j is! Map) return null;
      if ('${j['code']}' != '200') return null;
      final u = '${j['url'] ?? ''}';
      if (!u.startsWith('http')) return null;
      final low = u.toLowerCase().split('?').first;
      if (low.endsWith('.flac') || low.endsWith('.m4a') && low.contains('flac')) {
        return null;
      }
      return AudioResult(absolute(u), 'standard', preview: false);
    }

    // 从 /lx/search 结果里挑最佳匹配，返回酷狗 hash。
    String? pickId(dynamic j) {
      if (j is! Map) return null;
      final data = j['data'];
      if (data is! List) return null;
      String norm(String s) =>
          s.replaceAll(RegExp(r'[\s\-_·.,、]'), '').toLowerCase();
      final want = norm(title);
      String? best;
      var bestScore = -1;
      for (final it in data) {
        if (it is! Map) continue;
        final nm = norm('${it['songName'] ?? it['name'] ?? ''}');
        final id = '${it['songId'] ?? it['hash'] ?? it['fileHash'] ?? ''}';
        if (id.isEmpty) continue;
        var score = nm == want
            ? 100
            : (nm.contains(want) || want.contains(nm) ? 70 : 0);
        if (artistName.isNotEmpty) {
          final sing = '${it['singer'] ?? it['artistName'] ?? ''}';
          final first = artistName.split(RegExp(r'\s+')).first;
          if (first.isNotEmpty && sing.contains(first)) score += 25;
        }
        if (score > bestScore) {
          bestScore = score;
          best = id;
        }
      }
      return bestScore >= 50 ? best : null;
    }

    String? hash;
    for (var attempt = 0; attempt < 3 && hash == null; attempt++) {
      try {
        final r = await _client
            .get(
              Uri.parse(_url(
                '/lx/search?source=kg&keyword=${Uri.encodeComponent(kw)}&limit=6',
              )),
              headers: _headers(),
            )
            .timeout(const Duration(seconds: 9));
        if (r.statusCode == 200) {
          hash = pickId(jsonDecode(utf8.decode(r.bodyBytes)));
        }
      } catch (_) {}
    }

    if (hash != null) {
      for (var t = 0; t < 4; t++) {
        try {
          final r = await _client
              .get(
                Uri.parse(_url(
                  '/lx/url?source=kg&songId=${Uri.encodeComponent(hash!)}'
                  '&quality=320k&name=${Uri.encodeComponent(title)}'
                  '&artist=${Uri.encodeComponent(artistName)}',
                )),
                headers: _headers(),
              )
              .timeout(const Duration(seconds: 9));
          if (r.statusCode == 200) {
            final got = pick(jsonDecode(utf8.decode(r.bodyBytes)));
            if (got != null) return got;
          }
        } catch (_) {}
      }
    }

    // 酷狗整条失败，退网易 320k（同样是 mp3，能播）
    try {
      final r = await _client
          .get(
            Uri.parse(_url(
              '/lx/search?source=wy&keyword=${Uri.encodeComponent(kw)}&limit=5',
            )),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final data = j is Map ? j['data'] : null;
        if (data is List && data.isNotEmpty && data.first is Map) {
          final wid = '${data.first['songId'] ?? ''}';
          if (wid.isNotEmpty) {
            final r2 = await _client
                .get(
                  Uri.parse(_url(
                    '/lx/url?source=wy&songId=${Uri.encodeComponent(wid)}'
                    '&quality=320k&name=${Uri.encodeComponent(title)}'
                    '&artist=${Uri.encodeComponent(artistName)}',
                  )),
                  headers: _headers(),
                )
                .timeout(const Duration(seconds: 9));
            if (r2.statusCode == 200) {
              final got = pick(jsonDecode(utf8.decode(r2.bodyBytes)));
              if (got != null) return got;
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// 下载成品：让服务端把音频转成目标格式并写入封面 / 歌词 / 翻译，
  /// 直接返回二进制（客户端只负责落盘）。
  static Future<({List<int> bytes, String ext})?> encodeDownload({
    required String url,
    required String title,
    required String artist,
    String album = '',
    String cover = '',
    String lyric = '',
    String trans = '',
    String format = 'mp3',
  }) async {
    try {
      final r = await _client
          .post(
            Uri.parse(_url('/dl/encode')),
            headers: _headers({'Content-Type': 'application/json'}),
            body: jsonEncode({
              'url': url,
              'title': title,
              'artist': artist,
              'album': album,
              'cover': cover,
              'lyric': lyric,
              'trans': trans,
              'format': format,
            }),
          )
          .timeout(const Duration(minutes: 3));
      if (r.statusCode != 200) return null;
      final ext = (r.headers['x-audio-ext'] ?? 'mp3').toLowerCase();
      if (r.bodyBytes.length < 1024) return null;
      return (bytes: r.bodyBytes, ext: ext.isEmpty ? 'mp3' : ext);
    } catch (_) {
      return null;
    }
  }

  /// 版本 / 更新检测：返回最新版本、最低可用版本与下载地址
  static Future<UpdateInfo?> appVersion() async {
    final raw = await _get('/api/app/version');
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is Map && j['ok'] == true) {
        return UpdateInfo.fromJson(j.cast<String, dynamic>());
      }
    } catch (_) {}
    return null;
  }

  /// 退出当前车机账号（切换账号用）
  static Future<bool> logout() async {
    final raw = await _post('/qsctl/logout');
    if (raw == null) return false;
    try {
      final j = jsonDecode(raw);
      return j is Map && (j['ok'] != false);
    } catch (_) {
      return true;
    }
  }

  static List<Track> _parseTracks(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final j = jsonDecode(raw);
      final arr = (j is Map ? j['items'] : null) as List?;
      if (arr == null) return const [];
      return arr
          .whereType<Map>()
          .map((e) => Track.fromJson(e.cast<String, dynamic>()))
          .where((t) => t.id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 今日推荐 / 推荐流
  ///
  /// [refresh]=true 时带一个时间戳参数破网关 / CDN 缓存：推荐流播完 30 首
  /// 自动续下一批时必须拿到真正的新一批，不能命中同一份旧结果。
   static Future<List<Track>> feed({int limit = 30, bool refresh = false}) async {
     final bust = refresh ? '&_t=${DateTime.now().millisecondsSinceEpoch}' : '';
     return _parseTracks(await _get('/api/qs/feed?limit=$limit$bust'));
   }

   /// 1.04.5 智能推荐：按汽水手机端 preference（fresh/familiar/default）
   /// 与场景 id（feed/modes 里的 id）拉取真实推荐流。
   /// scene 为空=猜你喜欢；limit 默认 30，播完一批自动刷新下一批由 UI 层负责。
   static Future<List<Track>> feedSmart({
     String preference = 'default',
     String? scene,
     int limit = 30,
     bool refresh = false,
   }) async {
     final p = preference.isEmpty ? 'default' : preference;
     final sceneArg = (scene == null || scene.isEmpty) ? '' : '&scene=${Uri.encodeComponent(scene)}';
     final bust = refresh ? '&_t=${DateTime.now().millisecondsSinceEpoch}' : '';
     final raw = await _get(
       '/api/qs/feed?preference=${Uri.encodeComponent(p)}&limit=$limit$sceneArg$bust',
     );
     return _parseTracks(raw);
   }

   /// 场景模式目录（Chill放松 / 驾车 / 夜晚 …），带官方封面图。
   static Future<List<Map<String, dynamic>>> feedModes() async {
     final raw = await _get('/api/qs/feed/modes');
     if (raw == null) return const [];
     try {
       final j = jsonDecode(raw);
       final data = (j is Map ? (j['data'] ?? j['items']) : null) as List?;
       if (data == null) return const [];
       return data.whereType<Map>().map((m) {
         final mm = Map<String, dynamic>.from(m);
         final cover = _modeCover(mm['coverUrl']);
         return <String, dynamic>{
           'id': '${mm['id'] ?? ''}',
           'name': '${mm['name'] ?? ''}',
           'group': '${mm['group'] ?? ''}',
           'cover': cover,
         };
       }).toList();
     } catch (_) {
       return const [];
     }
   }

   /// 把官方封面对象拼成可显示 URL（coverUrl.urls[0] + uri）。
   static String _modeCover(dynamic c) {
     try {
       if (c is! Map) return '';
       final urls = (c['urls'] as List?) ?? const [];
       final uri = '${c['uri'] ?? ''}';
       if (urls.isEmpty || uri.isEmpty) return '';
       return '${urls.first}$uri';
     } catch (_) {
       return '';
     }
   }

   // ---- 设备隔离的模式歌单缓存（SharedPreferences，key 含 deviceId）----
   static String _modeCacheKey(String modeId) =>
       'bubble_mode_cache_${Device.id}_$modeId';

   /// 读取某模式缓存的歌单 id 列表（设备隔离）。
   static Future<List<String>> modeCachedIds(String modeId) async {
     try {
       final sp = await SharedPreferences.getInstance();
       return sp.getStringList(_modeCacheKey(modeId)) ?? const [];
     } catch (_) {
       return const [];
     }
   }

   /// 保存某模式缓存的歌单 id 列表（设备隔离）。
   static Future<void> modeCacheIds(String modeId, List<String> ids) async {
     try {
       final sp = await SharedPreferences.getInstance();
       await sp.setStringList(_modeCacheKey(modeId), ids);
     } catch (_) {}
   }

  /// 搜索（默认 60 首，满足「搜索上限 50 首以上」）
  static Future<List<Track>> search(String kw, {int limit = 60}) async =>
      _parseTracks(
        await _get('/api/qs/search?kw=${Uri.encodeComponent(kw)}&limit=$limit'),
      );

  /// 多源搜索支持的音源（顺序即 UI 顺序）；all = 酷狗 / QQ / 网易云 聚合
  /// wx = 万象API汽水（需配置key）
  static const List<String> sourceKeys = [
    'all', 'qs', 'wy', 'tx', 'kw', 'kg', 'mg', 'wx', 'apple',
  ];

  /// 搜索页玻璃面板平台选择顺序（对照 CyShineMusic discovery-platforms）：
  /// 汽水音乐 / 网易云音乐 / QQ音乐 / 酷我音乐 / 酷狗音乐 / 咪咕音乐。
  static const List<String> searchPlatformKeys = [
    'qs', 'wy', 'tx', 'kw', 'kg', 'mg',
  ];

  static String sourceLabel(String s) => switch (s) {
    'all' => '聚合搜索',
    'qs' => '汽水音乐',
    'tx' => 'QQ音乐',
    'kw' => '酷我音乐',
    'kg' => '酷狗音乐',
    'wy' => '网易云音乐',
    'mg' => '咪咕音乐',
    'apple' => 'Apple Music',
    'wx' => '汽水·万象',
    _ => '汽水音乐',
  };

  /// 各搜索平台的主题色（与 CyShine 平台菜单彩色图标一致）。
  static int sourceColor(String s) => switch (s) {
    'qs' => 0xFF1EDC8C,   // 汽水音乐 青绿
    'wy' => 0xFFE8464B,   // 网易云 红
    'tx' => 0xFF31C27C,   // QQ音乐 绿
    'kw' => 0xFFFFB300,   // 酷我 橙黄
    'kg' => 0xFF2A7CFF,   // 酷狗 蓝
    'mg' => 0xFFE23C50,   // 咪咕 红
    'wx' => 0xFF6C5CE7,   // 万象 紫
    'apple' => 0xFFAAAAAA,
    _ => 0xFF8B8FE0,
  };

  /// 多源搜索：qs 走汽水网关，其余走 /lx/search（QQ/酷狗/网易云）
  static Future<List<Track>> searchSource(
    String source,
    String kw, {
    int limit = 60,
  }) async {
    if (source == 'all') return searchAll(kw, limit: limit);
    // 导入的 MusicFree 插件若声明了这个音源，先在本机跑它的 search。
    // 这样「点封面/搜索用哪个源」完全由用户导入的插件决定，不经服务端。
    final pluginFn = searchPluginProvider;
    if (pluginFn != null) {
      try {
        final pr = await pluginFn(source, kw);
        if (pr.isNotEmpty) {
          return pr.map(_trackFromPlugin).whereType<Track>().take(limit).toList();
        }
      } catch (_) {}
    }
    if (source == 'qs' || source.isEmpty) return search(kw, limit: limit);
    // Apple Music：搜索框常驻，永远走官方曲库（免 key）。
    // 备用音源开关只管「取流走哪条路」，不拦搜索。
    if (source == 'apple') {
      return AppleSource.instance.search(kw, limit: limit);
    }
    // 汽水·万象（万象API，需配置 key）
    if (source == 'wx') {
      return _searchSodaJs(source, kw, limit);
    }
    final raw = await _get(
      '/lx/search?source=$source'
      '&keyword=${Uri.encodeComponent(kw)}&limit=$limit',
    );
    if (raw == null || raw.isEmpty) return const [];
    try {
      final j = jsonDecode(raw);
      final arr = (j is Map ? j['data'] : null) as List?;
      if (arr == null) return const [];
      final out = <Track>[];
      for (final e in arr.whereType<Map>()) {
        final id = '${e['songId'] ?? ''}';
        if (id.isEmpty) continue;
        final s = '${e['singer'] ?? e['artist'] ?? ''}';
        out.add(
          Track(
            id: id,
            name: '${e['name'] ?? '未知歌曲'}',
            artist: s.isEmpty ? '未知歌手' : s,
            album: '${e['album'] ?? ''}',
            cover: '${e['cover'] ?? e['coverUrl'] ?? ''}',
            duration: ((e['interval'] as num?)?.toInt() ?? 0) * 1000,
            source: '${e['source'] ?? source}',
            preview: '${e['preview'] ?? ''}',
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// MusicFree 插件搜索结果 → Track。
  /// 插件字段不统一：标题 title/name，歌手 artist/singer/artists，封面
  /// artwork/cover/coverUrl；这里统一归一，id 必须是字符串。
  static Track? _trackFromPlugin(Map<String, dynamic> e) {
    final id = '${e['id'] ?? e['songId'] ?? e['songmid'] ?? ''}';
    if (id.isEmpty || id == 'null') return null;
    final name = '${e['title'] ?? e['name'] ?? '未知歌曲'}';
    var artist = '${e['artist'] ?? e['singer'] ?? ''}';
    if (artist.isEmpty && e['artists'] is List) {
      artist = (e['artists'] as List)
          .map((a) => a is Map ? '${a['name'] ?? ''}' : '$a')
          .where((s) => s.isNotEmpty)
          .join('、');
    }
    if (artist.isEmpty) artist = '未知歌手';
    final cover = '${e['artwork'] ?? e['cover'] ?? e['coverUrl'] ?? ''}';
    final durRaw = e['duration'] ?? e['interval'];
    var duration = 0;
    if (durRaw is num) {
      duration = durRaw > 1000 ? durRaw.toInt() : (durRaw * 1000).toInt();
    }
    return Track(
      id: id,
      name: name,
      artist: artist,
      album: '${e['album'] ?? ''}',
      cover: cover,
      duration: duration,
      source: '${e['source'] ?? ''}',
    );
  }

  /// 汽水·万象搜索（需要插件配置里填了 key）。服务端反代后统一成 Track。
  static Future<List<Track>> _searchSodaJs(
    String source,
    String kw,
    int limit,
  ) async {
    final path = source == 'wx' ? '/api/wx/search' : '/api/qj/search';
    final keyArg = source == 'wx' && wxKey.isNotEmpty
        ? '&key=${Uri.encodeComponent(wxKey)}'
        : '';
    final raw = await _get(
      '$path?kw=${Uri.encodeComponent(kw)}&page=1&limit=$limit$keyArg',
    );
    if (raw == null || raw.isEmpty) return const [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const [];
      final d = j['data'];
      final arr = (d is Map ? d['data'] : (d is List ? d : null)) as List?;
      if (arr == null) return const [];
      final out = <Track>[];
      for (final e in arr.whereType<Map>()) {
        final id = '${e['id'] ?? ''}';
        if (id.isEmpty) continue;
        out.add(
          Track(
            id: id,
            name: '${e['title'] ?? e['name'] ?? '未知歌曲'}',
            artist: '${e['artist'] ?? e['singer'] ?? '未知歌手'}',
            album: '${e['album'] ?? ''}',
            cover: '${e['artwork'] ?? e['cover'] ?? ''}',
            duration: ((e['duration'] as num?)?.toInt() ?? 0) * 1000,
            source: source,
          ),
        );
      }
      return out.take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 聚合搜索：QQ / 酷狗 / 网易云 三源同时搜，按「歌名 + 歌手」去重，
  /// 优先展示和关键词完全对得上的结果，解决单源搜出来「歌不对」的问题。
  static String _matchKey(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[\s（）()·\-_]'), '');

  static Future<List<Track>> searchAll(String kw, {int limit = 60}) async {
    final groups = await Future.wait([
      searchSource('tx', kw, limit: limit),
      searchSource('kg', kw, limit: limit),
      searchSource('wy', kw, limit: limit),
    ]);
    final q = _matchKey(kw);
    final seen = <String>{};
    final out = <Track>[];
    for (final g in groups) {
      for (final t in g) {
        final k = '${_matchKey(t.name)}|${_matchKey(t.artist)}';
        if (k.isEmpty || !seen.add(k)) continue;
        out.add(t);
      }
    }
    int score(Track t) {
      final n = _matchKey(t.name);
      final a = _matchKey(t.artist);
      if (n == q) return 0;
      if (n.contains(q) && a.contains(q)) return 1;
      if (n.contains(q)) return 2;
      if (a.contains(q)) return 3;
      return 4;
    }

    out.sort((a, b) {
      final s = score(a).compareTo(score(b));
      if (s != 0) return s;
      return b.duration.compareTo(a.duration);
    });
    return out.take(limit).toList();
  }

  /// 把客户端的音质档位映射成 /lx/url 认的档位名
  static String lxQuality(String q) => switch (q) {
    'standard' => '128k',
    'higher' => '192k',
    'highest' => '320k',
    'lossless' => 'flac',
    'hi_res' => 'hires',
    // QQ 臻品母带：CIT 的 master 档（192kHz/24bit 真母带）
    'master' => 'master',
    // QQ DTS 5.1 无损：CIT/LX 协议 key=dts，按原样透传不折叠。
    'dts' => 'dts',
    'spatial' => 'hires',
    'atmos' => 'hires',
    // Apple：脚本侧通常只有 320k / flac 两档，AAC 256k 折到 320k 请求
    'aac256' => '320k',
    'alac' => 'flac',
    _ => '320k',
  };

  /// 每个音源「真的能拿到」的档位（从低到高）。
  /// 汽水按官方下载页的 5 档展示：标准 / 超高 / 无损 / 录音室 / 超清全景声；
  /// QQ / 网易云只有 128K、320K、无损 3 档；酷狗多一档母带（对应录音室）。
  static const Map<String, List<String>> qualitiesBySource = {
    'qs': ['standard', 'highest', 'lossless', 'hi_res', 'atmos'],
    'sd': ['standard', 'highest', 'lossless', 'hi_res', 'atmos'],
    // QQ / 酷狗 / 网易云按官方全音质展示（档位表见 quality_tiers.dart），
    // 这里列出它们可下发的底层档位，取流时服务端会按能力自动降级。
    // QQ 有「DTS(dts) / 臻品母带(master) / Master 母带(hi_res)」高档位。
    // DTS 为 QQ 专属 5.1 声道无损档（CIT/LX 协议 key=dts）。
    'tx': ['standard', 'highest', 'lossless', 'hi_res', 'master', 'dts'],
    'wy': ['standard', 'highest', 'lossless', 'hi_res', 'atmos'],
    'kg': ['standard', 'highest', 'lossless', 'hi_res', 'atmos'],
    // 咪咕：普通 / 高品(320k) / 无损(flac) 三档，服务端按 PQ/HQ/SQ 传
    'mg': ['standard', 'higher', 'highest', 'lossless'],
    'wx': ['standard', 'higher', 'highest', 'lossless'],
    // Apple 的档位是动态的（见 AppleSource.qualities）：
    // 有导入的 Apple 插件 → 高品 AAC 256k + 无损 ALAC；
    // 只有备用音源 → 仅高品 AAC 256k。这里留个占位，实际走 qualitiesOf 特判。
    'apple': ['aac256'],
  };

  /// 当前曲目所在音源支持的档位（音质面板据此展示，不再一律列汽水 7 档）
  static List<String> qualitiesOf(String source) {
    // Apple：有没有导入 Apple 音源，决定能不能列出「无损 ALAC」。
    // 备用音源只做得到 AAC 256k，所以没插件时只列一档。
    if (source == 'apple') return AppleSource.instance.qualities;
    return qualitiesBySource[source] ?? qualitiesBySource['qs']!;
  }

  /// 汽水官方五档的真实文件大小（字节）。数据来自服务端 /lx/pcsizes，
  /// 与汽水/洛希官方下载页口径一致（不解密、不派生，毫秒级）。
  /// 返回 {档位key: 字节数}，key 为 hires/atmos/flac/320k/128k。
  /// 音质面板据此显示真实体积，不再写死假数字。
  static Future<Map<String, int>> pcSizes(
    String songId, {
    String source = 'qs',
    double duration = 0,
  }) async {
    if (songId.isEmpty) return {};
    // 汽水走官方 /lx/pcsizes；QQ/酷狗/网易云走 /lx/sizes（按 source+dur
    // 返回各档真实体积），这样音质面板显示的大小与该平台官方口径一致。
    final path = (source == 'qs' || source == 'sd')
        ? '/lx/pcsizes?songId=${Uri.encodeComponent(songId)}'
        : '/lx/sizes?source=${Uri.encodeComponent(source)}'
            '&songId=${Uri.encodeComponent(songId)}'
            '&dur=${duration.toStringAsFixed(0)}';
    final raw = await _get(path);
    if (raw == null || raw.isEmpty) return {};
    try {
      final j = jsonDecode(raw);
      if (j is! Map || int.tryParse('${j['code']}') != 200) return {};
      final sizes = j['sizes'];
      if (sizes is! Map) return {};
      return sizes.map((k, v) => MapEntry('$k', int.tryParse('$v') ?? 0));
    } catch (_) {
      return {};
    }
  }

  /// 客户端档位 key → 服务端官方大小 key（/lx/pcsizes.sizes）。
  static const String Function(String) pcSizeKey = _pcSizeKey;
  static String _pcSizeKey(String key) => switch (key) {
    'atmos' => 'atmos',    // 超清全景声 · Spatial
    'hi_res' => 'hires',   // 录音室音质 · Studio（汽水）
    'master' => 'master',  // 臻品母带（QQ 192kHz/24bit）
    'dts' => 'dts',        // QQ DTS 无损档（CIT/LX key=dts）
    'lossless' => 'flac',  // 无损 · Lossless
    'highest' => '320k',   // 超高 · Exhigh
    'standard' => '128k',  // 标准
    _ => '320k',
  };

  /// 音质面板/下载页取值：聚合源（QQ/酷狗/网易云）的「母带」档 hi_res
  /// 对应服务端 /lx/sizes 的 master（如 QQ 母带 134MB / 酷狗 86.5MB），
  /// 而汽水的 hi_res 是「录音室」对应 hires。按来源区分，避免母带档
  /// 错显成 30MB 的高解析。
  static String tierSizeKey(String source, String key) {
    final agg = source != 'qs' && source != 'sd';
    if (agg && key == 'master') return 'master';
    if (agg && key == 'dts') return 'dts';
    if (agg && key == 'hi_res') return 'hires';
    return _pcSizeKey(key);
  }

  /// 下载页真实可下大小 / 无损真实性（来自 /lx/dlsizes）。
  /// sizes 是「去掉 free box 填充后的真实音频字节数」——不再用官方标称
  /// 那个被撑大的假体积。trueLossless=false 表示这首歌上游没有真无损母带，
  /// 所谓无损档实际是高码率 AAC，客户端必须如实标注，绝不假装 30MB 无损。
  static Future<DlSizes> dlSizes(
    String songId, {
    String name = '',
    String artist = '',
    String source = 'qs',
    double duration = 0,
  }) async {
    if (songId.isEmpty) return const DlSizes.empty();
    // QQ/酷狗等聚合源：/lx/sizes 按 source+dur 返回四档真实体积（与官方
    // 口径一致）；汽水仍走 /lx/dlsizes（读实际派生文件，去掉 free box 填充）。
    final path = (source == 'qs' || source == 'sd')
        ? '/lx/dlsizes?songId=${Uri.encodeComponent(songId)}'
            '&name=${Uri.encodeComponent(name)}&artist=${Uri.encodeComponent(artist)}'
        : '/lx/sizes?source=${Uri.encodeComponent(source)}'
            '&songId=${Uri.encodeComponent(songId)}'
            '&dur=${duration.toStringAsFixed(0)}';
    final raw = await _get(path);
    if (raw == null || raw.isEmpty) return const DlSizes.empty();
    try {
      final j = jsonDecode(raw);
      if (j is! Map || int.tryParse('${j['code']}') != 200) {
        return const DlSizes.empty();
      }
      final s = j['sizes'];
      final c = j['codecs'];
      // 服务端 /lx/dlsizes 同时返回：
      //   sizes    = 已落盘档位的真实字节数（未落盘时该档留空）
      //   official = 五档官方标称字节数（atmos/hires/flac/highest/standard）
      // 下载页要像官方截图那样五档都显示 MB：真实值优先，缺的用 official 补。
      // 键归一化到客户端 _pcSizeKey 的口径（highest↔320k、standard↔128k）。
      final of = j['official'];
      final sizes = <String, int>{};
      final codecs = <String, String>{};
      void putSize(String k, dynamic v) {
        final n = int.tryParse('$v') ?? 0;
        if (n <= 0) return;
        sizes[k] = n;
        // 同时写别名，兼容两种键口径的查询。
        if (k == 'highest') sizes.putIfAbsent('320k', () => n);
        if (k == '320k') sizes.putIfAbsent('highest', () => n);
        if (k == 'standard') sizes.putIfAbsent('128k', () => n);
        if (k == '128k') sizes.putIfAbsent('standard', () => n);
        if (k == 'hires') sizes.putIfAbsent('hi_res', () => n);
      }
      if (of is Map) {
        of.forEach((k, v) => putSize('$k', v));
      }
      if (s is Map) {
        s.forEach((k, v) => putSize('$k', v)); // 真实值覆盖 official
      }
      if (c is Map) {
        c.forEach((k, v) => codecs['$k'] = '$v');
      }
      // 聚合源 /lx/sizes 不返回 trueLossless：有 flac 母带档就算真无损，
      // 只有 codecs 接口（汽水）才带明确的无损真实性结论。
      final agg = source != 'qs' && source != 'sd';
      return DlSizes(
        sizes: sizes,
        codecs: codecs,
        source: source,
        trueLossless: agg ? (sizes['flac'] ?? 0) > 0 : j['trueLossless'] == true,
        losslessCodec: agg
            ? ((sizes['flac'] ?? 0) > 0 ? 'flac' : '')
            : '${j['losslessCodec'] ?? ''}',
      );
    } catch (_) {
      return const DlSizes.empty();
    }
  }

  /// 气泡水听歌榜：按登录账号 uid 上传本机听歌快照（换设备同步）。
  static Future<bool> listenUpload(String uid, Map<String, dynamic> payload) async {
    if (uid.isEmpty) return false;
    final r = await _postJson('/api/listen/upload', {'uid': uid, ...payload});
    return r != null && r['ok'] == true;
  }

  /// 气泡水听歌榜：拉取登录账号的云端听歌快照。
  static Future<Map<String, dynamic>?> listenFetch(String uid) async {
    if (uid.isEmpty) return null;
    final raw = await _get('/api/listen/fetch?uid=${Uri.encodeComponent(uid)}');
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  /// 「大家都在听」全服榜单原始数据。
  ///
  /// 服务端把每个账号的听歌快照按 uid 存成 listen_stats_uid.json，并把该文件
  /// 实时软链到 /static/listen_board_data.json（读盘即最新，零重启自动同步）。
  /// 这里拉回原始 map（uid → {total, nick, avatar, songs:{...}}），客户端聚合
  /// 出 top N 榜单，避免每次都让服务端算，也避免传输冗余字段。
  static Future<Map<String, dynamic>?> listenBoard() async {
    final raw = await _get('/static/listen_board_data.json');
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  /// 歌单云同步：按登录账号 uid 上传本机歌单快照（手机 / 车机跨设备同步）。
  static Future<bool> playlistUpload(
      String uid, Map<String, dynamic> payload) async {
    if (uid.isEmpty) return false;
    final r = await _postJson('/api/plist/upload', {'uid': uid, ...payload});
    return r != null && r['ok'] == true;
  }

  /// 歌单云同步：拉取登录账号的云端歌单快照。
  static Future<Map<String, dynamic>?> playlistFetch(String uid) async {
    if (uid.isEmpty) return null;
    final raw = await _get('/api/plist/fetch?uid=${Uri.encodeComponent(uid)}');
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  /// 把全局音质偏好落到某个音源上：
  /// 该源没有这一档时，高档位退到它的最高档，低档位退到最接近的档。
  static String normalizeQuality(String source, String q) {
    // Apple 两档是它独有的：全局偏好在别的源上是 standard/highest/…
    // 这里做双向折算，避免切歌时档位越界。
    if (source == 'apple') {
      final list = qualitiesOf('apple');
      if (q == 'alac' ||
          q == 'lossless' ||
          q == 'hi_res' ||
          q == 'spatial' ||
          q == 'atmos' ||
          q == 'master' ||
          q == 'dts') {
        return list.contains('alac') ? 'alac' : 'aac256';
      }
      // 三档：标准 AAC / 高品 AAC256 / 无损 ALAC。全局 standard 落到标准档。
      if (q == 'standard' || q == '128k' || q == 'higher') {
        return list.contains('standard') ? 'standard' : 'aac256';
      }
      return list.contains('aac256') ? 'aac256' : 'standard';
    }
    if (q == 'aac256') q = 'highest';
    if (q == 'alac') q = 'lossless';
    final list = qualitiesOf(source);
    if (list.contains(q)) return q;
    switch (q) {
      case 'lossless':
      case 'hi_res':
      case 'master':
      case 'dts':
      case 'spatial':
      case 'atmos':
        return list.last;
      case 'higher':
        return list.contains('highest') ? 'highest' : list.last;
      case 'highest':
        return list.contains('highest') ? 'highest' : list.last;
      case 'standard':
        return list.contains('standard') ? 'standard' : list.first;
      default:
        return list.last;
    }
  }

  /// 音源插件（由 App 注入）：返回「已启用插件」的 pid 列表（按优先级）。
  /// 服务端拿这些 pid 直接跑插件取流；为空则退回平台适配链路。
  static Future<List<String>> Function()? pluginPidsProvider;

  /// 客户端本地插件搜索（由 App 注入 PluginManager.searchViaMusicFree）。
  /// 导入的 MusicFree 插件若声明了对应音源，先在本机跑它的 search；
  /// 返回原始结果 map 列表（id/title/artist/artwork…），空表示没有插件可搜。
  static Future<List<Map<String, dynamic>>> Function(
    String source,
    String kw,
  )? searchPluginProvider;

  /// 客户端本地取流（由 App 注入 PluginManager.resolveLocally）。
  ///
  /// 导入的落雪脚本现在**在手机上跑**：只要脚本自己声明了这个音源，就先让
  /// 本机插件取一次直链，成功了完全不经服务端 —— 脚本里的 key / 接口原样
  /// 生效，也不会因为服务端侧的 key 过期就放不出歌。
  static Future<String?> Function({
    required String source,
    required Map<String, dynamic> musicInfo,
    required String quality,
  })? localResolveProvider;

  /// 取当前已启用插件的 pid，拼成 /lx/url 的 pids 参数。
  /// 用户导入的音源插件（如支持会员整首的 CIT 汽水插件）由服务端插件宿主
  /// 直接跑脚本取流，这是会员曲拿到整首、不再 30s 试听的关键。
  /// 没有插件时返回空串，不影响原有服务端链路。
  static Future<String> _pidsArg() async {
    final p = pluginPidsProvider;
    if (p == null) return '';
    try {
      final pids = await p();
      if (pids.isEmpty) return '';
      return '&pids=${Uri.encodeComponent(pids.join(','))}';
    } catch (_) {
      return '';
    }
  }

  /// 取流结果：地址 + 服务端实际给出的档位（后端会把「要无损但只拿到 320K」
  /// 这种情况如实回在 quality 里，播放页据此显示真实音质）。
  static Future<AudioResult?> resolveAudio(
    Track t,
    String quality, {
    /// 下载通道：服务端会为无损档放开真 FLAC（播放通道仍封顶 320k，
    /// 因为 just_audio/ExoPlayer 解不了带临时签名的 flac 直链）。
    bool forDownload = false,
  }) async {
    final src = t.source.isEmpty ? 'qs' : t.source;
    // 2026-11-28 汽水播放门禁（修正误伤）：
    //   放行：① 导入了万象 Key；② 没万象 Key 但开着其它汽水取流插件
    //         （落雪 lx-cit / MusicFree 等），由插件 / CIT / 服务端网关正常取流。
    //   拦死：既没万象 Key、又没任何其它汽水插件——保留「全关插件不能播汽水」。
    // 下载通道(forDownload)不受此限，仍按原样出包。
    final isQishui = src == 'qs' || src == 'sd' || src == 'wx';
    // 汽水源总开关闸门（最外层）：CIT / kfz / 本地插件直连都不走服务端
    // /lx/url 闸门，必须在客户端统一入口问一次 /lx/gate。关闭（过宽限）
    // 后任何汽水取流都拦死，杜绝「关了总开关还能播汽水歌曲」。
    // 探针网络失败默认放行，不误伤正常播放。
    if (isQishui) {
      qishuiGateClosed = false;
      if (!await qishuiGateOpen()) {
        qishuiGateClosed = true;
        return null;
      }
    }
    if (isQishui && !forDownload && wxKey.isEmpty) {
      if (!await _hasQishuiPlugin()) {
        wxKeyGateHit = true;
        return null;
      }
    }
    // Apple Music：曲库搜索走官方接口，播放优先交给本机导入插件取流，
    // 插件没有 Apple 通道才跨源匹配 / 30 秒试听。
    if (src == 'apple') {
      // Apple Music：搜索走苹果官方接口，播放一律交给 AppleSource ——
      // 由本机导入插件（lx-cit / ikun）跨源匹配出**普通可播直链**，或走官方
      // 30 秒试听。绝不在这里走 CIT 的 am 通道：am 返回的是 Apple FairPlay
      // 加密 HLS（#EXT-X-KEY KEYFORMAT=com.apple.streamingkeydelivery），
      // just_audio/ExoPlayer 解不了，表现就是「取到链接却连接中断、播不了
      // 完整版」。1.04.x 一直是插件优先，1.05.0 误加 am 优先导致回归，
      // 这里恢复插件优先（下载通道也一并走 AppleSource 的跨源完整版）。
      return AppleSource.instance.resolve(t, quality);
    }
    // 下载 + 无损档：统一映射到服务端认的 flac 档，确保走真无损链路。
    // 播放时无损档 lxQuality 也是 flac，但服务端按播放通道封顶 320k。
    final dlFlag = forDownload ? '&dl=1' : '';
    // 汽水 / 汽水·万象有自己的官方通道，不走插件（脚本里也没有这两个源）。
    if (src == 'qs' || src == 'sd') {
      return _resolveQishui(t, quality, dlFlag: dlFlag);
    }
    if (src == 'wx') {
      return _resolveSodaJs(src, t, quality);
    }
    // 2026-12-01：彻底移除内置 CIT 网关。QQ / 酷狗 / 网易云不再走 CIT /kfz
    // 开发者接口；CIT 仅作为「用户主动导入 lx-cit 插件」时使用才会产生日志。
    // v1.04.2：播放一律先走「导入的音源插件」取流（米饭插件走我方网关，
    // 只返可播 mp3），这是全平台稳定播放、不掉线的关键。CIT 直连会返回带
    // 临时签名的 flac / atmos，just_audio/ExoPlayer 解不了 → 部分手机
    // 「有链接但进度不动 / 显示正在连接」。因此把插件提到 CIT 之前；插件
    // 拿不到时才回落 CIT / 服务端网关，保证「插件没有也照样能放」。
    // 下载通道(forDownload)要真无损，保持 CIT 优先，不受影响。
    final preferLocal = !forDownload && src != 'apple';
    if (preferLocal) {
      final local = await _tryLocalPlugin(
        t,
        src,
        quality,
        forDownload: false,
        budget: const Duration(seconds: 8),
      );
      if (local != null) return local;
    }
    // 其余源 / 下载通道才在这里试本地插件（下载给更长预算走母带接口）。
    if (!preferLocal) {
      final local = await _tryLocalPlugin(
        t,
        src,
        quality,
        forDownload: forDownload,
        budget: Duration(seconds: forDownload ? 25 : 8),
      );
      if (local != null) return local;
    }
    // 先把全局档位落到这个源真正支持的档位上（例如汽水选了全景声，
    // 放 QQ 的歌就按 QQ 的无损档去要，而不是拿一个 QQ 不认的档位)。
    final q = normalizeQuality(src, quality);
    final pidsArg = await _pidsArg();
    final raw = await _get(
      '/lx/url?source=$src'
      '&songId=${Uri.encodeComponent(t.id)}'
      '&quality=${lxQuality(q)}'
      '&name=${Uri.encodeComponent(t.name)}'
      '&artist=${Uri.encodeComponent(t.artist)}'
      '&best=1$dlFlag$pidsArg',
    );
    if (raw != null) {
      try {
        final j = jsonDecode(raw);
        if (j is Map) {
          final u = '${j['url'] ?? ''}';
          if (u.isNotEmpty) {
            return AudioResult(
              u.startsWith('http') ? u : absolute(u),
              _qualityFromServer('${j['quality'] ?? ''}', q),
            );
          }
        }
      } catch (_) {}
    }
    // 2026-12-01：音源路由改为全走我方网关，移除内置 CIT 兜底。
    // 汽水 / 酷狗 / QQ / 网易云统一由服务端 /lx/url 我方网关取流；
    // CIT 只作为「用户主动导入 lx-cit 插件」时使用，才会产生 CIT 调用日志。
    // 站内取流失败不再无条件回落 CIT，避免不用 CIT 也留下 CIT 调用记录。
    return null;
  }

  /// 让本机导入的音源插件取一次流；没有插件声明这个 source 就返回 null。
  ///
  /// [budget] 是整个调用（含首次沙箱启动）的硬上限：插件接口慢 / 挂了不能
  /// 让用户干等，超时就回落服务端链路。首次取流要先把脚本装进 QuickJS，
  /// 3.5 秒往往不够（会被判成「插件取不到」），所以这里默认给 8 秒，
  /// 下载通道由调用方放宽到 25 秒（母带要连打几支接口）。
  static Future<AudioResult?> _tryLocalPlugin(
    Track t,
    String src,
    String quality, {
    bool forDownload = false,
    Duration budget = const Duration(seconds: 8),
  }) async {
    final fn = localResolveProvider;
    if (fn == null) return null;
    try {
      var q = normalizeQuality(src, quality);
      // 播放通道封顶无损：母带文件 150~250MB，实时流式播放容易卡顿，
      // 与服务端「播放封顶 320k、下载才放开母带」的策略保持一致。
      if (!forDownload && (q == 'master' || q == 'hi_res')) {
        q = 'lossless';
      }
      final url = await fn(
        source: src,
        musicInfo: <String, dynamic>{
          'hash': _pureId(t.id),
          'id': _pureId(t.id),
          'songmid': _pureId(t.id),
          'name': t.name,
          'singer': t.artist,
          'artist': t.artist,
          'album': t.album,
          'duration': t.duration > 1000 ? t.duration ~/ 1000 : t.duration,
          'source': src,
        },
        quality: q,
      ).timeout(budget);
      if (url == null || url.isEmpty) return null;
      if (url.startsWith('http')) {
        // 下载通道：插件给的直链可能已失效（例如上游没有该档位、CDN 404）。
        // 先做一个 1 字节 Range 探测，避免把坏链交给下载器后一路报错；
        // 坏链直接返回 null，交给服务端链路按能力降级。
        if (forDownload && !await _urlAlive(url)) return null;
        // 如实回传实际请求的档位：插件降过档也不会虚标成母带。
        return AudioResult(url, q, preview: false);
      }
    } catch (_) {}
    return null;
  }

  /// 直链可用性探测：Range 取 1 字节，200/206 视为可播可下。
  static Future<bool> _urlAlive(String u) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse(u));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      final resp = await req.close().timeout(const Duration(seconds: 6));
      await resp.drain<void>();
      return resp.statusCode == 200 || resp.statusCode == 206;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 探活 + 读直链声明的总字节数（Range 取 1 字节，读 Content-Range 的 total）。
  /// 一次请求同时完成「坏链判断」和「试听片段判断」，不额外拖慢起播。
  static Future<({bool alive, int total})> _probeAudio(String u) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse(u));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      req.headers.set(HttpHeaders.userAgentHeader, ua);
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final cr = resp.headers.value('content-range') ?? '';
      final cl = resp.headers.value(HttpHeaders.contentLengthHeader) ?? '0';
      final alive = resp.statusCode == 200 || resp.statusCode == 206;
      await resp.drain<void>();
      int total = 0;
      if (cr.contains('/')) {
        final tail = cr.split('/').last.trim();
        if (tail != '*') total = int.tryParse(tail) ?? 0;
      }
      if (total <= 0) total = int.tryParse(cl) ?? 0;
      return (alive: alive, total: total);
    } catch (_) {
      return (alive: false, total: 0);
    } finally {
      client.close(force: true);
    }
  }

  /// 判断一条直链是不是「试听片段」（会员曲 CIT / 落雪插件常只回 30/60 秒）。
  /// 服务端 /lx/url 的插件分支没做试听检测，60 秒片段体积越过了它 900KB 的
  /// 阈值被当完整版下发，结果客户端只播 1 分钟就停。这里在客户端用字节数
  /// 反推「最大可能时长」和曲目元数据时长对比，识破后换整首。
  ///
  /// 关键点：用最低码率(128k≈16KB/s)估算时长上限，这样码率虚标也不会误伤
  /// 完整歌曲——完整曲目的字节数必然 >= 它按 128k 的时长，估算值不会偏短。
  /// total<=0（探测失败）一律返回 false，不误伤正常歌曲。
  static bool _isPreviewBytes(int total, String grade, Track t) {
    if (total <= 0) return false;
    // 绝对兜底：任何码率下 <1.05MB 都撑不过 65 秒（128k），铁定是片段。
    // 覆盖「曲目元数据本身也是试听时长」导致相对判断失效的情况。
    if (total < 1050000) return true;
    // 相对判断：按最低码率算出的最大可能时长，仍明显短于曲目声称时长 → 片段。
    final trackSec = t.duration / 1000.0;
    if (trackSec > 10) {
      final maxSec = total / 16000.0;
      if (maxSec < trackSec * 0.85) return true;
    }
    return false;
  }

  /// 完整版兜底：灰歌（汽水黑了/无版权，连试听都没有）与试听片段换整首都走这里。
  /// 已取消汽水音乐歌单的星海酷狗兜底：不再用 /lx/search?source=kg 签完整版；
  /// 仅保留服务端 /lx/fallback（多源保底）一条链路。
  static Future<AudioResult?> _fullVersionFallback(
    Track t,
    String quality,
  ) async {
    // 已取消星海酷狗音频兜底（xinghaiFallback 不再在此调用）。
    // 服务端 /lx/fallback（多源保底，慢）
    if (t.name.trim().isNotEmpty) {
      try {
        final fb = await fallbackAudio(
          name: t.name,
          artist: t.artist,
          quality: 'highest',
          prefer: 'm4a',
          timeoutSec: 15,
        );
        if (fb != null && fb.url.startsWith('http')) {
          return AudioResult(fb.url, 'standard', preview: false);
        }
      } catch (_) {}
    }
    // 2026-12-01：移除内置 CIT 兜底，汽水回退一律走我方网关链路。
    // CIT 仅保留给用户主动导入的 lx-cit 插件路径（见 _tryLocalPlugin）。
    return null;
  }

  /// 曲目 id 常带平台前缀（tx-xxx / cloud-…），脚本要的是纯 id。
  static String _pureId(String id) => id.replaceFirst(
    RegExp(r'^(tx|wy|kg|kw|mg|sd\d*|qq|qishui|cloud)[-_:]', caseSensitive: false),
    '',
  );

  /// 服务端回的档位名（320k / 128k / flac / hires）转回客户端的档位 key
  static String _qualityFromServer(String raw, String fallback) {
    final s = raw.toLowerCase();
    if (s.isEmpty) return fallback;
    if (s.contains('dts')) return 'dts';
    if (s.contains('master')) return 'master';
    if (s.contains('hires') || s.contains('hi_res')) return 'hi_res';
    if (s.contains('flac') || s.contains('lossless') || s.contains('alac')) {
      return 'lossless';
    }
    if (s.contains('192')) return 'higher';
    if (s.contains('320')) return 'highest';
    if (s.contains('128') || s.contains('64')) return 'standard';
    return fallback;
  }

  /// 汽水档位 → 车机网关（3002）认识的名字。
  ///
  /// 3002 只认 standard / high / highest / lossless / hires / flac。
  /// 历史版本把 hi_res、higher、atmos 原样丢过去，上游直接回
  /// 「Invalid Qishui audio quality」，表现就是「切到录音室音质就播放失败」。
  static String qsGatewayQuality(String q) => switch (q) {
    'higher' => 'high',
    'highest' => 'highest',
    'lossless' => 'lossless',
    'hi_res' => 'hires',
    'spatial' => 'hires',
    'atmos' => 'hires',
    _ => 'standard',
  };

  /// 汽水取流（全音质，含录音室）：
  ///   ① 车机网关 /api/qs/audio —— 标准/高品直链最快，无损/录音室走解密；
  ///   ② 只拿到试听片段（会员曲 / 账号掉会员）或网关失败 → 服务端 /lx/url，
  ///      服务端带 m4a 解密 + CIT 聚合源整首兜底；
  ///   ③ 仍失败就按档位逐级降，保证「切到录音室至少能出声」，不再弹
  ///      「当前音源播放失败」。
  static Future<AudioResult?> _resolveQishui(
    Track t,
    String quality, {
    String dlFlag = '',
  }) async {
    final gq = qsGatewayQuality(quality);
    AudioResult? preview;
    // 下载无损档：直接把 flac 排到最前，避免先命中标准/高品质档就返回。
    final first = dlFlag.isNotEmpty && (quality == 'lossless' ||
            quality == 'hi_res' || quality == 'spatial' || quality == 'atmos')
        ? 'flac'
        : gq;
    // ① 服务端 /lx/url 优先：带上用户导入的音源插件 pid，服务端插件宿主
    //    直接跑脚本取整首（会员曲也能拿完整版，不再 30s 试听）；没有插件
    //    时退回 CIT / 平台链路。之前先走车机网关 /api/qs/audio，VIP 曲只回
    //    30 秒试听（preview=true），播放器播片段就没声/自愈重试。
    final pidsArg = await _pidsArg();
    // 1.04.6 修复「无损/超高音质部分设备放不了、标准正常」：
    // 服务端虽已把播放档封顶 320k，但个别档会返回带临时签名的链，签名过期
    // 或机型解不了时，ExoPlayer 拿到坏链就卡「正在连接」。以前播放通道不探测
    // 坏链（只有下载通道探测），坏链直接交付 → 部分手机失败。
    // 现在播放通道：先试目标档，探测不活就**直接降 standard**（不逐档试，避免
    // 多次探测拖慢起播）；standard 是 128k mp3，全平台可播。下载通道保持原样，
    // 仍逐档尝试求真无损文件。
    // 2026-11-26（1.04.9）：用户要求「播放汽水走 CIT 源 + 支持无损/超高」。
    // 内置新 CIT 网关实测 qs 的 flac/hires/atmos 都是普通抖音 CDN m4a 完整直链，
    // 可直接播。因此当用户选了无损 / 录音室(超高) / 全景声档时，优先直连 CIT
    // 新源取整首真无损；拿到即返回，拿不到再回落服务端 /lx/url → 车机 → 火山链路，
    // 2026-12-01：移除高音质档前置 CIT 取整首的内置兜底。
    // 汽水（含无损/超高/全景声）一律走我方汽水网关 /lx/url，不再内置调 CIT；
    // CIT 仅由用户主动导入的 lx-cit 插件使用，才会产生 CIT 调用日志。
    final grades = dlFlag.isNotEmpty
        ? <String>[first, 'hires', 'flac', 'highest', 'standard']
        : <String>[first, 'standard'];
    for (final g in grades) {
      final raw = await _get(
        '/lx/url?source=qs'
        '&songId=${Uri.encodeComponent(t.id)}'
        '&quality=$g'
        '&name=${Uri.encodeComponent(t.name)}'
        '&artist=${Uri.encodeComponent(t.artist)}$dlFlag$pidsArg',
      );
      if (raw != null) {
        try {
          final j = jsonDecode(raw);
          if (j is Map && int.tryParse('${j['code']}') == 200) {
            final u = '${j['url'] ?? ''}';
            if (u.startsWith('http')) {
              final finalUrl = absolute(u);
              // 1.04.7 核心修复「导入 CIT 源播汽水只播 1 分钟」：
              // 服务端插件分支把 CIT 给的 60 秒试听片段当完整版直发，客户端
              // 这里探活 + 探体积双重判断，识破试听后自动换整首（按歌名跨源 /
              // CIT 聚合网关）。下载通道(dl=1)不受影响，仍走官方真无损链路。
              if (dlFlag.isEmpty) {
                final probe = await _probeAudio(finalUrl);
                if (!probe.alive) continue;
                if (_isPreviewBytes(
                  probe.total,
                  '${j['quality'] ?? g}',
                  t,
                )) {
                  // 识破 60 秒试听：记下来，继续试其它档 / 车机 / 火山整首链路。
                  preview ??= AudioResult(
                    finalUrl,
                    _qualityFromServer('${j['quality'] ?? g}', quality),
                    preview: true,
                  );
                  continue;
                }
              }
              return AudioResult(
                finalUrl,
                _qualityFromServer('${j['quality'] ?? g}', quality),
              );
            }
          }
        } catch (_) {}
      }
      if (g == 'standard') break;
    }
    // ② 整首链路都没给链，再试车机网关 /api/qs/audio（可能只给试听片段）。
    try {
      final raw = await _get(
        '/api/qs/audio?id=${Uri.encodeComponent(t.id)}'
        '&quality=$gq',
      );
      if (raw != null) {
        final j = jsonDecode(raw);
        if (j is Map && j['ok'] == true) {
          final u = '${j['url'] ?? ''}';
          if (u.isNotEmpty) {
            final r = AudioResult(
              absolute(u),
              _qualityFromServer('${j['quality'] ?? gq}', quality),
              preview: j['preview'] == true,
            );
            if (!r.preview) return r;
            preview = r;
          }
        }
      }
    } catch (_) {}
    // ③ 汽水网关只给试听（非会员账号的 VIP 曲）时，用火山车机源补一条
    //    整首直链——它免会员、可放完整版，宁可码率低一点也别播到一半停住。
    // 1.04.8 修复「无损/超高播放失败、标准正常」：
    //   原先无损/超高兜底传 quality=super，但 super 既不在服务端汽水档位
    //   白名单(qs_gate.json tiers=atmos/hires/flac/320k/128k)，也不在火山
    //   网关支持的档位(lossless/hires/flac/highest/higher/high/standard)，
    //   服务端 /api/qj/url 前置闸门 _qs_gate("super") 直接回 403「该音质档位
    //   已关闭」，兜底彻底失败 → 无损/超高播不了；标准档走 standard 正常。
    //   这里改成服务端与火山都认的 hires（无损/超高）/ high（高品质），
    //   兜底链路就能出链，播放不再失败。
    final g2 = switch (gq) {
      'hires' || 'lossless' || 'atmos' || 'highest' => 'hires',
      'high' => 'high',
      _ => 'standard',
    };
    final raw2 = await _get(
      '/api/qj/url?id=${Uri.encodeComponent(t.id)}'
      '&quality=$g2'
      '&title=${Uri.encodeComponent(t.name)}'
      '&artist=${Uri.encodeComponent(t.artist)}',
    );
    if (raw2 != null) {
      try {
        final j = jsonDecode(raw2);
        final d = j is Map ? (j['data'] ?? j) : null;
        final u = '${(d is Map ? d['url'] : '') ?? ''}';
        if (u.startsWith('http')) {
          // 火山源是 mp3 直链，如实按「标准」显示，不虚标成无损。
          return AudioResult(absolute(u), 'standard');
        }
      } catch (_) {}
    }
    // ④ 灰歌兜底：走到这里说明站内壁虎/火山源都没给整首。
    //    1.04.7 只在 preview != null（有试听片段）时跨源换整首；但汽水
    //    「黑了的歌 / 无版权」连试听都没有（preview == null），会直接 return
    //    null → 播放失败。1.06.3 放宽为：只要非下载通道、汽水歌名非空，
    //    就算没试听片段也按歌名走星海酷狗兜底签完整版 mp3。
    //    下载通道不进这里（它有自己独立的无条件跨源逻辑），不受影响。
    if (dlFlag.isEmpty) {
      final full = await _fullVersionFallback(t, quality);
      if (full != null) return full;
    }
    // 兜底：只剩试听片段也比彻底失败好（完成事件会自动续下一首）
    return preview;
  }

  /// 汽水·万象取流。档位映射：standard=128k、highest=320k、lossless=flac。
  static Future<AudioResult?> _resolveSodaJs(
    String src,
    Track t,
    String q,
  ) async {
    final path = '/api/wx/url';
    final keyArg = wxKey.isNotEmpty ? '&key=${Uri.encodeComponent(wxKey)}' : '';
    final grade = switch (q) {
      'lossless' || 'hi_res' => 'flac',
      'highest' => '320k',
      'higher' => '192k',
      _ => '128k',
    };
    for (final g in <String>[grade, '320k', '128k']) {
      final raw = await _get(
        '$path?id=${Uri.encodeComponent(t.id)}&quality=$g'
        '&title=${Uri.encodeComponent(t.name)}'
        '&artist=${Uri.encodeComponent(t.artist)}$keyArg',
      );
      if (raw == null || raw.isEmpty) continue;
      try {
        final j = jsonDecode(raw);
        final d = j is Map ? (j['data'] ?? j) : null;
        final u = '${(d is Map ? d['url'] : '') ?? ''}';
        if (u.startsWith('http')) {
          return AudioResult(u, _qualityFromServer(g, q));
        }
      } catch (_) {}
    }
    return null;
  }

  /// 2026-12-01：内置 CIT 源已彻底移除（_kfzResolve / _citResolve 空壳函数一并删除）。
  /// 汽水 / 酷狗 / QQ / 网易云统一由服务端 /lx/url 我方网关取流。
  /// Apple Music 的两条 CIT 路径在 apple_source / apple_client_decrypt，未受影响。

  /// 只要地址的旧入口（下载 / 其它地方用）。
  /// forDownload=true 时服务端会为无损档放开真 FLAC。
  static Future<String?> audioUrlOf(
    Track t,
    String quality, {
    bool forDownload = false,
  }) async =>
      (await resolveAudio(t, quality, forDownload: forDownload))?.url;

  /// 取播放地址（全音质）
  static Future<String?> audioUrl(String id, String quality) async {
    final raw = await _get(
      '/api/qs/audio?id=${Uri.encodeComponent(id)}&quality=$quality',
    );
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is Map && j['ok'] == true) {
        final u = '${j['url'] ?? ''}';
        return u.isEmpty ? null : absolute(u);
      }
    } catch (_) {}
    return null;
  }

  /// 歌词（后端未开放时返回空串）
  /// 按音源取歌词：汽水·气泡水 / 万象走各自的服务端接口，其余走汽水网关。
  /// 车机模式横排歌词、播放页歌词面板都用它，避免跨源取到别人的词。
  static Future<String> lyricFor(Track t) async {
    final src = t.source.isEmpty ? 'qs' : t.source;
    if (src == 'wx') {
      final path = '/api/wx/lyric';
      final keyArg = wxKey.isNotEmpty
          ? '&key=${Uri.encodeComponent(wxKey)}'
          : '';
      final raw = await _get('$path?id=${Uri.encodeComponent(t.id)}$keyArg');
      if (raw == null || raw.isEmpty) return '';
      try {
        final j = jsonDecode(raw);
        final d = j is Map ? (j['data'] ?? j) : null;
        if (d is String) return d;
        if (d is Map) {
          for (final k in const ['rawLrc', 'lrc', 'lyric', 'lyrics', 'text']) {
            final v = d[k];
            if (v is String && v.trim().isNotEmpty) return v;
          }
        }
      } catch (_) {}
      return '';
    }
    // 【2026-11-27】Apple Music：歌词走 ikun（与搜索同源）
    if (src == 'apple') {
      final ik = await _ikunLyricText(t.id);
      if (ik.isNotEmpty) return ik;
    }
    return lyric(t.id);
  }

  /// ikun（c.wwwweb.top）Apple Music 歌词文本（LRC）。给 lyricFor 用。
  static Future<String> _ikunLyricText(String id) async {
    try {
      final pureId = id.replaceFirst(
        RegExp(r'^(apple|am)[-_:]', caseSensitive: false), '',
      );
      final resp = await _client
          .post(
            Uri.parse('${Secrets.ikunBase}/music/lyric'),
            headers: {
              'Content-Type': 'application/json',
              'X-Api-Key': IkunKeyStore.current,
              'User-Agent': 'lx-music-request/1.5.4',
            },
            body: jsonEncode(<String, dynamic>{
              'source': 'am',
              'musicId': pureId,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return '';
      final j = jsonDecode(resp.body);
      if (j is! Map || int.tryParse('${j['code']}') != 200) return '';
      final d = j['data'];
      if (d is Map) return '${d['lyric'] ?? d['chase'] ?? ''}';
    } catch (_) {}
    return '';
  }

  /// 逐字歌词 + 中文翻译（QQ / 酷狗 / 网易云 / 汽水 统一入口）。
  ///
  /// 三家给的格式不一样（QRC / KRC / YRC），服务端已经切成
  /// `{content, translation}` 两段文本，客户端只用 Lyrics.parseRich。
  static Future<RichLyric> lyricRich(Track t) async {
    final src = t.source.isEmpty ? 'qs' : t.source;
    if (src == 'tx' || src == 'kg' || src == 'wy') {
      final q = <String>[
        'source=$src',
        'id=${Uri.encodeComponent(t.id)}',
        if (t.name.isNotEmpty) 'name=${Uri.encodeComponent(t.name)}',
        if (t.artist.isNotEmpty) 'artist=${Uri.encodeComponent(t.artist)}',
      ].join('&');
      final raw = await _get('/lx/lyric?$q');
      if (raw != null && raw.isNotEmpty) {
        try {
          final j = jsonDecode(raw);
          final d = (j is Map ? (j['data'] ?? j) : null);
          if (d is Map) {
            final c = '${d['content'] ?? ''}';
            if (c.trim().isNotEmpty) {
              return RichLyric(
                content: c,
                translation: '${d['translation'] ?? ''}',
              );
            }
          }
        } catch (_) {}
      }
    }
    // 【2026-11-27】Apple Music：歌词走 ikun（c.wwwweb.top /music/lyric），
    // 与搜索同源。ikun 返回 {lyric, trans, chase...}，lyric 是 LRC 文本。
    if (src == 'apple') {
      try {
        final pureId = t.id.replaceFirst(
          RegExp(r'^(apple|am)[-_:]', caseSensitive: false), '',
        );
        final resp = await _client
            .post(
              Uri.parse('${Secrets.ikunBase}/music/lyric'),
              headers: {
                'Content-Type': 'application/json',
                'X-Api-Key': Secrets.ikunKey,
                'User-Agent': 'lx-music-request/1.5.4',
              },
              body: jsonEncode(<String, dynamic>{
                'source': 'am',
                'musicId': pureId,
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode == 200) {
          final j = jsonDecode(resp.body);
          if (j is Map && int.tryParse('${j['code']}') == 200) {
            final d = j['data'];
            if (d is Map) {
              final c = '${d['lyric'] ?? d['chase'] ?? ''}';
              if (c.trim().isNotEmpty) {
                return RichLyric(
                  content: c,
                  translation: '${d['trans'] ?? ''}',
                );
              }
            }
          }
        }
      } catch (_) {}
      return RichLyric(content: await lyricFor(t));
    }
    // 汽水 / 万象 / 其它：沿用原来的链路
    if (src == 'qs' || src == 'qj') {
      final rich = await recLyric(t.id);
      if (rich.content.trim().isNotEmpty) return rich;
      // 【1.06.8.1】汽水识别不到（id 无效、recLyric 空）时，按「歌名+歌手」
      // 走星海酷狗兜底取词，与音频兜底 xinghaiFallback 同一匹配口径。
      final kg = await kgLyricFallback(t.name, t.artist);
      if (kg != null && kg.content.trim().isNotEmpty) return kg;
    }
    return RichLyric(content: await lyricFor(t));
  }

  /// 星海酷狗歌词兜底：按「歌名 + 歌手」拿酷狗 FileHash，再走我方网关
  /// /lx/lyric?source=kg 取逐字歌词（KRC content/translation）。
  /// 供汽水识别不到的歌曲兜底，全程走我方网关。
  static Future<RichLyric?> kgLyricFallback(String name, String artist) async {
    final title = name.trim();
    if (title.isEmpty) return null;
    final artistName = artist.trim();
    final kw = artistName.isEmpty ? title : '$title $artistName';

    String norm(String s) =>
        s.replaceAll(RegExp(r'[\s\-_·.,、]'), '').toLowerCase();
    final want = norm(title);
    String? hash;
    try {
      final r = await _client
          .get(
            Uri.parse(_url(
              '/lx/search?source=kg&keyword=${Uri.encodeComponent(kw)}&limit=6',
            )),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 9));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        final data = (j is Map ? j['data'] : null);
        if (data is List) {
          var bestScore = -1;
          for (final it in data) {
            if (it is! Map) continue;
            final nm = norm('${it['songName'] ?? it['name'] ?? ''}');
            final id = '${it['songId'] ?? it['hash'] ?? it['fileHash'] ?? ''}';
            if (id.isEmpty) continue;
            var score = nm == want
                ? 100
                : (nm.contains(want) || want.contains(nm) ? 70 : 0);
            if (artistName.isNotEmpty) {
              final sing = '${it['singer'] ?? it['artistName'] ?? ''}';
              final first = artistName.split(RegExp(r'\s+')).first;
              if (first.isNotEmpty && sing.contains(first)) score += 25;
            }
            if (score > bestScore) {
              bestScore = score;
              hash = id;
            }
          }
          if (bestScore < 50) hash = null;
        }
      }
    } catch (_) {}
    final kgHash = hash;
    if (kgHash == null || kgHash.isEmpty) return null;

    try {
      final q = <String>[
        'source=kg',
        'id=${Uri.encodeComponent(kgHash)}',
        'name=${Uri.encodeComponent(title)}',
        if (artistName.isNotEmpty) 'artist=${Uri.encodeComponent(artistName)}',
      ].join('&');
      final raw = await _get('/lx/lyric?$q');
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        final d = (j is Map ? (j['data'] ?? j) : null);
        if (d is Map) {
          final c = '${d['content'] ?? ''}';
          if (c.trim().isNotEmpty) {
            return RichLyric(
              content: c,
              translation: '${d['translation'] ?? ''}',
            );
          }
        }
      }
    } catch (_) {}
    return null;
  }

  // ------------------------------------------------------------ 推荐模式目录
  // 走 /api/rec/*（服务端反代汽水 PC 目录接口）：发现页、排行榜、歌单、
  // 逐字歌词 + 中文翻译。只读、免登录。

  /// 发现页：汽水排行榜 + 精选歌单
  static Future<({List<RecBoard> boards, List<RecPlaylist> playlists})>
  recDiscover() async {
    final raw = await _get('/api/rec/discover');
    if (raw == null || raw.isEmpty)
      return (boards: <RecBoard>[], playlists: <RecPlaylist>[]);
    try {
      final j = jsonDecode(raw);
      final d = (j is Map ? (j['data'] ?? j) : null);
      if (d is! Map) return (boards: <RecBoard>[], playlists: <RecPlaylist>[]);
      final boards = ((d['boards'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => RecBoard.fromJson(e.cast<String, dynamic>()))
          .where((b) => b.id.isNotEmpty)
          .toList();
      final playlists = ((d['playlists'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => RecPlaylist.fromJson(e.cast<String, dynamic>()))
          .where((p) => p.id.isNotEmpty)
          .toList();
      return (boards: boards, playlists: playlists);
    } catch (_) {
      return (boards: <RecBoard>[], playlists: <RecPlaylist>[]);
    }
  }

  /// 外部歌单搜索：酷狗 / QQ / 网易云 / 汽水（服务端 /lx/playlist/search）
  static Future<List<RecPlaylist>> searchPlaylists(
    String source,
    String kw, {
    int limit = 20,
  }) async {
    if (kw.trim().isEmpty) return const [];
    final raw = await _get(
      '/lx/playlist/search?source=$source'
      '&keyword=${Uri.encodeComponent(kw)}&limit=$limit',
    );
    if (raw == null || raw.isEmpty) return const [];
    try {
      final j = jsonDecode(raw);
      final arr = (j is Map ? j['data'] : null) as List?;
      if (arr == null) return const [];
      return arr
          .whereType<Map>()
          .map((e) => RecPlaylist.fromJson(e.cast<String, dynamic>()))
          .where((p) => p.id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 外部歌单曲目（服务端统一成 Track，字段与音源搜索一致）
  static Future<RecDetail?> externalPlaylist(
    String source,
    String id, {
    int count = 1000,
  }) async {
    final raw = await _get(
      '/lx/playlist/tracks?source=$source'
      '&id=${Uri.encodeComponent(id)}&limit=$count',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      final arr = (j['data'] as List?) ?? const [];
      // 服务端 /lx/playlist/tracks 返回的是 songId / singer / interval，
      // 不是 Track.fromJson 认的 id / artist / duration。早期这里误用
      // fromJson 解析，导致所有曲目 id 为空被过滤 → 搜索出来的歌单点进去
      //「加载失败」。这里显式映射两套字段名，并与 cloudPlaylistTracks 一致。
      final tracks = arr
          .whereType<Map>()
          .map((e) {
            final m = e.cast<String, dynamic>();
            return Track(
              id: '${m['songId'] ?? m['id'] ?? ''}',
              name: '${m['name'] ?? ''}',
              artist: '${m['singer'] ?? m['artist'] ?? '未知歌手'}',
              album: '${m['album'] ?? ''}',
              cover: coverUrl('${m['cover'] ?? ''}'),
              // 服务端的 interval 是「秒」（网易云 dt/1000、QQ interval、酷狗
              // timelen/1000 都换算成了秒），而 Track.duration 全项目按毫秒用，
              // 之前直接塞进去会让 251 秒显示成 0:00，这里统一 ×1000。
              duration: ((m['interval'] as num?)?.toInt() ?? 0) * 1000,
              source: '${m['source'] ?? source}',
            );
          })
          .where((t) => t.id.isNotEmpty)
          .toList();
      if (tracks.isEmpty) return null;
      return RecDetail(
        id: id,
        name: '${j['name'] ?? ''}',
        cover: coverUrl('${j['cover'] ?? ''}'),
        count: tracks.length,
        tracks: tracks,
      );
    } catch (_) {
      return null;
    }
  }

  /// 榜单详情
  static Future<RecDetail?> recChart(String id) async =>
      _recDetail(await _get('/api/rec/chart?id=${Uri.encodeComponent(id)}'));

  /// 歌单详情
  static Future<RecDetail?> recPlaylist(String id, {int count = 100}) async =>
      _recDetail(
        await _get(
          '/api/rec/playlist?id=${Uri.encodeComponent(id)}&count=$count',
        ),
      );

  static RecDetail? _recDetail(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      final d = (j is Map ? (j['data'] ?? j) : null);
      if (d is! Map) return null;
      final tracks = ((d['tracks'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Track.fromJson(e.cast<String, dynamic>()))
          .where((t) => t.id.isNotEmpty)
          .toList();
      return RecDetail(
        id: '${d['id'] ?? ''}',
        name: '${d['name'] ?? ''}',
        desc: '${d['desc'] ?? ''}',
        cover: '${d['cover'] ?? ''}',
        owner: '${d['owner'] ?? ''}',
        count: (d['count'] as num?)?.toInt() ?? tracks.length,
        tracks: tracks,
      );
    } catch (_) {
      return null;
    }
  }

  /// 逐字歌词（含翻译）：汽水 KRC 原文 + translations.cn
  static Future<RichLyric> recLyric(String id) async {
    final raw = await _get('/api/rec/lyric2?id=${Uri.encodeComponent(id)}');
    if (raw == null || raw.isEmpty) return const RichLyric();
    try {
      final j = jsonDecode(raw);
      final d = (j is Map ? (j['data'] ?? j) : null);
      if (d is Map) {
        return RichLyric(
          content: '${d['content'] ?? ''}',
          translation: '${d['translation'] ?? ''}',
        );
      }
    } catch (_) {}
    return const RichLyric();
  }

  static Future<String> lyric(String id) async {
    final raw = await _get('/api/qs/lyric?id=${Uri.encodeComponent(id)}');
    if (raw == null) return '';
    try {
      final j = jsonDecode(raw);
      if (j is Map) return '${j['lrc'] ?? ''}';
    } catch (_) {}
    return '';
  }

  /// JSON POST（聚合账号扫码 / 歌单接口用）
  static Future<Map<String, dynamic>?> _postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final r = await _client
          .post(
            Uri.parse(_url(path)),
            headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        return j is Map ? j.cast<String, dynamic>() : null;
      }
      if (r.statusCode == 426) _on426(utf8.decode(r.bodyBytes));
      return null;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------- 聚合源账号（网易云 / 酷狗 / QQ 扫码登录）
  /// UI 平台标识 → 服务端 qyjh session 标识。
  /// 客户端用 tx 表示 QQ，服务端 qyjh_session 里存的是 qq。
  static String qyjhSource(String source) => source == 'tx' ? 'qq' : source;

  /// 出二维码。wy 返回 payload（登录链接，客户端用 qr_flutter 画），
  /// kg 返回 img（服务端下发的二维码图片 data URI）。
  /// QQ 不走这里（走 WebView 官方网页登录），保留 tx→qq 映射以防调用。
  static Future<Map<String, dynamic>?> cloudQrStart(String source) =>
      _postJson('/api/qyjh/${qyjhSource(source)}/qr', {});

  /// 轮询扫码状态：confirmed / waiting / expired。
  static Future<Map<String, dynamic>?> cloudQrCheck(
    String source,
    String key,
  ) =>
      _postJson('/api/qyjh/${qyjhSource(source)}/poll', {'key': key});

  /// 把 QQ 网页登录收集到的完整 Cookie 存到服务端登录态。
  /// 复用服务端 /api/qyjh/save（会校验 qm_keyst、探测无损能力并清直链缓存）。
  static Future<Map<String, dynamic>?> cloudSaveCookie(
    String source,
    String cookie, {
    String uid = '',
    String nickname = '',
  }) =>
      _postJson('/api/qyjh/save', {
        'source': qyjhSource(source),
        'cookie': cookie,
        'uid': uid,
        'nickname': nickname,
      });

  /// 已登录平台的歌单列表。
  static Future<List<QsPlaylist>> cloudPlaylists(String source) async {
    final raw = await _get('/api/qyjh/playlists?source=${qyjhSource(source)}');
    if (raw == null) return const [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['ok'] != true) return const [];
      final arr = (j['items'] as List?) ?? const [];
      return arr
          .whereType<Map>()
          .map((e) => QsPlaylist.fromJson(e.cast<String, dynamic>()))
          .where((e) => e.id.isNotEmpty && e.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 歌单曲目（多平台）：wy / kg / tx，走现有 /lx/playlist/tracks。
  static Future<List<Track>> cloudPlaylistTracks(
    String source,
    String id,
  ) async {
    final raw = await _get(
      '/lx/playlist/tracks?source=${Uri.encodeComponent(source)}'
      '&id=${Uri.encodeComponent(id)}&limit=1000',
    );
    if (raw == null) return const [];
    try {
      final j = jsonDecode(raw);
      final d = (j is Map ? (j['data'] ?? j['items']) : null);
      if (d is! List) return const [];
      return d
          .whereType<Map>()
          .map((e) {
            final m = e.cast<String, dynamic>();
            return Track(
              id: '${m['songId'] ?? m['id'] ?? ''}',
              name: '${m['name'] ?? ''}',
              artist: '${m['singer'] ?? m['artist'] ?? '未知歌手'}',
              album: '${m['album'] ?? ''}',
              cover: coverUrl('${m['cover'] ?? ''}'),
              duration: ((m['interval'] as num?)?.toInt() ?? 0) * 1000,
              source: source,
            );
          })
          .where((t) => t.id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 解绑平台账号（清空服务端登录态），用于换号 / 重新扫码。
  static Future<bool> cloudLogout(String source) async {
    final r = await _postJson(
      '/api/qyjh/logout',
      {'source': qyjhSource(source)},
    );
    return r != null && r['ok'] == true;
  }

  /// 当前账号登录状态（三平台）。
  static Future<Map<String, dynamic>> cloudSession() async {
    final raw = await _get('/api/qyjh/session');
    if (raw == null) return const {};
    try {
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, dynamic>() : const {};
    } catch (_) {
      return const {};
    }
  }

  /// 账号本地缓存 key：版本更新 / 云更新 / 网络抖动时先用它把头像和登录态铺出来，
  /// 避免用户看到「未登录 / 头像消失」。网络账号回来后再覆盖写盘。
  static const _accountCacheKey = 'bubble_qs_account_cache_v1';

  /// 读本地账号缓存（同步返回不了，这里仍是 async，但不走网络）。
  /// 只接受 loggedIn 的账号，避免把「游客」缓存下来把真实登录态抹掉。
  static Future<QsAccount> accountCached() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_accountCacheKey);
      if (raw == null || raw.isEmpty) return QsAccount.guest;
      final j = jsonDecode(raw);
      if (j is Map) {
        final acc = QsAccount.fromJson(j.cast<String, dynamic>());
        return acc.loggedIn ? acc : QsAccount.guest;
      }
    } catch (_) {}
    return QsAccount.guest;
  }

  static Future<void> _cacheAccount(QsAccount acc) async {
    if (!acc.loggedIn) return;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_accountCacheKey, jsonEncode({
        'loggedIn': true,
        'nickname': acc.nickname,
        'avatar': acc.avatar,
        'userId': acc.userId,
        // 同时写 fromJson 兼容的结构，双保险
        'nick': acc.nickname,
        'user': {'nickname': acc.nickname, 'avatar': acc.avatar, 'id': acc.userId},
      }));
    } catch (_) {}
  }

  /// 当前车机账号：网络为准，拿不到时回退本地缓存（保持登录态/头像不消失）。
  static Future<QsAccount> account() async {
    final fallback = await accountCached();
    final raw = await _get('/qsctl/account');
    if (raw == null) return fallback;
    try {
      final j = jsonDecode(raw);
      if (j is Map) {
        final acc = QsAccount.fromJson(j.cast<String, dynamic>());
        // 网络明确返回已登录 → 刷新缓存（头像可能已更新）；
        // 网络返回游客但本地有登录态 → 保留本地，避免因服务端 session 抖动掉登录。
        if (acc.loggedIn) {
          await _cacheAccount(acc);
          return acc;
        }
        return fallback;
      }
    } catch (_) {}
    return fallback;
  }

  /// 只读网络真实账号态（不看本地缓存）：扫码页用它判断「抖音扫码是否立即生效」，
  /// 避免旧设备缓存的登录态把「待扫码」误判成已登录。
  static Future<QsAccount> accountLive() async {
    final raw = await _get('/qsctl/account');
    if (raw == null) return QsAccount.guest;
    try {
      final j = jsonDecode(raw);
      if (j is Map) return QsAccount.fromJson(j.cast<String, dynamic>());
    } catch (_) {}
    return QsAccount.guest;
  }

  /// 我的歌单（汽水账号，按设备隔离）
  static Future<List<QsPlaylist>> playlists() async {
    final raw = await _get('/api/qs/playlists');
    if (raw == null) return const [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['ok'] != true) return const [];
      final arr = (j['items'] as List?) ?? const [];
      return arr
          .whereType<Map>()
          .map((e) => QsPlaylist.fromJson(e.cast<String, dynamic>()))
          .where((e) => e.id.isNotEmpty && e.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 批量探测汽水歌曲「还能不能播」（无版权 / 已下架 = 灰色）。
  /// 返回 map: songId -> 可播；服务端每批最多 60 个 id。
  static Future<Map<String, bool>> probePlayable(
    List<String> ids, {
    void Function(int done, int total)? onProgress,
  }) async {
    final out = <String, bool>{};
    final clean =
        ids.where((e) => RegExp(r'^\d{6,30}$').hasMatch(e)).toList();
    onProgress?.call(0, clean.length);
    for (var i = 0; i < clean.length; i += 60) {
      final take = clean.sublist(i, (i + 60).clamp(0, clean.length));
      final raw = await _get('/lx/probe?ids=${take.join(',')}');
      if (raw == null || raw.isEmpty) continue;
      try {
        final j = jsonDecode(raw);
        final d = (j is Map ? j['data'] : null);
        if (d is! Map) continue;
        d.forEach((k, v) {
          if (v is Map) out['$k'] = v['ok'] == true;
        });
      } catch (_) {}
      onProgress?.call((i + 60).clamp(0, clean.length), clean.length);
    }
    return out;
  }

  /// 歌单全部曲目（后端一次拉完，避免客户端翻页等十几秒）
  static Future<List<Track>> playlistTracks(
    String id, {
    String ownerId = '',
    int total = 0,
  }) async {
    final path =
        '/api/qs/playlistall?id=${Uri.encodeComponent(id)}'
        '&ownerId=${Uri.encodeComponent(ownerId)}&total=$total';
    final raw = await _get(path);
    if (raw == null) return const [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['ok'] != true) return const [];
      final arr = (j['items'] as List?) ?? const [];
      return arr
          .whereType<Map>()
          .map((e) => Track.fromJson(e.cast<String, dynamic>()))
          .where((t) => t.id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 扫码登录：取二维码
  static Future<QrSession> qrStart() async {
    final raw = await _get('/qsctl/qr/start');
    if (raw == null) return const QrSession(null, null);
    try {
      final j = jsonDecode(raw);
      if (j is Map) {
        final img = '${j['image'] ?? ''}';
        final key = '${j['key'] ?? ''}';
        return QrSession(img.isEmpty ? null : img, key.isEmpty ? null : key);
      }
    } catch (_) {}
    return const QrSession(null, null);
  }

  /// 扫码登录：轮询状态
  static Future<String> qrCheck(String key) async {
    final raw = await _get('/qsctl/qr/check?key=${Uri.encodeComponent(key)}');
    if (raw == null) return 'error';
    try {
      final j = jsonDecode(raw);
      if (j is Map) {
        if (j['authorized'] == true || j['loggedIn'] == true)
          return 'confirmed';
        if (j['expired'] == true) return 'expired';
        final s = '${j['status'] ?? j['state'] ?? ''}';
        return s.isEmpty ? 'new' : s;
      }
    } catch (_) {}
    return 'error';
  }

  /// 评论
  static Future<List<Comment>> comments(String id, {int limit = 20}) async {
    final raw = await _get(
      '/api/qs/comment?id=${Uri.encodeComponent(id)}&limit=$limit',
    );
    if (raw == null) return const [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['ok'] != true) return const [];
      final arr = (j['items'] ?? j['comments']) as List?;
      if (arr == null) return const [];
      return arr.whereType<Map>().map((e) {
        return Comment(
          user: '${e['user'] ?? e['nickName'] ?? '匿名'}',
          avatar: '${e['avatar'] ?? ''}',
          text: '${e['text'] ?? e['comment'] ?? ''}',
          likes: (e['likes'] ?? e['like'] ?? 0) is num
              ? (e['likes'] ?? e['like'] ?? 0).toInt()
              : 0,
          time: '${e['time'] ?? ''}',
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 拉取远程脚本文本（插件导入用）
  /// 上报播放器真实异常（just_audio 解码/音源/权限等错误），落盘服务端便于远程定位。
  /// 这是排查「有取流但是没声音 / 点播放没反应」的关键：客户端内部错误日志
  /// 平时看不到，只有用户主动反馈时才能拿到，所以任何失败都悄悄报一条。
  /// 真实起播上报：客户端「真正开始播放一首歌」时才调用一次。
  /// 监控台「最近动态」据此记录，与本机播放历史一一对应（同一首只留最新一条）。
  /// 取流阶段的探测/试听不报，避免动态里出现一堆没真正播放的歌。
  static Future<void> reportPlayed(String name, String artist,
      String quality, String source) async {
    try {
      if (name.trim().isEmpty) return;
      final body = jsonEncode({
        'name': name,
        'artist': artist,
        'quality': quality,
        'source': source,
        'did': Device.id,
      });
      await _client
          .post(
            Uri.parse(_url('/api/qsmf/played')),
            headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
            body: body,
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  static Future<void> reportPlayError(String stage, Object err) async {
    try {
      final body = jsonEncode({
        'stage': stage,
        'error': err.toString(),
        'ver': versionCode,
        'did': Device.id,
      });
      await _client
          .post(
            Uri.parse(_url('/api/bubble/crash')),
            headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
            body: body,
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  static Future<String?> fetchScript(String url) async {
    try {
      final r = await _client
          .get(Uri.parse(url), headers: _headers())
          .timeout(const Duration(seconds: 25));
      if (r.statusCode == 200) return utf8.decode(r.bodyBytes);
      // 兼容 GBK 编码的源
      try {
        return latin1.decode(r.bodyBytes);
      } catch (_) {
        return null;
      }
    } on SocketException {
      return null;
    } catch (_) {
      return null;
    }
  }
}

/// 一次取流的结果：直链 + 服务端实际给出的档位
class AudioResult {
  final String url;
  final String quality;

  /// 只拿到试听片段（会员曲 / 无版权）：播完这一段就没了，
  /// 播放器据此提前续下一首，避免「播到一半突然停住」。
  final bool preview;

  /// 自定义请求头（Apple Music 客户端解密用）：带 `X-Apple-TrackKey` 时，
  /// just_audio 的 native 侧会注入解密数据源。普通音源为 null。
  final Map<String, String>? headers;

  const AudioResult(
    this.url,
    this.quality, {
    this.preview = false,
    this.headers,
  });
}

/// 下载页真实可下大小 / 音质真实性。
/// sizes 的 key 与 Api.pcSizeKey 的输出一致（atmos/hires/flac/320k/128k）。
/// trueLossless=false 表示无损档实际不是 FLAC/ALAC 母带，只是高码率有损编码。
class DlSizes {
  final Map<String, int> sizes;
  final Map<String, String> codecs;
  final bool trueLossless;
  final String losslessCodec;
  /// 来源：qs/sd 是汽水五档；tx/kg/wy 是聚合源四档（母带档键 master）。
  final String source;

  const DlSizes({
    this.sizes = const {},
    this.codecs = const {},
    this.trueLossless = false,
    this.losslessCodec = '',
    this.source = 'qs',
  });

  const DlSizes.empty()
      : sizes = const {},
        codecs = const {},
        trueLossless = false,
        losslessCodec = '',
        source = 'qs';

  bool get isEmpty => sizes.isEmpty;
}
