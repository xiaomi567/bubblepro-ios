import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adaptive.dart';

/// 平板板式偏好：与播放模式（推荐 / Free / 纯净 / 驾驶）、车机版式都正交。
///
/// - [auto]：按画布尺寸自动判定（短边 ≥ 600 视为平板），横竖屏都跟随尺寸。
/// - [on]：强制平板版式（大屏居中限宽 / 字号微调 / 横竖屏自适应布局），
///   即便当前设备被判为手机也套用平板布局。
/// - [off]：强制关闭，即便大屏也按手机版式铺排。
///
/// 车机版式优先级更高：横屏命中车机 / TV 时，平板覆盖不生效。
enum TabletLayout { auto, on, off }

class TabletLayoutService {
  TabletLayoutService._();
  static final TabletLayoutService instance = TabletLayoutService._();

  static const _key = 'bubble_tablet_layout';

  final ValueNotifier<TabletLayout> notifier =
      ValueNotifier<TabletLayout>(TabletLayout.auto);

  TabletLayout get value => notifier.value;

  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getString(_key);
      notifier.value = switch (v) {
        'on' => TabletLayout.on,
        'off' => TabletLayout.off,
        _ => TabletLayout.auto,
      };
    } catch (_) {
      notifier.value = TabletLayout.auto;
    }
    _apply();
  }

  Future<void> set(TabletLayout v) async {
    notifier.value = v;
    _apply();
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, v.name);
    } catch (_) {}
  }

  /// 写入 Adapt 全局覆盖：on → true，off → false，auto → null（按尺寸自动）。
  void _apply() {
    Adapt.tabletOverride = switch (notifier.value) {
      TabletLayout.on => true,
      TabletLayout.off => false,
      TabletLayout.auto => null,
    };
  }

  static bool? overrideOf(TabletLayout pref) => switch (pref) {
        TabletLayout.on => true,
        TabletLayout.off => false,
        TabletLayout.auto => null,
      };
}
