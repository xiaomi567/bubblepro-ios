import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/models.dart';

/// 汽水音乐账号页（对齐栖音「汽水音乐账号」浅色版式）：
/// 头像 + 昵称 + 已登录；账号管理卡片：登录成功 / 刷新账号状态 / 重新登录 / 退出登录。
class QsAccountPage extends StatefulWidget {
  final QsAccount account;
  final Future<void> Function() onLogin;
  final void Function(QsAccount) onChanged;

  const QsAccountPage({
    super.key,
    required this.account,
    required this.onLogin,
    required this.onChanged,
  });

  @override
  State<QsAccountPage> createState() => _QsAccountPageState();
}

class _QsAccountPageState extends State<QsAccountPage> {
  static const _ink = Color(0xFF17171B);
  static const _sub = Color(0xFF9A9AA3);
  static const _red = Color(0xFFFF2D55);
  static const _bg = Color(0xFFF4F5F7);

  late QsAccount _acc = widget.account;
  bool _busy = false;

  Future<void> _refresh() async {
    setState(() => _busy = true);
    final a = await Api.account();
    if (!mounted) return;
    setState(() {
      _acc = a;
      _busy = false;
    });
    widget.onChanged(a);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(a.loggedIn ? '账号状态已刷新' : '登录状态已失效，请重新登录'),
        duration: const Duration(seconds: 2),
      ));
    }
  }

  Future<void> _relogin() async {
    await Api.logout();
    if (!mounted) return;
    setState(() => _acc = QsAccount.guest);
    widget.onChanged(QsAccount.guest);
    await widget.onLogin();
    final a = await Api.account();
    if (!mounted) return;
    setState(() => _acc = a);
    widget.onChanged(a);
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录', style: TextStyle(fontSize: 16)),
        content: const Text('退出后本机将回到未登录状态，歌单只保留本机歌单。',
            style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出', style: TextStyle(color: _red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    await Api.logout();
    if (!mounted) return;
    setState(() {
      _acc = QsAccount.guest;
      _busy = false;
    });
    widget.onChanged(QsAccount.guest);
  }

  @override
  Widget build(BuildContext context) {
    final logged = _acc.loggedIn;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: _ink),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('汽水音乐账号',
            style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w700, color: _ink)),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            20, 10, 20, 30 + MediaQuery.of(context).padding.bottom),
        children: [
          Row(
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFE3E6EA),
                  image: logged && _acc.avatar.isNotEmpty
                      ? DecorationImage(
                          image: NetworkImage(_acc.avatar), fit: BoxFit.cover)
                      : null,
                ),
                child: logged && _acc.avatar.isNotEmpty
                    ? null
                    : const Icon(Icons.person_rounded,
                        size: 44, color: Color(0xFFB4BAC2)),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      logged
                          ? (_acc.nickname.isEmpty ? '汽水用户' : _acc.nickname)
                          : '未登录',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                          letterSpacing: -0.4),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: logged
                            ? const Color(0xFFFFE3EA)
                            : const Color(0xFFEDEFF2),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        logged ? '已登录' : '未登录',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: logged ? _red : _sub,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 26),
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 10),
            child: Text('账号管理',
                style: TextStyle(fontSize: 12.5, color: _sub)),
          ),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 16, 14),
                  child: Row(
                    children: [
                      Text(logged ? '登录成功' : '尚未登录',
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: _ink)),
                      const Spacer(),
                      Text(
                        logged
                            ? 'sessionid ${_mask(_acc.userId)}'
                            : '扫码后自动同步',
                        style: const TextStyle(fontSize: 11.5, color: _sub),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: Colors.black.withValues(alpha: 0.06)),
                _row(
                  icon: const Icon(Icons.refresh_rounded,
                      size: 18, color: Colors.white),
                  iconBg: const Color(0xFF2FA9F3),
                  label: '刷新账号状态',
                  onTap: _busy ? null : _refresh,
                ),
                Divider(
                    height: 1,
                    indent: 64,
                    color: Colors.black.withValues(alpha: 0.06)),
                _row(
                  icon: const Icon(Icons.qr_code_2_rounded,
                      size: 18, color: Colors.white),
                  iconBg: const Color(0xFF9AA3AC),
                  label: logged ? '重新登录' : '扫码登录',
                  onTap: _busy ? null : _relogin,
                ),
              ],
            ),
          ),
          const SizedBox(height: 34),
          if (logged)
            Center(
              child: TextButton(
                onPressed: _busy ? null : _logout,
                child: const Text('退出登录',
                    style: TextStyle(fontSize: 14, color: _sub)),
              ),
            ),
        ],
      ),
    );
  }

  static String _mask(String id) {
    final s = id.trim();
    if (s.isEmpty) return '…';
    if (s.length <= 8) return s;
    return '${s.substring(0, 4)}…${s.substring(s.length - 4)}';
  }

  Widget _row({
    required Widget icon,
    required Color iconBg,
    required String label,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Center(child: icon),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 15, color: _ink, fontWeight: FontWeight.w500)),
            ),
            if (_busy)
              const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: _sub))
            else
              const Icon(Icons.chevron_right_rounded,
                  size: 20, color: Color(0xFFC5CAD1)),
          ],
        ),
      ),
    );
  }
}
