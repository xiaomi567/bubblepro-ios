import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adaptive.dart';

/// 车机版式偏好：与播放模式（推荐 / Free / 纯净 / 驾驶）正交。
///
/// - [auto]：横屏时由 [Adapt.of] 的 FormFactor.car 自动判定；竖屏不自动判车机
///   （无法可靠区分普通平板与竖屏车机，避免误伤），交给手动 [on] 兜底。
/// - [on]：强制车机版式（大字号 / 大按钮 / 竖屏也用车机布局）。
/// - [off]：强制关闭，即便横屏命中 FormFactor.car 也不放大。
enum CarLayout { auto, on, off }

/// 车机版式服务：读写 SharedPreferences，并暴露 [notifier] 供 UI 实时刷新。
/// 采用静态单例，便于 anywhere 读取；页面通过 [notifier] 的 ValueListenable
/// 监听变化，切换开关时只做局部 setState，不重建 PageView。
class CarLayoutService {
  CarLayoutService._();
  static final CarLayoutService instance = CarLayoutService._();

  static const _key = 'bubble_car_layout';

  final ValueNotifier<CarLayout> notifier = ValueNotifier<CarLayout>(CarLayout.auto);

  CarLayout get value => notifier.value;

  /// 启动时读回本地偏好。解析失败一律回落 auto。
  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getString(_key);
      notifier.value = switch (v) {
        'on' => CarLayout.on,
        'off' => CarLayout.off,
        _ => CarLayout.auto,
      };
    } catch (_) {
      notifier.value = CarLayout.auto;
    }
  }

  /// 写入并即时生效（notifier 变化会通知所有监听页面）。
  Future<void> set(CarLayout v) async {
    notifier.value = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, v.name);
    } catch (_) {}
  }

  /// 判断当前尺寸 + 偏好下是否启用车机版式。
  /// 纯函数，方便在 LayoutBuilder / build 内直接调用。
  static bool resolve(Size size, CarLayout pref) {
    if (pref == CarLayout.on) return true;
    if (pref == CarLayout.off) return false;
    // auto：横屏且被自适应层判为车机才生效；竖屏不自动判。
    final landscape = size.width > size.height * 1.05;
    return landscape && Adapt.of(size).form == FormFactor.car;
  }

  /// 便捷版：用当前全局偏好判断。
  static bool resolveCurrent(Size size) => resolve(size, instance.value);
}
