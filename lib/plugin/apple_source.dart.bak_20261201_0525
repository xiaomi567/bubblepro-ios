import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/ikun_key.dart';
import '../core/models.dart';
import '../core/secrets.dart';
import '../core/t2s.dart';
import 'apple_client_decrypt.dart';
import 'gd_apple_source.dart';
import 'lx_client.dart';

/// Apple Music 音源（备用音源 / 可用音源页里的「Apple Music」）。
///
/// 分工（和栖音手机版保持一致）：
///   · **搜索 / 曲库信息**：Apple 官方公开接口 `itunes.apple.com/search`，
///     免 key、免登录，返回歌名 / 歌手 / 专辑 / 封面 / 时长 / 试听地址。
///   · **播放**：优先交给**本机导入的音源插件**取流（脚本里声明了 am /
///     apple 就走它），完全不经过我们的服务端、也不需要任何服务端 key；
///     插件没有 am 通道时才做「跨源匹配」——拿歌名 + 歌手去其它音源找同一
///     首歌，再不行才退回 Apple 自己给的 30 秒试听。
///
/// 不对 FairPlay DRM 做任何破解：能拿到可播直链就用，拿不到就跨源。
class AppleSource {
  AppleSource._();
  static final AppleSource instance = AppleSource._();

  static const String _base = 'https://itunes.apple.com/search';

  /// 中文歌在 cn 区常搜不到，按 hk → jp → tw → us → cn 依次兜底。
  static const List<String> _regions = ['hk', 'jp', 'tw', 'us', 'cn'];

  /// 由 PluginManager 注入：拿到「声明了 am / apple 的客户端插件」。
  Future<LxClient?> Function()? pluginProvider;

  /// 由 PluginManager 注入：任一「已启用、能取流」的插件。
  ///
  /// 没有 am / apple 通道的插件（如 ikun 音源）也在这里 —— 它用自己的
  /// tx / wy / kg / kw 通道把同一首歌找出来再取流，所以 Apple 曲目
  /// 一样能在插件里出声，备用音源完全不参与。
  Future<LxClient?> Function()? anyPluginProvider;

  /// 跨源匹配用的取流回调（注入 Api.resolveAudio，避免循环依赖）。
  Future<AudioResult?> Function(Track track, String quality)? crossResolve;

  /// 备用音源开关（默认关闭）。
  ///
  /// 注意：它**不影响**搜索页的 Apple Music 胶囊 —— 那个入口一直在，
  /// 搜索永远走 Apple 官方曲库。这个开关只管「没有导入 Apple 音源时，
  /// 要不要用备用链路（跨源匹配出完整版）」。
  ///
  /// 互斥规则：一旦导入了带 am / apple 通道的插件，插件独占取流，
  /// 备用音源彻底让位（不管开关是开是关）。
  final ValueNotifier<bool> enabledListenable = ValueNotifier<bool>(false);
  bool get enabled => enabledListenable.value;

  static const String _enabledKey = 'bubble_apple_source_enabled';
  bool _enabledLoaded = false;

