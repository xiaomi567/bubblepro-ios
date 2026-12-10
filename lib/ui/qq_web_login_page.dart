import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/api.dart';

/// QQ 音乐歌单扫码登录：内嵌官方 y.qq.com 网页（扫码 / 手机号验证码）。
///
/// 移植自栖音音乐的 QQ 音乐登录方式。QQ 音乐登录凭据不在 Cookie 的
/// `userid/token` 上，而是 `uin` + `qm_keyst`，并分散在 `.qq.com` 各子域，
/// 所以这里登录成功后把多个域的 Cookie 合并，交给服务端 /api/qyjh/save
/// 保存，供云端歌单 / 无损取流复用同一份登录态。
class QqWebLoginPage extends StatefulWidget {
  /// UI 平台标识（固定 tx）。
  final String source;
  final Future<void> Function() onDone;
  const QqWebLoginPage({
    super.key,
    required this.source,
    required this.onDone,
  });

  @override
  State<QqWebLoginPage> createState() => _QqWebLoginPageState();
}

class _QqWebLoginPageState extends State<QqWebLoginPage> {
  static const Color _brand = Color(0xFF31C27C);

  static const String _pcUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  static const String _mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  static const List<String> _cookieUrls = <String>[
    'https://y.qq.com/',
    'https://i.y.qq.com/',
    'https://u.y.qq.com/',
    'https://c.y.qq.com/',
    'https://music.qq.com/',
    'https://qq.com/',
    'https://ptlogin2.qq.com/',
    'https://ssl.ptlogin2.qq.com/',
    'https://graph.qq.com/',
  ];

