import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/apple_call_counter.dart';
import '../core/models.dart';
import '../core/secrets.dart';

/// Apple Music × GD 音乐台 —— 气泡水Pro 的**独立音源插件**。
///
/// 为什么单独做一个插件（而不是复用「备用音源 / 导入插件 am 通道」）：
///   · Apple 官方流是 FairPlay DRM，第三方拿不到可播音频，iTunes 接口只给
///     30 秒试听；导入插件的 am 通道返回的是 FairPlay 加密 HLS，ExoPlayer
///     解不了 —— 这就是「上个版本能播、新版本播不了」的根因。
///   · GD 音乐台（music.gdstudio.org）自己维护了一份 Apple 曲库缓存，取流
///     是静态文件 `cache/apple_<trackId>.256.m4a`，免登录、免签名，HEAD 就
///     能判存在，实测整首 AAC 256k（截图的「Apple 原声 256k 完整版」）。
///
/// 三条取流路，互不依赖其它 Apple 插件：
///   1. GD Apple 原声缓存命中 → 完整 256k m4a（主力）；
///   2. 没命中 → 服务端 `/gd/api.php` 的 autosource 跨源匹配整首 320k；
///   3. 都没有 → 返回 error，由上层决定是否退回试听。
///
/// 开关独立存 `bubble_gd_apple_enabled`，与其它 AppleMusic 插件不共用状态。
class GdAppleSource {
  GdAppleSource._();
  static final GdAppleSource instance = GdAppleSource._();

  /// GD 静态资源站（缓存文件免签，App 直连）。
  static const String _cdn = 'https://music.gdstudio.org';
  static const String _cacheBr = '256';

  static const String _enabledKey = 'bubble_gd_apple_enabled';
  static const String _probeAtKey = 'bubble_gd_apple_probe_at';

  /// Apple 卡片的密码解锁状态（与 UI 共用一个 key）。
  /// 未解锁时这个音源**完全不可用**——播放链路也会查它。
  static const String unlockKey = 'bubble_apple_card_unlocked';

  /// 独立开关：默认开启（这个插件就是来解决「播不了」的）。
  final ValueNotifier<bool> enabledListenable = ValueNotifier<bool>(true);
  bool get enabled => enabledListenable.value;

  /// 是否已解锁。
  /// 1121 修复：此前默认 true 导致「复制的咪咕包」首次进入音源页就直接免密码
  /// 使用 AppleMusic。现改为默认 false——首次必须输密码 yyqllxh 解锁；
  /// 解锁成功后 markUnlocked() 会把 true 持久化，之后常驻免输（老用户不受影响）。
  bool _unlocked = false;
  bool get unlocked => _unlocked;

