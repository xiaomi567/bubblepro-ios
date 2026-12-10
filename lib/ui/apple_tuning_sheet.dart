import 'package:flutter/material.dart';

import '../core/media_notification.dart';
import '../core/sound_fx.dart';

/// 苹果耳机调音（AirPods Pro 3 同款）。
///
/// 精致版式：浅色毛玻璃背景 / 耳机头图 / 5 款调音单选卡片 /
/// 底部「蓝牙歌词」开关卡片。调音走 [SoundFx] 原生 DSP，
/// 蓝牙歌词走 [MediaNotification] → MediaSession metadata（车机/蓝牙耳机显示）。
Future<void> showAppleTuningSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => const AppleTuningSheet(),
  );
}

class AppleTuningSheet extends StatefulWidget {
  const AppleTuningSheet({super.key});

  @override
  State<AppleTuningSheet> createState() => _AppleTuningSheetState();
}

class _AppleTuningSheetState extends State<AppleTuningSheet> {
  final SoundFx _fx = SoundFx.instance;

  int _selected = 0;
  bool _on = true;
  bool _btLyric = false;

  @override
  void initState() {
    super.initState();
    _selected = _fx.appleIndex.clamp(0, kAppleTunings.length - 1);
    _on = _fx.appleEnabled;
    _btLyric = MediaNotification.bluetoothLyric;
  }

  Future<void> _applyApple() async {
    await _fx.selectApple(_selected);
    await _fx.setAppleEnabled(_on);
  }

  Future<void> _pick(int i) async {
    setState(() {
      _selected = i;
      _on = true; // 选一款即视为启用
    });
    await _applyApple();
  }

  Future<void> _toggleBtLyric(bool v) async {
    setState(() => _btLyric = v);
    await MediaNotification.setBluetoothLyric(v);
  }

  static const Color _accent = Color(0xFF0A84FF);
  static const Color _ink = Color(0xFF1C1C1E);
  static const Color _sub = Color(0xFF8E8E93);

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF7F8FA), Color(0xFFEDEFF3)],
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.9,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.only(bottom: bottom + 18),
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
                // ── 头部：耳机图标 + 标题 ────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 4),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF4DA2FF), Color(0xFF0066E0)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(13),
                          boxShadow: [
                            BoxShadow(
                              color: _accent.withValues(alpha: 0.28),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.headphones_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '苹果耳机调音',
                              style: TextStyle(
                                color: _ink,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'AirPods Pro 3 · 专属调音方案',
                              style: TextStyle(color: _sub, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(22, 14, 22, 8),
                  child: Text(
                    '推荐调音',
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
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < kAppleTunings.length; i++)
                        Column(
                          children: [
                            _tuningRow(kAppleTunings[i], i),
                            if (i < kAppleTunings.length - 1)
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
                // ── 蓝牙歌词 ──────────────────────────────────────
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 14),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: _accent.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(
                            Icons.bluetooth_audio_rounded,
                            color: _accent,
                            size: 21,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: const [
                              Text(
                                '蓝牙歌词',
                                style: TextStyle(
                                  color: _ink,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 3),
                              Text(
                                '连接蓝牙/车机时同步显示逐行歌词',
                                style: TextStyle(color: _sub, fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _btLyric,
                          onChanged: _toggleBtLyric,
                          activeThumbColor: Colors.white,
                          activeTrackColor: _accent,
                          inactiveThumbColor: Colors.white,
                          inactiveTrackColor: const Color(0xFFD8DAE0),
                        ),
                      ],
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 14, 20, 0),
                  child: Text(
                    '调音实时生效，切歌不中断；蓝牙歌词需车机/耳机支持 MediaSession 歌词显示。',
                    style: TextStyle(color: _sub, fontSize: 11, height: 1.4),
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
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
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
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _appleBadge(),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    t.description,
                    style: const TextStyle(
                      color: _sub,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? _accent : const Color(0xFFC8CBD2),
                  width: selected ? 7 : 2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 蓝色 AirPods Pro 3 小徽标。
  Widget _appleBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF4DA2FF), Color(0xFF0066E0)],
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Text(
        'AIRPODS PRO 3',
        style: TextStyle(
          color: Colors.white,
          fontSize: 7.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
