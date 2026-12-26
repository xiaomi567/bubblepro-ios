import 'dart:ui';

import 'package:flutter/material.dart';

import '../player/music_player.dart';

/// CyShine 风格设计系统（Material 3 Expressive + 玻璃胶囊）。
///
/// 只放「外壳」页面用得到的通用件：背景、玻璃卡、段落标题、胶囊按钮、
/// 空态、排行榜聚焦卡、瀑布流、悬浮迷你播放条、悬浮胶囊导航。
/// 播放页（immersive / drive / free）保持原样，不引用这里的任何组件。
class Cs {
  const Cs._();

  // ---- 表面（中性深色，对齐 CyShine 的 surface 体系）----
  static const Color surface = Color(0xFF101012);
  static const Color sLowest = Color(0xFF0C0C0E);
  static const Color sLow = Color(0xFF1C1C1E);
  static const Color sContainer = Color(0xFF242426);
  static const Color sHigh = Color(0xFF2C2C2E);
  static const Color sHighest = Color(0xFF363639);

  static const Color onSurface = Color(0xFFF5F5F7);
  static const Color onVariant = Color(0xFFAEAEB2);
  static const Color outline = Color(0xFF3A3A3C);

  /// 品牌强调色（1.076 浅紫灰毛玻璃主题）。
  static const Color seed = Color(0xFF8B8FE0);
  /// 深一档：用于深底点缀。
  static const Color seedDeep = Color(0xFF5B5FA6);
  /// 浅一档：用于浅字 / 浅描边。
  static const Color seedSoft = Color(0xFFC9CCF5);

  /// CsBackdrop 渐变最顶部的颜色（seed 混 sLowest）。
  /// 全屏弹层用它与状态栏那条的底色对齐：顶部状态栏区显示为一整块青绿色、
  /// 铺平延伸不留白（用户要求）。提高 seed 混合比例让青绿明显可见。
  static Color get backdropTop =>
      Color.alphaBlend(seed.withValues(alpha: 0.26), sLowest);

  /// 深绿渐变背景色（1.06.8 新样式：发现 / 模式选择 / 我的页统一使用）。
  /// 顶部深绿 → 向下墨绿 → 近黑，干净无封面模糊（对齐设计稿图一/二/三）。
  static const Color deepGreenTop = Color(0xFF292C42);
  static const Color deepGreenMid = Color(0xFF1C1E30);
  static const Color deepGreenBottom = Color(0xFF10121D);

  /// 青绿玻璃卡片色：发现页 / 我的页的卡片填充，叠在青绿背景上保持通页青绿，
  /// 不再用中性白玻璃冲淡绿饱和度。
  static const Color greenGlass = Color(0x14969EE8); // 浅紫 ~8% 透明
  static const Color greenGlassBorder = Color(0x1A8B8FE0);

  // ---- 圆角 ----
  static const double rCard = 20;
  static const double rBig = 26;
  static const double rSheet = 30;
  static const double rPill = 999;

  // ---- 动效 ----
  static const Curve emphasized = Cubic(0.2, 0, 0, 1);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration medium = Duration(milliseconds: 280);

  // ---- 渐变 ----
  static const LinearGradient brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF8B8FE0), Color(0xFFB8A9E8)],
  );

  static LinearGradient heroGradient(Color c) {
    final hsl = HSLColor.fromColor(c);
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        HSLColor.fromAHSL(1, hsl.hue, (hsl.saturation * 0.8).clamp(0.25, 0.7), 0.30)
            .toColor(),
        HSLColor.fromAHSL(1, (hsl.hue + 26) % 360,
                (hsl.saturation * 0.6).clamp(0.2, 0.6), 0.16)
            .toColor(),
      ],
    );
  }
}