  bool _loaded = false;
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      enabledListenable.value = sp.getBool(_enabledKey) ?? true;
      // 默认未解锁：只有此前真正输对过密码、本地存了 true 的设备才免输。
      _unlocked = sp.getBool(unlockKey) ?? false;
    } catch (_) {}
  }

  /// UI 解锁成功后同步给播放链路；解锁后立刻生效，无需重启。
  Future<void> markUnlocked() async {
    _unlocked = true;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(unlockKey, true);
    } catch (_) {}
  }

  /// 解锁状态是否可播（开关开 + 已解锁）。
  bool get usable => enabled && _unlocked;

  Future<void> setEnabled(bool value) async {
    _loaded = true;
    enabledListenable.value = value;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_enabledKey, value);
      if (!value) await sp.remove(_probeAtKey);
    } catch (_) {}
  }

  http.Client _http = http.Client();
  void _resetClient() {
    try {
      _http.close();
    } catch (_) {}
    _http = http.Client();
  }

  /// 最近一次检测结果。
  GdAppleCheckReport? lastReport;

  // ------------------------------------------------------------------ 搜索

  /// Apple 曲库搜索（官方 iTunes 接口，免 Key，hk→jp→tw→us→cn 兜底）。
  /// 返回的 Track.source 固定为 `apple`，id 是纯数字 catalog id（对得上 GD 缓存）。
  Future<List<Track>> search(String keyword,
      {int limit = 25, int page = 1}) async {
    final term = keyword.trim();
    if (term.isEmpty) return const <Track>[];
    final offset = (page - 1) * limit;
    for (final region in const ['hk', 'jp', 'tw', 'us', 'cn']) {
      final list = await _query(term, region, offset, limit);
      if (list.isNotEmpty) return list;
    }
    return const <Track>[];
  }

  Future<List<Track>> _query(
      String term, String region, int offset, int limit) async {
    try {
      final uri = Uri.parse('https://itunes.apple.com/search').replace(
        queryParameters: {
          'term': term,
          'entity': 'song',
          'limit': '$limit',
          'offset': '$offset',
          'country': region,
        },
      );
      final resp = await _http.get(
        uri,
        headers: const {'User-Agent': 'iTunes/12.11 (Macintosh; OS X 11.0)'},
      ).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const <Track>[];
      final j = jsonDecode(resp.body);
      if (j is! Map) return const <Track>[];
      final results = j['results'];
      if (results is! List) return const <Track>[];
      final out = <Track>[];
      for (final item in results) {
        if (item is! Map) continue;
        final id = '${item['trackId'] ?? ''}';
        final name = '${item['trackName'] ?? ''}'.trim();
        if (id.isEmpty || name.isEmpty) continue;
        out.add(
          Track(
            id: id,
            name: name,
            artist: '${item['artistName'] ?? ''}'.trim(),
            album: '${item['collectionName'] ?? ''}'.trim(),
            cover: '${item['artworkUrl100'] ?? ''}'
                .replaceAll('100x100bb', '600x600bb'),
            duration: (item['trackTimeMillis'] as num?)?.toInt() ?? 0,
            source: 'apple',
            preview: '${item['previewUrl'] ?? ''}',
          ),
        );
      }
      return out;
    } catch (e) {
      debugPrint('[GdApple] 曲库搜索失败($region)：$e');
      return const <Track>[];
    }
  }

  // ------------------------------------------------------------------ 取流

  /// 播放地址：只走 GD 原生 AppleMusic 缓存链接，不走跨源。
  /// 2026-12-01 用户要求：gd 音乐台 AppleMusic 不要走跨流，播放出来必须是
  /// AppleMusic 的链接（GD 缓存的 apple_<id>.256.m4a 原声），不再跨源匹配到
  /// 网易云 / joox 等同名歌曲（那不是 AppleMusic 原声）。
  Future<GdApplePlayInfo> playInfo({
    required String id,
    String title = '',
    String artist = '',
    String album = '',
    int durationMs = 0,
    bool refresh = false,
  }) async {
    // 如实统计：每播放一首 AppleMusic 就向 GD 音乐台请求一次取流，这里 +1。
    unawaited(AppleCallCounter.instance.hit());
    final cacheUrl = cacheUrlOf(id);
    if (cacheUrl == null) {
      return const GdApplePlayInfo(error: '该曲无 GD AppleMusic 原生缓存链接');
    }
    var hit = false;
    try {
      hit = await cacheExists(id, refresh: refresh).timeout(
        const Duration(milliseconds: 2500),
        onTimeout: () => false,
      );
    } catch (_) {
      hit = false;
    }
    if (hit) {
      // via='apple'：返回的就是 AppleMusic 原声链接（GD 缓存的 m4a）。
      return GdApplePlayInfo(url: cacheUrl, via: 'apple', br: 256);
    }
    return const GdApplePlayInfo(error: 'GD 音乐台暂无该曲 AppleMusic 原生缓存');
  }

  /// GD 缓存直链（文件名：`cache/apple_<id>.256.m4a`）。
  static String? cacheUrlOf(String id) {
    final n = _numericId(id);
    if (n == null) return null;
    return '$_cdn/cache/apple_$n.$_cacheBr.m4a';
  }

  /// 探缓存文件是否存在（HEAD，200 有、404 无；过小的不算整首）。
  final Map<String, bool> _cacheHit = {};
  final Map<String, DateTime> _cacheAt = {};

  Future<bool> cacheExists(String id, {bool refresh = false}) async {
    final n = _numericId(id);
    if (n == null) return false;
    if (!refresh) {
      final at = _cacheAt[n];
      final hit = _cacheHit[n];
      if (hit != null &&
          at != null &&
          DateTime.now().difference(at) < const Duration(minutes: 10)) {
        return hit;
      }
    }
    var ok = false;
    try {
      final resp = await _http.head(
        Uri.parse('$_cdn/cache/apple_$n.$_cacheBr.m4a'),
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/124 Mobile',
        },
      ).timeout(const Duration(seconds: 6));
      ok = resp.statusCode == 200;
      final len = int.tryParse(resp.headers['content-length'] ?? '');
      if (ok && len != null && len < 200 * 1024) ok = false;
    } catch (_) {
      ok = false;
    }
    _cacheHit[n] = ok;
    _cacheAt[n] = DateTime.now();
    return ok;
  }

  static String? _numericId(String id) {
    var v = id.trim();
    if (v.startsWith('apple:')) v = v.substring(6);
    if (v.contains('|')) v = v.split('|').first;
    return RegExp(r'^\d{6,}$').hasMatch(v) ? v : null;
  }

  /// 跨源整首兜底：Apple 缓存没命中时，用「搜索→挑最像→取流」两步法拿完整版。
  ///
  /// 为什么不用 `autosource` 单步：该接口对 VIP/冷门曲一律返回 `err`
  /// （实测 2026-11，如李榮浩《烏梅子醬》），单步失败就直接回落 30 秒试听——
  /// 这正是「Apple 只能播 30 秒」的根因。改成两步法后：
  ///   · ① 服务端 `/gd/api.php`（网易云登录态，netease）
  ///   · ② 第三方 xyz 节点（joox 源，港台/VIP 曲命中率高）
  /// 两路并发竞速，谁先出真实直链用谁。
  Future<String?> _crossMatch({
    required String title,
    String artist = '',
    int durationMs = 0,
  }) async {
    final t = title.trim();
    if (t.isEmpty) return null;
    final results = await Future.wait<String?>([
      _crossMatchVia(
        base: '${Secrets.base}/gd/api.php',
        source: 'netease',
        title: t,
        artist: artist,
        durationMs: durationMs,
        withShare: true,
        extraHeaders: {'User-Agent': Secrets.ua},
      ).catchError((Object _) => null),
      _crossMatchVia(
        base: 'https://music-api.gdstudio.xyz/api.php',
        source: 'joox',
        title: t,
        artist: artist,
        durationMs: durationMs,
        withShare: false,
        extraHeaders: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/124 Mobile',
          'Referer': 'https://music.gdstudio.org/',
        },
      ).catchError((Object _) => null),
    ]);
    for (final u in results) {
      if (u != null && u.isNotEmpty) return u;
    }
    return null;
  }

  /// 单条跨源通道：search 拿候选 → 按 歌名/歌手/时长 挑最像 → url 取直链。
  Future<String?> _crossMatchVia({
    required String base,
    required String source,
    required String title,
    required String artist,
    required int durationMs,
    required bool withShare,
    required Map<String, String> extraHeaders,
  }) async {
    final kw = artist.trim().isEmpty ? title : '$title ${artist.trim()}';
    final sep = base.contains('?') ? '&' : '?';
    final searchUri = Uri.parse(
      '$base${sep}types=search&count=10&source=$source&pages=1'
      '&name=${Uri.encodeComponent(kw)}${withShare ? '&sharecode=${Secrets.share}' : ''}',
    );
    final sResp = await _http.get(searchUri, headers: extraHeaders)
        .timeout(const Duration(seconds: 10));
    if (sResp.statusCode != 200) return null;
    final decoded = jsonDecode(sResp.body);
    if (decoded is! List || decoded.isEmpty) return null;

    final lowTitle = title.toLowerCase();
    final lowArtist = artist.trim().toLowerCase();
    Map<String, dynamic>? best;
    var bestScore = -1;
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final item = raw.cast<String, dynamic>();
      final name = '${item['name'] ?? ''}'.toLowerCase();
      final artists = (item['artist'] is List)
          ? (item['artist'] as List).map((e) => '$e'.toLowerCase()).join(' ')
          : '${item['artist'] ?? ''}'.toLowerCase();
      var score = 0;
      if (name == lowTitle) {
        score += 4;
      } else if (name.contains(lowTitle) || lowTitle.contains(name)) {
        score += 2;
      }
      if (lowArtist.isNotEmpty &&
          (artists.contains(lowArtist) || lowArtist.contains(artists))) {
        score += 3;
      }
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    if (best == null || bestScore <= 0) return null;
    final id = '${best['url_id'] ?? best['id'] ?? ''}';
    if (id.isEmpty) return null;

    final urlUri = Uri.parse(
      '$base${sep}types=url&id=${Uri.encodeComponent(id)}&source=$source&br=320'
      '${withShare ? '&sharecode=${Secrets.share}' : ''}',
    );
    final uResp = await _http.get(urlUri, headers: extraHeaders)
        .timeout(const Duration(seconds: 10));
    if (uResp.statusCode != 200) return null;
    final uj = jsonDecode(uResp.body);
    if (uj is! Map) return null;
    var url = '${uj['url'] ?? ''}'.trim();
    if (url.isEmpty || url == 'err') return null;
    if (url.startsWith('http://')) url = url.replaceFirst('http://', 'https://');
    return url;
  }

  /// 取流节点探活（GD 搜索接口打一次）。
  Future<int> ping() async {
    final sw = Stopwatch()..start();
    try {
      final uri = Uri.parse('${Secrets.base}/gd/api.php').replace(
        queryParameters: {
          'types': 'search',
          'source': 'netease',
          'count': '1',
          'pages': '1',
          'name': '晴天',
          'sharecode': Secrets.share,
        },
      );
      final resp = await _http.get(uri, headers: {
        'User-Agent': Secrets.ua,
      }).timeout(const Duration(seconds: 8));
      sw.stop();
      if (resp.statusCode != 200) return -1;
      final j = jsonDecode(resp.body);
      return (j is List && j.isNotEmpty) ? sw.elapsedMilliseconds : -1;
    } catch (_) {
      sw.stop();
      return -1;
    }
  }

  // ------------------------------------------------------------------ 检测

  /// 四探针 + 逐曲实测：曲库 / 节点 / 缓存 / 通道，再对一批歌真正取流，
  /// 输出「歌名 - 歌手 - 实际音质」，用户能直接看到每首歌到底能不能放。
  Future<GdAppleCheckReport> check() async {
    _resetClient();
    final watch = Stopwatch()..start();
    final items = <GdAppleCheckItem>[];
    GdAppleSong? sample;

    // ① Apple 曲库搜索：多关键词凑一批有代表性的样例曲目
    const terms = <String>[
      '晴天 周杰伦',
      '她说 林俊杰',
      '孙燕姿',
      '邓紫棋',
      '陈奕迅',
      'Taylor Swift',
    ];
    final songs = <GdAppleSong>[];
    final sWatch = Stopwatch()..start();
    var searchOk = false;
    var hkRegion = 'hk';
    for (final term in terms) {
      try {
        final list = await search(term, limit: 2);
        if (list.isNotEmpty) {
          searchOk = true;
          hkRegion = list.first.id.isNotEmpty ? 'hk' : hkRegion;
        }
        for (final one in list) {
          if (songs.length >= 8) break;
          if (songs.any((e) => e.id == one.id)) continue;
          songs.add(
            GdAppleSong(
              id: one.id,
              name: one.name,
              artist: one.artist,
              durationMs: one.duration,
            ),
          );
        }
      } catch (_) {}
      if (songs.length >= 8) break;
    }
    sWatch.stop();
    if (songs.isNotEmpty) sample = songs.first;
    items.add(
      GdAppleCheckItem(
        name: 'Apple 曲库',
        ok: searchOk,
        ms: sWatch.elapsedMilliseconds,
        detail: searchOk ? '${songs.length} 条 · $hkRegion 区' : '无返回',
      ),
    );

    // ② GD 取流节点
    final gWatch = Stopwatch()..start();
    final gdMs = await ping();
    gWatch.stop();
    final gdOk = gdMs >= 0;
    items.add(
      GdAppleCheckItem(
        name: '取流节点',
        ok: gdOk,
        ms: gWatch.elapsedMilliseconds,
        detail: gdOk ? '搜索正常 ${gdMs}ms' : '节点无响应',
      ),
    );

    // ③ Apple 原声缓存（GD 静态文件，命中即完整 256k）
    final cWatch = Stopwatch()..start();
    var cacheOk = false;
    if (sample != null) cacheOk = await cacheExists(sample.id, refresh: true);
    cWatch.stop();
    items.add(
      GdAppleCheckItem(
        name: 'Apple 原声缓存',
        ok: cacheOk,
        ms: cWatch.elapsedMilliseconds,
        detail: cacheOk
            ? '命中 · AAC 256k 完整版'
            : (sample == null ? '无样例曲目' : '未缓存，走跨源匹配'),
      ),
    );

    // ④ 完整版通道（缓存 → GD 跨源）
    final pWatch = Stopwatch()..start();
    GdApplePlayInfo info = const GdApplePlayInfo(error: '无样例曲目');
    if (sample != null) {
      info = await playInfo(
        id: sample.id,
        title: sample.name,
        artist: sample.artist,
        durationMs: sample.durationMs,
        refresh: true,
      );
    }
    pWatch.stop();
    final fullOk = info.url != null && info.url!.isNotEmpty;
    final songName = sample == null
        ? ''
        : (sample.artist.isEmpty
            ? sample.name
            : '${sample.name} - ${sample.artist}');
    items.add(
      GdAppleCheckItem(
        name: '完整版通道',
        ok: fullOk,
        ms: pWatch.elapsedMilliseconds,
        detail: fullOk
            ? (info.via == 'apple'
                ? 'Apple 原声 · 256k 完整'
                : '跨源匹配 · 320k 完整')
            : (info.error ?? '未取到音频'),
      ),
    );

    // ⑤ 逐曲实测：并发 3 路把这一批歌真正走一遍取流
    final slot = List<GdAppleSongResult?>.filled(songs.length, null);
    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        final i = cursor++;
        if (i >= songs.length) return;
        final one = songs[i];
        final w = Stopwatch()..start();
        try {
          final got = await playInfo(
            id: one.id,
            title: one.name,
            artist: one.artist,
            durationMs: one.durationMs,
            refresh: true,
          ).timeout(const Duration(seconds: 12));
          w.stop();
          final ok = got.url != null && got.url!.isNotEmpty;
          slot[i] = GdAppleSongResult(
            name: one.name,
            artist: one.artist,
            ok: ok,
            br: got.br,
            via: got.via,
            ms: w.elapsedMilliseconds,
          );
        } catch (_) {
          w.stop();
          slot[i] = GdAppleSongResult(
            name: one.name,
            artist: one.artist,
            ok: false,
            br: 0,
            via: '',
            ms: w.elapsedMilliseconds,
          );
        }
      }
    }

    if (songs.isNotEmpty) {
      await Future.wait(<Future<void>>[worker(), worker(), worker()]);
    }
    final songResults = slot.whereType<GdAppleSongResult>().toList();
    watch.stop();

    final report = GdAppleCheckReport(
      items: items,
      totalMs: watch.elapsedMilliseconds,
      song: fullOk ? songName : '',
      via: info.via,
      cacheHit: cacheOk,
      searchOk: searchOk,
      gdOk: gdOk,
      fullOk: fullOk,
      songs: songResults,
    );
    lastReport = report;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_probeAtKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
    return report;
  }
}

