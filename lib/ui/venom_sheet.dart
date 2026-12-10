import 'package:flutter/material.dart';

import '../core/sound_fx.dart';
import 'cyshine.dart';

/// 蝰蛇音效与调音台：照酷狗「蝰蛇音效与调音台」版式做的 Flutter 面板。
///
/// 顶部：总开关 + 当前音效；下方低频/声场/人声/谐波四维滑杆；
/// 三个 Tab：蝰蛇音效（卡片网格）/ 声场调音 / 参量均衡。
/// 所有调节都通过 [SoundFx] 下发到原生 DSP，真实生效、切歌不中断。
Future<void> showVenomSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => const VenomSheet(),
  );
}

class VenomSheet extends StatefulWidget {
  const VenomSheet({super.key});

  @override
  State<VenomSheet> createState() => _VenomSheetState();
}

class _VenomSheetState extends State<VenomSheet>
    with SingleTickerProviderStateMixin {
  final SoundFx _fx = SoundFx.instance;
  late TabController _tab;

  int _selected = 0;
  bool _on = true;

  // 分类标签：全部音效 / 官方旗舰 / 3D空间 / 复古介质 / 曲风人声
  static const List<String> _categories = [
    '全部音效',
    '官方旗舰',
    '3D空间',
    '复古介质',
    '曲风人声',
  ];
  String _category = '全部音效';

  // 四维强度（0~100），对应图二的低频/声场/人声/谐波。
  double _bass = 28;
  double _stage = 46;
  double _vocal = 44;
  double _harmonic = 24;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _on = _fx.venomEnabled || _fx.enabled;
    final vt = _fx.venomTuning;
    if (vt != null) {
      final idx = kVenomTunings.indexWhere((t) => t.name == vt.name);
      if (idx >= 0) _selected = idx;
    }
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  /// 把「选中音效 + 四维滑杆」合成为一条曲线下发。
  Future<void> _apply() async {
    final base = kVenomTunings[_selected.clamp(0, kVenomTunings.length - 1)];
    final k = _on ? 1.0 : 0.0;
    // 四维 → 5 段增益：低频段吃 bass，中低频吃 stage，中频吃 vocal，高频吃 harmonic。
    final gains = <double>[
      base.gains[0] + (_bass / 100) * 0.30 * k,
      base.gains[1] + (_stage / 100) * 0.12 * k,
      base.gains[2] + (_vocal / 100) * 0.26 * k,
      base.gains[3] + (_harmonic / 100) * 0.18 * k,
      base.gains[4] + (_stage / 100) * 0.14 * k,
    ];
    final tuned = SfxTuning(
      name: base.name,
      brand: base.brand,
      description: base.description,
      gains: gains,
      loudness: base.loudness * k,
    );
    _fx.venomTuningOverride = tuned;
    await _fx.selectVenom(_selected);
    await _fx.setVenomEnabled(_on);
  }

  Future<void> _pick(int i) async {
    setState(() => _selected = i);
    await _apply();
  }

  Future<void> _toggle(bool v) async {
    setState(() => _on = v);
    await _apply();
  }

  Future<void> _slide(void Function() change) async {
    setState(change);
    await _apply();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF15181C), Color(0xFF0B0D10)],
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.9,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '蝰蛇音效与调音台',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '当前音效：${kVenomTunings[_selected].name}',
                            style: TextStyle(
                              color: Cs.seedSoft.withValues(alpha: 0.85),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: _on,
                      activeTrackColor: Cs.seed,
                      onChanged: _toggle,
                    ),
                  ],
                ),
              ),
              // 四维滑杆
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                  child: Column(
                    children: [
                      _slider('低频', _bass, Cs.seed, (v) =>
                          _slide(() => _bass = v)),
                      _slider('声场', _stage, const Color(0xFF4FD1C5), (v) =>
                          _slide(() => _stage = v)),
                      _slider('人声', _vocal, const Color(0xFF63A4FF), (v) =>
                          _slide(() => _vocal = v)),
                      _slider('谐波', _harmonic, const Color(0xFFFFC46B), (v) =>
                          _slide(() => _harmonic = v)),
                    ],
                  ),
                ),
              ),
              // Tab
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: TabBar(
                    controller: _tab,
                    indicator: BoxDecoration(
                      color: Cs.seed.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    labelColor: Cs.seedSoft,
                    unselectedLabelColor: Colors.white54,
                    labelStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                    tabs: const [
                      Tab(text: '蝰蛇音效'),
                      Tab(text: '声场调音'),
                      Tab(text: '参量均衡'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: TabBarView(
                  controller: _tab,
                  children: [
                    _gridTab(),
                    _stageTab(),
                    _eqTab(),
                  ],
                ),
              ),
              SizedBox(height: bottom),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slider(String label, double value, Color color,
      ValueChanged<double> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
          Expanded(
            child: Slider(
              value: value,
              min: 0,
              max: 100,
              activeColor: color,
              inactiveColor: Colors.white.withValues(alpha: 0.12),
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 34,
            child: Text(
              '${value.round()}%',
              textAlign: TextAlign.right,
              style: TextStyle(color: color, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  /// 当前分类下的音效索引（保留原列表里的下标，供选中态/ DSP 使用）。
  List<int> _visibleIndices() {
    final out = <int>[];
    for (var i = 0; i < kVenomTunings.length; i++) {
      final t = kVenomTunings[i];
      if (_category == '全部音效' || t.cats.contains(_category)) out.add(i);
    }
    return out;
  }

  Widget _gridTab() {
    final indices = _visibleIndices();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 分类标签行
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 18),
            itemBuilder: (context, i) {
              final c = _categories[i];
              final active = c == _category;
              return GestureDetector(
                onTap: () => setState(() => _category = c),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      c,
                      style: TextStyle(
                        color: active ? Cs.seedSoft : Colors.white54,
                        fontSize: 13.5,
                        fontWeight:
                            active ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      width: active ? 18 : 0,
                      height: 3,
                      decoration: BoxDecoration(
                        color: Cs.seed,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: (indices.length / 2).ceil(),
            itemBuilder: (context, row) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    for (var col = 0; col < 2; col++)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(right: col == 0 ? 8 : 0),
                          child: row * 2 + col < indices.length
                              ? _effectCard(indices[row * 2 + col])
                              : const SizedBox.shrink(),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _effectCard(int i) {
    if (i >= kVenomTunings.length) return const SizedBox.shrink();
    final t = kVenomTunings[i];
    final selected = i == _selected;
    final tint = _tintFor(t.name);
    return GestureDetector(
      onTap: () => _pick(i),
      child: Container(
        constraints: const BoxConstraints(minHeight: 132),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    const Color(0xFF5A4418).withValues(alpha: 0.95),
                    const Color(0xFF3A2E12).withValues(alpha: 0.9),
                  ],
                )
              : null,
          color: selected ? null : const Color(0xFF1B1E24),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? const Color(0xFFE8B24C).withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.05),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // 左上角彩色圆角图标块（对齐图片）
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(_iconFor(t.name), size: 19, color: tint),
                ),
                const Spacer(),
                // 右上角角标：选中显示「使用中」，否则显示品牌标签
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFFE8B24C)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    selected ? '使用中' : t.brand.trim(),
                    style: TextStyle(
                      color: selected ? Colors.black : tint,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              t.name,
              style: TextStyle(
                color: selected ? const Color(0xFFFFE0A0) : Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.48),
                fontSize: 11,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 每个音效的图标（按名称匹配，扩充后不依赖下标）。
  IconData _iconFor(String name) {
    return switch (name) {
      '3D丽音' => Icons.surround_sound_rounded,
      '超重低音' => Icons.graphic_eq_rounded,
      '纯净人声' => Icons.record_voice_over_rounded,
      'HiFi现场' => Icons.music_note_rounded,
      '5.1全景声' => Icons.spatial_audio_rounded,
      '黑钻蝰蛇·母带' => Icons.diamond_rounded,
      '蝰蛇·超清母带' => Icons.high_quality_rounded,
      '3D旋转' => Icons.rotate_90_degrees_ccw_rounded,
      '3D环绕' => Icons.surround_sound_rounded,
      '影院环绕' => Icons.theaters_rounded,
      '音乐厅' => Icons.account_balance_rounded,
      '黑胶唱片' => Icons.album_rounded,
      '磁带录音' => Icons.sd_card_rounded,
      '电子管' => Icons.electric_bolt_rounded,
      '流行人声' => Icons.mic_none_rounded,
      '摇滚现场' => Icons.music_note_rounded,
      '抒情慢歌' => Icons.favorite_border_rounded,
      _ => Icons.audiotrack_rounded,
    };
  }

  /// 每个音效图标/角标的主题色。
  Color _tintFor(String name) {
    return switch (name) {
      '3D丽音' || '3D旋转' || '3D环绕' || '影院环绕' || '音乐厅' =>
        const Color(0xFF4FD1C5),
      '超重低音' || '摇滚现场' => const Color(0xFFFF8A65),
      '纯净人声' || '流行人声' || '抒情慢歌' => const Color(0xFF63A4FF),
      'HiFi现场' || '蝰蛇·超清母带' => const Color(0xFFE8B24C),
      '黑钻蝰蛇·母带' || '黑胶唱片' || '磁带录音' || '电子管' =>
        const Color(0xFFC9A06B),
      '5.1全景声' => const Color(0xFF9C7BFF),
      _ => Cs.seed,
    };
  }

  Widget _stageTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      children: [
        const Text(
          '声场调音',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '低频下潜、声场宽度、人声通透与齿音抑制，实时作用于当前音效。',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.5),
            fontSize: 12.5,
          ),
        ),
        const SizedBox(height: 14),
        _slider('低频下潜', _bass, Cs.seed, (v) => _slide(() => _bass = v)),
        _slider('声场宽度', _stage, const Color(0xFF4FD1C5), (v) =>
            _slide(() => _stage = v)),
        _slider('人声通透', _vocal, const Color(0xFF63A4FF), (v) =>
            _slide(() => _vocal = v)),
        _slider('谐波修复', _harmonic, const Color(0xFFFFC46B), (v) =>
            _slide(() => _harmonic = v)),
      ],
    );
  }

  Widget _eqTab() {
    final base = kVenomTunings[_selected.clamp(0, kVenomTunings.length - 1)];
    final anchors = kSfxAnchors;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      itemCount: anchors.length,
      itemBuilder: (context, i) {
        final hz = anchors[i];
        final db = base.gains[i] * 12;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  hz >= 1000 ? '${(hz / 1000).toStringAsFixed(1)}kHz' : '${hz.round()}Hz',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const Spacer(),
                Text(
                  '${db >= 0 ? '+' : ''}${db.toStringAsFixed(1)} dB',
                  style: TextStyle(color: Cs.seedSoft, fontSize: 12),
                ),
              ],
            ),
            Slider(
              value: db,
              min: -12,
              max: 12,
              activeColor: Cs.seed,
              inactiveColor: Colors.white.withValues(alpha: 0.12),
              onChanged: (v) {
                // 参量均衡直接改当前音效某一频段（会话内生效）。
                final gains = List<double>.from(base.gains);
                gains[i] = v / 12;
                final tuned = SfxTuning(
                  name: base.name,
                  brand: base.brand,
                  description: base.description,
                  gains: gains,
                  loudness: base.loudness,
                );
                setState(() => _fx.venomTuningOverride = tuned);
                _fx.selectVenom(_selected);
              },
            ),
            const SizedBox(height: 6),
          ],
        );
      },
    );
  }
}