/// 深绿渐变背景（1.06.8）：发现页 / 模式选择 / 我的页统一使用。
/// 干净的深绿→墨绿→近黑渐变，不叠封面模糊图，对齐设计稿图一/图二/图三。
class CsGreenBackdrop extends StatelessWidget {
  const CsGreenBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    // 发现页整页青绿（用户要求「整个页面青绿色」，对照参考图顶部 #184131、
    // 青绿延续到 60% 高度）。用更亮更青的色值并把中段 stops 拉到 0.6，
    // 让青绿覆盖大半屏而非只在顶部一条。模式选择/我的页仍用 deepGreen 常量。
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF1B5741), // 顶部：明显青绿
            Color(0xFF174A38), // 中段：青绿延续
            Color(0xFF2B2E42), // 底部：仍是青绿（不再趋近黑）
          ],
          stops: [0.0, 0.5, 1.0],
        ),
      ),
    );
  }
}

/// 全屏背景，铺在所有外壳页最底层。
///
/// 「整屏图片背景」：底层仍保留原来的深色渐变（封面没加载出来时的兜底），
/// 上面叠一层当前播放封面的高斯模糊大图 + 压暗蒙层，视觉与播放页一致。
/// 封面随播放切换实时刷新；构造签名保持 const，14 处引用无需改动。
class CsBackdrop extends StatefulWidget {
  const CsBackdrop({super.key, this.tint});
  final Color? tint;

  @override
  State<CsBackdrop> createState() => _CsBackdropState();
}

class _CsBackdropState extends State<CsBackdrop> {
  String? _cover;

  @override
  void initState() {
    super.initState();
    _cover = MusicPlayer.instance.current?.cover;
    MusicPlayer.instance.addListener(_onPlayer);
  }

  void _onPlayer() {
    final url = MusicPlayer.instance.current?.cover;
    if (url != _cover && mounted) setState(() => _cover = url);
  }

  @override
  void dispose() {
    MusicPlayer.instance.removeListener(_onPlayer);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.tint ?? Cs.seed;
    final cover = _cover;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            // 顶部状态栏区铺平青绿色（提高 seed 混合比例，用户要求"全部显示青绿色"）。
            Color.alphaBlend(c.withValues(alpha: 0.30), Cs.sLowest),
            Cs.sLowest,
            const Color(0xFF08080A),
          ],
          stops: const [0, 0.42, 1],
        ),
      ),
      child: Stack(
        children: [
          // 当前播放封面：高斯模糊铺满整屏，压暗后保证文字可读。
          if (cover != null && cover.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 90, sigmaY: 90),
                  child: Image.network(
                    cover,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    // 封面加载失败/无网络时不显示，退化成底层渐变。
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          // 压暗蒙层：让前景文字/卡片保持对比度。
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xA608080A), Color(0xCE08080A), Color(0xE608080A)],
                  stops: [0, 0.42, 1],
                ),
              ),
            ),
          ),
          // 品牌光斑（弱化，避免在图片背景上过曝）。
          Positioned(
            top: -140,
            left: -80,
            child: _Blob(color: c.withValues(alpha: 0.10), size: 320),
          ),
          Positioned(
            top: 120,
            right: -120,
            child: _Blob(color: const Color(0xFF2AC8E0).withValues(alpha: 0.07), size: 300),
          ),
        ],
      ),
    );
  }
}

