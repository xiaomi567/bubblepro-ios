import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 播放页的屏幕形态：手机 / 平板 / 车机 / TV。
///
/// 判定只看当前画布尺寸（LayoutBuilder 的实际约束），所以分屏、折叠屏、
/// 投屏到电视后改变窗口大小都能立刻跟着换版式，不依赖设备型号。
enum FormFactor { phone, tablet, car, tv }

class Adapt {
  final Size size;
  final FormFactor form;
  final bool landscape;
  final bool carMode;

  const Adapt._(this.size, this.form, this.landscape, this.carMode);

  /// 车机版式全局覆盖开关：由 FeedScreen 在构建播放页前按当前偏好+尺寸设置。
  /// 这样所有既有的 Adapt.of(size) 调用点无需改动即可自动获得车机增强参数。
  static bool carOverride = false;

  /// 平板板式全局覆盖：null=按尺寸自动（默认），true=强制平板，false=强制手机。
  /// 由 TabletLayoutService 在偏好变更 / 启动时写入。车机 / TV 优先级更高。
  static bool? tabletOverride;

  factory Adapt.of(Size s, {bool? carMode, bool? tabletMode}) {
    final landscape = s.width > s.height * 1.05;
    final shortest = math.min(s.width, s.height);
    final ratio = s.width / math.max(1.0, s.height);
    final effectiveCar = carMode ?? carOverride;
    final tabletPref = tabletMode ?? tabletOverride;
    // 车机：矮横屏（1280×480 / 1024×600）或超宽比例（带鱼屏）——优先级最高
    if (landscape && (s.height <= 520 || ratio >= 2.05)) {
      return Adapt._(s, FormFactor.car, landscape, effectiveCar);
    }
    // TV：横屏且短边 ≥ 900（1080p / 4K 电视的 dp 尺寸）
    if (landscape && shortest >= 900) {
      return Adapt._(s, FormFactor.tv, landscape, effectiveCar);
    }
    // 平板板式手动覆盖：on 强制平板 / off 强制手机（横竖屏都套用）
    if (tabletPref == true) {
      return Adapt._(s, FormFactor.tablet, landscape, effectiveCar);
    }
    if (tabletPref == false) {
      return Adapt._(s, FormFactor.phone, landscape, effectiveCar);
    }
    // auto：平板 = 短边 ≥ 600
    if (shortest >= 600) return Adapt._(s, FormFactor.tablet, landscape, effectiveCar);
    return Adapt._(s, FormFactor.phone, landscape, effectiveCar);
  }

  /// 文字整体缩放：TV 远距离观看要更大，车机略放大，平板微调。
  /// 控制得比较克制，避免固定高度的容器被撑破。
  double get textScale => carMode
      ? 1.14
      : switch (form) {
        FormFactor.tv => 1.18,
        FormFactor.car => 1.04,
        FormFactor.tablet => 1.06,
        FormFactor.phone => 1.0,
      };

  /// 车机增强：按钮图标 / 点击区放大倍率（远视距、触控友好）。
  double get buttonScale => carMode ? 1.35 : 1.0;

  /// 车机增强：最小触控直径（dp）。0 表示不强制。
  double get touchMinDiameter => carMode ? 56.0 : 0.0;

  /// 车机增强：歌词字号倍率。
  double get lyricFontScale => carMode ? 1.18 : 1.0;

  /// 车机增强：进度条命中高度（dp），非车机维持原 26。
  double get progressHeight => carMode ? 36.0 : 26.0;

  /// 播放页内容区最大宽度：大屏不要把内容摊成一条，居中留白更耐看。
  double get stageMax => switch (form) {
    FormFactor.tv => 1560,
    FormFactor.tablet => 1180,
    FormFactor.car => 2200,
    FormFactor.phone => 760,
  };

  /// 竖屏时内容列的最大宽度（平板竖屏不要铺满 800+，否则封面巨无霸）
  double get columnMax => switch (form) {
    FormFactor.tv => 1100,
    FormFactor.tablet => 760,
    FormFactor.car => 900,
    FormFactor.phone => 760,
  };

  /// 车机时间距收紧
  double get tight => form == FormFactor.car ? 0.82 : 1.0;

  bool get isBig => form == FormFactor.tv || form == FormFactor.tablet;
}

/// 把播放页内容包成「居中 + 限宽 + 字号随屏幕形态缩放」。
///
/// 背景层留在外面自己铺满，这里只处理内容层：TV / 平板上不会把封面和
/// 按钮摊到屏幕两端，手机上车机等窄高比例也不会被压缩。
class AdaptiveStage extends StatelessWidget {
  final Size size;
  final Widget child;
  final double? maxWidth;
  final bool centerX;
  final bool? carMode;

  const AdaptiveStage({
    super.key,
    required this.size,
    required this.child,
    this.maxWidth,
    this.centerX = true,
    this.carMode,
  });

  @override
  Widget build(BuildContext context) {
    final a = Adapt.of(size, carMode: carMode);
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(
        textScaler: TextScaler.linear(
          (mq.textScaler.scale(1) * a.textScale).clamp(0.8, 2.0),
        ),
      ),
      child: Align(
        alignment: centerX ? Alignment.center : Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth ?? a.stageMax),
          child: child,
        ),
      ),
    );
  }
}
