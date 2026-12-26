import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/models.dart';
import 'theme.dart';

/// 车机扫码登录：拉取汽水登录二维码，轮询扫码状态。
class LoginScreen extends StatefulWidget {
  final void Function(QsAccount) onLoggedIn;
  const LoginScreen({super.key, required this.onLoggedIn});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  Uint8List? _qr;
  String? _key;
  bool _loading = true;
  String _status = '正在获取二维码…';
  Timer? _timer;
  DateTime? _startedAt;
  bool _finishing = false;
  int _errStreak = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// [attempt] 是内部自动重试计数：出码偶发失败（上游抖动 / 退出重登竞态）
  /// 时自动用新 key 重拉，不让用户卡在「二维码获取失败」。最多重试 3 次。
  Future<void> _start({int attempt = 0}) async {
    _timer?.cancel();
    _finishing = false;
    _errStreak = 0;
    setState(() {
      _loading = true;
      _status = attempt == 0 ? '正在获取二维码…' : '二维码获取失败，正在重试…';
      _qr = null;
    });
    final s = await Api.qrStart();
    if (!mounted) return;
    Uint8List? bytes;
    final img = s.image;
    if (img != null && img.startsWith('data:image')) {
      try {
        bytes = base64Decode(img.split(',').last);
      } catch (_) {}
    }
    if (bytes == null && attempt < 3) {
      // 指数退避后再拉一次；每次都走服务端全新的出码流程，避免拿到旧码。
      await Future<void>.delayed(Duration(milliseconds: 350 * (attempt + 1)));
      if (!mounted) return;
      return _start(attempt: attempt + 1);
    }
    setState(() {
      _qr = bytes;
      _key = s.key;
      _loading = false;
      _status = bytes == null ? '二维码获取失败，请点刷新' : '等待扫码';
    });
    _startedAt = DateTime.now();
    if (s.key != null && bytes != null) _poll();
  }

  /// 扫码完成立即识别：每轮都先读服务端真实账号态（不看本地缓存），
  /// 抖音扫码确认后 3002 已写入会话，即使二维码因网关自愈重启失效，
  /// 也能当场识别登录，不用退出再进页面才识别。
  void _finish(Timer t, QsAccount acc) {
    if (_finishing) return;
    _finishing = true;
    t.cancel();
    _timer?.cancel();
    setState(() => _status = '登录成功，正在同步账号…');
    widget.onLoggedIn(acc);
  }

  void _poll() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) async {
      final key = _key;
      if (key == null || _finishing) return;
      if (_startedAt != null &&
          DateTime.now().difference(_startedAt!) > const Duration(minutes: 3)) {
        t.cancel();
        if (mounted) setState(() => _status = '二维码已过期，请刷新');
        return;
      }
      // 真实登录态优先：扫码确认后立刻识别，不依赖当前 key 的轮询结果。
      final live = await Api.accountLive();
      if (!mounted) return;
      if (live.loggedIn) {
        final acc = await Api.account();
        if (!mounted) return;
        _finish(t, acc.loggedIn ? acc : live);
        return;
      }
      final st = await Api.qrCheck(key);
      if (!mounted || _finishing) return;
      switch (st) {
        case 'confirmed':
          final acc = await Api.account();
          if (!mounted) return;
          _finish(t, acc.loggedIn ? acc : live);
          break;
        case 'scanned':
          _errStreak = 0;
          setState(() => _status = '已扫码，请在手机上确认登录');
          break;
        case 'expired':
          // 网关自愈重启会清空进程内待扫码队列：自动换新码，不必手动刷新。
          _start();
          break;
        case 'error':
          _errStreak++;
          if (_errStreak >= 6) _start();
          break;
        default:
          _errStreak = 0;
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C0C0E),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('扫码登录', style: TextStyle(fontSize: 16)),
        centerTitle: true,
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.35),
            radius: 1.1,
            colors: [Color(0xFF16241D), Color(0xFF0C0C0E)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 18),
              const Text('登录汽水音乐账号',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              const Text('用手机抖音 App 扫码',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: Bubble.textDim, height: 1.6)),
              const SizedBox(height: 30),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 40,
                      offset: const Offset(0, 12),
                    )
                  ],
                ),
                child: SizedBox(
                  width: 200,
                  height: 200,
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(
                              color: Color(0xFF5B5FA6), strokeWidth: 2.5))
                      : _qr == null
                          ? const Center(
                              child: Icon(Icons.qr_code_2_rounded,
                                  size: 64, color: Color(0x33000000)))
                          : Image.memory(_qr!, fit: BoxFit.contain,
                              gaplessPlayback: true),
                ),
              ),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_loading || _status == '等待扫码')
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Bubble.accent),
                      )
                    else
                      Icon(Icons.circle, size: 8, color: Bubble.accent),
                    const SizedBox(width: 8),
                    Text(_status,
                        style: const TextStyle(fontSize: 12.5, color: Colors.white)),
                  ],
                ),
              ),
              const SizedBox(height: 26),
              TextButton.icon(
                onPressed: () => _start(),
                icon: Icon(Icons.refresh_rounded, size: 16, color: Bubble.accent),
                label: Text('刷新二维码',
                    style: TextStyle(fontSize: 13, color: Bubble.accent)),
              ),
              const Spacer(),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 40),
                child: Text(
                  '用抖音扫码仅用于同步你的汽水账号推荐与歌单，不会上传任何个人数据到第三方。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: Color(0x55FFFFFF), height: 1.7),
                ),
              ),
              const SizedBox(height: 26),
            ],
          ),
        ),
      ),
    );
  }
}
