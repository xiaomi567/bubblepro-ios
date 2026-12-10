import 'package:flutter/material.dart';

/// 平台官方音质档位表。
///
/// 三张参考图（网易云 / 酷狗 / QQ）里的档位名称、规格与徽标配色，
/// 与「音质」面板一致。这里只负责展示与把用户的点击映射回底层
/// 取流档位（standard / higher / highest / lossless / hi_res / atmos）。
class QualityTier {
  const QualityTier({
    required this.key,
    required this.label,
    required this.spec,
    required this.glyph,
    required this.color,
    this.small = false,
  });

  /// 底层取流档位 key（Quality.all 里的 key）
  final String key;
  /// 官方档位名
  final String label;
  /// 规格说明：约 xx MB · 采样率 / 位深 · 描述
  final String spec;
  /// 徽标短字
  final String glyph;
  /// 徽标/选中主色
  final Color color;
  /// 徽标字是否偏长需要缩小
  final bool small;
}

/// 三家聚合音源按官方口径展示的档位（与参考图逐档对应）。
const Map<String, List<QualityTier>> kPlatformTiers = {
  // 网易云音乐：母带 / Hi-Res / 无损 SQ / 高品 HQ / 标准
  'wy': [
    QualityTier(
      key: 'hi_res', label: '母带', glyph: '母带', small: true,
      spec: '约 73.0 MB · 192kHz/24bit · 母带级',
      color: Color(0xFFE8A33D),
    ),
    QualityTier(
      key: 'hi_res', label: 'Hi-Res', glyph: 'Hi-Res', small: true,
      spec: '约 32.9 MB · 24bit/96kHz · 录音室 / 高解析',
      color: Color(0xFFC2566B),
    ),
    QualityTier(
      key: 'lossless', label: '无损', glyph: 'SQ',
      spec: '约 14.2 MB · 16bit/44.1kHz · 无损，保留细节',
      color: Color(0xFFD66A72),
    ),
    QualityTier(
      key: 'highest', label: '高品', glyph: 'HQ',
      spec: '约 4.6 MB · 320kbps · 高品质，接近 CD',
      color: Color(0xFF8A8FA6),
    ),
    QualityTier(
      key: 'standard', label: '标准', glyph: '标',
      spec: '约 1.8 MB · 128kbps · 标准音质，省流量',
      color: Color(0xFF8A8FA6),
    ),
  ],
  // 酷狗音乐（官方四档，与下载页口径一致）：标准 / 高品质 / 无损 / Master 母带
  'kg': [
    QualityTier(
      key: 'hi_res', label: 'Master 母带', glyph: 'Master', small: true,
      spec: '母带级 · Hi-Res',
      color: Color(0xFFE8A33D),
    ),
    QualityTier(
      key: 'lossless', label: '无损', glyph: 'FLAC',
      spec: '16bit/44.1kHz · 无损',
      color: Color(0xFFD9913D),
    ),
    QualityTier(
      key: 'highest', label: '高品质', glyph: '320K',
      spec: '320kbps · 高品质',
      color: Color(0xFF8A8FA6),
    ),
    QualityTier(
      key: 'standard', label: '标准', glyph: '128K',
      spec: '128kbps · 标准音质，省流量',
      color: Color(0xFF8A8FA6),
    ),
  ],
  // QQ 音乐（官方下载页档位，与截图逐行一致）：
  // DTS / 臻品母带 / Master 母带 / 无损音质 / 高品质 / 标准音质
  // DTS = CIT/LX 协议的 dts 档（QQ 专属 5.1 声道无损，单曲 178MB 级）；
  // 臻品母带 = CIT master（192kHz/24bit AI 母带）；Master 母带 = CIT hires。
  'tx': [
    QualityTier(
      key: 'dts', label: 'DTS:X空间音频', glyph: 'DTS:X', small: true,
      spec: 'DTS:X 空间音频 · 沉浸式',
      color: Color(0xFF2E6FB7),
    ),
    QualityTier(
      key: 'master', label: '臻品母带', glyph: '臻品', small: true,
      spec: '母带级解析 · 细节更丰富',
      color: Color(0xFFE0587E),
    ),
    QualityTier(
      key: 'hi_res', label: 'Master 母带', glyph: 'Master', small: true,
      spec: '录音室母带级听感',
      color: Color(0xFF6F5C9E),
    ),
    QualityTier(
      key: 'lossless', label: '无损音质', glyph: 'FLAC',
      spec: '原声细节完整保留',
      color: Color(0xFF5E5E6B),
    ),
    QualityTier(
      key: 'highest', label: '高品质', glyph: '320K',
      spec: '细节更丰富',
      color: Color(0xFF8A8FA6),
    ),
    QualityTier(
      key: 'standard', label: '标准音质', glyph: '128K',
      spec: '流畅稳定 · 省流量',
      color: Color(0xFF8A8FA6),
    ),
  ],
};

/// 该音源是否用官方档位表展示。
bool hasPlatformTiers(String source) =>
    kPlatformTiers.containsKey(source);

/// 按档位 key 找到第一个匹配的官方档位（用于标记「当前正在播放」）。
QualityTier? tierOf(String source, String key) {
  final list = kPlatformTiers[source];
  if (list == null) return null;
  for (final t in list) {
    if (t.key == key) return t;
  }
  return null;
}
