import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// GD 音乐台 AppleMusic「调用次数」统计 —— 服务端全局真实次数。
///
/// 统计口径：音源页里的 AppleMusic 就是 **GD 音乐台 AppleMusic**（与 CIT 无关）。
/// 每次真实起播一首 AppleMusic 都会走 /api/qsmf/played 上报，在服务端
/// qsmf_stats.json 的 events 里留下一条 s='apple' 的记录；本类直接读服务端
/// 轻量接口 /api/apple/calls 取全局累计次数显示——所有设备加起来用了多少次，
/// 一目了然。
///
/// 进入音源页即 [ensureLoaded] 自动拉取最新值，无需点「检测」。
/// 网络失败时回退到本机历史累计（SharedPreferences），保证离线也有数字。
class AppleCallCounter {
  AppleCallCounter._();
  static final AppleCallCounter instance = AppleCallCounter._();

  static const _key = 'bubble_gd_apple_call_count_v1';

  /// 页面显示用的次数（服务端全局优先）。
  final ValueNotifier<int> count = ValueNotifier<int>(0);
  bool _loaded = false;

  /// 进入音源页调用：先读本机兜底值，再后台拉服务端全局值覆盖。
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      count.value = sp.getInt(_key) ?? 0;
    } catch (_) {}
    unawaited(refreshFromServer());
  }

  /// 从服务端拉全局 AppleMusic 调用次数，成功即覆盖显示值。
  /// 这一步是进入音源页自动触发的，不依赖用户点「检测」。
  Future<void> refreshFromServer() async {
    try {
      final body = await Api.getAppleCalls();
      if (body == null) return;
      final j = jsonDecode(body);
      final n = int.tryParse('${j['total'] ?? 0}') ?? 0;
      if (n > 0 && n != count.value) count.value = n;
    } catch (_) {}
  }

  /// 本机即时 +1：真实向 GD 音乐台发起一次 AppleMusic 取流（playInfo）时调用。
  /// 主要用于服务端尚未刷新时的即时反馈；正式显示以服务端全局值为准
  /// （真实起播的 Api.reportPlayed 上报会让服务端全局数随之增长）。
  Future<void> hit() async {
    count.value = count.value + 1;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setInt(_key, count.value);
    } catch (_) {}
    // 取流后顺带刷新一次服务端全局值，让卡片尽快显示真实累计数。
    unawaited(refreshFromServer());
  }
}