  InAppWebViewController? _controller;
  bool _desktopUa = true;
  double _progress = 0;
  bool _saving = false;
  bool _autoSaved = false;
  bool _detected = false;
  String? _hint;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      if (!_detected) unawaited(_checkLogin());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _progress = 0;
      _hint = null;
    });
    try {
      await _controller?.loadUrl(
        urlRequest: URLRequest(url: WebUri('https://y.qq.com/')),
      );
    } catch (_) {}
  }

  Future<void> _toggleUa() async {
    setState(() => _desktopUa = !_desktopUa);
    try {
      await _controller?.setSettings(
        settings: InAppWebViewSettings(userAgent: _desktopUa ? _pcUa : _mobileUa),
      );
    } catch (_) {}
    await _reload();
  }

  /// 把各子域 Cookie 合并成 `k=v; k=v`（大小写不敏感去重）。
  Future<String> _collectCookie() async {
    final jar = <String, String>{};
    void put(String key, String value) {
      final k = key.trim();
      final v = value.trim();
      if (k.isEmpty || v.isEmpty) return;
      if (k.toLowerCase().startsWith('__')) return;
      final lower = k.toLowerCase();
      if (jar.keys.any((e) => e.toLowerCase() == lower)) return;
      jar[k] = v;
    }

    for (final url in _cookieUrls) {
      try {
        final list = await CookieManager.instance().getCookies(url: WebUri(url));
        for (final c in list) {
          put(c.name, c.value);
        }
      } catch (_) {}
    }
    try {
      final raw = await _controller?.evaluateJavascript(source: 'document.cookie');
      if (raw is String && raw.trim().isNotEmpty) {
        for (final part in raw.split(';')) {
          final i = part.indexOf('=');
          if (i <= 0) continue;
          put(part.substring(0, i), part.substring(i + 1));
        }
      }
    } catch (_) {}
    return jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  String _cookie(String raw, String key) {
    if (raw.isEmpty) return '';
    for (final part in raw.split(';')) {
      final i = part.indexOf('=');
      if (i <= 0) continue;
      if (part.substring(0, i).trim().toLowerCase() == key.toLowerCase()) {
        final v = part.substring(i + 1).trim();
        if (v.isNotEmpty) return v;
      }
    }
    return '';
  }

  String _qqUin(String ck) {
    final raw = _cookie(ck, 'uin').isNotEmpty
        ? _cookie(ck, 'uin')
        : _cookie(ck, 'wxuin');
    return raw.replaceAll(RegExp(r'^[oO]'), '').replaceAll(RegExp(r'\D'), '');
  }

  bool _looksValid(String raw) =>
      _qqUin(raw).isNotEmpty &&
      (_cookie(raw, 'qm_keyst').isNotEmpty ||
          _cookie(raw, 'qqmusic_key').isNotEmpty);

  Future<void> _checkLogin({bool manual = false}) async {
    if (_saving) return;
    final raw = await _collectCookie();
    final ok = _looksValid(raw);
    if (ok != _detected && mounted) {
      setState(() {
        _detected = ok;
        if (ok) _hint = null;
      });
    }
    if (ok && !_autoSaved && !_saving) {
      _autoSaved = true;
      Future<void>.delayed(const Duration(milliseconds: 1200), () {
        if (mounted && !_saving) unawaited(_save(auto: true));
      });
    }
    if (manual && !ok && mounted) {
      setState(() => _hint = '还没检测到登录态：请先在页面上完成扫码或验证码登录');
    }
  }

  Future<void> _save({bool auto = false}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _hint = null;
    });
    try {
      final raw = await _collectCookie();
      if (raw.trim().isEmpty) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _hint = '没读到任何凭据：请先在网页上完成扫码或验证码登录';
        });
        return;
      }
      if (!_looksValid(raw)) {
        setState(() => _saving = false);
        if (auto) return;
        final go = await _confirmForce();
        if (go != true || !mounted) return;
        setState(() => _saving = true);
      }
      final uin = _qqUin(raw);
      final r = await Api.cloudSaveCookie(widget.source, raw, uid: uin);
      if (r == null || r['ok'] != true) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _hint = '保存失败：${r?['error'] ?? '网络异常，请重试'}';
        });
        return;
      }
      if (!mounted) return;
      await widget.onDone();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _hint = '保存失败：$e';
      });
    }
  }

  Future<bool?> _confirmForce() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141915),
        title: const Text('没识别到登录态',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: const Text(
          '没从网页里找到 QQ 音乐登录凭据（uin / qm_keyst），可能还没登录成功。\n'
          '仍然保存当前凭据吗？',
          style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续登录'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: _brand),
            child: const Text('仍然保存'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF16241D), Color(0xFF0A0A0C)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: Row(
                  children: [
                    _circleButton(Icons.arrow_back_rounded,
                        () => Navigator.of(context).maybePop()),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('QQ音乐登录',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800)),
                          SizedBox(height: 2),
                          Text('用 QQ 音乐 App 扫码，或切到「手机号验证码」登录',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: Color(0x99FFFFFF), fontSize: 11)),
                        ],
                      ),
                    ),
                    _circleButton(
                      _desktopUa ? Icons.smartphone_rounded : Icons.desktop_windows_rounded,
                      _toggleUa,
                    ),
                    const SizedBox(width: 8),
                    _circleButton(Icons.refresh_rounded, _reload),
                  ],
                ),
              ),
              SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  minHeight: 2,
                  backgroundColor: Colors.transparent,
                  valueColor: const AlwaysStoppedAnimation<Color>(_brand),
                ),
              ),
              Expanded(
                child: Stack(
                  children: [
                    InAppWebView(
                      initialUrlRequest:
                          URLRequest(url: WebUri('https://y.qq.com/')),
                      initialSettings: InAppWebViewSettings(
                        userAgent: _pcUa,
                        javaScriptEnabled: true,
                        domStorageEnabled: true,
                        thirdPartyCookiesEnabled: true,
                        sharedCookiesEnabled: true,
                        supportMultipleWindows: false,
                        mediaPlaybackRequiresUserGesture: false,
                      ),
                      onWebViewCreated: (c) => _controller = c,
                      onProgressChanged: (_, int progress) {
                        if (mounted) setState(() => _progress = progress / 100);
                      },
                      onLoadStop: (_, _) => unawaited(_checkLogin()),
                    ),
                    if (_hint != null)
                      Positioned(
                        top: 12,
                        left: 16,
                        right: 16,
                        child: _banner(_hint!),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
                decoration: const BoxDecoration(
                  color: Color(0xFF141915),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _detected
                                    ? Icons.check_circle_rounded
                                    : Icons.info_outline_rounded,
                                size: 15,
                                color: _detected ? _brand : Colors.white70,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                _detected ? '已登录，正在同步歌单…' : '扫码 / 验证码登录后自动识别',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _detected ? _brand : Colors.white,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            '凭据只用于读取你自己的云端歌单',
                            style: TextStyle(fontSize: 10.5, color: Color(0x99FFFFFF)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: _saving ? null : _save,
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(22),
                          gradient: const LinearGradient(
                            colors: [_brand, Color(0xFF0A8F49)],
                          ),
                        ),
                        child: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Text('完成登录',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _circleButton(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.08),
        ),
        child: Icon(icon, size: 19, color: Colors.white),
      ),
    );
  }

  Widget _banner(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1C232C),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Text(text,
          style: const TextStyle(color: Colors.white, fontSize: 11.5)),
    );
  }
}