class _Blob extends StatelessWidget {
  const _Blob({required this.color, required this.size});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// 毛玻璃容器：半透明深底 + 模糊 + 细边。
class CsGlass extends StatelessWidget {
  const CsGlass({
    super.key,
    required this.child,
    this.radius = Cs.rCard,
    this.padding = EdgeInsets.zero,
    this.blur = 18,
    this.fill,
    this.border,
    this.width,
    this.height,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final Color? fill;
  final Color? border;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            color: fill ?? Colors.white.withValues(alpha: 0.055),
            borderRadius: r,
            border: Border.all(
              color: border ?? Colors.white.withValues(alpha: 0.08),
              width: 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 通用可点击卡片（玻璃底 + 轻缩放反馈）。
class CsCard extends StatefulWidget {
  const CsCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.all(16),
    this.radius = Cs.rCard,
    this.fill,
    this.border,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? fill;
  final Color? border;

  @override
  State<CsCard> createState() => _CsCardState();
}

class _CsCardState extends State<CsCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final card = CsGlass(
      radius: widget.radius,
      padding: widget.padding,
      fill: widget.fill,
      border: widget.border,
      child: widget.child,
    );
    if (widget.onTap == null && widget.onLongPress == null) return card;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? 0.975 : 1,
        duration: Cs.fast,
        curve: Cs.emphasized,
        child: card,
      ),
    );
  }
}

/// 段落标题：左侧标题 + 可选副标题 / 右侧尾部。
class CsSectionTitle extends StatelessWidget {
  const CsSectionTitle(
    this.title, {
    super.key,
    this.sub,
    this.icon,
    this.trailing,
    this.light = false,
  });

  final String title;
  final String? sub;
  final IconData? icon;
  final Widget? trailing;

  /// 浅底页面（发现/我的）传 true：用深墨绿字/图标，避免白字看不清。
  /// 默认 false，其它深色页面零影响。
  final bool light;

  @override
  Widget build(BuildContext context) {
    final ink = light ? const Color(0xFF2B2E42) : Cs.onSurface;
    final inkSoft = light ? const Color(0xFF5A5E78) : Cs.onVariant;
    final seed = light ? const Color(0xFF2B2E42) : Cs.seed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 12),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: seed.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 17, color: seed),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.1,
                  ),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    sub!,
                    style: TextStyle(
                      color: inkSoft,
                      fontSize: 11.5,
                      height: 1.2,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 胶囊按钮（实心 / 描边两种）。
class CsPill extends StatelessWidget {
  const CsPill({
    super.key,
    required this.text,
    this.icon,
    this.onTap,
    this.filled = true,
    this.height = 42,
    this.expand = false,
  });

  final String text;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool filled;
  final double height;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon,
              size: 17,
              color: filled ? const Color(0xFF06251B) : Cs.onSurface),
          const SizedBox(width: 7),
        ],
        Text(
          text,
          style: TextStyle(
            color: filled ? const Color(0xFF06251B) : Cs.onSurface,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: Cs.fast,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          gradient: filled ? Cs.brandGradient : null,
          color: filled ? null : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(Cs.rPill),
          border: filled
              ? null
              : Border.all(color: Colors.white.withValues(alpha: 0.12)),
          boxShadow: filled
              ? [
                  BoxShadow(
                    color: Cs.seed.withValues(alpha: 0.28),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: child,
      ),
    );
  }
}

