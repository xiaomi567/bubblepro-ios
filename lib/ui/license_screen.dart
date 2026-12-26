import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/license.dart';
import 'theme.dart';

/// 卡密门禁：一机一码，未激活进不了主界面。
class LicenseScreen extends StatefulWidget {
  final VoidCallback onActivated;
  const LicenseScreen({super.key, required this.onActivated});

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  String _err = '';

  @override
  void initState() {
    super.initState();
    if (License.lastError.isNotEmpty) _err = License.lastError;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final v = _ctrl.text.trim();
    if (v.replaceAll(RegExp(r'\D'), '').length < 8) {
      setState(() => _err = '请输入完整卡密');
      return;
    }
    setState(() {
      _busy = true;
      _err = '';
    });
    final e = await License.activate(v);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _err = e ?? '';
    });
    if (e == null) widget.onActivated();
  }

  Future<void> _copyDevice() async {
    await Clipboard.setData(ClipboardData(text: License.deviceId));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('设备号已复制，发给管理(Q群：1129567562)即可绑定/解绑')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF16241D), Color(0xFF0C0C0E), Color(0xFF08080A)],
            stops: [0, 0.42, 1],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(24, 40, 24, 28 + bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          colors: [Color(0xFFB8A9E8), Color(0xFF5B5FA6)],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Bubble.accent.withValues(alpha: 0.35),
                            blurRadius: 24,
                            spreadRadius: 1,
                          )
                        ],
                      ),
                      child: const Center(
                        child: Text('🫧', style: TextStyle(fontSize: 23)),
                      ),
                    ),
                    const SizedBox(width: 13),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('气泡水',
                            style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.2)),
                        SizedBox(height: 2),
                        Text('一机一码 · 激活后使用',
                            style:
                                TextStyle(fontSize: 12, color: Bubble.textDim)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 44),
                const Text('输入卡密',
                    style: TextStyle(
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6)),
                const SizedBox(height: 8),
                const Text(
                  '卡密与这台设备绑定，激活后换机需要先在后台解绑。',
                  style: TextStyle(fontSize: 13, color: Bubble.textDim, height: 1.6),
                ),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(16),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.10)),
                  ),
                  child: TextField(
                    controller: _ctrl,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                      LengthLimitingTextInputFormatter(24),
                    ],
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3.2,
                    ),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: '16 位数字卡密',
                      hintStyle: TextStyle(
                        fontSize: 15,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withValues(alpha: 0.28),
                      ),
                      suffixIcon: IconButton(
                        tooltip: '粘贴',
                        icon: const Icon(Icons.content_paste_rounded, size: 19),
                        color: Colors.white.withValues(alpha: 0.55),
                        onPressed: () async {
                          final d = await Clipboard.getData('text/plain');
                          final t = (d?.text ?? '').trim();
                          if (t.isEmpty) return;
                          _ctrl.text = t;
                        },
                      ),
                    ),
                  ),
                ),
                if (_err.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 16, color: Color(0xFFFF8F7A)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(_err,
                            style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFFFF8F7A),
                                height: 1.5)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: Bubble.accent,
                      foregroundColor: const Color(0xFF082016),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16)),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.4, color: Color(0xFF082016)),
                          )
                        : const Text('激活并进入',
                            style: TextStyle(
                                fontSize: 15.5, fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 26),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(16),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.smartphone_rounded,
                              size: 16, color: Bubble.accent),
                          const SizedBox(width: 7),
                          const Text('本机设备号',
                              style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Bubble.textDim)),
                          const Spacer(),
                          TextButton(
                            onPressed: _copyDevice,
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 28),
                              tapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text('复制',
                                style: TextStyle(
                                    fontSize: 12.5, color: Bubble.accent)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        License.deviceId.isEmpty ? '——' : License.deviceId,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                          letterSpacing: 0.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '激活失败提示「已绑定其他设备」时，把上面的设备号发给管理(Q群：1129567562)解绑后重试。',
                        style: TextStyle(
                            fontSize: 11.5, color: Bubble.textDim, height: 1.55),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '气泡水 ${Api.versionName}（${Api.versionCode}）',
                  style: const TextStyle(fontSize: 11, color: Color(0x66FFFFFF)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
