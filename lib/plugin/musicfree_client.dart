import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/bundled_js.dart';
import '../core/js_sandbox.dart';

/// MusicFree 插件元信息（`__mfMetaOf()` 返回）。
class MfMeta {
  MfMeta({
    required this.platform,
    required this.version,
    required this.author,
    required this.sources,
    required this.supportedQualities,
  });

  final String platform;
  final String version;
  final String author;

  /// 聚合脚本声明的平台列表；单平台脚本通常为空，用 [platform] 兜底。
  final List<String> sources;
  final List<String> supportedQualities;

  bool get canSearch => true;
}

/// 客户端 MusicFree 插件执行器。
///
/// 与 [LxClient] 并行：落雪脚本用 `lx.request` / `__lxInvoke`；MusicFree
/// 插件是 CommonJS（`module.exports = {platform, search, getMediaSource…}`），
/// 由 prelude 注入的 `module`/`exports`/`__mfCall`/`__mfMetaOf` 驱动。
/// 沙箱里所有网络请求仍走 [JsSandbox] 的 http 桥，由 Dart 真实发出 ——
/// 脚本里的接口与 key 原样使用，不经过我们自己的服务端。
class MusicFreeClient {
  MusicFreeClient({required this.script, this.label = 'mf'});

  final String script;
  final String label;

  JsSandbox? _sandbox;
  Future<void>? _booting;
  bool _disposed = false;

  String name = 'MusicFree 插件';
  String version = '';
  String author = '';

  MfMeta? _meta;
  MfMeta? get meta => _meta;

  /// 这个插件覆盖的音源 id（归一后），如 qs / wy / qq …
  final Set<String> _sources = <String>{};
  Set<String> get sources => Set.unmodifiable(_sources);

  bool get isReady => _meta != null;

  /// 声明了指定音源之一？
  bool declaresAny(Iterable<String> ids) => ids.any(_sources.contains);