/// 统一空 / 错误态。
class CsEmpty extends StatelessWidget {
  const CsEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.sub,
    this.action,
    this.onTap,
    this.light = false,
  });

  final IconData icon;
  final String title;
  final String? sub;
  final String? action;
  final VoidCallback? onTap;

  /// 浅底页面（发现/我的）传 true：用深墨绿字/图标，避免白字看不清。
  final bool light;

  @override
  Widget build(BuildContext context) {
    final ink = light ? const Color(0xFF2B2E42) : Cs.onSurface;
    final inkSoft = light ? const Color(0xFF5A5E78) : Cs.onVariant;
    final seed = light ? const Color(0xFF2B2E42) : Cs.seed;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: light
                    ? const Color(0x1400A06A)
                    : Colors.white.withValues(alpha: 0.05),
                shape: BoxShape.circle,
                border: Border.all(
                    color: light
                        ? const Color(0x2200A06A)
                        : Colors.white.withValues(alpha: 0.08)),
              ),
              child: Icon(icon, size: 34, color: seed),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: ink,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (sub != null) ...[
              const SizedBox(height: 8),
              Text(
                sub!,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: inkSoft, fontSize: 12.5, height: 1.45),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 20),
              Container(
                decoration: BoxDecoration(
                  gradient: light
                      ? const LinearGradient(
                          colors: [Color(0xFF5B5FA6), Color(0xFF2B2E42)])
                      : Cs.brandGradient,
                  borderRadius: BorderRadius.circular(Cs.rPill),
                ),
                child: CsPill(text: action!, icon: Icons.refresh_rounded,
                    onTap: onTap, filled: false),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 排行榜聚焦大卡（CyShine 的 LeaderboardSpotlight 观感）。
class CsSpotlight extends StatelessWidget {
  const CsSpotlight({
    super.key,
    required this.title,
    required this.subtitle,
    required this.covers,
    this.badge,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final List<String> covers;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 168,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Cs.rBig),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            // 全青绿：去掉原来的近黑蓝 #101820，整卡保持青绿调。
            colors: [Color(0xFF3A3E63), Color(0xFF2B2E42), Color(0xFF2B2E42)],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          boxShadow: [
            BoxShadow(
              color: Cs.seed.withValues(alpha: 0.14),
              blurRadius: 26,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            // 右侧斜排封面
            Positioned(
              right: -10,
              top: 10,
              bottom: 10,
              child: Row(
                children: [
                  for (var i = 0; i < covers.take(3).length; i++)
                    Transform.translate(
                      offset: Offset(i * -22.0, (i.isEven ? -6 : 8).toDouble()),
                      child: Transform.rotate(
                        angle: (i - 1) * 0.09,
                        child: _SpotCover(url: covers[i], size: 96 - i * 6),
                      ),
                    ),
                ],
              ),
            ),
            Positioned(
              left: 18,
              top: 18,
              right: 120,
              bottom: 18,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (badge != null)
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Cs.seed.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(Cs.rPill),
                        border: Border.all(
                            color: Cs.seed.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.local_fire_department_rounded,
                              size: 13, color: Cs.seed),
                          const SizedBox(width: 4),
                          Text(
                            badge!,
                            style: TextStyle(
                              color: Cs.seed,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 23,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.62),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotCover extends StatelessWidget {
  const _SpotCover({required this.url, required this.size});
  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: const Color(0xFF163A2C),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? const Icon(Icons.album_rounded, color: Cs.onVariant)
          : Image.network(
              url,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.album_rounded, color: Cs.onVariant),
            ),
    );
  }
}

/// 双列瀑布流（用于精选歌单）。子项高度由 itemHeight 决定交错感。
class CsMasonryGrid extends StatelessWidget {
  const CsMasonryGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.spacing = 12,
    this.padding = EdgeInsets.zero,
  });

  final int itemCount;
  final Widget Function(BuildContext, int) itemBuilder;
  final double spacing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final colW = (constraints.maxWidth - spacing) / 2;
          // 两列顶部严格对齐（不再整体下移），配合等高的卡片实现逐行对齐。
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _MasonryColumn(
                  width: colW,
                  spacing: spacing,
                  offset: 0,
                  indexes: [for (var i = 0; i < itemCount; i += 2) i],
                  itemBuilder: itemBuilder,
                ),
              ),
              SizedBox(width: spacing),
              Expanded(
                child: _MasonryColumn(
                  width: colW,
                  spacing: spacing,
                  offset: 0,
                  indexes: [for (var i = 1; i < itemCount; i += 2) i],
                  itemBuilder: itemBuilder,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MasonryColumn extends StatelessWidget {
  const _MasonryColumn({
    required this.width,
    required this.spacing,
    required this.offset,
    required this.indexes,
    required this.itemBuilder,
  });

  final double width;
  final double spacing;
  final double offset;
  final List<int> indexes;
  final Widget Function(BuildContext, int) itemBuilder;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: Offset(0, offset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final i in indexes) ...[
            itemBuilder(context, i),
            SizedBox(height: spacing),
          ],
        ],
      ),
    );
  }
}

