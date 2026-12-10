import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 长按歌名 → 复制当前歌曲名（「歌名 - 歌手」），并给一条轻提示。
///
/// 播放页三个皮肤（推荐 / Free / 纯净）和车机页都接这一个方法，
/// 文案与提示位置保持一致。
void copyTrackName(BuildContext context, String name, {String? artist}) {
  final text = (artist == null || artist.trim().isEmpty)
      ? name.trim()
      : '${name.trim()} - ${artist.trim()}';
  if (text.isEmpty) return;
  Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.selectionClick();
  final m = ScaffoldMessenger.maybeOf(context);
  m
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_rounded,
                size: 16, color: Color(0xFF52F0A8)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已复制：$text',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
        duration: const Duration(milliseconds: 1500),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1C2420),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
}