  Future<void> init() {
    final running = _booting;
    if (running != null) return running;
    final f = _initImpl().timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw MfException('MusicFree 沙箱初始化超时'),
    );
    _booting = f.whenComplete(() {
      _booting = null;
    });
    return _booting!;
  }

  Future<void> _initImpl() async {
    if (_disposed) throw MfException('插件已销毁');
    _sources.clear();
    final sandbox = JsSandbox(httpHandler: _httpBridge, debugLabel: label);
    await sandbox.boot();
    final prelude = await BundledJs.load('prelude');
    await sandbox.loadScriptAsync(prelude);
    // 用户变量（插件里 env.getUserVariables() 读）——MusicFree 汽水不需要，
    // 给空对象即可；将来若插件声明 userVariables 可在此注入。
    await sandbox.evaluateStringAsync('globalThis.__MF_VARS = {};');
    await sandbox.loadScriptAsync(script);

    final raw = await sandbox.evaluateStringAsync(
      'JSON.stringify(__mfMetaOf())',
    );
    MfMeta meta;
    try {
      final m = jsonDecode(raw) as Map;
      meta = MfMeta(
        platform: '${m['platform'] ?? ''}',
        version: '${m['version'] ?? ''}',
        author: '${m['author'] ?? ''}',
        sources: ((m['sources'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        supportedQualities: ((m['supportedQualities'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
      );
    } catch (e) {
      await sandbox.dispose();
      throw MfException('脚本不是标准 MusicFree 插件（__mfMetaOf 失败）：$e');
    }
    if (meta.platform.isEmpty && meta.sources.isEmpty) {
      await sandbox.dispose();
      throw MfException('插件未声明 platform / sources');
    }

    name = meta.platform.isNotEmpty ? meta.platform : 'MusicFree 插件';
    version = meta.version;
    author = meta.author;

    // 归一平台 → 音源 id。聚合脚本用 sources；单平台脚本用 platform 名映射。
    for (final s in meta.sources) {
      final id = normalizeSource(s);
      if (id.isNotEmpty) _sources.add(id);
    }
    if (_sources.isEmpty) {
      final id = normalizeSource(meta.platform);
      if (id.isNotEmpty) _sources.add(id);
    }

    _meta = meta;
    _sandbox = sandbox;
    debugPrint('[MF:$label] 就绪：$name v$version，源=${_sources.join('/')}');
  }

  /// 平台名 / 音源 id → 客户端统一 source id。
  static String normalizeSource(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return '';
    // 汽水：各种别名都并到 qs
    if (s == 'qs' ||
        s == 'sd' ||
        s == 'sd2' ||
        s == 'sd3' ||
        s == 'soda' ||
        s == 'qishui' ||
        s.contains('汽水') ||
        s.contains('开心汽水')) {
      return 'qs';
    }
    if (s == 'wy' || s == 'netease' || s.contains('网易')) return 'wy';
    if (s == 'qq' || s == 'tx' || s.contains('qq音乐') || s.contains('腾讯')) {
      return 'tx';
    }
    if (s == 'kg' || s.contains('酷狗')) return 'kg';
    if (s == 'kw' || s.contains('酷我')) return 'kw';
    if (s == 'mg' || s.contains('咪咕')) return 'mg';
    if (s == 'bili' || s == 'bilibili' || s.contains('哔哩')) return 'bili';
    // 已是标准短 id，原样保留
    if (RegExp(r'^[a-z]{2,8}$').hasMatch(s)) return s;
    return '';
  }

  Future<JsSandbox> _ensureSandbox() async {
    if (_disposed) throw MfException('插件已销毁');
    final existing = _sandbox;
    if (existing != null && existing.isBooted) return existing;
    await init();
    final s = _sandbox;
    if (s == null) throw MfException('插件沙箱不可用');
    return s;
  }

  /// 搜索：返回原始结果 list（每个元素是 Map：id/title/artist/artwork…）。
  Future<List<Map<String, dynamic>>> search(
    String kw, {
    int page = 1,
    String type = 'music',
  }) async {
    final sandbox = await _ensureSandbox();
    final r = await sandbox.callPlugin('search', [kw, page, type]);
    return _extractList(r);
  }

  /// 取流：返回可播放直链。
  Future<String?> getMediaSource(
    Map<String, dynamic> item,
    String quality,
  ) async {
    final sandbox = await _ensureSandbox();
    for (final q in _qualityCandidates(quality)) {
      try {
        final r = await sandbox.callPlugin(
          'getMediaSource',
          [item, q],
          timeout: const Duration(seconds: 8),
        );
        final url = _extractUrl(r);
        if (url != null && url.isNotEmpty) return url;
      } catch (e) {
        debugPrint('[MF:$label] getMediaSource/$q 失败：$e');
      }
    }
    return null;
  }

  Future<dynamic> getLyric(Map<String, dynamic> item) async {
    final sandbox = await _ensureSandbox();
    return sandbox.callPlugin('getLyric', [item]);
  }

  List<String> _qualityCandidates(String quality) {
    final declared = _meta?.supportedQualities ?? const <String>[];
    final base = switch (quality) {
      'standard' => '128k',
      'higher' => '192k',
      'highest' => '320k',
      'lossless' || 'alac' => 'flac',
      'hi_res' => 'hires',
      'spatial' || 'atmos' => 'atmos',
      'master' => 'master',
      _ => '320k',
    };
    final list = <String>[base, '320k', '128k'];
    if (declared.isNotEmpty) {
      final filtered = list.where(declared.contains).toList();
      if (filtered.isNotEmpty) return filtered.take(3).toList();
    }
    return list.take(3).toList();
  }

  List<Map<String, dynamic>> _extractList(dynamic r) {
    if (r is List) {
      return r.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    if (r is Map) {
      final data = r['data'] ?? r['list'] ?? r['songs'];
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      }
    }
    return const <Map<String, dynamic>>[];
  }

  String? _extractUrl(dynamic r) {
    String? raw;
    if (r is String) {
      raw = r;
    } else if (r is Map) {
      for (final k in ['url', 'data', 'src', 'link']) {
        final v = r[k];
        if (v is String && v.isNotEmpty) {
          raw = v;
          break;
        }
      }
    }
    if (raw == null || raw.isEmpty) return null;
    final hash = raw.lastIndexOf('#');
    if (hash > 0) raw = raw.substring(0, hash);
    return raw;
  }

  // ------------------------------------------------------------- HTTP 桥
  Future<Map<String, dynamic>> _httpBridge(
    Map<String, dynamic> options,
  ) async {
    final url = '${options['url'] ?? ''}';
    if (url.isEmpty) throw MfException('请求地址为空');
    final method = '${options['method'] ?? 'GET'}'.toUpperCase();
    final headers = <String, String>{};
    final rawHeaders = options['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) => headers['$k'] = '$v');
    }
    final wantsBytes = '${options['responseType'] ?? 'json'}' == 'arraybuffer';
    final body = options['data'];
    final timeoutMs = (options['timeout'] as num?)?.toInt() ?? 15000;

    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: timeoutMs)
      ..userAgent = headers['user-agent'] ?? headers['User-Agent'];
    try {
      final req = await client
          .openUrl(method, Uri.parse(url))
          .timeout(Duration(milliseconds: timeoutMs));
      headers.forEach((k, v) {
        if (k.toLowerCase() == 'user-agent') return;
        try {
          req.headers.set(k, v);
        } catch (_) {}
      });
      if (body != null && body != '') {
        final text = body is String ? body : jsonEncode(body);
        req.add(utf8.encode(text));
      }
      final resp = await req.close().timeout(Duration(milliseconds: timeoutMs));
      final outHeaders = <String, String>{};
      resp.headers.forEach((k, v) => outHeaders[k.toLowerCase()] = v.join(','));
      final bytes = await resp
          .fold<List<int>>(<int>[], (p, e) => p..addAll(e))
          .timeout(Duration(milliseconds: timeoutMs));
      if (wantsBytes) {
        return {
          'status': resp.statusCode,
          'headers': outHeaders,
          'body': '',
          'bodyBase64': base64Encode(bytes),
        };
      }
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.contains('\uFFFD')) {
        try {
          text = utf8.decode(bytes);
        } catch (_) {}
      }
      return {'status': resp.statusCode, 'headers': outHeaders, 'body': text};
    } finally {
      client.close(force: true);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final s = _sandbox;
    _sandbox = null;
    if (s != null) {
      try {
        await s.dispose();
      } catch (_) {}
    }
  }
}

class MfException implements Exception {
  MfException(this.message);
  final String message;
  @override
  String toString() => message;
}
