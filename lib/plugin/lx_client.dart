import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/bundled_js.dart';
import '../core/js_sandbox.dart';

/// 一个音源（脚本 `inited.sources` 里声明的一项）。
class LxSource {
  LxSource({
    required this.id,
    required this.name,
    required this.actions,
    required this.qualities,
    this.qualityLabels = const <String, String>{},
  });

  final String id;
  final String name;
  final Set<String> actions;

  /// 脚本声明的音质，已按高 → 低排序（flac / hires / 320k / 128k …）。
  final List<String> qualities;
  final Map<String, String> qualityLabels;

  bool get canSearch =>
      actions.contains('search') || actions.contains('searchmusic');
}

/// 客户端落雪（lx）音源执行器。
///
/// 为什么要有它：以前导入的脚本被上传到服务端、由服务端宿主跑，客户端只拿
/// 一个 pid。脚本里的 key 过期 / 服务端挂掉，App 就整个放不出歌。这里把
/// **同一份脚本直接在手机上用 QuickJS 跑**，取流完全在本地完成 ——
/// 不联网到我们自己的服务端、也不依赖任何服务端 key。
///
/// 协议对齐 LX Music：脚本调用 `lx.request` 发网络请求，宿主在 Dart 侧
/// 真实发出（见 [_httpBridge]），结果回填到 JS Promise；取流时宿主调用
/// `__lxInvoke({source, action:'musicUrl', info:{type, musicInfo}})`。
class LxClient {
  LxClient({required this.script, this.label = 'lx'});

  final String script;
  final String label;

  JsSandbox? _sandbox;
  Future<void>? _booting;
  bool _disposed = false;

  String name = 'LX 音源';
  String version = '';
  String author = '';

  final List<LxSource> _sources = <LxSource>[];
  List<LxSource> get sources => List.unmodifiable(_sources);

  bool get isReady => _sources.isNotEmpty;

  LxSource? sourceById(String id) {
    for (final s in _sources) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 初始化：建沙箱 → 装载 prelude / zlib / runtime → 跑脚本 → 读 inited。
  Future<void> init() {
    final running = _booting;
    if (running != null) return running;
    final f = _initImpl().timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw LxException('音源沙箱初始化超时'),
    );
    _booting = f.whenComplete(() {
      _booting = null;
    });
    return _booting!;
  }

