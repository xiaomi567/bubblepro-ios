import 'package:flutter/services.dart';

/// 系统分享：走原生 ACTION_SEND，弹出系统分享面板。
/// 原生端没挂上通道时（极端情况）退化为复制到剪贴板，至少不静默失败。
class Share {
  static const _ch = MethodChannel('bubble/share');

  static Future<void> text(String text, {String subject = ''}) async {
    try {
      await _ch.invokeMethod('text', {'text': text, 'subject': subject});
    } catch (_) {
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } catch (_) {}
    }
  }
}
