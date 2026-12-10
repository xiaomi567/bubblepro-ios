import 'package:flutter/material.dart';

import '../core/sound_fx.dart';

/// 大师调音（OPPO Enco Air5 Pro 同款 · Co-Created with DynAudio）。
///
/// 照截图版式：浅色背景 / 标题「大师调音」/ 分组「推荐」/
/// 5 款调音单选卡片（标题 + DYN AUDIO 蓝色徽标 + 描述 + 单选圆钮）/
/// 下方 BassWave™ 动态低音卡片（开关 + 强度滑杆 0~100）。
/// 所有调节即时下发到 [SoundFx] 原生 DSP，切歌不中断。
Future<void> showMasterTuningSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => const MasterTuningSheet(),
  );
}

class MasterTuningSheet extends StatefulWidget {
  const MasterTuningSheet({super.key});

  @override
  State<MasterTuningSheet> createState() => _MasterTuningSheetState();
}

class _MasterTuningSheetState extends State<MasterTuningSheet> {
  final SoundFx _fx = SoundFx.instance;

  int _selected = 0;
  bool _on = true;
  bool _bassWave = false;
  double _level = 0;

  @override
  void initState() {
    super.initState();
    _selected = _fx.masterIndex.clamp(0, kMasterTunings.length - 1);
    _on = _fx.masterEnabled;
    _bassWave = _fx.bassWaveOn;
    _level = _fx.bassWaveLevel;
  }

  Future<void> _applyMaster() async {
    await _fx.selectMaster(_selected);
    await _fx.setMasterEnabled(_on);
  }

  Future<void> _pick(int i) async {
    setState(() => _selected = i);
    // 选一款即视为启用大师调音。
    if (!_on) setState(() => _on = true);
    await _applyMaster();
  }

  Future<void> _toggleBassWave(bool v) async {
    setState(() => _bassWave = v);
    await _fx.setBassWaveEnabled(v);
  }

  Future<void> _slide(double v) async {
    setState(() => _level = v);
    await _fx.setBassWaveLevel(v);
  }

  static const Color _blue = Color(0xFF3478F6);
  static const Color _ink = Color(0xFF1A1A1C);
  static const Color _sub = Color(0xFF9A9AA0);

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFF4F5F7),
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.9,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.only(bottom: bottom + 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(22, 18, 22, 4),
                  child: Text(
                    '大师调音',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(22, 10, 22, 8),
                  child: Text(
                    '推荐',
                    style: TextStyle(
                      color: _sub,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                // ── 5 款调音卡片 ─────────────────────────────────
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < kMasterTunings.length; i++)
                        Column(
                          children: [
                            _tuningRow(kMasterTunings[i], i),
                            if (i < kMasterTunings.length - 1)
                              Padding(
                                padding: const EdgeInsets.only(left: 20),
                                child: Divider(
                                  height: 1,
                                  thickness: 0.6,
                                  color: Colors.black.withValues(alpha: 0.07),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                // ── BassWave 动态低音 ────────────────────────────
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'BassWave™ 动态低音',
                                  style: TextStyle(
                                    color: _ink,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '动态调校低频，下潜深沉不失细节，保真度更高',
                                  style: TextStyle(
                                    color: _sub.withValues(alpha: 0.95),
                                    fontSize: 12.5,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Switch(
                            value: _bassWave,
                            onChanged: _toggleBassWave,
                            activeThumbColor: Colors.white,
                            activeTrackColor: _blue,
                            inactiveThumbColor: Colors.white,
                            inactiveTrackColor: const Color(0xFFD8DAE0),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '${_level.round()}',
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: _blue,
                          inactiveTrackColor: const Color(0xFFE2E4E9),
                          thumbColor: _blue,
                          overlayColor: _blue.withValues(alpha: 0.12),
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 9,
                          ),
                          trackHeight: 5,
                        ),
                        child: Slider(
                          value: _level,
                          min: 0,
                          max: 100,
                          divisions: 100,
                          onChanged: _bassWave ? _slide : null,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: const [
                            Text('减弱',
                                style: TextStyle(color: _sub, fontSize: 12)),
                            Text('增强',
                                style: TextStyle(color: _sub, fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tuningRow(SfxTuning t, int i) {
    final selected = _selected == i && _on;
    return InkWell(
      onTap: () => _pick(i),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        t.name,
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _dynBadge(),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t.description,
                    style: const TextStyle(
                      color: _sub,
                      fontSize: 12.5,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? _blue : const Color(0xFFC8CBD2),
                  width: selected ? 7 : 2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 蓝色「CO-CREATED WITH DYN AUDIO」小徽标。
  Widget _dynBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: _blue,
        borderRadius: BorderRadius.circular(3),
      ),
      child: const Text(
        'CO-CREATED WITH\nDYN AUDIO',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: 6.5,
          fontWeight: FontWeight.w800,
          height: 1.05,
        ),
      ),
    );
  }
}
