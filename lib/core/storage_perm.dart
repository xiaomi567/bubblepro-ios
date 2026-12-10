import 'package:flutter/services.dart';

/// 公共存储授权（Android 11+ 的「所有文件访问」）。
///
/// 只用于把下载成品写进用户自选的 Music / Download 文件夹；
/// 没授权时下载会自动回退到应用专属目录，不会失败。
class StoragePerm {
  static const _ch = MethodChannel('bubble/storage');

  static Future<bool> has() async {
    try {
      final v = await _ch.invokeMethod<bool>('hasAllFiles');
      return v ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> request() async {
    try {
      await _ch.invokeMethod('requestAllFiles');
    } catch (_) {}
  }
}