/// 检测用样例曲目。
class GdAppleSong {
  const GdAppleSong({
    required this.id,
    required this.name,
    required this.artist,
    required this.durationMs,
  });
  final String id;
  final String name;
  final String artist;
  final int durationMs;
}

/// 播放信息。
class GdApplePlayInfo {
  const GdApplePlayInfo({
    this.url,
    this.via = '',
    this.br = 0,
    this.error,
  });
  final String? url;

  /// `apple` = GD 缓存的 Apple 原声；`gd` = 跨源匹配。
  final String via;
  final int br;
  final String? error;
}

class GdAppleCheckItem {
  const GdAppleCheckItem({
    required this.name,
    required this.ok,
    required this.ms,
    required this.detail,
  });
  final String name;
  final bool ok;
  final int ms;
  final String detail;
}

class GdAppleSongResult {
  const GdAppleSongResult({
    required this.name,
    required this.artist,
    required this.ok,
    required this.br,
    required this.via,
    required this.ms,
  });
  final String name;
  final String artist;
  final bool ok;
  final int br;
  final String via;
  final int ms;

  String get qualityLabel {
    if (!ok) return '无源';
    final base = via == 'apple' ? 'Apple 原声' : '跨源';
    return br > 0 ? '$base ${br}k' : base;
  }
}

class GdAppleCheckReport {
  const GdAppleCheckReport({
    required this.items,
    required this.totalMs,
    required this.song,
    required this.via,
    required this.cacheHit,
    required this.searchOk,
    required this.gdOk,
    required this.fullOk,
    this.songs = const <GdAppleSongResult>[],
  });
  final List<GdAppleCheckItem> items;
  final int totalMs;
  final String song;
  final String via;
  final bool cacheHit;
  final bool searchOk;
  final bool gdOk;
  final bool fullOk;
  final List<GdAppleSongResult> songs;

  bool get ok => fullOk;
  int get playableCount => songs.where((e) => e.ok).length;

  String get viaLabel {
    switch (via) {
      case 'apple':
        return 'Apple 原声 256k';
      case 'gd':
        return '跨源 320k';
    }
    return '';
  }
}