  /// 读一次本地开关（首次用到时懒加载）。
  Future<void> ensureLoaded() async {
    if (_enabledLoaded) return;
    _enabledLoaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      enabledListenable.value = sp.getBool(_enabledKey) ?? false;
    } catch (_) {}
  }

  Future<void> setEnabled(bool value) async {
    _enabledLoaded = true;
    enabledListenable.value = value;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_enabledKey, value);
    } catch (_) {}
  }

  /// 最近一次检测结果。
  AppleProbeResult? lastProbe;

  /// 最近一次取流走的是哪条路（给 UI 显示，如「导入插件「xx」」）。
  String routeLabel = '';

  /// 当前接手 Apple 取流的插件（专用 Apple 通道，或任意可用插件代取）。
  LxClient? routeClient;

  /// 接手插件的 Apple 通道 id（`am` / `apple`）；null 表示它没有专用通道，
  /// 只能用自己的音乐源代取同一首歌。
  String? routeAppleSourceId;

  /// 接手插件是否真能拿到无损（脚本里声明了 flac / hires）。
  bool routeLossless = false;

  /// 是否检测到「导入的音源插件」可以接手 Apple 取流。
  ///
  /// 决定音质面板能列几档：插件能出无损就列「高品 AAC 256k + 无损 ALAC」；
  /// 只有备用音源（或插件只到 320k）时只列一档 AAC 256k。
  bool get pluginChannel => routeClient != null;

  /// 当前可用的 Apple 音质档（低 → 高，与其它音源的档位表同序，
  /// 音质面板会反转成「高档在上」）。
  ///
  /// CIT 的 am 通道走 HLS（kind=hls，返回 alac.m3u8），一档 m3u8 里已含
  /// 多码率变体，所以标准 / 高品 / 无损三档都能「搜得到就播得响」。
  /// 只有真正能出无损的插件才把 alac 列进来；否则给标准 + 高品两档。
  List<String> get qualities =>
      (routeClient != null && routeLossless)
          ? const <String>['standard', 'aac256', 'alac']
          : const <String>['standard', 'aac256'];

  /// 按真实码率估算 Apple 三档单曲体积（字节）。服务端没有 Apple 的
  /// pcsizes 接口（/lx/sizes?source=apple 返回空），所以按每档标称码率 ×
  /// 时长估算：标准 AAC 64k、高品 AAC 256k、无损 ALAC ~1411k（CD 级）。
  /// 这样音质页/下载页能按「真实文件大小」显示三档体积，不再写死假数字。
  static int estimateSizeBytes(String qualityKey, int durationMs) {
    final sec = durationMs > 1000 ? durationMs / 1000.0 : durationMs.toDouble();
    final kbps = switch (qualityKey) {
      'alac' => 1411,
      'aac256' => 256,
      'standard' => 64,
      _ => 128,
    };
    return (kbps * 1000 * sec / 8).round();
  }

  /// 当前声明了 Apple 通道的插件（缓存 60 秒，避免每次取流都遍历 + 建沙箱）。
  LxClient? _cachedApplePlugin;
  int _cachedAppleAt = 0;

  /// 有没有「导入的 Apple 音源」。有就是插件独占，备用音源让位。
  Future<LxClient?> applePlugin({bool refresh = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!refresh &&
        _cachedApplePlugin != null &&
        now - _cachedAppleAt < 60000) {
      return _cachedApplePlugin;
    }
    try {
      final p = pluginProvider;
      if (p == null) return null;
      final c = await p().timeout(const Duration(seconds: 6));
      _cachedApplePlugin = c;
      _cachedAppleAt = now;
      return c;
    } catch (_) {
      return _cachedApplePlugin;
    }
  }

  /// 找到「能接手 Apple 取流」的插件，并记下它的能力（缓存 60 秒）。
  ///
  /// 优先级：声明了 am / apple 的专用插件 → 任意已启用插件（代取同一首歌）。
  Future<LxClient?> streamPlugin({bool refresh = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!refresh && now - _routeAt < 60000) return routeClient;
    routeClient = null;
    routeAppleSourceId = null;
    routeLossless = false;
    _routeAt = now;

    LxClient? c;
    try {
      final apple = await applePlugin(refresh: refresh);
      if (apple != null) {
        final src = apple.sourceById('am') ?? apple.sourceById('apple');
        if (src != null) {
          routeClient = apple;
          routeAppleSourceId = src.id;
        }
      }
      if (routeClient == null) {
        final p = anyPluginProvider;
        if (p != null) {
          c = await p().timeout(const Duration(seconds: 6));
          if (c != null) routeClient = c;
        }
      }
    } catch (_) {}
    final client = routeClient;
    if (client != null) {
      routeLossless = client.sources.any(
        (s) => s.qualities.any(
          (q) => q == 'flac' || q == 'flac24bit' || q == 'hires',
        ),
      );
    }
    return client;
  }

  int _routeAt = 0;

  /// 重新探测一次（插件增删 / 开关变化 / 打开音质面板时调用）。
  Future<void> refreshRoute() async {
    await streamPlugin(refresh: true);
  }

  /// 插件增减 / 重新导入后清掉缓存。
  void invalidatePluginCache() {
    _cachedApplePlugin = null;
    _cachedAppleAt = 0;
    routeClient = null;
    routeAppleSourceId = null;
    routeLossless = false;
    _routeAt = 0;
  }

  http.Client _http = http.Client();

  void _resetClient() {
    try {
      _http.close();
    } catch (_) {}
    _http = http.Client();
  }

  // ------------------------------------------------------------------ 搜索

  /// 搜索 Apple 曲库。返回的 Track.source 固定为 `apple`。
  ///
  /// 【2026-11-27】改用 ikun 接口（c.wwwweb.top /music/search，source=am）优先：
  /// ikun 走 Apple  MusicalCharts/搜索聚合，命中率与中文曲库都比 Apple 官方
  /// itunes/search 好，且与歌词同源。失败再用 Apple 官方接口兜底。
  Future<List<Track>> search(String keyword, {int limit = 25, int page = 1}) async {
    final term = keyword.trim();
    if (term.isEmpty) return const <Track>[];
    final offset = (page - 1) * limit;
    // ① ikun 搜索（Apple Music）
    try {
      final list = await _ikunSearch(term, offset, limit);
      if (list.isNotEmpty) return list;
    } catch (_) {}
    // ② Apple 官方兜底
    for (final region in _regions) {
      final list = await _query(term, region, offset, limit);
      if (list.isNotEmpty) return list;
    }
    return const <Track>[];
  }

  /// ikun（c.wwwweb.top）Apple Music 搜索。
  /// POST /music/search {source:'am', keyword, limit} + X-Api-Key。
  Future<List<Track>> _ikunSearch(String term, int offset, int limit) async {
    final resp = await _http
        .post(
          Uri.parse('${Secrets.ikunBase}/music/search'),
          headers: {
            'Content-Type': 'application/json',
            'X-Api-Key': IkunKeyStore.current,
            'User-Agent': 'lx-music-request/1.5.4',
          },
          body: jsonEncode(<String, dynamic>{
            'source': 'am',
            'keyword': term,
            'limit': limit,
            'offset': offset,
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) return const <Track>[];
    final j = jsonDecode(resp.body);
    if (j is! Map || int.tryParse('${j['code']}') != 200) return const <Track>[];
    final raw = j['data'];
    final list = raw is List
        ? raw
        : (raw is Map ? (raw['songs'] ?? raw['list'] ?? raw['results']) : null);
    if (list is! List) return const <Track>[];
    final out = <Track>[];
    for (final item in list) {
      if (item is! Map) continue;
      final id = '${item['id'] ?? item['musicId'] ?? item['adamId'] ?? item['songId'] ?? ''}';
      if (id.isEmpty || id == 'null') continue;
      final artists = item['artists'] ?? item['artist'] ?? item['singer'];
      String artist = '';
      if (artists is List && artists.isNotEmpty) {
        artist = '${artists.first is Map ? artists.first['name'] : artists.first}';
      } else if (artists is Map) {
        artist = '${artists['name'] ?? ''}';
      } else {
        artist = '$artists';
      }
      final cover = '${item['cover'] ?? item['artwork'] ?? item['artworkUrl100'] ?? item['pic'] ?? ''}';
      final durMs = item['duration'] ?? item['trackTimeMillis'] ?? 0;
      out.add(Track(
        id: id,
        name: '${item['name'] ?? item['songName'] ?? item['title'] ?? '未知歌曲'}',
        artist: artist.isEmpty ? '未知歌手' : artist.replaceAll('null', ''),
        album: '${item['album'] ?? item['collectionName'] ?? ''}'.replaceAll('null', ''),
        cover: _hiresCover(cover),
        duration: durMs is num ? (durMs > 1000 ? durMs.toInt() : (durMs * 1000).toInt()) : 0,
        source: 'apple',
        preview: '${item['previewUrl'] ?? item['preview'] ?? ''}'.replaceAll('null', ''),
      ));
    }
    return out;
  }

  Future<List<Track>> _query(
    String term,
    String region,
    int offset,
    int limit,
  ) async {
    final uri = Uri.parse(_base).replace(queryParameters: {
      'term': term,
      'entity': 'song',
      'limit': '$limit',
      'offset': '$offset',
      'country': region,
    });
    try {
      final resp = await _http
          .get(uri, headers: const {'User-Agent': 'BubbleWater/1.01'})
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const <Track>[];
      final j = jsonDecode(resp.body);
      if (j is! Map) return const <Track>[];
      final results = j['results'];
      if (results is! List) return const <Track>[];
      final out = <Track>[];
      for (final item in results) {
        if (item is! Map) continue;
        final id = '${item['trackId'] ?? ''}';
        if (id.isEmpty) continue;
        out.add(
          Track(
            id: id,
            name: '${item['trackName'] ?? '未知歌曲'}',
            artist: '${item['artistName'] ?? '未知歌手'}',
            album: '${item['collectionName'] ?? ''}',
            cover: _hiresCover('${item['artworkUrl100'] ?? ''}'),
            duration: (item['trackTimeMillis'] as num?)?.toInt() ?? 0,
            source: 'apple',
            preview: '${item['previewUrl'] ?? ''}',
          ),
        );
      }
      return out;
    } catch (e) {
      debugPrint('[Apple] 搜索失败($region)：$e');
      return const <Track>[];
    }
  }

  /// 100x100 的封面换成 600x600：官方 CDN 支持改尺寸后缀。
  static String _hiresCover(String url) =>
      url.isEmpty ? '' : url.replaceAll('100x100bb', '600x600bb');

  // ------------------------------------------------------------------ 取流

  /// 解析一首 Apple Music 歌曲的播放地址。
  ///
  /// 三条路，互不重叠：
  ///   · 插件声明了 am / apple 通道 → **插件独占取流**（脚本自己的接口和
  ///     key，出完整版），备用音源完全不参与。
  ///   · 插件没有 Apple 通道（如 ikun 音源）→ 仍由**这个插件**用自己的
  ///     tx / wy / kg / kw 通道把同一首歌找出来再取流；备用音源同样不参与。
  ///   · 一个插件都没有 → 才看备用音源开关（跨源匹配 / 30 秒试听）。
  Future<AudioResult?> resolve(Track t, String quality) async {
    await ensureLoaded();

    // ⓪ 解锁门禁：Apple Music 音源默认打开，但必须先在音源页输入密码解锁
    //    才能使用。未解锁一律返回 null（播放器提示「取流失败」），绝不
    //    偷偷走 30 秒试听或任何完整版链路——「不解锁不能用」。
    final gdGate = GdAppleSource.instance;
    await gdGate.ensureLoaded();
    if (!gdGate.usable) {
      routeLabel = 'Apple Music 未解锁（音源页输入密码后可用）';
      return null;
    }

    // ① 独立「GD 音乐台 Apple」插件优先（与其它 AppleMusic 插件互不共用）。
    //    GD 缓存的 Apple 原声是免签名、ExoPlayer 能直播的完整 m4a —— 这是
    //    修复「上个版本能播、新版本播不了」的主力路径：一旦这条出链，直接
    //    返回，不再碰 FairPlay 的 am 通道，也不走 30 秒试听。
    //    这条完全独立：有自己的开关与检测，开关关掉或没拿到链才继续往下走。
    final gd = GdAppleSource.instance;
    await gd.ensureLoaded();
    if (gd.enabled) {
      try {
        final info = await gd
            .playInfo(
              id: t.id,
              title: t.name,
              artist: t.artist,
              album: t.album,
              durationMs: t.duration,
            )
            .timeout(const Duration(seconds: 14), onTimeout: () {
          return const GdApplePlayInfo(error: 'GD 取流超时');
        });
        final url = info.url;
        if (url != null && url.isNotEmpty) {
          routeLabel = info.via == 'apple'
              ? 'GD 音乐台 · Apple 原声 256k'
              : 'GD 音乐台 · 跨源 320k';
          return AudioResult(url, 'aac256');
        }
      } catch (_) {}
    }

    // ①-a 【2026-11-27】Apple Music 客户端解密（坤音 temari 内核）：
    //    CIT 签名拿 am 的 FairPlay HLS → native 本机逐 sample 解 → 真正播
    //    Apple Music 原声完整版（AAC 256k / ALAC 无损），非跨源匹配。
    //    这是「AppleMusic 接入」的主力路径，优先于服务端 srv 与跨源。
    //    native 未就绪（如非 Android / 老包）或任一步失败会自动回落，绝不让
    //    AppleMusic 播不了。
    try {
      final clientDecrypt = await AppleClientDecrypt.instance
          .resolve(t, quality)
          .timeout(const Duration(seconds: 65), onTimeout: () => null);
      if (clientDecrypt != null) {
        routeLabel = AppleClientDecrypt.instance.lastNote;
        return clientDecrypt;
      }
    } catch (_) {}

    // ①-b 【2026-11-27】CIT qps 开发者接口 + srv=1 服务端解密直链。
    //    CIT 的 am 通道默认返回 FairPlay 加密 HLS（客户端解不了），但加
    //    srv=1 后 CIT 用服务端 Temari+ffmpeg 解好、直接返回明文可播直链
    //    （首次 20~45s，之后缓存秒回）。这条能真正播完整版 Apple Music，
    //    优先于「插件跨源匹配」（跨源匹配到的是别的平台的同一首歌，非原声）。
    try {
      final srv = await _citSrvResolve(t, quality);
      if (srv != null) {
        routeLabel = 'CIT · Apple Music 原声（服务端解密）';
        return srv;
      }
    } catch (_) {}

    final plugin = await streamPlugin();
    // 全局偏好（highest / lossless …）折算成 Apple 独有的三档
    final q = Api.normalizeQuality('apple', quality);
    if (plugin != null) {
      // ① 专用 Apple 通道（lx-cit 声明了 am）：先试一次。
      //    关键：CIT / lx-cit 的 am 通道返回的是 Apple **FairPlay 加密 HLS**
      //    （m3u8 里 #EXT-X-KEY KEYFORMAT=com.apple.streamingkeydelivery），
      //    just_audio/ExoPlayer 解不了 → 拿到链接也「连接中断、播不了完整版」。
      //    因此这种链一律视为「不可播」，继续走 ② 让插件跨源出普通可播直链。
      //    只有插件根本没有 am 通道时才不会出现在这里。
      final appleId = routeAppleSourceId;
      if (appleId != null) {
        try {
          final url = await plugin.resolveUrl(
            source: appleId,
            musicInfo: _info(t, appleId),
            quality: q,
          );
          if (url != null && url.isNotEmpty && !_isFairPlayHls(url)) {
            routeLabel = '导入插件「${plugin.name}」';
            final got = q == 'alac' && routeLossless ? 'alac' : 'aac256';
            return AudioResult(url, got);
          }
        } catch (_) {}
        // am 链不可用（FairPlay / 取不到）→ 落到跨源匹配，不在这里退回试听。
      }
      // ② 跨源匹配：用插件的 tx / wy / kg / kw 把同一首歌找出来取普通可播直链。
      //    lx-cit 的 am 是 FairPlay 播不了，ikun 源压根没有 am 通道 —— 两者
      //    都靠这条路才能播 AppleMusic（历史版本一直是这条主路径）。
      //    12 秒封顶：三轮查询 × 多个源，慢网下不能把播放卡死。
      final hit = await _pluginMatch(plugin, t, q)
          .timeout(const Duration(seconds: 12), onTimeout: () => null);
      if (hit != null) {
        routeLabel = '导入插件「${plugin.name}」';
        return hit;
      }
      routeLabel = '导入插件「${plugin.name}」（未取到，试听）';
      return _previewOf(t);
    }

    // ③ 没有插件：开关说了算
    if (!enabled) {
      routeLabel = '备用音源未开启';
      return _previewOf(t);
    }
    final cross = crossResolve;
    if (cross != null) {
      final hit = await _crossMatch(t, q, cross);
      if (hit != null) {
        routeLabel = '备用音源 · 跨源完整版';
        return hit;
      }
    }
    routeLabel = '备用音源 · 试听';
    return _previewOf(t);
  }

  /// 插件代取：在插件自己声明的源里按同一套匹配规则找歌，再由它取流。
  ///
  /// 顺序 tx → wy → kg → kw → git：前三个库干净、命中率高；git 放最后
  /// （它是插件自建库，命名风格和 Apple 曲库不一致，容易误匹配）。
  Future<AudioResult?> _pluginMatch(
    LxClient plugin,
    Track t,
    String quality,
  ) async {
    final usable = const ['tx', 'wy', 'kg', 'kw', 'git']
        .where((id) => plugin.sourceById(id) != null)
        .toList();
    if (usable.isEmpty) return null;

    final queries = _queriesOf(t);

    for (final kw in queries) {
      for (final srcId in usable) {
        List<Track> list;
        try {
          list = await Api.searchSource(srcId, kw, limit: 8);
        } catch (_) {
          continue;
        }
        if (list.isEmpty) continue;
        final best = _bestMatch(list, t);
        if (best == null) continue;
        try {
          final url = await plugin.resolveUrl(
            source: srcId,
            musicInfo: _info(best, srcId),
            quality: quality,
            timeout: const Duration(seconds: 5),
          );
          if (url != null && url.isNotEmpty) {
            final src = plugin.sourceById(srcId);
            final lossless = src != null &&
                src.qualities.any(
                  (q) => q == 'flac' || q == 'flac24bit' || q == 'hires',
                );
            return AudioResult(
              url,
              quality == 'alac' && lossless ? 'alac' : 'aac256',
            );
          }
        } catch (_) {}
      }
    }
    return null;
  }

  /// 【2026-11-27 修正】CIT 服务端解密接口 + srv=1：Apple Music 明文直链。
  ///
  /// 关键修正：srv=1 **只有 /anime/cit/ 接口认**，旧的 /qps 接口参数表里
  /// 根本没有 srv（加了也被忽略，只返回 FairPlay HLS + 模板，客户端解不了），
  /// 这就是之前「一直拿不到明文直链」的真正原因。
  ///
  /// 正确请求：
  ///   `https://anime.xisb.cn/anime/cit/?platform=am&id=<adamId>&quality=flac
  ///     &srv=1&ver=1.5.4&key=<key>`
  /// 必须带 `ver`（否则版本闸返回 4030「请先更新插件（当前1.4.1）」），
  /// UA 也要带版本号。CIT 服务端用 Temari + ALAC 修复 + ffmpeg 把 FairPlay
  /// HLS 解好，返回 `am/play.php` 明文可播直链（code=200 + url）。
  /// 首次解密 20~45s，之后缓存秒回。ExoPlayer 可直接播这条。
  Future<AudioResult?> _citSrvResolve(Track t, String quality) async {
    final pureId = t.id.replaceFirst(
      RegExp(r'^(apple|am)[-_:]', caseSensitive: false), '',
    );
    if (pureId.isEmpty || int.tryParse(pureId) == null) return null;
    final grade = quality == 'alac' || quality == 'flac' ? 'flac' : '320k';
    final uri = Uri.parse(Secrets.citSrvBase).replace(queryParameters: {
      'platform': 'am',
      'id': pureId,
      'quality': grade,
      'srv': '1',
      'ver': Secrets.citPluginVer,
      'key': Secrets.citKey,
    });
    final resp = await _http
        .get(uri, headers: {
          'User-Agent': 'lx-music-android/${Secrets.citPluginVer}',
          'X-Api-Key': Secrets.citKey,
        })
        .timeout(const Duration(seconds: 90), onTimeout: () => http.Response('', 408));
    if (resp.statusCode != 200) return null;
    final j = jsonDecode(resp.body);
    if (j is! Map || int.tryParse('${j['code']}') != 200) return null;
    final url = '${j['url'] ?? ''}';
    if (url.isEmpty || !url.startsWith('http')) return null;
    // srv=1 返回的是明文直链（am/play.php，不再是 m3u8）；保险起见排除仍加密的链。
    if (_isFairPlayHls(url)) return null;
    return AudioResult(url, grade == 'flac' ? 'alac' : 'aac256');
  }

  /// 是不是 Apple FairPlay 加密的 HLS 流。
  ///
  /// CIT / lx-cit 的 am 通道返回 `aod.itunes.apple.com/.../*.m3u8`，清单里带
  /// `#EXT-X-KEY:KEYFORMAT=com.apple.streamingkeydelivery`（SAMPLE-AES）。
  /// ExoPlayer 没有 FairPlay 的解密实现，这类链「取到也播不了」，必须当作
  /// 无效取流回落到跨源匹配。仅凭 URL 判断即可（不必下载 m3u8）：域名是
  /// apple.com 的 m3u8，或文件名带 alac/mp4a+_gr，都是同一套 FairPlay HLS。
  static bool _isFairPlayHls(String url) {
    final u = url.toLowerCase();
    if (!u.contains('.m3u8')) return false;
    return u.contains('itunes.apple.com') ||
        u.contains('aod.itunes.apple') ||
        u.contains('apple.com') ||
        u.contains('_gr') ||
        u.contains('alac');
  }

  /// 落雪脚本要的 musicInfo：纯 id + 秒级时长。
  static Map<String, dynamic> _info(Track t, String source) {
    final id = _pureId(t.id);
    return <String, dynamic>{
      'hash': id,
      'id': id,
      'songmid': id,
      'name': t.name,
      'singer': t.artist,
      'artist': t.artist,
      'album': t.album,
      'duration': t.duration > 1000 ? t.duration ~/ 1000 : t.duration,
      'source': source,
    };
  }

  /// 曲目 id 常带平台前缀（tx-xxx / cloud-…），脚本要的是纯 id。
  static String _pureId(String id) => id.replaceFirst(
    RegExp(r'^(tx|wy|kg|kw|mg|sd\d*|qq|qishui|cloud)[-_:]', caseSensitive: false),
    '',
  );

  /// Apple 官方 30 秒试听（明确标记 preview，播放器据此提前续下一首）。
  AudioResult? _previewOf(Track t) =>
      t.preview.isEmpty ? null : AudioResult(t.preview, 'standard', preview: true);

  /// 跨源匹配：Apple 只负责「是哪一首歌」，声音交给其它源出完整版。
  ///
  /// 这里有两个坑，都会让结果掉回 30 秒试听：
  ///   1. 港区 / 台区的 Apple 曲库返回**繁体**歌名（年少有為），QQ / 汽水
  ///      返回简体（年少有为），一字之差精确比对就全挂 —— 所以改成集合
  ///      相似度，简繁混排也能对上。
  ///   2. 只拿「歌名 + 歌手」搜一次，命中率低 —— 改成歌名歌手、光歌名、
  ///      光歌手三轮搜，再用「时长是否吻合」二次确认（同一首歌时长基本
  ///      一致，翻唱 / Live 往往差几十秒，正好用来排除）。
  Future<AudioResult?> _crossMatch(
    Track t,
    String quality,
    Future<AudioResult?> Function(Track, String) cross,
  ) async {
    final queries = _queriesOf(t);

    for (final kw in queries) {
      // 汽水排最后：它的搜索结果常带脏数据（歌名里混编号、时长离谱），
      // 先让 QQ / 网易云 / 酷狗 这些干净的库匹配。
      for (final src in const ['tx', 'wy', 'kg', 'qs']) {
        List<Track> list;
        try {
          list = await Api.searchSource(src, kw, limit: 8);
        } catch (_) {
          continue;
        }
        if (list.isEmpty) continue;
        final best = _bestMatch(list, t);
        if (best == null) continue;
        try {
          final r = await cross(best, quality);
          // 跨源又只给试听，说明这条路没拿到完整版，换下一条继续试
          if (r != null && !r.preview) return r;
        } catch (_) {}
      }
    }
    return null;
  }

  /// 从搜索结果里挑最像的一首：名字相似度为主，歌手与时长做交叉验证。
  /// 关键：宁可匹配不到也不匹配到「翻唱 / Live / 别人唱的同一首歌」——
  /// 用户听 Apple Music 达明一派的歌，跨源匹配到别的歌手翻唱就是「不是原唱」。
  Track? _bestMatch(List<Track> list, Track want) {
    // 翻唱 / 现场 / KTV / 伴奏 / 改编等版本一律排除，杜绝「不是原唱」。
    const coverWords = [
      '翻唱', 'cover', 'live', '现场', '演唱会', ' concert', 'ktv',
      '伴奏', '纯音乐', ' instrumental', 'remix', 'dj版', 'dj 版',
      '重制', '新版', 'covered', 'acoustic', '(unofficial',
    ];
    bool isCover(String s) {
      final low = s.toLowerCase();
      for (final w in coverWords) {
        if (low.contains(w)) return true;
      }
      return false;
    }

    Track? best;
    var bestScore = 0.0;
    for (final c in list) {
      if (isCover(c.name) || isCover(c.artist)) continue;
      final n = _sim(c.name, want.name);
      if (n < 0.5) continue;
      final a = _sim(c.artist, want.artist);
      final d = _durSim(c.duration, want.duration);
      // 名字不完全一致时，至少「时长对得上」或「歌手几乎一样」才认，
      // 否则很容易被同名前奏 / 翻唱骗走。
      if (n < 0.999 && d < 0.5 && a < 0.8) continue;
      // 名字即使完全一样，只要歌手明显不同（a 很低）且时长也对不上，就判为
      // 同名不同版本（如「石头记」达明一派 vs 别人翻唱），直接跳过。
      if (a < 0.45 && d < 0.7) continue;
      final score = n * 0.50 + a * 0.35 + d * 0.15;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    // 门槛抬高到 0.58：只认名字 + 歌手都对得上的版本，避免误配翻唱。
    return bestScore >= 0.58 ? best : null;
  }

  /// 歌名 / 歌手相似度：相等 1，包含 0.86，其余按字符集合重合度算。
  ///
  /// 字符集合对简繁差异天然宽容（年少有為 vs 年少有为 = 3/5），
  /// 比逐字比对靠谱得多，也不用维护一张几千字的转换表。
  static double _sim(String a, String b) {
    final x = _norm(a);
    final y = _norm(b);
    if (x.isEmpty || y.isEmpty) return 0;
    if (x == y) return 1;
    if (x.contains(y) || y.contains(x)) return 0.86;
    final sx = x.split('').toSet();
    final sy = y.split('').toSet();
    final union = sx.union(sy).length;
    if (union == 0) return 0;
    return sx.intersection(sy).length / union;
  }

  /// 检索关键词：简体优先（QQ / 网易云 / 酷狗 都是简体库）。
  ///
  /// 港台区 Apple 返回「烏梅子醬 / 李榮浩」，直接拿去搜也能出结果，但
  /// 匹配阶段两边一个繁体一个简体，相似度会被压低；这里统一折成简体，
  /// 原始繁体再留一轮兜底（个别港台专属曲目只有繁体名）。
  static List<String> _queriesOf(Track t) {
    final name = t.name.trim();
    final artist = t.artist.trim();
    final sName = toSimplified(name);
    final sArtist = toSimplified(artist);
    final out = <String>{
      '$sName $sArtist'.trim(),
      sName,
      if (artist.isNotEmpty) sArtist,
      if (sName != name || sArtist != artist) ...<String>[
        '$name $artist'.trim(),
        name,
      ],
    }.where((e) => e.isNotEmpty).toList();
    return out;
  }

  /// 标题归一：繁体折简体、去括号内容、去 feat.、去空白，避免匹配到翻唱。
  static String _norm(String s) => toSimplified(s)
      .toLowerCase()
      .replaceAll(RegExp(r'[（(【\[].*?[)）】\]]'), '')
      .replaceAll('feat.', '')
      .replaceAll('ft.', '')
      .replaceAll(RegExp(r'\s+'), '')
      .trim();

  /// 时长吻合度：两边都是毫秒，差 3 秒内算「就是这首」。
  static double _durSim(int a, int b) {
    if (a <= 0 || b <= 0) return 0.3;
    final diff = (a - b).abs() / 1000;
    if (diff <= 3) return 1;
    if (diff <= 10) return 0.7;
    if (diff <= 30) return 0.3;
    return 0;
  }

  // ------------------------------------------------------------------ 检测

  /// 检测 Apple Music 源是否可用（备用音源页「检测」按钮）。
  ///
  /// 三项都测：官方曲库接口（搜索）+ 本机插件能力 + 实际取流。
  /// 插件有 am / apple 通道就按专用通道测；没有专用通道（如 ikun 音源）
  /// 就用它的音乐源代取同一首歌来测 —— 这条同样算「可用」。
  Future<AppleProbeResult> probe() async {
    _resetClient();
    final sw = Stopwatch()..start();
    final notes = <String>[];
    var searchOk = false;
    var searchMs = 0;

    try {
      final list = await _query('周杰伦', 'hk', 0, 3);
      searchMs = sw.elapsedMilliseconds;
      searchOk = list.isNotEmpty;
      notes.add(searchOk
          ? 'Apple 曲库搜到 ${list.length} 首（$searchMs ms）'
          : 'Apple 曲库无返回');
    } catch (e) {
      notes.add('Apple 曲库请求失败：$e');
    }

    LxClient? plugin;
    var pluginUsable = false;
    try {
      plugin = await streamPlugin(refresh: true);
      if (plugin == null) {
        notes.add('未检测到可接手取流的导入插件');
      } else if (routeAppleSourceId != null) {
        pluginUsable = true;
        notes.add('插件「${plugin.name}」声明 Apple 通道'
            '${routeLossless ? '（支持无损 ALAC）' : '（最高 AAC 256k）'}');
      } else {
        pluginUsable = plugin.sources.isNotEmpty;
        notes.add('插件「${plugin.name}」无 Apple 专用通道，'
            '改用它的 ${plugin.sources.take(4).map((e) => e.id).join('/')} 代取'
            '${routeLossless ? '（支持无损 ALAC）' : '（最高 AAC 256k）'}');
      }
    } catch (e) {
      notes.add('插件检查失败：$e');
    }

    // 用一首确定的歌做一次真实取流，验证「不是只声明、真能拿到链」
    var streamOk = false;
    var streamMs = 0;
    if (pluginUsable && plugin != null) {
      final sw2 = Stopwatch()..start();
      try {
        final list = await _query('周杰伦 晴天', 'hk', 0, 1);
        if (list.isNotEmpty) {
          final t = list.first;
          String? url;
          final appleId = routeAppleSourceId;
          if (appleId != null) {
            url = await plugin.resolveUrl(
              source: appleId,
              musicInfo: _info(t, appleId),
              quality: 'aac256',
              timeout: const Duration(seconds: 6),
            );
          } else {
            final hit = await _pluginMatch(plugin, t, 'aac256');
            url = hit?.url;
          }
          streamMs = sw2.elapsedMilliseconds;
          streamOk = url != null && url.isNotEmpty;
          notes.add(streamOk
              ? '插件实取直链成功（$streamMs ms）'
              : '插件已就绪，但这首歌没取到直链');
        }
      } catch (e) {
        notes.add('实取直链失败：$e');
      }
    }

    final ok = searchOk || streamOk;
    final result = AppleProbeResult(
      ok: ok,
      searchOk: searchOk,
      searchMs: searchMs,
      pluginOk: pluginUsable,
      streamOk: streamOk,
      streamMs: streamMs,
      pluginName: plugin?.name ?? '',
      notes: notes,
      at: DateTime.now(),
    );
    lastProbe = result;
    return result;
  }
}

class AppleProbeResult {
  AppleProbeResult({
    required this.ok,
    required this.searchOk,
    required this.searchMs,
    required this.pluginOk,
    required this.streamOk,
    required this.streamMs,
    required this.pluginName,
    required this.notes,
    required this.at,
  });

  final bool ok;
  final bool searchOk;
  final int searchMs;
  final bool pluginOk;
  final bool streamOk;
  final int streamMs;
  final String pluginName;
  final List<String> notes;
  final DateTime at;

  String get summary {
    if (!ok) return '不可用';
    if (streamOk) return '可用 · 插件取流 ${streamMs}ms';
    if (searchOk) return '仅搜索可用（插件未提供 Apple 通道）';
    return '可用';
  }
}
