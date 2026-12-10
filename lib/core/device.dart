import 'dart:math';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 设备标识：每台设备一份，保存在本机，用来把汽水账号 / 歌单隔离开。
/// A 设备扫码只写 A 的会话，B 设备默认未登录、歌单为空。
class Device {
  Device._();

  static const MethodChannel _ch = MethodChannel('bubble/device');

  /// 随机设备号（清数据会变）：账号 / 歌单隔离用，保持原逻辑不变。
  static String id = '';

  /// 稳定硬件号（清数据 / 覆盖安装 / 卸载重装都不变）：卡密「记住设备」用。
  /// 由原生 ANDROID_ID 派生；取不到时回退到缓存值或随机值，绝不为空。
  static String hwid = '';

  static bool _ready = false;

  static Future<void> init() async {
    if (_ready) return;
    // 稳定硬件号：每次都问原生（ANDROID_ID 稳定），拿不到再用缓存兜底。
    try {
      final v = await _ch.invokeMethod<String>('hwid');
      if (v != null && v.length >= 8) hwid = v;
    } catch (_) {}
    try {
      final sp = await SharedPreferences.getInstance();
      var v = (sp.getString('bubble_did') ?? '').trim();
      if (v.length < 8) {
        v = _gen();
        await sp.setString('bubble_did', v);
      }
      id = v;
      if (hwid.isEmpty) {
        // 原生通道不可用（极老 ROM / 异常）：用本地缓存或随机值兜底，
        // 保证卡密请求字段非空；这种情况清数据后仍找不回，但属极少数。
        final cached = (sp.getString('bubble_hwid') ?? '').trim();
        hwid = cached.length >= 8 ? cached : 'hw${_gen()}';
      }
      await sp.setString('bubble_hwid', hwid);
    } catch (_) {
      id = _gen();
      if (hwid.isEmpty) hwid = 'hw${_gen()}';
    }
    _ready = true;
  }

  static String _gen() {
    const hex = '0123456789abcdef';
    final r = Random.secure();
    final b = StringBuffer('bw');
    for (var i = 0; i < 24; i++) {
      b.write(hex[r.nextInt(16)]);
    }
    return b.toString();
  }
}
