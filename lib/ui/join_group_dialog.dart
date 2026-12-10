import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// 内测招募公告弹窗。
///
/// 返回值约定：
/// - true  → 点了「确认收到」，调用方写盘，以后不再弹；
/// - false → 点了「下次提醒」，不写盘，下次启动继续提示。
class JoinGroupDialog extends StatelessWidget {
  const JoinGroupDialog({super.key});

  static const String groupNo = '854106605';

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: groupNo));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Q群号已复制，去 QQ 搜索加入吧')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 26),
      child: Container(
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 18),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2C1C16), Color(0xFF1A110E)],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: Bubble.accent.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.celebration_rounded,
                  color: Bubble.accent, size: 30),
            ),
            const SizedBox(height: 16),
            const Text(
              '气泡水音乐开启内测招募！',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 19,
                height: 1.3,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '一款超棒的汽水音乐播放器，不止汽水 ✨',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xD9FFFFFF),
                fontSize: 13.5,
                height: 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '欢迎来体验这款汽水播放器，提出反馈建议',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Bubble.textDim,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            // 群号卡片：点一下复制，省得手抄
            GestureDetector(
              onTap: () => _copy(context),
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Column(
                  children: [
                    const Text('内测反馈 Q 群',
                        style: TextStyle(color: Bubble.textDim, fontSize: 11.5)),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text(
                          groupNo,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.6,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(Icons.copy_rounded,
                            color: Bubble.accent.withValues(alpha: 0.9),
                            size: 15),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: _DialogBtn(
                    text: '下次提醒',
                    filled: false,
                    onTap: () => Navigator.pop(context, false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _DialogBtn(
                    text: '确认收到',
                    filled: true,
                    onTap: () => Navigator.pop(context, true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '点「确认收到」后不再提示',
              style: TextStyle(color: Color(0x66FFFFFF), fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogBtn extends StatelessWidget {
  final String text;
  final bool filled;
  final VoidCallback onTap;

  const _DialogBtn({
    required this.text,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled ? Bubble.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: filled
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.18),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: filled ? const Color(0xFF07231A) : Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