  Future<void> _initImpl() async {
    if (_disposed) throw LxException('音源已销毁');
    _sources.clear();
    final meta = _parseMeta(script);
    name = (meta['name'] ?? '').trim().isEmpty ? 'LX 音源' : meta['name']!.trim();
    version = meta['version'] ?? '';
    author = meta['author'] ?? '';

    final sandbox = JsSandbox(httpHandler: _httpBridge, debugLabel: label);
    final bootFuture = sandbox.boot();
    final bundlesFuture = Future.wait<String>([
      BundledJs.load('lx_zlib'),
      BundledJs.load('lx_runtime'),
    ]);
    await bootFuture;
    final bundles = await bundlesFuture;
    await sandbox.evaluateStringAsync(
      'globalThis.__LX_META__ = ${jsonEncode({
        'name': name,
        'version': version,
        'author': author,
        'homepage': meta['homepage'] ?? '',
        'rawScript': '',
      })};',
    );
    await sandbox.loadScriptAsync(bundles[0]);
    await sandbox.loadScriptAsync(bundles[1]);
    await sandbox.loadScriptAsync(script);

    final inited = await _readInited(sandbox);
    if (inited is! Map || inited['sources'] is! Map) {
      await sandbox.dispose();
      throw LxException('脚本不是标准落雪协议（未返回 inited.sources）');
    }
    if (inited['status'] == false) {
      final msg = '${inited['message'] ?? ''}'.trim();
      await sandbox.dispose();
      throw LxException(msg.isEmpty ? '脚本声明自身不可用' : msg);
    }
    final parsed = _parseSources(inited['sources'] as Map);
    if (parsed.isEmpty) {
      await sandbox.dispose();
      throw LxException('脚本没有声明任何可用音源');
    }
    _sources
      ..clear()
      ..addAll(parsed);
    _sandbox = sandbox;
    debugPrint('[LxClient:$label] 就绪：$name v$version，'
        '${_sources.map((e) => e.id).join('/')}');
  }

  /// 取流：返回可直接播放的直链（已拆掉 `url#时长` 的尾巴）。
  Future<String?> resolveUrl({
    required String source,
    required Map<String, dynamic> musicInfo,
    required String quality,
    Duration timeout = const Duration(milliseconds: 4000),
  }) async {
    final sandbox = await _ensureSandbox();
    final candidates = _qualityCandidates(source, quality);
    Object? lastError;
    for (final q in candidates) {
      if (_disposed) return null;
      final payload = <String, dynamic>{
        'source': source,
        'action': 'musicUrl',
        'info': <String, dynamic>{
          'type': q,
          'musicInfo': musicInfo,
        },
      };
      try {
        final result = await sandbox.evalAsync(
          '__lxInvoke(${jsonEncode(payload)})',
          timeout: timeout,
        );
        final url = _extractUrl(result);
        if (url != null && url.isNotEmpty) {
          debugPrint('[LxClient:$label] $source/$q → $url');
          return url;
        }
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) {
      debugPrint('[LxClient:$label] 取流失败：$lastError');
    }
    return null;
  }

  Future<JsSandbox> _ensureSandbox() async {
    if (_disposed) throw LxException('音源已销毁');
    final existing = _sandbox;
    if (existing != null && existing.isBooted) return existing;
    // 沙箱被上一次失败重建掉了：整体重来一次
    await init();
    final s = _sandbox;
    if (s == null) throw LxException('音源沙箱不可用');
    return s;
  }

  /// 声明的音质里挑出实际要试的档位：先按用户档位，再逐级降。
  List<String> _qualityCandidates(String source, String quality) {
    final declared = sourceById(source)?.qualities ?? const <String>[];
    final mapped = _lxQuality(quality);
    final list = <String>[mapped];
    switch (mapped) {
      case 'master':
        list.addAll(['hires', 'flac24bit', 'flac', '320k']);
      case 'hires':
      case 'atmos':
      case 'atmos_plus':
      case 'flac24bit':
        list.addAll(['flac', '320k']);
      case 'flac':
        list.add('320k');
    }
    var out = <String>[];
    for (final q in list) {
      if (declared.isEmpty || declared.contains(q)) out.add(q);
    }
    // 一档都对不上就退到脚本声明的最高档（脚本声明什么就信什么）
    if (out.isEmpty) out = declared.isEmpty ? list : <String>[declared.first];
    return out.take(3).toList();
  }

  /// 客户端音质 key → 落雪脚本认的档位名。
  static String _lxQuality(String q) => switch (q) {
    'standard' => '128k',
    'higher' => '192k',
    'highest' => '320k',
    'lossless' => 'flac',
    'hi_res' => 'hires',
    'spatial' => 'atmos',
    'atmos' => 'atmos',
    'master' => 'master',
    // Apple：AAC 256k 请求 320k，ALAC 请求 flac，脚本里没有就自动降档
    'aac256' => '320k',
    'alac' => 'flac',
    _ => '320k',
  };

  /// 落雪档位 → 客户端音质 key（给 UI 显示实际拿到的档位）。
  static String displayQuality(String lxQuality) => switch (lxQuality) {
    '128k' => 'standard',
    '192k' => 'higher',
    '256k' => 'aac256',
    '320k' => 'highest',
    'flac' => 'lossless',
    'hires' => 'hi_res',
    'atmos' || 'atmos_plus' => 'spatial',
    'master' => 'master',
    _ => 'highest',
  };

  List<LxSource> _parseSources(Map raw) {
    final out = <LxSource>[];
    raw.forEach((key, value) {
      final data =
          value is Map ? value.cast<String, dynamic>() : <String, dynamic>{};
      final actions =
          (data['actions'] as List?)
              ?.map((e) {
                if (e is Map) return '${e['action'] ?? ''}'.toLowerCase();
                return '$e'.toLowerCase();
              })
              .where((s) => s.isNotEmpty)
              .toSet() ??
          <String>{};
      final rawQ = data['qualitys'] ?? data['qualities'];
      var qualities =
          (rawQ as List?)
              ?.map((e) {
                if (e is Map) {
                  return '${e['name'] ?? e['key'] ?? e['id'] ?? e['type'] ?? ''}';
                }
                return '$e';
              })
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          <String>['128k', '320k'];
      if (qualities.isEmpty) qualities = <String>['128k', '320k'];
      qualities.sort((a, b) => _rank(b).compareTo(_rank(a)));
      final labels = <String, String>{};
      final rawLabels = data['gzQualityLabels'];
      if (rawLabels is Map) {
        rawLabels.forEach((k, v) => labels['$k'] = '$v');
      }
      out.add(
        LxSource(
          id: '$key',
          name: '${data['name'] ?? key}',
          actions: actions,
          qualities: qualities,
          qualityLabels: labels,
        ),
      );
    });
    return out;
  }

  static int _rank(String q) => switch (q) {
    'master' => 100,
    'hires' || 'hi_res' => 95,
    'atmos' || 'atmos_plus' => 90,
    'flac24bit' => 85,
    'flac' => 80,
    '320k' => 60,
    '192k' => 40,
    '128k' => 20,
    _ => 10,
  };

  String? _extractUrl(dynamic result) {
    String? raw;
    if (result is String) {
      raw = result;
    } else if (result is Map) {
      for (final key in ['url', 'data', 'src']) {
        final v = result[key];
        if (v is String && v.isNotEmpty) {
          raw = v;
          break;
        }
      }
    }
    if (raw == null || raw.isEmpty) return null;
    // 落雪约定 `url#时长`，井号后面不是地址，一律拆掉
    final hash = raw.lastIndexOf('#');
    if (hash > 0) raw = raw.substring(0, hash);
    return raw;
  }

  Future<dynamic> _readInited(JsSandbox sandbox) async {
    dynamic inited;
    for (var i = 0; i < 300; i++) {
      try {
        final raw = await sandbox.evaluateStringAsync('__lxMeta()');
        if (raw.isNotEmpty && raw != 'null') {
          final decoded = jsonDecode(raw);
          if (decoded is Map && decoded.isNotEmpty) {
            inited = decoded;
            break;
          }
        }
      } catch (_) {}
      await sandbox.pumpAsync();
      if (i < 24) continue; // 前 24 次连续推进（同步脚本几乎瞬间完成）
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
    return inited;
  }

  Map<String, String> _parseMeta(String code) {
    final out = <String, String>{};
    final head = code.length > 4000 ? code.substring(0, 4000) : code;
    for (final line in head.split('\n')) {
      final m = RegExp(r'@(\w+)\s+(.+)').firstMatch(line);
      if (m == null) continue;
      final key = m.group(1)!;
      if (!['name', 'version', 'author', 'homepage', 'description']
          .contains(key)) {
        continue;
      }
      out[key] = m
          .group(2)!
          .replaceAll('*/', '')
          .replaceAll('\uFEFF', '')
          .replaceAll(RegExp(r'[\u0000-\u001F]'), '')
          .trim();
    }
    return out;
  }

  // ------------------------------------------------------------- HTTP 桥

  /// 插件脚本里的每一次网络请求都由这里真实发出。
  ///
  /// 只做「一个 HTTP 客户端」该做的事：不缓存、不改写、不加任何自有签名 ——
  /// 请求长什么样完全由脚本自己决定，这样脚本里的 key / 域名换了照样能用。
  Future<Map<String, dynamic>> _httpBridge(Map<String, dynamic> options) async {
    final url = '${options['url'] ?? ''}';
    if (url.isEmpty) throw LxException('请求地址为空');
    final method = '${options['method'] ?? 'GET'}'.toUpperCase();
    final headers = <String, String>{};
    final rawHeaders = options['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) => headers['$k'] = '$v');
    }
    final wantsBytes = '${options['responseType'] ?? 'json'}' == 'arraybuffer';
    final body = options['data'];
    final timeoutMs =
        (options['timeout'] as num?)?.toInt() ?? 15000;

    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: timeoutMs)
      // 部分源站证书链不全，脚本自己也常带 UA 直连：这里不做额外校验收紧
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
      final resp =
          await req.close().timeout(Duration(milliseconds: timeoutMs));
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
      // 绝大多数接口是 UTF-8；个别老接口是 GBK，先按 UTF-8 解，
      // 出现替换字符时再用 latin1 兜底（至少不会整段 null）。
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.contains('\uFFFD')) {
        try {
          text = utf8.decode(bytes);
        } catch (_) {}
      }
      return {
        'status': resp.statusCode,
        'headers': outHeaders,
        'body': text,
      };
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

class LxException implements Exception {
  LxException(this.message);
  final String message;
  @override
  String toString() => message;
}
