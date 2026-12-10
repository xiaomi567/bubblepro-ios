import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/updater.dart';

const _ink = Color(0xFF16161C);
const _sub = Color(0xFF8A8A96);
const _green = Color(0xFF12A86E);

/// 更新提示弹窗。
/// - 普通更新：可「稍后」「本次跳过」
/// - 强制更新（当前版本已被停用）：只能更新，无法关闭
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  bool force = false,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !force,
    barrierColor: Colors.black.withValues(alpha: force ? 0.78 : 0.55),
    builder: (ctx) => _UpdateDialog(info: info, force: force),
  );
}

class _UpdateDialog extends StatefulWidget {
  final UpdateInfo info;
  final bool force;
  const _UpdateDialog({required this.info, required this.force});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _busy = false;
  String? _err;
  bool _done = false;

  Future<void> _install() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    final err = await Updater.install(widget.info);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _err = err;
      _done = err == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final force = widget.force;

    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _green.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.system_update_rounded,
                        color: _green, size: 23),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          force ? '当前版本已停用' : '发现新版本',
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'v${info.latestName}${info.sizeText.isEmpty ? '' : ' · ${info.sizeText}'}',
                          style: const TextStyle(
                              color: _sub, fontSize: 12.5, height: 1.2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F7FA),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  info.notes.isEmpty
                      ? (force
                          ? '该版本已被停用，请安装最新版本后继续使用。'
                          : '修复已知问题，优化播放体验。')
                      : info.notes,
                  style: const TextStyle(
                    color: Color(0xFF3A3A44),
                    fontSize: 13,
                    height: 1.55,
                  ),
                ),
              ),
              if (_err != null) ...[
                const SizedBox(height: 10),
                Text(_err!,
                    style: const TextStyle(color: Color(0xFFD1495B), fontSize: 12)),
              ],
              if (_done) ...[
                const SizedBox(height: 12),
                const Text(
                  '已开始下载，下载完成后会自动弹出安装界面。',
                  style: TextStyle(color: _green, fontSize: 12.5),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  if (!force) ...[
                    Expanded(
                      child: TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                Updater.skip(info.latestCode);
                                Navigator.of(context).pop();
                              },
                        style: TextButton.styleFrom(
                          foregroundColor: _sub,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        child: const Text('本次跳过',
                            style: TextStyle(fontSize: 14)),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _busy ? null : _install,
                      style: FilledButton.styleFrom(
                        backgroundColor: _green,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        _busy
                            ? '正在下载…'
                            : (force ? '立即更新' : '立即更新'),
                        style: const TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
              if (!force)
                Align(
                  alignment: Alignment.center,
                  child: TextButton(
                    onPressed:
                        _busy ? null : () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFB0B0BA),
                      padding: const EdgeInsets.symmetric(vertical: 4),
                    ),
                    child: const Text('稍后再说', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 版本被停用时整屏拦截：只剩「更新」一条路。
class DeprecatedScreen extends StatelessWidget {
  final UpdateInfo info;
  final Future<void> Function() onInstall;
  const DeprecatedScreen({
    super.key,
    required this.info,
    required this.onInstall,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C1712),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 30),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  color: _green.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(Icons.block_rounded,
                    color: _green, size: 36),
              ),
              const SizedBox(height: 22),
              const Text(
                '此版本已停用',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '当前版本 v${Api.versionName} 已停止服务，'
                '请安装最新版本${info.latestName.isEmpty ? '' : ' v${info.latestName}'}继续使用。',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Color(0xB3FFFFFF), fontSize: 13.5, height: 1.6),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: onInstall,
                  style: FilledButton.styleFrom(
                    backgroundColor: _green,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                  child: const Text('下载最新版本',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
