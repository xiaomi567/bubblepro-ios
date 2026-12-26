import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/lite_flags.dart';
import '../core/sound_fx.dart';
import 'cyshine.dart';

/// 品牌调音面板：卡片切换即时生效，曲线可视化 + 强度微调。
///
/// 所有模式共用这一个面板，跟着播放器走，不需要重建播放器。
Future<void> showSoundEffectSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (_) => const _SoundEffectSheet(),
  );
}

class _SoundEffectSheet extends StatefulWidget {
  const _SoundEffectSheet();

  @override
  State<_SoundEffectSheet> createState() => _SoundEffectSheetState();
}

class _SoundEffectSheetState extends State<_SoundEffectSheet> {
  final SoundFx _fx = SoundFx.instance;

  @override
  void initState() {
    super.initState();
    _fx.addListener(_onChanged);
    // 精简版仅保留白名单品牌：历史残留的其它音效归位到原声，
    // 避免面板顶部出现列表里没有的「当前音效」。首帧后执行，避开 initState 期间 setState。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!Lite.sfxBrandIndexes.contains(_fx.index) ||
          _fx.venomEnabled ||
          _fx.masterEnabled ||
          _fx.appleEnabled) {
        _fx.select(Lite.sfxBrandIndexes.first);
      }
    });
  }

  @override
  void dispose() {
    _fx.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    final cur = _fx.current;

    return ClipRRect(
      borderRadius:
          const BorderRadius.vertical(top: Radius.circular(Cs.rSheet)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          constraints: BoxConstraints(maxHeight: maxH),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFF1B2420).withValues(alpha: 0.98),
                const Color(0xFF0C0D0E),
              ],
            ),
            border: Border(
              top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _grabber(),
              _header(cur),
              Flexible(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(18, 4, 18, 22 + bottom),
                  children: [
                    _nowCard(cur),
                    const SizedBox(height: 18),
                    _strength(cur),
                    const SizedBox(height: 20),
                    _label('品牌调音'),
                    const SizedBox(height: 10),
                    _grid(),
                    const SizedBox(height: 14),
                    Text(
                      '切换后实时加载对应品牌频响曲线，搭配动态响度压缩与软限幅，'
                      '安全提升整体响度，手机仅两格音量就能获得饱满听感，所有机型通用。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: Cs.onVariant.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grabber() => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 6),
        child: Container(
          width: 38,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      );

  Widget _header(SfxTuning cur) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 2, 12, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '音效',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '品牌调音 · 实时生效',
                    style: TextStyle(
                      fontSize: 12,
                      color: Cs.onVariant.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
            _pill(cur.brand),
            const SizedBox(width: 6),
            IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.close_rounded, size: 20),
              color: Colors.white70,
            ),
          ],
        ),
      );

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Cs.seed.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(Cs.rPill),
          border: Border.all(color: Cs.seed.withValues(alpha: 0.28)),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: Cs.seed,
          ),
        ),
      );

  /// 当前生效卡：大标题 + 五段曲线柱 + 说明
  Widget _nowCard(SfxTuning t) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Cs.rBig),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Cs.seed.withValues(alpha: 0.16),
            Colors.white.withValues(alpha: 0.03),
          ],
        ),
        border: Border.all(color: Cs.seed.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.name,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      t.description,
                      style: TextStyle(
                        fontSize: 11.8,
                        height: 1.45,
                        color: Cs.onVariant.withValues(alpha: 0.9),
                      ),
                    ),
                    if (t.loudness > 0) ...[
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Icon(Icons.graphic_eq_rounded,
                              size: 12, color: Cs.seed.withValues(alpha: 0.9)),
                          const SizedBox(width: 4),
                          Text(
                            '频响曲线 + 动态响度 +${(t.loudness * _fx.strength).toStringAsFixed(1)} dB',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Cs.seed.withValues(alpha: 0.9),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 14),
              _Curve(gains: t.gains, strength: _fx.strength),
            ],
          ),
        ],
      ),
    );
  }

  Widget _strength(SfxTuning t) {
    final on = _fx.enabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '强度',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : Colors.white38,
              ),
            ),
            const Spacer(),
            Text(
              '${(_fx.strength * 100).round()}%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: on ? Cs.seed : Colors.white38,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 4,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            activeTrackColor: Cs.seed,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.10),
            thumbColor: Colors.white,
            overlayColor: Cs.seed.withValues(alpha: 0.14),
          ),
          child: Slider(
            value: _fx.strength,
            min: 0.3,
            max: 1.0,
            onChanged: on ? (v) => _fx.setStrength(v) : null,
          ),
        ),
      ],
    );
  }

  Widget _label(String s) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(
          s,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: Cs.onVariant.withValues(alpha: 0.75),
          ),
        ),
      );

  Widget _grid() {
    // 精简版仅展示白名单品牌：原声直出 / 苹果调音 / JBL 调音。
    // 网格序号是展示位，真实索引用 real 取，保证选中判断与切音都落到正确预设。
    final indexes = Lite.sfxBrandIndexes;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.18,
      ),
      itemCount: indexes.length,
      itemBuilder: (_, i) {
        final real = indexes[i];
        final t = kSfxTunings[real];
        final sel = real == _fx.index;
        return _Card(
          tuning: t,
          selected: sel,
          onTap: () => _fx.select(real),
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card(
      {required this.tuning, required this.selected, required this.onTap});

  final SfxTuning tuning;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: Cs.fast,
        curve: Cs.emphasized,
        padding: const EdgeInsets.fromLTRB(13, 12, 12, 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Cs.rCard),
          color: selected
              ? Cs.seed.withValues(alpha: 0.13)
              : Colors.white.withValues(alpha: 0.045),
          border: Border.all(
            color: selected
                ? Cs.seed.withValues(alpha: 0.75)
                : Colors.white.withValues(alpha: 0.07),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tuning.brand,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w800,
                      color: selected ? Cs.seed : Colors.white38,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle_rounded,
                      size: 14, color: Cs.seed),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              tuning.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Text(
                tuning.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.4,
                  color: Cs.onVariant.withValues(alpha: 0.72),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 五段曲线柱状图：直观看出这条曲线的「性格」。
class _Curve extends StatelessWidget {
  const _Curve({required this.gains, required this.strength});

  final List<double> gains;
  final double strength;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 62,
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: List.generate(gains.length, (i) {
          final v = (gains[i] * strength).clamp(-1.0, 1.0);
          // 以中线为 0，向上向下按比例长
          final up = v >= 0;
          final h = (v.abs() * 16) + 2;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5),
              child: Align(
                alignment: up ? Alignment.bottomCenter : Alignment.topCenter,
                child: Container(
                  height: h,
                  decoration: BoxDecoration(
                    color: Cs.seed.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