/// 悬浮迷你播放条（CyShine 的 floating player：胶囊 + 封面 + 歌名 + 播放键）。
class CsMiniPlayer extends StatelessWidget {
  const CsMiniPlayer({
    super.key,
    required this.player,
    this.onOpen,
  });

  final MusicPlayer player;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: player,
      builder: (context, _) {
        final t = player.current;
        if (t == null) return const SizedBox.shrink();
        return GestureDetector(
          onTap: onOpen,
          child: CsGlass(
            radius: Cs.rPill,
            height: 58,
            padding: const EdgeInsets.fromLTRB(7, 6, 8, 6),
            blur: 22,
            fill: Colors.white.withValues(alpha: 0.09),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(Cs.rPill),
                  child: SizedBox.square(
                    dimension: 44,
                    child: t.cover.isEmpty
                        ? Container(
                            color: const Color(0xFF163A2C),
                            child: const Icon(Icons.music_note_rounded,
                                size: 20, color: Cs.onVariant),
                          )
                        : Image.network(
                            t.cover,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: const Color(0xFF163A2C),
                              child: const Icon(Icons.music_note_rounded,
                                  size: 20, color: Cs.onVariant),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        t.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Cs.onSurface,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        t.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Cs.onVariant, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => player.toggle(),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      gradient: Cs.brandGradient,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      player.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: const Color(0xFF06251B),
                      size: 24,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 底部悬浮胶囊导航（发现 / 歌单 / 我的）。
class CsCapsuleNav extends StatelessWidget {
  const CsCapsuleNav({
    super.key,
    required this.index,
    required this.onSelect,
  });

  final int index;
  final ValueChanged<int> onSelect;

  static const _items = [
    (Icons.explore_rounded, '发现'),
    (Icons.queue_music_rounded, '歌单'),
    (Icons.person_rounded, '我的'),
  ];

  @override
  Widget build(BuildContext context) {
    return Center(
      child: CsGlass(
        radius: Cs.rPill,
        height: 62,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        blur: 24,
        fill: Colors.white.withValues(alpha: 0.10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _items.length; i++)
              _NavItem(
                icon: _items[i].$1,
                label: _items[i].$2,
                active: i == index,
                onTap: () => onSelect(i),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: Cs.medium,
        curve: Cs.emphasized,
        padding: EdgeInsets.symmetric(horizontal: active ? 18 : 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? Cs.seed.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(Cs.rPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 21,
                color: active ? Cs.seed : Cs.onVariant),
            if (active) ...[
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: Cs.seed,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 底部胶囊区域（迷你播放条 + 导航），用于外壳页统一收尾。
class CsBottomDock extends StatelessWidget {
  const CsBottomDock({
    super.key,
    required this.player,
    required this.navIndex,
    required this.onNavSelect,
    this.onOpenPlayer,
  });

  final MusicPlayer player;
  final int navIndex;
  final ValueChanged<int> onNavSelect;
  final VoidCallback? onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom + 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CsMiniPlayer(player: player, onOpen: onOpenPlayer),
          const SizedBox(height: 10),
          CsCapsuleNav(index: navIndex, onSelect: onNavSelect),
        ],
      ),
    );
  }
}

/// 统一封面圆角图，带占位与错误兜底。
class CsCover extends StatelessWidget {
  const CsCover({
    super.key,
    required this.url,
    this.radius = 16,
    this.size,
  });

  final String url;
  final double radius;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final img = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: url.isEmpty
            ? Container(
                color: const Color(0xFF163A2C),
                child: const Icon(Icons.album_rounded,
                    color: Cs.onVariant, size: 26),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: const Color(0xFF163A2C),
                  child: const Icon(Icons.album_rounded,
                      color: Cs.onVariant, size: 26),
                ),
              ),
      ),
    );
    return img;
  }
}
