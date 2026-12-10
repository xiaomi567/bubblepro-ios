import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 服务端下发的版本信息。
/// 云下发的音源脚本：服务端 /api/app/version 返回，客户端启动时自动导入。
/// 走脚本自己的后端取流（如星海走 yy1.zddyr.top），不依赖 CIT key / 卡密。
class CloudSource {
  final String url;
  final String version;
  final String name;

  const CloudSource({
    required this.url,
    required this.version,
    required this.name,
  });

  factory CloudSource.fromJson(Map<String, dynamic> j) => CloudSource(
        url: '${j['url'] ?? ''}',
        version: '${j['version'] ?? ''}',
        name: '${j['name'] ?? '云音源'}',
      );

  bool get valid => url.startsWith('http');
}

class UpdateInfo {
  final int latestCode;
  final String latestName;
  final String url;
  final int size;
  final String md5;
  final String notes;
  final int minCode;
  final bool enabled;
  /// 云下发音源脚本（可为 null）
  final CloudSource? cloudSource;

  const UpdateInfo({
    required this.latestCode,
    required this.latestName,
    required this.url,
    required this.size,
    required this.md5,
    required this.notes,
    required this.minCode,
    required this.enabled,
    this.cloudSource,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) {
    final latest = (j['latest'] as Map?)?.cast<String, dynamic>() ?? const {};
    int asInt(dynamic v, int dft) =>
        v is num ? v.toInt() : int.tryParse('$v') ?? dft;
    final cs = j['cloudSource'];
    return UpdateInfo(
      latestCode: asInt(latest['versionCode'], 0),
      latestName: '${latest['versionName'] ?? ''}',
      url: '${latest['url'] ?? ''}',
      size: asInt(latest['size'], 0),
      md5: '${latest['md5'] ?? ''}',
      notes: '${j['notes'] ?? latest['notes'] ?? ''}',
      minCode: asInt(j['minVersionCode'], 0),
      enabled: j['enabled'] != false,
      cloudSource: (cs is Map && cs.isNotEmpty)
          ? CloudSource.fromJson(cs.cast<String, dynamic>())
          : null,
    );
  }

  /// 有新版可装
  bool get hasUpdate =>
      enabled && latestCode > Api.versionCode && url.isNotEmpty;

  /// 当前版本已被服务端停用（必须更新才能继续用）
  bool get banned => enabled && minCode > 0 && Api.versionCode < minCode;

  String get sizeText {
    if (size <= 0) return '';
    return '${(size / 1048576).toStringAsFixed(1)} MB';
  }
}

/// 更新检测 + 原生下载安装。
class Updater {
  static const MethodChannel _ch = MethodChannel('bubble/update');
  static const String _skipKey = 'skip_update_code';

  /// 启动时调用；网络异常一律当作「没有更新」，绝不影响可用性。
  static Future<UpdateInfo?> check() async {
    try {
      return await Api.appVersion();
    } catch (_) {
      return null;
    }
  }

  /// 用户选择「本次跳过」，同版本不再打扰
  static Future<void> skip(int code) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_skipKey, code);
    } catch (_) {}
  }

  static Future<int> skippedCode() async {
    try {
      final sp = await SharedPreferences.getInstance();
      return sp.getInt(_skipKey) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 拉起原生下载并安装。返回 null 表示已开始下载，返回字符串表示错误原因。
  static Future<String?> install(UpdateInfo info) async {
    if (info.url.isEmpty) return '下载地址为空';
    if (!Platform.isAndroid) return '当前平台不支持自动安装';
    try {
      final r = await _ch.invokeMethod<String>('installApk', {
        'url': info.url,
        'name': 'BubbleWater-v${info.latestName}-arm64.apk',
        'md5': info.md5,
      });
      return (r == null || r.isEmpty || r == 'ok') ? null : r;
    } on PlatformException catch (e) {
      return e.message ?? '下载失败';
    } catch (e) {
      return '$e';
    }
  }

  /// 从原始 JSON 读取（调试用）
  static String pretty(UpdateInfo i) => const JsonEncoder.withIndent('  ')
      .convert({'latest': i.latestName, 'notes': i.notes});
}
