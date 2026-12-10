import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/sound_fx.dart';
import 'cyshine.dart';

/// 气泡水Pro音频输出：均衡器 + 响度增强的 DSP 链，实时作用于播放。
///
/// 由栖音手机版「SP 音频输出」移植而来，改用气泡水Pro自身的 HxCore
/// 软件音频引擎（SoundFx）与设计语言，不依赖 miuix / provider。
class BubbleAudioOutputPage extends StatefulWidget {
  const BubbleAudioOutputPage({super.key});

  @override
  State<BubbleAudioOutputPage> createState() => _BubbleAudioOutputPageState();
}

class _BubbleAudioOutputPageState extends State<BubbleAudioOutputPage> {
  final SoundFx _fx = SoundFx.instance;

  @override
  void initState() {
    super.initState();
    _fx.addListener(_onChanged);
  }

  @override
  void dispose() {
    _fx.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// 输出通路底部选择面板。
  Future<void> _pickOutput() async {
    final bottom = MediaQuery.paddingOf(context).bottom;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ClipRRect(
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(Cs.rSheet)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            decoration: BoxDecoration(
              color: Cs.sLow.withValues(alpha: 0.97),
              border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
            ),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _grabber(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('输出通路',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white)),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.close_rounded, size: 20),
                          color: Colors.white60,
                        ),
                      ],
                    ),
                  ),
                  for (final entry in SoundFx.outputOptions.entries)
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          _fx.setEngineOutput(entry.key);
                          Navigator.of(context).maybePop();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 13),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.value,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: entry.key == _fx.engineOutput
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: entry.key == _fx.engineOutput
                                        ? Cs.seed
                                        : Colors.white.withValues(alpha: 0.85),
                                  ),
                                ),
                              ),
                              if (entry.key == _fx.engineOutput)
                                Icon(Icons.check_rounded,
                                    size: 19, color: Cs.seed),
                            ],
                          ),
                        ),
                      ),
                    ),
                  SizedBox(height: 10 + bottom),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _grabber() => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Container(
          width: 38,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      );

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

  Widget _chainChip({
    required IconData icon,
    required String label,
    required bool active,
  }) {
    final tint = active ? Colors.white : Colors.white.withValues(alpha: 0.55);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: active
            ? Colors.white.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: tint),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                  color: tint, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Text(label,
              style: TextStyle(
                  color: Cs.onVariant.withValues(alpha: 0.8), fontSize: 13)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = _fx.engineEnabled;
    final gain = _fx.engineGainDb;
    final boostOn = gain > 0.05;
    final eqOn = _fx.enabled; // 已选品牌调音
    final outputLabel = SoundFx.outputOptions[_fx.engineOutput] ?? '自动';
    final bitDepth = _fx.outputBitDepth == 'auto' ? '自动' : '${_fx.outputBitDepth}bit';
    final sampleRate =
        _fx.outputSampleRate == 'auto' ? '跟随音源' : '${_fx.outputSampleRate} Hz';

    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: Stack(
        children: [
          const Positioned.fill(child: CsBackdrop()),
          CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: Cs.sLowest.withValues(alpha: 0.86),
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded,
                      size: 18, color: Colors.white),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                title: const Text('气泡水Pro音频输出',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Colors.white)),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: _engineCard(on, eqOn, boostOn, outputLabel),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: _label('响度增强'),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: _gainCard(on, gain),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Text(
                    _fx.enabled
                        ? '均衡器当前跟随「品牌调音」：${_fx.current.name}'
                        : '均衡器当前为原声直出；到「音效」里选一个品牌曲线即可叠加',
                    style: TextStyle(
                        color: Cs.onVariant.withValues(alpha: 0.7),
                        fontSize: 11.5,
                        height: 1.5),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: _label('输出通路'),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: _outputCard(on, outputLabel),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: _label('引擎信息'),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: _infoCard(bitDepth, sampleRate),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                  child: Text(
                    '气泡水Pro音频输出为音频效果引擎：均衡器与响度增强由 HxCore 软件 DSP '
                    '在解码后的 PCM 上实时处理，不依赖系统音效接口，所有机型通用；'
                    '输出通路与位深 / 采样率为偏好设置，切换后下一首生效。',
                    style: TextStyle(
                        color: Cs.onVariant.withValues(alpha: 0.6),
                        fontSize: 11.5,
                        height: 1.65),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _engineCard(bool on, bool eqOn, bool boostOn, String outputLabel) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Cs.rBig),
        gradient: Cs.brandGradient,
        boxShadow: [
          BoxShadow(
            color: Cs.seed.withValues(alpha: 0.22),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.graphic_eq_rounded,
                    color: Colors.white, size: 23),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('SP',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4)),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text('OUTPUT',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      on ? '引擎运行中 · DSP 链已接管输出' : '引擎已关闭 · 音频直出',
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: on,
                activeTrackColor: Colors.white,
                activeThumbColor: Cs.seedDeep,
                onChanged: (v) => _fx.setEngineEnabled(v),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _chainChip(
                  icon: Icons.equalizer_rounded,
                  label: '均衡器',
                  active: on && eqOn),
              const Icon(Icons.chevron_right_rounded,
                  size: 15, color: Colors.white70),
              _chainChip(
                  icon: Icons.volume_up_rounded,
                  label: '响度增强',
                  active: on && boostOn),
              const Icon(Icons.chevron_right_rounded,
                  size: 15, color: Colors.white70),
              _chainChip(
                  icon: Icons.speaker_rounded,
                  label: outputLabel,
                  active: on),
            ],
          ),
        ],
      ),
    );
  }

  Widget _gainCard(bool on, double gain) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: Cs.sContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Cs.rCard),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('增益',
                  style: TextStyle(
                      color: on ? Colors.white : Colors.white38,
                      fontSize: 15,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(
                gain <= 0.05 ? '关闭' : '+${gain.toStringAsFixed(1)} dB',
                style: TextStyle(
                    color: on ? Cs.seed : Colors.white38,
                    fontSize: 13,
                    fontWeight: FontWeight.w700),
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
              value: gain,
              max: SoundFx.maxGainDb,
              divisions: 24,
              label: '+${gain.toStringAsFixed(1)} dB',
              onChanged: on ? (v) => _fx.setEngineGain(v) : null,
            ),
          ),
          Text(
            '在品牌调音响度之上再叠加整体响度，0 dB 为不处理；'
            '对已经压得很满的母带不要加太多，避免削波。',
            style: TextStyle(
                color: Cs.onVariant.withValues(alpha: 0.65),
                fontSize: 11.5,
                height: 1.55),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _outputCard(bool on, String outputLabel) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(Cs.rCard),
        onTap: on ? _pickOutput : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Cs.sContainer.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(Cs.rCard),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('音频通路',
                        style: TextStyle(
                            color: on ? Colors.white : Colors.white38,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(
                      '软件 DSP 引擎下通路为偏好设置，切换后下一首生效',
                      style: TextStyle(
                          color: Cs.onVariant.withValues(alpha: 0.6),
                          fontSize: 12,
                          height: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                outputLabel,
                style: TextStyle(
                    color: on ? Cs.seed : Colors.white38,
                    fontSize: 13,
                    fontWeight: FontWeight.w600),
              ),
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 20, color: Colors.white.withValues(alpha: 0.4)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoCard(String bitDepth, String sampleRate) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: Cs.sContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Cs.rCard),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        children: [
          _infoRow('引擎版本',
              '${SoundFx.engineVersion} · build ${SoundFx.engineBuild}'),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),
          _infoRow('DSP 链路', '均衡器 → 响度增强 → 输出'),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),
          _infoRow('位深 / 采样率', '$bitDepth · $sampleRate'),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),
          _infoRow('生效范围', '本地与在线播放全部生效'),
        ],
      ),
    );
  }
}
