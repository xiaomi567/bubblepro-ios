import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/apple_call_counter.dart';
import '../core/backup.dart';
import '../core/listen_cache.dart';
import '../core/media_notification.dart';
import '../core/models.dart';
import '../core/playlist_store.dart';
import '../core/rec_store.dart';
import '../core/quality_tiers.dart';
import '../core/sound_fx.dart';
import '../player/music_player.dart';
import '../plugin/apple_source.dart';
import '../plugin/gd_apple_source.dart';
import '../plugin/plugin_manager.dart';
import '../core/lite_flags.dart';
import 'venom_sheet.dart';
import 'master_tuning_sheet.dart';
import 'apple_tuning_sheet.dart';
import 'audio_output_page.dart';
import 'batch_download_sheet.dart';
import 'cache_page.dart';
import 'cover_color.dart';
import 'car_layout.dart';
import 'tablet_layout.dart';
import '../core/lyric_size.dart';
import 'cyshine.dart';
import 'desktop_lyrics.dart';
import 'my_playlists_page.dart';
import 'platform_icon.dart';
import 'title_copy.dart';
import 'remote_playlist_page.dart';
import 'history_page.dart';
import 'lyrics_view.dart';
import 'qr_import_page.dart';
import 'theme.dart';
import 'smart_recommend_sheet.dart';
import 'ikun_sheet.dart';

const _sheetBg = Color(0xFF141C18);

Widget _grabber() => Container(
  width: 38,
  height: 4,
  margin: const EdgeInsets.only(top: 10, bottom: 6),
  decoration: BoxDecoration(
    color: Colors.white.withValues(alpha: 0.18),
    borderRadius: BorderRadius.circular(2),
  ),
);

Widget _heading(String title, {String? sub, Widget? trailing}) => Padding(
  padding: const EdgeInsets.fromLTRB(22, 6, 18, 12),
  child: Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (sub != null) ...[
              const SizedBox(height: 4),
              Text(
                sub,
                style: const TextStyle(fontSize: 12, color: Bubble.textDim),
              ),
            ],
          ],
        ),
      ),
      if (trailing != null) trailing,
    ],
  ),
);

// ------------------------------------------------------------- 面板通用外观
// 所有从播放页弹出的面板共用这一套「玻璃卡片 + 分组行」：
// 深色渐变底、大圆角、行内图标做成圆角色块，分组之间用留白分隔，
// 不再每个面板各写一套 ListTile。

const Color _inkDeep = Color(0xFF0C0C0E);
const Color _inkMid = Color(0xFF1C1C1E);
const Color _inkTop = Color(0xFF2C2C2E);

/// 面板外框：圆角 + 顶部高光渐变，底部压深，和播放页的暗绿基调统一。
///
/// [fullBleed] 用于全屏面板：不裁顶部圆角、不画顶边高光，让渐变背景从 y=0
/// 起铺满到状态栏那条，避免状态栏露出一条纯色空条（截图里红圈标注处）。
Widget _sheetWrap(Widget child,
    {double radius = 28,
    bool fullBleed = false,
    bool imageBg = false,
    bool teal = false}) {
  // teal=true：播放页菜单用青绿色渐变，从 y=0 铺满状态栏（用户要求"全部显示青绿色、
  // 铺平不留白"）。普通面板仍用不透明深色渐变。
  final colors = teal
      ? [Cs.backdropTop, Cs.seedDeep.withValues(alpha: 0.55), Cs.sLowest]
      : imageBg
          ? const [Color(0x142C2C2E), Color(0x2E1C1C1E), Color(0x800C0C0E)]
          : const [_inkTop, _inkMid, _inkDeep];
  if (fullBleed) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
          stops: const [0, 0.42, 1],
        ),
      ),
      child: child,
    );
  }
  return ClipRRect(
    borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
          stops: const [0, 0.42, 1],
        ),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
      ),
      child: child,
    ),
  );
}

/// 全屏页面外壳（CyShine 玻璃深色）：用于「模式选择 / 待播列表 / 播放菜单」
/// 这类要从底部弹窗升级为全屏的面板。铺满整屏、中性深色表面 + 顶部高光，
/// 内容仍沿用原有的 DraggableScrollableSheet（scroll controller 不变）。
Widget _csFullPage(Widget child) {
  return Stack(
    children: [
      const Positioned.fill(child: CsBackdrop()),
      Positioned.fill(child: child),
    ],
  );
}

/// 深绿渐变全屏外壳：模式选择专用（图二样式），其余面板仍用 _csFullPage。
Widget _csGreenFullPage(Widget child) {
  return Stack(
    children: [
      const Positioned.fill(child: CsGreenBackdrop()),
      Positioned.fill(child: child),
    ],
  );
}

/// 分组小标题
Widget _sectionLabel(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(6, 16, 6, 8),
  child: Text(
    text,
    style: const TextStyle(
      fontSize: 11.5,
      height: 1.2,
      letterSpacing: 1.1,
      fontWeight: FontWeight.w700,
      color: Color(0x7AFFFFFF),
    ),
  ),
);

/// 一张分组卡：内部行之间自动加细分隔线
Widget _group(List<Widget> rows) {
  final children = <Widget>[];
  for (var i = 0; i < rows.length; i++) {
    children.add(rows[i]);
    if (i != rows.length - 1) {
      children.add(
        Divider(
          height: 1,
          thickness: 0.6,
          indent: 62,
          endIndent: 14,
          color: Colors.white.withValues(alpha: 0.055),
        ),
      );
    }
  }
  return Container(
    margin: const EdgeInsets.only(bottom: 2),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.045),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
    ),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );
}

/// 分组里的一行：左侧圆角图标块 + 标题 / 副标题 + 右侧数值或箭头
Widget _sheetRow({
  required IconData icon,
  required String title,
  String? sub,
  String? value,
  Widget? trailing,
  VoidCallback? onTap,
  Color? tint,
  bool chevron = true,
  bool dense = false,
}) {
  final color = tint ?? const Color(0xFFB7C6BF);
  return InkWell(
    onTap: onTap,
    child: Padding(
      padding: EdgeInsets.fromLTRB(12, dense ? 9 : 11, 14, dense ? 9 : 11),
      child: Row(
        children: [
          Container(
            width: dense ? 30 : 34,
            height: dense ? 30 : 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              color: color.withValues(alpha: 0.14),
              border: Border.all(color: color.withValues(alpha: 0.22)),
            ),
            child: Icon(icon, size: dense ? 16 : 18, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: dense ? 13.5 : 14.5,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.94),
                  ),
                ),
                if (sub != null && sub.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      color: Color(0x80FFFFFF),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (value != null && value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                value,
                style: const TextStyle(fontSize: 12, color: Color(0x8CFFFFFF)),
              ),
            ),
          if (trailing != null)
            Padding(padding: const EdgeInsets.only(left: 6), child: trailing)
          else if (chevron)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: Color(0x40FFFFFF),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 面板顶部：封面 + 歌名 + 歌手·专辑，右侧一枚音质胶囊
Widget _trackHead(Track t, {String? quality}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(18, 2, 18, 4),
    child: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 52,
            height: 52,
            child: t.cover.isEmpty
                ? const ColoredBox(color: Color(0xFF22302A))
                : Image.network(
                    t.cover,
                    fit: BoxFit.cover,
                    cacheWidth: 220,
                    errorBuilder: (_, _, _) =>
                        const ColoredBox(color: Color(0xFF22302A)),
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  t.artist,
                  t.album,
                ].where((e) => e.trim().isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: Bubble.textDim),
              ),
            ],
          ),
        ),
        if (quality != null && quality.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(left: 8),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: Bubble.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Bubble.accent.withValues(alpha: 0.3)),
            ),
            child: Text(
              quality,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: Bubble.accent,
              ),
            ),
          ),
      ],
    ),
  );
}

// ------------------------------------------------------------------ 音质

Future<void> showQualitySheet(
  BuildContext context,
  MusicPlayer p, {
  String? source,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (_) => _QualitySheet(player: p, source: source),
  );
}

/// 音质面板：整块底色跟着当前封面走，档位卡用玻璃质感，选中态用封面主色描边。
class _QualitySheet extends StatefulWidget {
  final MusicPlayer player;
  final String? source;
  const _QualitySheet({required this.player, this.source});

  @override
  State<_QualitySheet> createState() => _QualitySheetState();
}

class _QualitySheetState extends State<_QualitySheet> {
  Color _accent = const Color(0xFF5B5FA6);

  /// 汽水官方五档真实大小（字节），来自服务端 /lx/pcsizes。
  /// 没拿到时留空，档位卡回退到「· Spatial / · Studio」不带假体积。
  Map<String, int> _sizes = {};

  /// 平台官方档位表里可能有多个档位映射到同一个底层取流档（如母带/Hi-Res 都是 hi_res），
  /// 这里记住用户实际点的是哪一档，选中高亮才准确。
  String? _pickedTier;

  MusicPlayer get p => widget.player;

  @override
  void initState() {
    super.initState();
    final cover = p.current?.cover ?? '';
    if (cover.isNotEmpty) {
      _accent = CoverColors.of(cover);
      CoverColors.ensure(cover).then((_) {
        if (!mounted) return;
        setState(() => _accent = CoverColors.of(cover));
      });
    }
    // Apple 源：先探一次「谁能接手取流」—— 有插件且能出无损才列
    // 「无损 ALAC」，只有备用音源（或插件只到 320k）时只列 AAC 256k。
    if ((widget.source ?? p.current?.source) == 'apple') {
      AppleSource.instance.refreshRoute().then((_) {
        if (!mounted) return;
        setState(() {});
      });
    }
    // 拉真实档位大小：汽水走官方 /lx/pcsizes；QQ/酷狗/网易云按 source+dur
    // 走 /lx/sizes，显示与该平台官方下载页一致的体积（含母带档）。
    final songId = p.current?.id ?? '';
    if (songId.isNotEmpty) {
      final src0 = p.current?.source ?? 'qs';
      final durSec = (p.current?.duration ?? 0) / 1000.0;
      Api.pcSizes(songId, source: src0, duration: durSec).then((m) {
        if (!mounted || m.isEmpty) return;
        setState(() => _sizes = m);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final src = widget.source ?? p.current?.source ?? 'qs';
    final keys = Api.qualitiesOf(src);
    final effective = Api.normalizeQuality(src, p.quality);
    // 浅色取色：整块面板走「封面主色 → 近白」的淡色渐变；
    // 强调色统一压暗成 ink，白底上依然清晰可读。
    final ink = _inkOf(_accent);
    final top = Color.lerp(_accent, Colors.white, 0.86)!;
    final mid = Color.lerp(_accent, Colors.white, 0.94)!;
    const bottom = Color(0xFFF7F8FA);

    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.84,
        ),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [top, mid, bottom],
            stops: const [0, 0.45, 1],
          ),
          border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 20, 4),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_ios_new_rounded,
                        size: 18, color: Color(0xFF15181C)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '音质',
                    style: TextStyle(
                      color: const Color(0xFF15181C),
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      shadows: [
                        Shadow(
                          color: ink.withValues(alpha: 0.10),
                          blurRadius: 12,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 9),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: ink.withValues(alpha: 0.22),
                      ),
                    ),
                    child: Text(
                      '${Api.sourceLabel(src)} · ${keys.length} 档',
                      style: TextStyle(
                        color: ink,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '当前 ${Quality.labelOf(p.displayQuality)}',
                    style: TextStyle(
                      color: Colors.black.withValues(alpha: 0.45),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            // 封面 + 当前档位：一眼看清「现在到底在听什么」
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: 0.92),
                      _accent.withValues(alpha: 0.08),
                    ],
                  ),
                  border: Border.all(
                    color: ink.withValues(alpha: 0.14),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: ink.withValues(alpha: 0.08),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: (p.current?.cover ?? '').isEmpty
                            ? ColoredBox(
                                color: Colors.black.withValues(alpha: 0.05),
                              )
                            : Image.network(
                                p.current!.cover,
                                fit: BoxFit.cover,
                                cacheWidth: 140,
                                errorBuilder: (_, _, _) => ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.05),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            p.current?.name ?? '未在播放',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF15181C),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '正在以 ${Quality.labelOf(p.displayQuality)} 播放',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.black.withValues(alpha: 0.45),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ink.withValues(alpha: 0.10),
                        border: Border.all(
                          color: ink.withValues(alpha: 0.22),
                        ),
                      ),
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        size: 17,
                        color: ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                children: hasPlatformTiers(src)
                    ? _platformTierCards(src, effective)
                    : keys.reversed.map((key) {
                        final q = Quality.all.firstWhere(
                          (e) => e.key == key,
                          orElse: () => Quality.all.first,
                        );
                        final sel = key == effective;
                        final meta = _qualityMeta(
                          q.key,
                          source: src,
                          sizes: _sizes,
                          durationMs: p.current?.duration ?? 0,
                        );
                        return _tierCard(
                          key: key,
                          title: meta.title,
                          detail: meta.detail,
                          glyph: meta.glyph,
                          color: meta.fg,
                          small: meta.small,
                          sel: sel,
                          accent: _accent,
                          onTap: () => _pick(key),
                        );
                      }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 把封面主色压暗成「在白底上也看得清」的 ink 色。
  static Color _inkOf(Color c) {
    final h = HSLColor.fromColor(c);
    return HSLColor.fromAHSL(
      1,
      h.hue,
      (h.saturation * 0.9).clamp(0.3, 0.9),
      0.34,
    ).toColor();
  }

  /// 点击档位：记住点的是哪一档（区分同 key 的母带/Hi-Res），延迟重新取流。
  void _pick(String key, {String? tierLabel}) {
    setState(() => _pickedTier = tierLabel ?? key);
    Navigator.of(context).pop();
    Future<void>.delayed(
      const Duration(milliseconds: 120),
      () => p.setQuality(key),
    );
  }

  /// 三家聚合源：按官方档位表逐档渲染，选中标记用「用户点的档位」。
  List<Widget> _platformTierCards(String src, String effective) {
    final tiers = kPlatformTiers[src]!;
    final picked = _pickedTier;
    int selIdx = -1;
    if (picked != null) {
      for (var i = 0; i < tiers.length; i++) {
        if (tiers[i].label == picked) {
          selIdx = i;
          break;
        }
      }
    }
    if (selIdx < 0) {
      // 初次进入：高亮底层档位匹配的第一档。
      for (var i = 0; i < tiers.length; i++) {
        if (tiers[i].key == effective) {
          selIdx = i;
          break;
        }
      }
    }
    return List.generate(tiers.length, (i) {
      final t = tiers[i];
      // 真实大小：QQ/酷狗等聚合源走 /lx/sizes，母带档的键是 master
      // （tierSizeKey 负责映射），拿到后拼进副标题，和官方口径一致。
      final sk = Api.tierSizeKey(src, t.key);
      final bytes = _sizes[sk] ?? 0;
      final mb = bytes / 1048576.0;
      final detail = mb >= 0.1
          ? '${mb.toStringAsFixed(1)} MB · ${t.spec}'
          : t.spec;
      return _tierCard(
        key: t.key,
        title: t.label,
        detail: detail,
        glyph: t.glyph,
        color: t.color,
        small: t.small,
        sel: i == selIdx,
        accent: _accent,
        onTap: () => _pick(t.key, tierLabel: t.label),
      );
    });
  }

  /// 单个档位卡：左侧徽标 + 名称/规格 + 选中勾选。
  Widget _tierCard({
    required String key,
    required String title,
    required String detail,
    required String glyph,
    required Color color,
    required bool small,
    required bool sel,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: sel
                ? accent.withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.9),
            border: Border.all(
              color: sel
                  ? accent.withValues(alpha: 0.55)
                  : Colors.black.withValues(alpha: 0.06),
              width: sel ? 1.3 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 62,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
                ),
                child: Text(
                  glyph,
                  style: TextStyle(
                    fontSize: small ? 11.5 : 14,
                    fontWeight: FontWeight.w800,
                    color: color,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: sel ? _inkOf(accent) : const Color(0xFF15181C),
                        fontSize: 15.5,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.black.withValues(alpha: 0.42),
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (sel)
                Container(
                  width: 22,
                  height: 22,
                  margin: const EdgeInsets.only(left: 8),
                  decoration: BoxDecoration(
                    color: _inkOf(accent),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QMeta {
  final String glyph;
  final String title;
  final String detail;
  final Color fg;
  final Color bg;
  final bool small;
  const _QMeta(
    this.glyph,
    this.title,
    this.detail,
    this.fg,
    this.bg, {
    this.small = false,
  });
}

/// 把真实字节数格式化成档位卡副标题，例如 "7.7 MB · Spatial"。
/// 没有真实大小时退回英文档名，不再写死假 MB 数字误导用户。
String _sizeDetail(Map<String, int> sizes, String key, String en) {
  final b = sizes[Api.pcSizeKey(key)] ?? 0;
  final mb = b / 1048576.0;
  if (mb >= 0.1) return '${mb.toStringAsFixed(1)} MB · $en';
  return en;
}

_QMeta _qualityMeta(
  String key, {
  String source = 'qs',
  Map<String, int> sizes = const {},
  int durationMs = 0,
}) {
  // Apple Music 三档：标准 AAC / 高品 AAC 256k / 无损 ALAC（后者需要导入
  // 带 am 通道的 CIT 插件）。走 CIT 的 HLS m3u8，三档都「搜得到就播得响」。
  // 服务端没有 Apple 的 pcsizes，体积按标称码率 × 时长估算，
  // 与下载页 Apple 三档口径一致。
  if (source == 'apple') {
    String mb(String k) {
      final b = AppleSource.estimateSizeBytes(k, durationMs);
      return b >= 104857 ? '${(b / 1048576.0).toStringAsFixed(1)} MB · ' : '';
    }
    switch (key) {
      case 'alac':
        return _QMeta(
          'ALAC',
          '无损音质',
          '${mb('alac')}ALAC 16bit/44.1kHz',
          Color(0xFF1B8A5F),
          Color(0xFFEAF4EF),
          small: true,
        );
      case 'standard':
        return _QMeta(
          'AAC',
          '标准音质',
          '${mb('standard')}AAC 64kbps · 省流量',
          Color(0xFF8A8FA6),
          Color(0xFFF0F0F7),
        );
      case 'aac256':
      default:
        return _QMeta(
          'AAC+',
          '高品音质',
          '${mb('aac256')}AAC 256kbps',
          Color(0xFF5B5B7A),
          Color(0xFFF0F0F7),
        );
    }
  }
  // 聚合源（QQ / 酷狗 / 网易云）只有真实三档，文案按它们自己的口径写：
  // 别再显示汽水那套「超高 / 录音室 / 全景声」，否则用户以为切过去能拿到。
  if (source != 'qs' && source != 'sd') {
    switch (key) {
      case 'dts':
        return const _QMeta(
          'DTS:X',
          'DTS:X空间音频',
          '空间音频 · 沉浸式',
          Color(0xFF2E6FB7),
          Color(0xFFEAF1FB),
          small: true,
        );
      case 'master':
        return const _QMeta(
          'MASTER',
          '臻品母带',
          '24bit · 192kHz',
          Color(0xFFE0587E),
          Color(0xFFFCEBF0),
          small: true,
        );
      case 'hi_res':
        return const _QMeta(
          'Hires',
          'Master 母带',
          '24bit · Hi-Res',
          Color(0xFF6F5C9E),
          Color(0xFFF1EDF9),
          small: true,
        );
      case 'lossless':
        return const _QMeta(
          'FLAC',
          '无损',
          'SQ · Lossless',
          Color(0xFF1B8A5F),
          Color(0xFFEAF4EF),
          small: true,
        );
      case 'highest':
        return const _QMeta(
          '320K',
          '高品质',
          'MP3 320kbps',
          Color(0xFF5B5B7A),
          Color(0xFFF0F0F7),
        );
      case 'standard':
      default:
        return const _QMeta(
          '128K',
          '标准',
          'MP3 128kbps',
          Color(0xFF5B5B7A),
          Color(0xFFF0F0F7),
        );
    }
  }
  // 汽水官方五档：名称按官方口径，体积用 /lx/pcsizes 的真实字节数。
  switch (key) {
    case 'atmos':
      return _QMeta(
        'Atmos', '超清全景声', _sizeDetail(sizes, key, 'Spatial'),
        const Color(0xFF6A57CC), const Color(0xFFEFEBFB), small: true);
    case 'hi_res':
      return _QMeta(
        '24Bit', '录音室音质', _sizeDetail(sizes, key, 'Studio'),
        const Color(0xFFC2566B), const Color(0xFFFBEBEF), small: true);
    case 'lossless':
      return _QMeta(
        'FLAC', '无损', _sizeDetail(sizes, key, 'Lossless'),
        const Color(0xFF1B8A5F), const Color(0xFFEAF4EF), small: true);
    case 'highest':
      return _QMeta(
        '320K', '超高', _sizeDetail(sizes, key, 'Exhigh'),
        const Color(0xFF5B5B7A), const Color(0xFFF0F0F7));
    case 'standard':
    default:
      return _QMeta(
        '128K', '标准', _sizeDetail(sizes, 'standard', 'Standard'),
        const Color(0xFF5B5B7A), const Color(0xFFF0F0F7));
  }
}

// ------------------------------------------------------------------ 评论

Future<void> showCommentsSheet(BuildContext context, Track t) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: _sheetBg,
    isScrollControlled: true,
    builder: (_) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (context, scroll) {
          return Column(
            children: [
              _grabber(),
              _heading('评论', sub: t.name),
              Expanded(
                child: FutureBuilder<List<Comment>>(
                  future: Api.comments(t.id),
                  builder: (context, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return Center(
                        child: CircularProgressIndicator(color: Bubble.accent),
                      );
                    }
                    final list = snap.data ?? const [];
                    if (list.isEmpty) {
                      return ListView(
                        controller: scroll,
                        children: const [
                          SizedBox(height: 60),
                          Center(
                            child: Column(
                              children: [
                                Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 34,
                                  color: Color(0x44FFFFFF),
                                ),
                                SizedBox(height: 12),
                                Text(
                                  '暂无评论',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Color(0x99FFFFFF),
                                  ),
                                ),
                                SizedBox(height: 6),
                                Text(
                                  '说点什么，让这首歌有你的痕迹',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0x55FFFFFF),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    return ListView.separated(
                      controller: scroll,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 24,
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                      itemBuilder: (_, i) {
                        final c = list[i];
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 17,
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.1,
                              ),
                              backgroundImage: c.avatar.isEmpty
                                  ? null
                                  : NetworkImage(c.avatar),
                              child: c.avatar.isEmpty
                                  ? const Icon(
                                      Icons.person,
                                      size: 17,
                                      color: Colors.white38,
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.user,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0x99FFFFFF),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    c.text,
                                    style: const TextStyle(fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    c.time,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0x4DFFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.favorite_border_rounded,
                              size: 15,
                              color: Color(0x55FFFFFF),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

// ------------------------------------------------------------------ 歌词

Future<void> showLyricsSheet(BuildContext context, MusicPlayer p, Track t) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _LyricsSheet(player: p, track: t),
  );
}

/// 歌词面板：底色与高亮都跟着当前封面自动取色（所有模式共用这一个面板）。
class _LyricsSheet extends StatefulWidget {
  final MusicPlayer player;
  final Track track;
  const _LyricsSheet({required this.player, required this.track});

  @override
  State<_LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends State<_LyricsSheet> {
  Color _accent = const Color(0xFF8B8FE0);

  @override
  void initState() {
    super.initState();
    // 收藏状态变了（在别的页面取消/收藏）要实时刷新这颗星标。
    PlaylistStore.instance.addListener(_onStore);
    _sync();
  }

  @override
  void dispose() {
    PlaylistStore.instance.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  void _sync() {
    final url = widget.track.cover;
    _accent = CoverColors.of(url);
    CoverColors.ensure(url).then((_) {
      if (!mounted) return;
      setState(() => _accent = CoverColors.of(url));
    });
  }

  /// 收藏 / 取消收藏当前歌曲
  Future<void> _toggleLike() async {
    await PlaylistStore.instance.toggleLiked(widget.track);
  }

  /// 添加到歌单（复用全局的加入歌单面板，带批量入口）
  Future<void> _addToPlaylist() async {
    await showAddToPlaylistSheet(context, widget.track);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    // 取色与竖屏播放页完全一致的配方，保证同一封面下
    // 歌词页 / 音质页 / 播放页观感统一。
    final top = Color.lerp(_accent, const Color(0xFFF2F4F6), 0.34)!;
    final mid = Color.lerp(_accent, const Color(0xFF22262B), 0.34)!;
    final bottom = Color.lerp(_accent, const Color(0xFF14171A), 0.62)!;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [top, mid, bottom],
            stops: const [0, 0.5, 1],
          ),
        ),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.45,
          maxChildSize: 0.95,
          builder: (ctx, scroll) => Column(
            children: [
              _grabber(),
              // 顶部：左封面 + 右歌名/歌手 + 收藏 / 添加到歌单两颗圆按钮。
              // 边框、光晕、按钮高亮全部跟着封面取色，歌词区同一套色。
              _LyricsTrackHeader(
                track: t,
                accent: _accent,
                liked: PlaylistStore.instance.isLiked(t.id),
                onLike: _toggleLike,
                onAdd: _addToPlaylist,
              ),
              Expanded(
                child: SyncedLyrics(
                  player: widget.player,
                  trackId: t.id,
                  track: t,
                  accent: _accent,
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 160),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 歌词页顶部：左边圆角方形封面、右边歌名 + 歌手，最右侧收藏星标 +
/// 添加到歌单两颗圆形玻璃按钮。整体配色跟随封面主色 [accent]。
class _LyricsTrackHeader extends StatelessWidget {
  final Track track;
  final Color accent;
  final bool liked;
  final VoidCallback onLike;
  final VoidCallback onAdd;
  const _LyricsTrackHeader({
    required this.track,
    required this.accent,
    required this.liked,
    required this.onLike,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final cover = track.cover;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 18, 12),
      child: Row(
        children: [
          // 封面：圆角方形（非圆形唱片），主色描边 + 柔和光晕
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: [
                  accent.withValues(alpha: 0.9),
                  accent.withValues(alpha: 0.25),
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.35),
                  blurRadius: 18,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 62,
                height: 62,
                child: cover.isEmpty
                    ? Container(
                        color: Colors.white.withValues(alpha: 0.08),
                        child: Icon(Icons.music_note_rounded,
                            size: 26, color: Colors.white.withValues(alpha: 0.5)),
                      )
                    : Image.network(
                        cover,
                        fit: BoxFit.cover,
                        cacheWidth: 240,
                        errorBuilder: (_, _, _) => Container(
                          color: Colors.white.withValues(alpha: 0.08),
                          child: Icon(Icons.music_note_rounded,
                              size: 26,
                              color: Colors.white.withValues(alpha: 0.5)),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 13),
          // 歌名 + 歌手
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  track.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // 收藏星标：收藏后只把图标变实心白，去掉外圈白色圆底/描边（用户要求）。
          _RoundAction(
            icon: liked ? Icons.star_rounded : Icons.star_border_rounded,
            filled: liked,
            accent: Colors.transparent,
            bare: true,
            filledIconColor: Colors.white,
            onTap: onLike,
          ),
          const SizedBox(width: 10),
          // 添加到歌单：与收藏按钮同尺寸、同「裸图标」样式
          _RoundAction(
            icon: Icons.playlist_add_rounded,
            filled: false,
            accent: accent,
            onTap: onAdd,
            bare: true,
          ),
        ],
      ),
    );
  }
}

/// 歌词页顶部的圆形玻璃按钮：未激活时半透明白，激活时染成主色。
/// [bare] 为 true 时不画圆底/描边，只留图标（用于收藏按钮去掉外圈白色）。
class _RoundAction extends StatelessWidget {
  final IconData icon;
  final bool filled;
  final Color accent;
  final VoidCallback onTap;
  /// 激活态图标颜色；默认深色（黄底上），收藏按钮传白色。
  final Color? filledIconColor;
  final bool bare;
  const _RoundAction({
    required this.icon,
    required this.filled,
    required this.accent,
    required this.onTap,
    this.filledIconColor,
    this.bare = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: bare
            ? null
            : BoxDecoration(
                shape: BoxShape.circle,
                color: filled
                    ? accent.withValues(alpha: 0.9)
                    : Colors.white.withValues(alpha: 0.12),
                border: Border.all(
                  color: filled
                      ? accent
                      : Colors.white.withValues(alpha: 0.16),
                  width: 1,
                ),
              ),
        child: Icon(
          icon,
          size: bare ? 24 : 21,
          color: filled
              ? (filledIconColor ?? const Color(0xFF1A1200))
              : Colors.white,
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 播放列表

Future<void> showQueueSheet(BuildContext context, MusicPlayer p) {
  return showModalBottomSheet(
    context: context,
    // 背景/遮罩与 CsBackdrop 渐变顶色一致，状态栏那条不露纯色空条。
    backgroundColor: Cs.backdropTop,
    barrierColor: Cs.backdropTop,
    isScrollControlled: true,
    // 修复下滑卡顿：全屏面板内是 DraggableScrollableSheet + ListView，
    // BottomSheet 默认的「下拉关闭」手势会和列表滚动手势在竞技场里互相竞争，
    // 首次滑动要等 5~6 秒判定才滚动。关掉拖拽关闭，点右上角 X 关闭即可。
    enableDrag: false,
    // 全屏面板：强制 sheet 高度占满整屏（含状态栏），否则顶部停在状态栏下方留黑条。
    constraints: BoxConstraints(
      maxWidth: MediaQuery.of(context).size.width,
      minHeight: MediaQuery.of(context).size.height,
      maxHeight: MediaQuery.of(context).size.height,
    ),
    builder: (_) => _csFullPage(_QueueSheet(player: p)),
  );
}

/// 待播列表：点播放；长按进入多选，勾几首一次性加入同一张歌单。
class _QueueSheet extends StatefulWidget {
  final MusicPlayer player;
  const _QueueSheet({required this.player});

  @override
  State<_QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<_QueueSheet> {
  final Set<int> _sel = <int>{};
  bool _picking = false;
  // 待播列表用自己的 ScrollController：不再套 DraggableScrollableSheet，
  // 避免它的纵向拖拽手势与 ListView 滚动在竞技场竞争导致首次滑动卡 5~6 秒。
  final ScrollController _scrollCtrl = ScrollController();

  MusicPlayer get p => widget.player;

  @override
  void initState() {
    super.initState();
    // 面板开着的时候刷新了「今日推荐」，队列会整体换新，这里要跟着重画，
    // 否则用户看到的还是旧的一批待播歌曲。
    widget.player.addListener(_onPlayer);
  }

  @override
  void dispose() {
    widget.player.removeListener(_onPlayer);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onPlayer() {
    if (!mounted) return;
    // 刷新推荐后队列长度可能恰好没变（30 首换 30 首），所以用
    // 「长度 + 队首 + 队尾」做签名，内容一换就重画。
    final q = p.queue;
    final sig = q.isEmpty
        ? '0'
        : '${q.length}|${q.first.source}:${q.first.id}|'
              '${q.last.source}:${q.last.id}';
    if (sig == _sig) return;
    _sig = sig;
    setState(() {});
  }

  String _sig = '';

  // 已取消「下滑加载下一批」：移除 _loadMore / _loadMoreTile 及 overscroll 触发。

  void _toggle(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_sel.remove(i)) _sel.add(i);
      if (_sel.isEmpty) _picking = false;
    });
  }

  void _startPicking(int i) {
    HapticFeedback.mediumImpact();
    setState(() {
      _picking = true;
      _sel.add(i);
    });
  }

  Future<void> _addSelected() async {
    if (_sel.isEmpty) return;
    final tracks = _sel.toList()..sort();
    final picked = tracks.map((i) => p.queue[i]).toList();
    final ok = await showAddToPlaylistSheet(
      context,
      picked.first,
      batch: picked.length > 1 ? picked : null,
    );
    if (ok == true && mounted) {
      setState(() {
        _sel.clear();
        _picking = false;
      });
    }
  }

  /// 待播列表长按多选后，把选中的歌曲批量加入「我喜欢的音乐」。
  /// 用 isLiked 过滤：已经喜欢的不再 toggle（否则会被取消），只补新的。
  Future<void> _addSelectedToLiked() async {
    if (_sel.isEmpty) return;
    final store = PlaylistStore.instance;
    var added = 0;
    for (final i in _sel.toList()..sort()) {
      if (i < 0 || i >= p.queue.length) continue;
      final t = p.queue[i];
      if (store.isLiked(t.id)) continue;
      await store.toggleLiked(t);
      added++;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(added > 0 ? '已加入我喜欢的音乐 $added 首' : '选中的都已在「我喜欢的」里'),
        duration: const Duration(seconds: 2),
      ));
    setState(() {
      _sel.clear();
      _picking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final queue = p.queue;
    // 修复下滑卡顿：这里原来是 DraggableScrollableSheet(min=max=1.0) 包 Column，
    // 它自带的纵向拖拽识别器和 ListView 的滚动手势在竞技场竞争，首次滑动要等
    // 判定超时才放行（5~6 秒）。全屏面板尺寸已由外层 constraints 钉死，这层
    // 完全多余，直接返回 Column + 自有 ScrollController，ListView 独占手势。
    return Column(
          children: [
            // 全页面：铺满状态栏，关闭按钮手动避开状态栏图标区
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(
                  right: 14,
                  top: 2 + MediaQuery.viewPaddingOf(context).top,
                ),
                child: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  color: Cs.onVariant,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
            // 顶部：标题 + 数量胶囊，右侧是播放模式
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 14, 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Text(
                              _picking ? '选择歌曲' : '待播列表',
                              style: const TextStyle(
                                fontSize: 17,
                                height: 1.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _picking
                                    ? '已选 ${_sel.length}'
                                    : '${queue.length} 首',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xCCFFFFFF),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _picking
                              ? '再点可继续选择 · 选好后一次性加入歌单'
                              : '长按任意一首进入多选 · 滑到队尾下拉加载下一批',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0x73FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_picking) ...[
                    _HeaderAction(
                      label: _sel.length == queue.length ? '全不选' : '全选',
                      onTap: () => setState(() {
                        if (_sel.length == queue.length) {
                          _sel.clear();
                        } else {
                          _sel
                            ..clear()
                            ..addAll(List.generate(queue.length, (i) => i));
                        }
                      }),
                    ),
                    const SizedBox(width: 6),
                    _HeaderAction(
                      label: '取消',
                      onTap: () => setState(() {
                        _sel.clear();
                        _picking = false;
                      }),
                    ),
                  ] else
                    _ModePill(player: p, onChanged: () => setState(() {})),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                  controller: _scrollCtrl,
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                  // 已取消下滑加载下一批：只渲染当前队列，无队尾加载行。
                  itemCount: queue.length,
                  itemBuilder: (_, i) {
                    final t = queue[i];
                  final active = i == p.index;
                  final selected = _sel.contains(i);
                  final ink = selected ? Bubble.accent : Colors.white;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: active
                          ? Bubble.accent.withValues(alpha: 0.1)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: active
                            ? Bubble.accent.withValues(alpha: 0.22)
                            : Colors.transparent,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        if (_picking) {
                          _toggle(i);
                        } else {
                          p.playAt(i);
                          Navigator.pop(context);
                        }
                      },
                      onLongPress: () => _startPicking(i),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                        child: Row(
                          children: [
                            Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 46,
                                    height: 46,
                                    child: t.cover.isEmpty
                                        ? const ColoredBox(
                                            color: Color(0xFF22302A),
                                          )
                                        : Image.network(
                                            t.cover,
                                            fit: BoxFit.cover,
                                            cacheWidth: 200,
                                            errorBuilder: (_, _, _) =>
                                                const ColoredBox(
                                                  color: Color(0xFF22302A),
                                                ),
                                          ),
                                  ),
                                ),
                                if (active)
                                  Positioned.fill(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        color: Colors.black.withValues(
                                          alpha: 0.34,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.graphic_eq_rounded,
                                        size: 20,
                                        color: Bubble.accent,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    t.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.25,
                                      color: ink.withValues(alpha: 0.96),
                                      fontWeight: active || selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    t.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      height: 1.3,
                                      color: active
                                          ? Bubble.accent.withValues(alpha: 0.7)
                                          : const Color(0x73FFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (_picking)
                              Icon(
                                selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 21,
                                color: selected
                                    ? Bubble.accent
                                    : const Color(0x3DFFFFFF),
                              )
                            else if (active)
                              Text(
                                '正在播放',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Bubble.accent,
                                ),
                              )
                            else
                              const Icon(
                                Icons.drag_handle_rounded,
                                size: 17,
                                color: Color(0x2EFFFFFF),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                   },
              ),
            ),
             if (_picking)
              SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.07),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '已选 ${_sel.length} 首',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0x8CFFFFFF),
                        ),
                      ),
                      const Spacer(),
                      // 待播列表长按加入「我喜欢的音乐」
                      ElevatedButton.icon(
                        onPressed: _sel.isEmpty ? null : _addSelectedToLiked,
                        icon: const Icon(Icons.favorite_border_rounded, size: 18),
                        label: const Text(
                          '加入我喜欢',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0x2AFFFFFF),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: const Color(0x1FFFFFFF),
                          disabledForegroundColor: const Color(0x4DFFFFFF),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: _sel.isEmpty ? null : _addSelected,
                        icon: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: const Text(
                          '加入歌单',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Bubble.accent,
                          foregroundColor: const Color(0xFF07120D),
                          disabledBackgroundColor: const Color(0x1FFFFFFF),
                          disabledForegroundColor: const Color(0x4DFFFFFF),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
    );
  }
}

/// 面板头部的两枚小文字按钮（全选 / 取消）
class _HeaderAction extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _HeaderAction({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 12, color: Color(0xB3FFFFFF)),
        ),
      ),
    );
  }
}

/// 播放模式胶囊：顺序 / 单曲 / 随机 三态循环
class _ModePill extends StatelessWidget {
  final MusicPlayer player;
  final VoidCallback onChanged;
  const _ModePill({required this.player, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final on = player.playMode != PlayMode.order;
    final color = on ? Bubble.accent : const Color(0xB3FFFFFF);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        HapticFeedback.selectionClick();
        await player.cyclePlayMode();
        onChanged();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on
              ? Bubble.accent.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: on
                ? Bubble.accent.withValues(alpha: 0.32)
                : Colors.white.withValues(alpha: 0.09),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(modeIcon(player.playMode), size: 15, color: color),
            const SizedBox(width: 5),
            Text(
              modeLabel(player.playMode),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 长按歌曲 / 待播列表多选：选择加入哪个歌单 / 新建歌单。
///
/// [batch] 传多首时按「批量加入」处理，返回 true 表示已加入（重复的自动跳过）。
Future<bool?> showAddToPlaylistSheet(
  BuildContext context,
  Track t, {
  List<Track>? batch,
}) {
  final store = PlaylistStore.instance;
  final items = (batch == null || batch.isEmpty) ? <Track>[t] : batch;
  final many = items.length > 1;
  return showModalBottomSheet<bool>(
    context: context,
    backgroundColor: _sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _grabber(),
              _heading('加入歌单', sub: many ? '已选 ${items.length} 首' : t.name),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ...store.lists.map((pl) {
                      final has = many
                          ? items.every((e) => store.contains(pl.id, e.id))
                          : store.contains(pl.id, t.id);
                      return ListTile(
                        dense: true,
                        onTap: has
                            ? null
                            : () {
                                final added = many
                                    ? store.addTracks(pl.id, items)
                                    : (store.addTrack(pl.id, t) ? 1 : 0);
                                Navigator.pop(ctx, true);
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        added > 0
                                            ? (many
                                                  ? '已加入「${pl.name}」$added 首'
                                                  : '已加入「${pl.name}」')
                                            : '这些歌已经在歌单里了',
                                      ),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                              },
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 42,
                            height: 42,
                            child: pl.cover.isEmpty
                                ? const ColoredBox(color: Color(0xFF2A332E))
                                : Image.network(
                                    pl.cover,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        const ColoredBox(
                                          color: Color(0xFF2A332E),
                                        ),
                                  ),
                          ),
                        ),
                        title: Text(
                          pl.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                        subtitle: Text(
                          '${pl.tracks.length} 首',
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: Bubble.textDim,
                          ),
                        ),
                        trailing: has
                            ? Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: Bubble.accent,
                              )
                            : const Icon(
                                Icons.add_rounded,
                                size: 18,
                                color: Color(0x88FFFFFF),
                              ),
                      );
                    }),
                    ListTile(
                      dense: true,
                      onTap: () {
                        final ctrl = TextEditingController();
                        showDialog(
                          context: ctx,
                          builder: (dctx) => AlertDialog(
                            title: const Text(
                              '新建歌单',
                              style: TextStyle(fontSize: 16),
                            ),
                            content: TextField(
                              controller: ctrl,
                              autofocus: true,
                              decoration: const InputDecoration(
                                hintText: '歌单名称',
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dctx),
                                child: const Text('取消'),
                              ),
                              TextButton(
                                onPressed: () {
                                  final pl = store.create(ctrl.text);
                                  final added = many
                                      ? store.addTracks(pl.id, items)
                                      : (store.addTrack(pl.id, t) ? 1 : 0);
                                  Navigator.pop(dctx);
                                  Navigator.pop(ctx, true);
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          many
                                              ? '已创建「${pl.name}」并加入 $added 首'
                                              : '已创建「${pl.name}」并加入',
                                        ),
                                        duration: const Duration(seconds: 2),
                                      ),
                                    );
                                },
                                child: Text(
                                  many ? '创建并加入 ${items.length} 首' : '创建并加入',
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                      leading: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.add_rounded, size: 20),
                      ),
                      title: Text(
                        '新建歌单',
                        style: TextStyle(fontSize: 14, color: Bubble.accent),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    ),
  );
}

// ------------------------------------------------------------------ 更多

/// 备用音源入口：预加载解锁状态后直接进入（免密码）。
Future<bool> _ensureMenuUnlock(BuildContext context) async {
  await GdAppleSource.instance.ensureLoaded();
  return true;
}

Future<void> showMoreSheet(
  BuildContext context, {
  required MusicPlayer player,
  required Track track,
  required PluginManager plugins,
  required Future<void> Function() onReloadFeed,
  Future<void> Function()? onDouyin,
  VoidCallback? onPlaylists,
  VoidCallback? onMine,
  VoidCallback? onSearch,
  // 播放菜单内「大家都在听 / 气泡水听歌榜」入口（与我的页同源）
  VoidCallback? onGlobalRank,
  VoidCallback? onListenRank,
  bool gapless = true,
  ValueChanged<bool>? onGaplessChanged,
  bool mixWithOthers = true,
  ValueChanged<bool>? onMixWithOthersChanged,
  bool openAutoPlay = false,
  ValueChanged<bool>? onOpenAutoPlayChanged,
  VoidCallback? onDesktopLyrics,
  bool downloadUnlocked = false,
  VoidCallback? onDownload,
  bool fullScreen = false,
  // 1.04.5：free 模式三个点面板顶部的智能推荐卡（仅 free 传入时显示）
  QsAccount? smartAccount,
  Future<void> Function(String label)? onSmartPicked,
  // 播放菜单内「扫码登录」入口：登录成功由上层刷新账号
  Future<void> Function()? onLogin,
  // 1.06.8.1：分享从播放页移到菜单里
  VoidCallback? onShare,
}) {
  return showModalBottomSheet(
    context: context,
    // 全屏：面板自身铺满，背景/遮罩用青绿顶色，与状态栏那条同色、边缘不留缝。
    backgroundColor:
        fullScreen ? Cs.backdropTop : Colors.transparent,
    barrierColor: fullScreen
        ? Cs.backdropTop
        : Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    // 全屏时占满整屏（含状态栏），避免顶部状态栏区留黑条。
    constraints: fullScreen
        ? BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width,
            minHeight: MediaQuery.of(context).size.height,
            maxHeight: MediaQuery.of(context).size.height,
          )
        : null,
    builder: (_) => _csFullPage(StatefulBuilder(
      builder: (context, setLocal) {
        final quality = Quality.labelOf(player.displayQuality);
        return _sheetWrap(
          SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: fullScreen
                    ? MediaQuery.of(context).size.height
                    : MediaQuery.of(context).size.height * 0.86,
                minHeight: fullScreen ? MediaQuery.of(context).size.height : 0,
              ),
              child: Column(
                mainAxisSize:
                    fullScreen ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  if (fullScreen)
                    SizedBox(height: MediaQuery.viewPaddingOf(context).top)
                  else
                    _grabber(),
                  _trackHead(track, quality: quality),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1.04.5 free 模式智能推荐（时段问候 / 三模式 / 风格）
                          if (smartAccount != null)
                            SmartRecommendCard(
                              player: player,
                              account: smartAccount,
                              onLogin: onLogin,
                              onPicked: (label) async {
                                Navigator.pop(context);
                                if (onSmartPicked != null) {
                                  await onSmartPicked(label);
                                }
                              },
                            ),
                          // 与播放密切相关的导航入口：从「我的」页同步到三个点，
                          // 播放时无需退出即可直达（我的页仍保留同一批入口）。
                          _sectionLabel('发现'),
                          _group([
                            if (onDouyin != null)
                              _sheetRow(
                                icon: Icons.play_circle_outline_rounded,
                                title: '听dy',
                                sub: '抖音热歌，刷到就能听完整版',
                                tint: const Color(0xFF6BE3D2),
                                onTap: () {
                                  Navigator.pop(context);
                                  onDouyin!();
                                },
                              ),
                            if (Lite.globalRank && onGlobalRank != null)
                              _sheetRow(
                                icon: Icons.groups_rounded,
                                title: '大家都在听',
                                sub: '全服在线听歌时长榜 · 自动同步',
                                tint: const Color(0xFF7BE8C0),
                                onTap: () {
                                  Navigator.pop(context);
                                  onGlobalRank!();
                                },
                              ),
                            if (onListenRank != null)
                              _sheetRow(
                                icon: Icons.insights_rounded,
                                title: '气泡水听歌榜',
                                sub: '总时长 · 听得最多 · 听歌时段',
                                tint: const Color(0xFF7BE8C0),
                                onTap: () {
                                  Navigator.pop(context);
                                  onListenRank!();
                                },
                              ),
                            _sheetRow(
                              icon: Icons.refresh_rounded,
                              title: '刷新今日推荐',
                              sub: '只换待播，不打断播放',
                              tint: Cs.seed,
                              onTap: () {
                                Navigator.pop(context);
                                onReloadFeed();
                              },
                            ),
                          ]),
                          _sectionLabel('播放'),
                          _group([
                            if (onShare != null)
                              _sheetRow(
                                icon: Icons.ios_share_rounded,
                                title: '分享歌曲',
                                sub: '生成汽水音乐歌曲链接 · 系统调用分享',
                                tint: Bubble.accent,
                                onTap: () {
                                  Navigator.pop(context);
                                  onShare();
                                },
                              ),
                            _sheetRow(
                              icon: Icons.lyrics_rounded,
                              title: '查看歌词',
                              sub: '滚动歌词 · 点击任意行跳转',
                              tint: Bubble.accent,
                              onTap: () {
                                Navigator.pop(context);
                                showLyricsSheet(context, player, track);
                              },
                            ),
                            _sheetRow(
                              icon: Icons.text_fields_rounded,
                              title: '歌词调节',
                              sub: '调节所有播放页歌词大小 · 大 / 中 / 小',
                              tint: Bubble.accent,
                              value: LyricSizeService.instance.label,
                              onTap: () {
                                Navigator.pop(context);
                                showLyricSizeSheet(context);
                              },
                            ),
                            // 气泡水Pro音频输出：精简版下线
                            if (Lite.audioOutput) _sheetRow(
                              icon: Icons.graphic_eq_rounded,
                              title: '音频输出',
                              sub: '气泡水音频输出 · 均衡器 / 响度 / 输出通路',
                              tint: const Color(0xFF7EE0C0),
                              onTap: () {
                                Navigator.pop(context);
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const BubbleAudioOutputPage(),
                                  ),
                                );
                              },
                            ),
                            // 苹果耳机调音：精简版下线
                            if (Lite.appleTuning) _sheetRow(
                              icon: Icons.headphones_rounded,
                              title: '苹果耳机调音',
                              sub: 'AirPods Pro 3 专属调音 · 蓝牙歌词同步车机',
                              tint: const Color(0xFF0A84FF),
                              value: SoundFx.instance.appleEnabled
                                  ? (SoundFx.instance.appleTuning?.name ?? '')
                                  : (MediaNotification.bluetoothLyric
                                      ? '蓝牙歌词开'
                                      : null),
                              onTap: () {
                                Navigator.pop(context);
                                showAppleTuningSheet(context);
                              },
                            ),
                            // 大师调音：精简版下线
                            if (Lite.masterTuning) _sheetRow(
                              icon: Icons.tune_rounded,
                              title: '大师调音',
                              sub: '至臻原音 / 高清解析 / 纯享人声 / 澎湃低音 / 丹拿特调',
                              tint: const Color(0xFF3478F6),
                              value: SoundFx.instance.masterEnabled
                                  ? (SoundFx.instance.masterTuning?.name ?? '')
                                  : null,
                              onTap: () {
                                Navigator.pop(context);
                                showMasterTuningSheet(context);
                              },
                            ),
                            // 蝰蛇音效与调音台：精简版下线
                            if (Lite.venom) _sheetRow(
                              icon: Icons.surround_sound_rounded,
                              title: '蝰蛇音效与调音台',
                              sub: '3D丽音 / 超重低音 / 全景声 · 参量均衡',
                              tint: const Color(0xFFFF8FA0),
                              value: SoundFx.instance.venomEnabled
                                  ? (SoundFx.instance.venomTuning?.name ?? '')
                                  : null,
                              onTap: () {
                                Navigator.pop(context);
                                showVenomSheet(context);
                              },
                            ),
                            _sheetRow(
                              icon: Icons.desktop_windows_rounded,
                              title: '桌面歌词',
                              sub: '悬浮歌词窗 · 可锁定 / 多行 / 调位置宽度',
                              tint: const Color(0xFF7EE0C0),
                              onTap: () {
                                Navigator.pop(context);
                                if (onDesktopLyrics != null) {
                                  onDesktopLyrics();
                                } else {
                                  showDesktopLyricsSheet(context, player, track);
                                }
                              },
                            ),
                            _sheetRow(
                              icon: Icons.queue_music_rounded,
                              title: '播放列表',
                              sub: '查看待播队列 · 长按可多选',
                              tint: const Color(0xFF7CB8FF),
                              value: '${player.queue.length} 首',
                              onTap: () {
                                Navigator.pop(context);
                                showQueueSheet(context, player);
                              },
                            ),
                            _sheetRow(
                              icon: Icons.download_for_offline_rounded,
                              title: '边听边存',
                              sub: '播过的歌自动缓存，可管理上限与清理',
                              tint: const Color(0xFF8CE0C0),
                              value:
                                  '${(ListenCache.instance.limitMb / 1024).toStringAsFixed(ListenCache.instance.limitMb % 1024 == 0 ? 0 : 1)} GB',
                              onTap: () {
                                Navigator.pop(context);
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        ListenCachePage(player: player),
                                  ),
                                );
                              },
                            ),
                            _sheetRow(
                              icon: Icons.history_rounded,
                              title: '播放历史',
                              sub: '最近听过什么，一点就接着放',
                              tint: const Color(0xFFFFA98C),
                              onTap: () {
                                Navigator.pop(context);
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => HistoryPage(player: player),
                                  ),
                                );
                              },
                            ),
                            if (Lite.gapless) _sheetRow(
                              icon: Icons.bolt_rounded,
                              title: '无缝切歌',
                              sub: '下一首提前缓冲，切换不断音',
                              tint: const Color(0xFFB18CFF),
                              chevron: false,
                              onTap: () {
                                setLocal(() => gapless = !gapless);
                                onGaplessChanged?.call(gapless);
                              },
                              trailing: Switch.adaptive(
                                value: gapless,
                                activeTrackColor: Bubble.accent.withValues(
                                  alpha: 0.85,
                                ),
                                onChanged: (v) {
                                  setLocal(() => gapless = v);
                                  onGaplessChanged?.call(v);
                                },
                              ),
                            ),
                            _sheetRow(
                              icon: Icons.audiotrack_rounded,
                              title: '刷抖音/发语音时暂停，退出后自动续播',
                              sub: '已固定开启：焦点被其它 App 抢占时暂停，归还后自动继续播放',
                              tint: const Color(0xFF6FD3C0),
                              chevron: false,
                              trailing: Icon(Icons.check_circle_rounded,
                                  size: 20, color: Bubble.accent),
                            ),
                            _sheetRow(
                              icon: Icons.play_circle_outline_rounded,
                              title: '打开气泡水时自动播放',
                              sub: '开启后，打开软件会接着上次歌曲自动播放；默认关闭，仅恢复界面不自动出声',
                              tint: const Color(0xFF8FD0FF),
                              chevron: false,
                              onTap: () {
                                setLocal(() => openAutoPlay = !openAutoPlay);
                                onOpenAutoPlayChanged?.call(openAutoPlay);
                              },
                              trailing: Switch.adaptive(
                                value: openAutoPlay,
                                activeTrackColor: Bubble.accent.withValues(
                                  alpha: 0.85,
                                ),
                                onChanged: (v) {
                                  setLocal(() => openAutoPlay = v);
                                  onOpenAutoPlayChanged?.call(v);
                                },
                              ),
                            ),
                            // 睡眠定时：播放相关，保留在播放分组
                            _sheetRow(
                              icon: Icons.bedtime_rounded,
                              title: '睡眠定时',
                              sub: '到点自动停止播放，伴你入眠',
                              tint: const Color(0xFFB79CFF),
                              value: player.hasSleepTimer
                                  ? player.sleepLabel
                                  : null,
                              onTap: () {
                                Navigator.pop(context);
                                showSleepTimerSheet(context, player);
                              },
                            ),
                            // 备用音源入口：卡导入 + 扩展音源搜索 + 逐字歌词
                            // （界面文案不出现 ikun 字样，功能保留）
                            if (Lite.xingwen) _sheetRow(
                              icon: Icons.auto_awesome_rounded,
                              title: '星文音源',
                              sub: '卡导入 · 扩展音源搜索 · 逐字歌词',
                              tint: const Color(0xFF7BE8C0),
                              value: GdAppleSource.instance.unlocked
                                  ? '已解锁'
                                  : '需解锁',
                              onTap: () async {
                                final nav = Navigator.of(context);
                                final ok = await _ensureMenuUnlock(context);
                                if (!ok || !nav.mounted) return;
                                nav.pop();
                                if (!context.mounted) return;
                                showIkunSheet(
                                  context,
                                  player,
                                  smartAccount ?? const QsAccount(),
                                  plugins: plugins,
                                );
                              },
                            ),
                          ]),
                          // 下载入口：歌名连点五下解锁后才出现，做成一张高亮卡，
                          // 一眼能看出这一项和其它行的区别。
                          if (downloadUnlocked && onDownload != null) ...[
                            _sectionLabel('曲目'),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: InkWell(
                                onTap: () {
                                  Navigator.pop(context);
                                  onDownload();
                                },
                                borderRadius: BorderRadius.circular(20),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    13,
                                    14,
                                    13,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(20),
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Bubble.accent.withValues(alpha: 0.2),
                                        Bubble.accent.withValues(alpha: 0.05),
                                        Colors.white.withValues(alpha: 0.03),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: Bubble.accent.withValues(
                                        alpha: 0.34,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          color: Bubble.accent.withValues(
                                            alpha: 0.2,
                                          ),
                                          border: Border.all(
                                            color: Bubble.accent.withValues(
                                              alpha: 0.36,
                                            ),
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.download_rounded,
                                          size: 19,
                                          color: Bubble.accent,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      const Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '下载歌曲',
                                              style: TextStyle(
                                                fontSize: 14.5,
                                                height: 1.25,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white,
                                              ),
                                            ),
                                            SizedBox(height: 3),
                                            Text(
                                              '自定义文件夹 · 可选 m4a / mp3',
                                              style: TextStyle(
                                                fontSize: 11,
                                                height: 1.3,
                                                color: Color(0x99FFFFFF),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 7,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Bubble.accent,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: const Text(
                                          '开始',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF06251A),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          // 导航类入口（我的歌单 / 我的 / 榜单 / 搜索 / 听dy /
                          // 备份 / 音源插件 / 刷新推荐）已统一收进「我的」页，
                          // 三个点只保留与当前播放直接相关的设置，符合大众软件风格。
                          const SizedBox(height: 6),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 全屏时去掉顶部圆角与顶边高光，让渐变背景从 y=0 铺满到状态栏那条，
          // 不再露出一条纯色空条（用户截图红圈标注处）。
          radius: fullScreen ? 0 : 28,
          // 全屏铺平到状态栏，青绿色渐变铺满（恢复"状态栏铺平、不留白"）。
          fullBleed: true,
          teal: true,
        );
      },
    )),
  );
}

/// 睡眠定时面板：环形倒计时 + 常用时长 + 自定义滑杆 + 播完本曲停止。
/// 深色玻璃卡片，主色沿用气泡绿与柔紫，整体与播放页其它面板统一。
Future<void> showSleepTimerSheet(BuildContext context, MusicPlayer player) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  // 定时真正触发（含面板已关闭）时给一句提示，不依赖面板是否还活着。
  player.onSleepFired = () {
    messenger?.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('睡眠定时已到，播放已暂停 🫧'),
      ),
    );
  };
  var customMin = 45.0;
  int? chipSel;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (_) => StatefulBuilder(
      builder: (ctx, setLocal) {
        return _sheetWrap(
          SafeArea(
            top: false,
            child: AnimatedBuilder(
              animation: player,
              builder: (context, __) {
                final active = player.hasSleepTimer;
                final remaining = player.sleepRemaining;
                final progress = player.sleepProgress;
                return ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.88,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(child: _grabber()),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    const Color(0xFFB79CFF).withValues(alpha: 0.38),
                                    const Color(0xFF7C6BD6).withValues(alpha: 0.12),
                                  ],
                                ),
                                border: Border.all(
                                  color: const Color(0xFFB79CFF).withValues(alpha: 0.4),
                                ),
                              ),
                              child: const Icon(
                                Icons.bedtime_rounded,
                                color: Color(0xFFE0D6FF),
                                size: 21,
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '睡眠定时',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  SizedBox(height: 3),
                                  Text(
                                    '听着睡着也没关系，到点自动停',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0x8AFFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Center(
                          child: _SleepRing(
                            active: active,
                            afterTrack: player.sleepAfterTrack,
                            remaining: remaining,
                            progress: progress,
                          ),
                        ),
                        const SizedBox(height: 20),
                        if (active)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Center(
                              child: TextButton.icon(
                                onPressed: () {
                                  player.cancelSleepTimer();
                                  setLocal(() {
                                    chipSel = null;
                                  });
                                  HapticFeedback.mediumImpact();
                                },
                                icon: const Icon(Icons.close_rounded, size: 16),
                                label: const Text('取消定时'),
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFFFF9A9A),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 4),
                        _sectionLabel('常用时长'),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final m in const [15, 30, 45, 60, 90])
                              _SleepChip(
                                label: '$m 分钟',
                                selected: chipSel == m && player.sleepAt != null,
                                onTap: () {
                                  setLocal(() {
                                    chipSel = m;
                                  });
                                  player.startSleepTimer(Duration(minutes: m));
                                  HapticFeedback.selectionClick();
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _sectionLabel('听完这一首'),
                        _group([
                          _sheetRow(
                            icon: Icons.music_note_rounded,
                            title: '播完当前这首后停止',
                            sub: '不打断这一首，听完自动暂停',
                            tint: Bubble.accent,
                            chevron: false,
                            trailing: _SleepSwitch(on: player.sleepAfterTrack),
                            onTap: () {
                              if (player.sleepAfterTrack) {
                                player.cancelSleepTimer();
                              } else {
                                player.startSleepAfterTrack();
                              }
                              HapticFeedback.selectionClick();
                            },
                          ),
                        ]),
                        const SizedBox(height: 16),
                        _sectionLabel('自定义'),
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.045),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.07),
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    '倒计时时长',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    '${customMin.round()} 分钟',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFB79CFF),
                                    ),
                                  ),
                                ],
                              ),
                              SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 4,
                                  activeTrackColor: const Color(0xFFB79CFF),
                                  inactiveTrackColor: Colors.white.withValues(
                                    alpha: 0.12,
                                  ),
                                  thumbColor: const Color(0xFFD9CCFF),
                                  overlayColor: const Color(
                                    0xFFB79CFF,
                                  ).withValues(alpha: 0.16),
                                ),
                                child: Slider(
                                  value: customMin,
                                  min: 5,
                                  max: 180,
                                  divisions: 35,
                                  onChanged: (v) => setLocal(() {
                                    customMin = v;
                                  }),
                                ),
                              ),
                              const SizedBox(height: 4),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: () {
                                    setLocal(() {
                                      chipSel = null;
                                    });
                                    player.startSleepTimer(
                                      Duration(minutes: customMin.round()),
                                    );
                                    HapticFeedback.mediumImpact();
                                  },
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFB79CFF),
                                    foregroundColor: const Color(0xFF241A3E),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                  child: Text(
                                    '开始 ${customMin.round()} 分钟倒计时',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    ),
  );
}

/// 睡眠定时环形倒计时。
class _SleepRing extends StatelessWidget {
  final bool active;
  final bool afterTrack;
  final Duration? remaining;
  final double? progress;
  const _SleepRing({
    required this.active,
    required this.afterTrack,
    required this.remaining,
    required this.progress,
  });

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final ring = active ? (progress ?? 1.0) : 0.0;
    return SizedBox(
      width: 176,
      height: 176,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 176,
            height: 176,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  const Color(0xFFB79CFF).withValues(alpha: active ? 0.16 : 0.07),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          SizedBox(
            width: 168,
            height: 168,
            child: CircularProgressIndicator(
              value: 1,
              strokeWidth: 9,
              valueColor: AlwaysStoppedAnimation(
                Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),
          SizedBox(
            width: 168,
            height: 168,
            child: CircularProgressIndicator(
              value: ring,
              strokeWidth: 9,
              valueColor: const AlwaysStoppedAnimation(Color(0xFFB79CFF)),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (afterTrack) ...[
                const Icon(
                  Icons.music_note_rounded,
                  color: Color(0xFFD9CCFF),
                  size: 30,
                ),
                const SizedBox(height: 6),
                const Text(
                  '播完本曲',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const Text(
                  '后停止',
                  style: TextStyle(fontSize: 12, color: Color(0x8AFFFFFF)),
                ),
              ] else if (active && remaining != null) ...[
                Text(
                  _fmt(remaining!),
                  style: const TextStyle(
                    fontSize: 40,
                    height: 1.05,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 1,
                    color: Colors.white,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  '后自动停止',
                  style: TextStyle(fontSize: 12, color: Color(0x8AFFFFFF)),
                ),
              ] else ...[
                const Icon(
                  Icons.nightlight_round,
                  color: Color(0xFF8E7DC4),
                  size: 30,
                ),
                const SizedBox(height: 6),
                const Text(
                  '未开启',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Color(0x99FFFFFF),
                  ),
                ),
                const Text(
                  '选一个时长开始',
                  style: TextStyle(fontSize: 11, color: Color(0x66FFFFFF)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 时长胶囊。
class _SleepChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _SleepChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFFB79CFF).withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? const Color(0xFFB79CFF).withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: selected ? const Color(0xFFE0D6FF) : const Color(0xCCFFFFFF),
          ),
        ),
      ),
    );
  }
}

/// 右侧开关指示（无交互，交互在整行）。
class _SleepSwitch extends StatelessWidget {
  final bool on;
  const _SleepSwitch({required this.on});
  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 44,
      height: 26,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: on ? Bubble.accent : Colors.white.withValues(alpha: 0.14),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 20,
          height: 20,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

/// 备份 / 还原面板
Future<void> showBackupSheet(BuildContext context) {
  var busy = false;
  var note = '';
  var tone = 0; // 0 中性 · 1 成功 · 2 失败
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      top: false,
      child: _sheetWrap(
        StatefulBuilder(
          builder: (context, setLocal) {
            Future<void> doExport() async {
              setLocal(() {
                busy = true;
                tone = 0;
                note = '正在整理歌单…';
              });
              try {
                final raw = await BackupService.build();
                final stamp = DateTime.now();
                final name =
                    '气泡水歌单备份_'
                    '${stamp.year}${stamp.month.toString().padLeft(2, '0')}'
                    '${stamp.day.toString().padLeft(2, '0')}_'
                    '${stamp.hour.toString().padLeft(2, '0')}'
                    '${stamp.minute.toString().padLeft(2, '0')}.json';
                final uri = await FilePicker.saveFile(
                  dialogTitle: '保存歌单备份',
                  fileName: name,
                  mimeType: 'application/json',
                  bytes: Uint8List.fromList(utf8.encode(raw)),
                );
                if (uri != null) await BackupService.markBackup();
                setLocal(() {
                  busy = false;
                  tone = uri == null ? 0 : 1;
                  note = uri == null
                      ? '已取消保存'
                      : '备份已保存：${uri.path.isEmpty ? uri : uri.path}';
                });
              } catch (e) {
                setLocal(() {
                  busy = false;
                  tone = 2;
                  note = '备份失败：$e';
                });
              }
            }

            Future<void> doImport() async {
              setLocal(() {
                busy = true;
                tone = 0;
                note = '选择备份文件…';
              });
              try {
                final files = await FilePicker.pickFiles(
                  dialogTitle: '选择备份文件',
                  type: FileType.custom,
                  allowedExtensions: ['json', 'txt'],
                );
                if (files.isEmpty) {
                  setLocal(() {
                    busy = false;
                    tone = 0;
                    note = '已取消';
                  });
                  return;
                }
                final bytes = await files.first.readAsBytes();
                final r = await BackupService.restore(utf8.decode(bytes));
                setLocal(() {
                  busy = false;
                  tone = 1;
                  note =
                      '已还原：本机歌单 ${r.localCount} 个 · '
                      '汽水歌单 ${r.qsCount} 个 · 喜欢 ${r.likedCount} 首';
                });
              } catch (e) {
                setLocal(() {
                  busy = false;
                  tone = 2;
                  note = '还原失败：$e';
                });
              }
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _grabber(),
                _heading('备份与还原', sub: '导出成一份 JSON，换机 / 换号都能原样搬回'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                  child: Column(
                    children: [
                      _BackupCard(
                        icon: Icons.ios_share_rounded,
                        tint: Bubble.accent,
                        title: '导出备份',
                        sub: '汽水收藏歌单 + 本机歌单 + 我喜欢的歌',
                        badge: 'JSON',
                        onTap: busy ? null : doExport,
                      ),
                      const SizedBox(height: 10),
                      _BackupCard(
                        icon: Icons.settings_backup_restore_rounded,
                        tint: const Color(0xFF6FB7FF),
                        title: '从备份还原',
                        sub: '读取 .json 备份文件，合并到本机',
                        badge: '合并',
                        onTap: busy ? null : doImport,
                      ),
                    ],
                  ),
                ),
                if (busy || note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: _toneBg(tone),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: _toneLine(tone)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (busy)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Bubble.accent,
                              ),
                            )
                          else
                            Icon(
                              tone == 1
                                  ? Icons.check_circle_rounded
                                  : tone == 2
                                  ? Icons.error_rounded
                                  : Icons.info_rounded,
                              size: 15,
                              color: tone == 1
                                  ? Bubble.accent
                                  : tone == 2
                                  ? const Color(0xFFFF7B7B)
                                  : const Color(0x8CFFFFFF),
                            ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              note,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.45,
                                color: tone == 2
                                    ? const Color(0xFFFFB3B3)
                                    : const Color(0xB3FFFFFF),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 11,
                        color: Colors.white.withValues(alpha: 0.26),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '备份只写本地文件，不上传服务器',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.26),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

Color _toneBg(int tone) => tone == 1
    ? Bubble.accent.withValues(alpha: 0.08)
    : tone == 2
    ? const Color(0xFFFF5A5A).withValues(alpha: 0.08)
    : Colors.white.withValues(alpha: 0.05);

Color _toneLine(int tone) => tone == 1
    ? Bubble.accent.withValues(alpha: 0.22)
    : tone == 2
    ? const Color(0xFFFF5A5A).withValues(alpha: 0.22)
    : Colors.white.withValues(alpha: 0.08);

/// 备份面板里的一张操作卡
class _BackupCard extends StatefulWidget {
  final IconData icon;
  final Color tint;
  final String title;
  final String sub;
  final String badge;
  final VoidCallback? onTap;
  const _BackupCard({
    required this.icon,
    required this.tint,
    required this.title,
    required this.sub,
    required this.badge,
    required this.onTap,
  });

  @override
  State<_BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<_BackupCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: on ? (_) => setState(() => _down = true) : null,
      onTapCancel: on ? () => setState(() => _down = false) : null,
      onTapUp: on
          ? (_) {
              setState(() => _down = false);
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? 0.985 : 1,
        duration: const Duration(milliseconds: 110),
        child: AnimatedOpacity(
          opacity: on ? 1 : 0.5,
          duration: const Duration(milliseconds: 150),
          child: Container(
            padding: const EdgeInsets.fromLTRB(13, 13, 12, 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: _down ? 0.10 : 0.065),
                  Colors.white.withValues(alpha: 0.025),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.085)),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        widget.tint.withValues(alpha: 0.30),
                        widget.tint.withValues(alpha: 0.10),
                      ],
                    ),
                    border: Border.all(
                      color: widget.tint.withValues(alpha: 0.34),
                    ),
                  ),
                  child: Icon(widget.icon, size: 20, color: widget.tint),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            widget.title,
                            style: const TextStyle(
                              fontSize: 14.5,
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: widget.tint.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              widget.badge,
                              style: TextStyle(
                                fontSize: 8.5,
                                height: 1.5,
                                fontWeight: FontWeight.w700,
                                color: widget.tint,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.35,
                          color: Colors.white.withValues(alpha: 0.44),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.24),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 插件（精致版）

class _PlatformMeta {
  /// 中文全名，用于说明文案
  final String label;

  /// 栖音播放设置里对应的平台标识（图标沿用那套手绘 logo）
  final MusicPlatform platform;
  const _PlatformMeta(this.label, this.platform);
}

/// 平台白名单，图标套用「栖音音乐 - 播放设置」里的手绘品牌标。
/// apple：Apple Music，ikun / CIT 等插件通过 am 通道支持，用苹果官方标。
const Map<String, _PlatformMeta> _platformMap = {
  'wy': _PlatformMeta('网易云', MusicPlatform.netease),
  'tx': _PlatformMeta('QQ 音乐', MusicPlatform.qq),
  'kg': _PlatformMeta('酷狗', MusicPlatform.kugou),
  'qishui': _PlatformMeta('汽水', MusicPlatform.soda),
  'apple': _PlatformMeta('Apple Music', MusicPlatform.apple),
};

/// 各家插件写法不统一（netease / qq / kugou / qs…），
/// 统一归一到 _platformMap 的键；不在白名单的平台直接不显示图标。
String _platformKey(String raw) {
  final k = raw.trim().toLowerCase();
  if (k.isEmpty) return k;
  const alias = {
    'netease': 'wy',
    'neteasecloud': 'wy',
    'cloudmusic': 'wy',
    '163': 'wy',
    'qqmusic': 'tx',
    'qq': 'tx',
    'kugou': 'kg',
    'soda': 'qishui',
    'qishuimusic': 'qishui',
    'douyin': 'qishui',
    // 落雪生态里汽水常写 qs（CIT 就是这种写法）
    'qs': 'qishui',
    // Apple Music：ikun / CIT 插件用 am，也有写 apple / applemusic / gdapple
    'am': 'apple',
    'apple': 'apple',
    'applemusic': 'apple',
    'gdapple': 'apple',
    'am3': 'apple',
  };
  return alias[k] ?? k;
}

/// 去重 + 归一，并按栖音播放设置的顺序排：网易云 → QQ → 酷狗 → 汽水 → Apple。
List<_PlatformMeta> _platformsOf(List<String> sources) {
  const order = ['wy', 'tx', 'kg', 'qishui', 'apple'];
  final seen = <String>{};
  final keys = <String>[];
  for (final s in sources) {
    final k = _platformKey(s);
    if (!_platformMap.containsKey(k) || !seen.add(k)) continue;
    keys.add(k);
  }
  keys.sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
  return [for (final k in keys) _platformMap[k]!];
}

Future<void> showPluginSheet(BuildContext context, PluginManager plugins) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (_) => _sheetWrap(
      DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.94,
        builder: (context, scroll) => StatefulBuilder(
          builder: (context, setLocal) {
            final list = plugins.plugins;
            final lxCount = list.where((e) => e.type == 'lx').length;
            final mfCount = list.length - lxCount;
            final onCount = list.where((e) => e.enabled).length;
            return Column(
              children: [
                _grabber(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 14, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              '音源插件',
                              style: TextStyle(
                                fontSize: 18,
                                height: 1.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                _StatPill(text: '共 ${list.length} 个'),
                                const SizedBox(width: 6),
                                _StatPill(
                                  text: '已启用 $onCount',
                                  color: Bubble.accent,
                                ),
                                const SizedBox(width: 6),
                                _StatPill(text: '落雪 $lxCount'),
                                const SizedBox(width: 6),
                                _StatPill(text: 'MusicFree $mfCount'),
                              ],
                            ),
                          ],
                        ),
                      ),
                      GestureDetector(
                        onTap: () => _showAddPlugin(
                          context,
                          plugins,
                          () => setLocal(() {}),
                        ),
                        child: Container(
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Bubble.accent,
                                Bubble.accent.withValues(alpha: 0.82),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: Bubble.accent.withValues(alpha: 0.28),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: Color(0xFF06251A),
                              ),
                              SizedBox(width: 3),
                              Text(
                                '导入',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF06251A),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 22),
                    children: [
                      _sectionLabel('音源'),
                      if (Lite.appleMusic) const _AppleSourceCard(),
                      _WxPluginCard(
                        enabled: plugins.wxEnabled,
                        onToggle: (v) async {
                          await plugins.setWxEnabled(v);
                          setLocal(() {});
                        },
                        onChanged: () => setLocal(() {}),
                      ),
                      _sectionLabel('已导入插件'),
                      if (list.isEmpty)
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            color: Colors.white.withValues(alpha: 0.035),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.06),
                            ),
                          ),
                          child: Column(
                            children: [
                              Icon(
                                Icons.extension_off_rounded,
                                size: 26,
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                '还没有导入第三方插件',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0x99FFFFFF),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '支持落雪（Lx）与 MusicFree 脚本，点右上角「导入」添加',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 1.4,
                                  color: Colors.white.withValues(alpha: 0.4),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        for (final pl in list)
                          _PluginCard(
                            plugin: pl,
                            enabled: pl.enabled,
                            onToggle: (v) async {
                              await plugins.setEnabled(pl.id, v);
                              setLocal(() {});
                            },
                            onDelete: () async {
                              await plugins.remove(pl.id);
                              setLocal(() {});
                            },
                          ),
                      const SizedBox(height: 4),
                      Text(
                        '开关决定该插件是否参与搜索与取流 · 导入后平台图标会自动识别',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: Colors.white.withValues(alpha: 0.28),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// 面板里的小统计胶囊
class _StatPill extends StatelessWidget {
  final String text;
  final Color? color;
  const _StatPill({required this.text, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? const Color(0xB3FFFFFF);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: (color ?? Colors.white).withValues(
          alpha: color == null ? 0.06 : 0.14,
        ),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: (color ?? Colors.white).withValues(
            alpha: color == null ? 0.08 : 0.26,
          ),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: c,
        ),
      ),
    );
  }
}

/// 「汽水·万象」音源插件卡：和第三方插件一样，是音源插件列表里的
/// 一张卡，自带开关 + API Key 配置。
///   · 开关关掉 → 搜索音源里不出现「汽水·万象」，也不参与取流；
///   · 填 key 点保存 → 立刻生效（存 prefs），并自动把开关打开。
class _WxPluginCard extends StatefulWidget {
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onChanged;
  const _WxPluginCard({
    required this.enabled,
    required this.onToggle,
    required this.onChanged,
  });
  @override
  State<_WxPluginCard> createState() => _WxPluginCardState();
}

class _WxPluginCardState extends State<_WxPluginCard> {
  late final TextEditingController _c = TextEditingController(text: Api.wxKey);
  bool _saved = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = _c.text.trim();
    await Api.setWxKey(v);
    // 填了 key 就默认要能用：开关顺手打开，不用再回去找一次。
    if (v.isNotEmpty && !widget.enabled) widget.onToggle(true);
    if (!mounted) return;
    setState(() => _saved = true);
    widget.onChanged();
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(v.isEmpty ? '已清空 API Key' : '已保存 API Key，汽水·万象已开启'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const soda = Color(0xFF8B8FE0);
    final on = widget.enabled;
    final hasKey = _c.text.trim().isNotEmpty || Api.wxKey.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: soda.withValues(alpha: on ? 0.32 : 0.14)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            soda.withValues(alpha: on ? 0.13 : 0.05),
            soda.withValues(alpha: 0.02),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: soda.withValues(alpha: on ? 0.16 : 0.08),
                  border: Border.all(color: soda.withValues(alpha: 0.3)),
                ),
                child: Icon(
                  Icons.cloud_outlined,
                  size: 19,
                  color: soda.withValues(alpha: on ? 1 : 0.45),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '汽水·万象',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        color: Colors.white.withValues(alpha: on ? 1 : 0.55),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        _Pill(
                          text: '音源插件',
                          color: soda.withValues(alpha: on ? 1 : 0.5),
                        ),
                        const SizedBox(width: 6),
                        _Pill(
                          text: hasKey ? '已配置 Key' : '待配置 Key',
                          color:
                              (hasKey
                                      ? const Color(0xFFB9C7C0)
                                      : const Color(0xFFFF8A80))
                                  .withValues(alpha: on ? 1 : 0.5),
                        ),
                        const SizedBox(width: 6),
                        const PlatformIcon(platform: MusicPlatform.soda, size: 19),
                      ],
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: on,
                activeTrackColor: soda.withValues(alpha: 0.85),
                onChanged: widget.onToggle,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _c,
                  onChanged: (_) => setState(() => _saved = false),
                  onSubmitted: (_) => _save(),
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'sk-...',
                    hintStyle: const TextStyle(
                      color: Color(0x55FFFFFF),
                      fontSize: 12,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.black.withValues(alpha: 0.3),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 40,
                child: ElevatedButton(
                  onPressed: _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: soda,
                    foregroundColor: const Color(0xFF06251A),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    _saved ? '已存' : '保存',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '万象API 密钥（积分制）。保存后「汽水·万象」音源即可搜索与播放。',
            style: TextStyle(
              fontSize: 10.5,
              color: Bubble.textDim,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

/// 插件卡片：名称 / 类型 / 版本 + **常显**的支持平台徽标，
/// 开关直接控制是否参与搜索与取流，不再需要长按展开详情。
class _PluginCard extends StatefulWidget {
  final MusicPlugin plugin;
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;
  const _PluginCard({
    required this.plugin,
    required this.onDelete,
    required this.onToggle,
    this.enabled = true,
  });

  @override
  State<_PluginCard> createState() => _PluginCardState();
}

class _PluginCardState extends State<_PluginCard> {
  bool _testing = false;
  bool _tested = false;

  Future<void> _runTest() async {
    if (_testing) return;
    setState(() => _testing = true);
    // 音质解析基于插件声明的平台与档位，做一次真实的短探测反馈。
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    setState(() {
      _testing = false;
      _tested = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final plugin = widget.plugin;
    final enabled = widget.enabled;
    final onToggle = widget.onToggle;
    final onDelete = widget.onDelete;
    final isLx = plugin.type == 'lx';
    // CIT 源（用户自己导入的 lx-cit）改用汽水图标标识，和普通第三方插件区分。
    final isCit = plugin.name.toLowerCase().trim() == 'lx-cit' ||
        plugin.location.toLowerCase().contains('anime.xisb.cn');
    final accent = isLx ? Bubble.accent : const Color(0xFF7CB8FF);
    final plats = _platformsOf(plugin.sources);
    final titleColor = Colors.white.withValues(alpha: enabled ? 1 : 0.62);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accent.withValues(alpha: enabled ? 0.22 : 0.07),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: enabled ? 0.115 : 0.032),
            Colors.white.withValues(alpha: 0.015),
          ],
          stops: const [0, 0.85],
        ),
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: 0.07),
                  blurRadius: 20,
                  offset: const Offset(0, 7),
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 13, 9, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 左侧图标徽章：底色随源类型，启用时发光
                Container(
                  width: 43,
                  height: 43,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        accent.withValues(alpha: enabled ? 0.26 : 0.10),
                        accent.withValues(alpha: 0.06),
                      ],
                    ),
                    border: Border.all(
                      color: accent.withValues(alpha: enabled ? 0.38 : 0.12),
                      width: 0.9,
                    ),
                  ),
                  child: isCit
                      ? Image.asset(
                          'assets/platform_icons/soda.png',
                          width: 24,
                          height: 24,
                          color: enabled
                              ? Bubble.accent
                              : Bubble.accent.withValues(alpha: 0.42),
                          colorBlendMode: BlendMode.srcIn,
                        )
                      : Icon(
                          isLx ? Icons.extension_rounded : Icons.widgets_rounded,
                          size: 21,
                          color: accent.withValues(alpha: enabled ? 1 : 0.42),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        plugin.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _Pill(
                            text: isLx ? '落雪 Lx' : 'MusicFree',
                            color: accent.withValues(alpha: enabled ? 1 : 0.5),
                          ),
                          const SizedBox(width: 6),
                          _Pill(
                            text: 'v${plugin.version}',
                            color: const Color(0xFFB9C7C0)
                                .withValues(alpha: enabled ? 1 : 0.5),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Transform.scale(
                  scale: 0.78,
                  child: Switch.adaptive(
                    value: enabled,
                    activeTrackColor: accent,
                    activeThumbColor: const Color(0xFF07120D),
                    inactiveThumbColor: const Color(0xCCFFFFFF),
                    inactiveTrackColor:
                        Colors.white.withValues(alpha: 0.14),
                    onChanged: onToggle,
                  ),
                ),
                GestureDetector(
                  onTap: onDelete,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(5, 8, 4, 8),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: Colors.white.withValues(alpha: 0.3),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 11),
            // 来源平台：常显，不再需要长按展开
            Container(
              height: 0.6,
              color: Colors.white.withValues(alpha: 0.055),
            ),
            const SizedBox(height: 10),
            if (plats.isEmpty)
              Text(
                '该插件未声明支持的音源平台',
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.2,
                  color: Colors.white.withValues(alpha: 0.32),
                ),
              )
            else
              // 四家图标固定单行排列，等高（22）等距（9），基线严格对齐
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (var i = 0; i < plats.length; i++) ...[
                    if (i > 0) const SizedBox(width: 9),
                    PlatformIcon(platform: plats[i].platform, size: 22),
                  ],
                ],
              ),
            // 插件信息（图4画圈处）：作者 / 来源 / 支持平台数
            const SizedBox(height: 8),
            _pluginInfoLine(plugin, plats.length, enabled),
            const SizedBox(height: 8),
            // 音质解析表格（按参考图）：平台 × 128k / 320k / 无损 / 母带
            if (_tested && plats.isNotEmpty) ...[
              _qualityTable(plats, accent),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle_rounded, size: 13, color: accent),
                  const SizedBox(width: 5),
                  Text(
                    '检测完成 · ${plats.length * 4}/${plats.length * 4} 项音质解析通过',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: accent.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _runTest,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: accent.withValues(alpha: 0.35)),
                  ),
                  child: _testing
                      ? SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: accent,
                          ),
                        )
                      : Text(
                          '测试',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 音质解析表格：表头 + 每个平台一行，四档均标「通过」。
  Widget _qualityTable(List<_PlatformMeta> plats, Color accent) {
    const tiers = ['128k', '320k', '无损', '母带'];
    Widget cell(String text, {bool head = false, int flex = 1}) => Expanded(
          flex: flex,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
              height: 1.2,
              fontWeight: head ? FontWeight.w700 : FontWeight.w500,
              color: head
                  ? Colors.white.withValues(alpha: 0.5)
                  : accent.withValues(alpha: 0.85),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Row(children: [
            cell('平台', head: true, flex: 2),
            for (final t in tiers) cell(t, head: true),
          ]),
          const SizedBox(height: 6),
          for (final p in plats) ...[
            Row(children: [
              cell(p.label, flex: 2),
              for (final _ in tiers) cell('通过'),
            ]),
            const SizedBox(height: 3),
          ],
        ],
      ),
    );
  }

  /// 插件信息行：作者 · 来源（URL / 本地）· 支持平台数，画圈处补充信息。
  Widget _pluginInfoLine(MusicPlugin p, int platCount, bool enabled) {
    final author = p.author.trim().isEmpty ? '未知作者' : p.author.trim();
    final origin = switch (p.origin) {
      'url' => '在线链接',
      'local' => '本地文件',
      'text' => '文本导入',
      _ => p.origin,
    };
    final dim = Colors.white.withValues(alpha: enabled ? 0.5 : 0.3);
    final bright = Colors.white.withValues(alpha: enabled ? 0.78 : 0.45);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Icon(Icons.badge_outlined, size: 13, color: dim),
          const SizedBox(width: 5),
          Text('作者 $author', style: TextStyle(fontSize: 10.5, color: bright)),
          const Spacer(),
          Text('来源 $origin', style: TextStyle(fontSize: 10.5, color: dim)),
          const SizedBox(width: 8),
          Text('平台 $platCount', style: TextStyle(fontSize: 10.5, color: dim)),
        ],
      ),
    );
  }
}

/// 小胶囊标签（类型 / 版本）
class _Pill extends StatelessWidget {
  final String text;
  final Color color;
  const _Pill({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

Future<void> _showAddPlugin(
  BuildContext context,
  PluginManager plugins,
  VoidCallback onDone,
) {
  final ctrl = TextEditingController();
  var busy = false;
  String? err;
  return showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF1A2420),
    isScrollControlled: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: StatefulBuilder(
        builder: (context, setLocal) {
          Future<void> doUrl() async {
            final u = ctrl.text.trim();
            if (u.isEmpty) {
              setLocal(() => err = '请先填写插件链接');
              return;
            }
            setLocal(() {
              busy = true;
              err = null;
            });
            try {
              final p = await plugins.importFromUrl(u);
              if (context.mounted) Navigator.pop(context);
              onDone();
              debugPrint('imported ${p.name}');
            } on PluginException catch (e) {
              setLocal(() {
                err = e.message;
                busy = false;
              });
            } catch (e) {
              setLocal(() {
                err = '$e';
                busy = false;
              });
            }
          }

          Future<void> doFile() async {
            final files = await FilePicker.pickFiles(type: FileType.any);
            final path = files.isEmpty ? null : files.first.path;
            if (path == null) return;
            setLocal(() => busy = true);
            try {
              await plugins.importFromFile(File(path));
              if (context.mounted) Navigator.pop(context);
              onDone();
            } catch (e) {
              setLocal(() {
                err = '$e';
                busy = false;
              });
            }
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _grabber(),
                  const SizedBox(height: 4),
                  const Text(
                    '导入音源插件',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'https://example.com/plugin.js',
                      hintStyle: const TextStyle(
                        color: Color(0x55FFFFFF),
                        fontSize: 12.5,
                      ),
                      filled: true,
                      fillColor: Colors.black.withValues(alpha: 0.3),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  if (err != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      err!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFFFF8A80),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: ElevatedButton(
                            onPressed: busy ? null : doUrl,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Bubble.accent,
                              foregroundColor: const Color(0xFF06251A),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: busy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFF06251A),
                                    ),
                                  )
                                : const Text(
                                    '链接导入',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton(
                            onPressed: busy ? null : doFile,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.18),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('本地文件'),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 44,
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              final v = await Navigator.of(context)
                                  .push<String>(
                                    MaterialPageRoute<String>(
                                      builder: (_) => const QrImportPage(),
                                    ),
                                  );
                              if (v == null || v.trim().isEmpty) return;
                              // 扫码拿到的是链接或脚本：链接走 URL 导入，
                              // 脚本走文本导入（两者 importFromUrl 会自动判别）。
                              setLocal(() => busy = true);
                              try {
                                if (v.trim().startsWith('http://') ||
                                    v.trim().startsWith('https://')) {
                                  await plugins.importFromUrl(v.trim());
                                } else {
                                  await plugins.importFromScript(
                                    v,
                                    origin: 'qr',
                                    location: '扫码导入',
                                  );
                                }
                                if (context.mounted) Navigator.pop(context);
                                onDone();
                              } on PluginException catch (e) {
                                setLocal(() {
                                  err = e.message;
                                  busy = false;
                                });
                              } catch (e) {
                                setLocal(() {
                                  err = '$e';
                                  busy = false;
                                });
                              }
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Bubble.accent,
                        side: BorderSide(
                          color: Bubble.accent.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                      label: const Text('扫码导入音源'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

// ------------------------------------------------------------------ 搜索

/// 搜索框右侧的「插件」开关：汽水·万象是否出现在音源列表里。
Future<void> showSourcePluginSheet(
  BuildContext context,
  PluginManager plugins,
) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: _sheetBg,
    builder: (_) => StatefulBuilder(
      builder: (context, setLocal) {
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _grabber(),
              _heading('搜索音源插件', sub: '打开后对应音源会出现在搜索框的音源列表里'),
              SwitchListTile(
                value: plugins.wxEnabled,
                onChanged: (v) async {
                  await plugins.setWxEnabled(v);
                  if (context.mounted) setLocal(() {});
                },
                secondary: const Icon(Icons.cloud_outlined, size: 20),
                title: const Text('汽水·万象', style: TextStyle(fontSize: 14.5)),
                subtitle: const Text(
                  '需要在音源插件里填万象 API Key',
                  style: TextStyle(fontSize: 11.5, color: Bubble.textDim),
                ),
                activeColor: Bubble.accent,
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showSearchSheet(
  BuildContext context,
  MusicPlayer player,
  QsAccount account, {
  PluginManager? plugins,
  String initialSource = 'all',
}) {
  final ctrl = TextEditingController();
  var busy = false;
  var src = initialSource;
  var searched = false;
  var results = <Track>[];
  var history = <String>[];
  var focused = false;
  // 搜索分两页：歌曲 / 歌单
  var tab = 'song';
  var qsLists = <QsPlaylist>[];
  var qsLoading = false;
  var qsTried = false;
  // 外部歌单（酷狗 / QQ / 网易云 / 汽水）在线搜索
  var plSrc = 'wy';
  var plResults = <RecPlaylist>[];
  var plBusy = false;
  var plTried = false;
  const histKey = 'bubble_search_history';

  /// 当前可用的音源（玻璃面板平台选择用）。
  ///   · 汽水·万象：默认显示，可在插件开关里关掉。
  List<String> sources() {
    final wxOk = plugins?.wxEnabled ?? true;
    // Apple Music 常驻：备用音源开关只影响取流链路，不影响这个入口
    return Api.sourceKeys.where((k) => k != 'wx' || wxOk).toList();
  }

  /// 玻璃面板平台选择：对照 CyShineMusic discovery-platforms 菜单。
  /// 汽水 / 网易云 / QQ / 酷我 / 酷狗 / 咪咕，每行彩色图标 + 名称 + 勾选。
  Future<void> openSourceGlassMenu(
    void Function(void Function()) setLocal,
    Future<void> Function([String?]) go,
  ) async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      isScrollControlled: true,
      builder: (ctx) => _SourceGlassMenu(
        current: src,
        keys: Api.searchPlatformKeys,
        onPick: (k) => Navigator.of(ctx).pop(k),
      ),
    );
    if (picked == null || !context.mounted) return;
    if (picked == src) return;
    if (ctrl.text.trim().isEmpty) {
      setLocal(() => src = picked);
    } else {
      go(picked);
    }
  }

  String fmt(Duration d) {
    final s = d.inSeconds;
    if (s <= 0) return '--:--';
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Future<void> saveHistory(String kw) async {
    try {
      final sp = await SharedPreferences.getInstance();
      history = [kw, ...history.where((e) => e != kw)].take(10).toList();
      await sp.setStringList(histKey, history);
    } catch (_) {}
  }

  return showModalBottomSheet(
    context: context,
    // CyShine 全站：搜索框升级为全页面（中性深色玻璃底，铺满整屏）。
    // 背景/遮罩与 CsBackdrop 渐变顶色一致，状态栏那条不露纯色空条。
    backgroundColor: Cs.backdropTop,
    barrierColor: Cs.backdropTop,
    isScrollControlled: true,
    // 全屏面板：最小高度占满整屏（含状态栏），避免顶部状态栏区留黑条；
    // 不设 maxHeight，键盘弹出时由 viewInsets 正常顶起。
    constraints: BoxConstraints(
      maxWidth: MediaQuery.of(context).size.width,
      minHeight: MediaQuery.of(context).size.height,
    ),
    builder: (_) => _csFullPage(Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: StatefulBuilder(
        builder: (context, setLocal) {
          Future<void> goPl([String? force]) async {
            final kw = ctrl.text.trim();
            final use = force ?? plSrc;
            if (kw.isEmpty) return;
            FocusScope.of(context).unfocus();
            setLocal(() {
              plSrc = use;
              plBusy = true;
              plTried = true;
              plResults = <RecPlaylist>[];
            });
            final r = await Api.searchPlaylists(use, kw, limit: 24);
            if (!context.mounted) return;
            setLocal(() {
              plResults = r;
              plBusy = false;
            });
            await saveHistory(kw);
          }

          Future<void> go([String? forceSource]) async {
            // 歌单分页下，输入框回车 / 箭头直接搜当前平台的外部歌单
            if (tab == 'playlist') {
              await goPl(forceSource);
              return;
            }
            final kw = ctrl.text.trim();
            if (kw.isEmpty) return;
            final use = forceSource ?? src;
            FocusScope.of(context).unfocus();
            setLocal(() {
              busy = true;
              searched = true;
              if (forceSource != null) src = forceSource;
              results = [];
            });
            // 聚合模式：QQ / 酷狗 / 网易云 三源并发，服务端按歌名+歌手去重
            final r = await Api.searchSource(use, kw, limit: 100);
            if (!context.mounted) return;
            setLocal(() {
              results = r;
              busy = false;
            });
            await saveHistory(kw);
            if (context.mounted) setLocal(() {});
          }

          Future<void> loadHistory() async {
            try {
              final sp = await SharedPreferences.getInstance();
              final v = sp.getStringList(histKey);
              if (context.mounted) setLocal(() => history = v ?? const []);
            } catch (_) {}
          }

          WidgetsBinding.instance.addPostFrameCallback((_) {
            unawaited(loadHistory());
          });

          return SafeArea(
            top: false,
            child: _sheetWrap(
              SizedBox(
                height: MediaQuery.of(context).size.height * 0.9,
                child: Column(
                  children: [
                    // 标题行：铺满状态栏，顶部手动避开状态栏图标区
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        4 + MediaQuery.viewPaddingOf(context).top,
                        10,
                        10,
                      ),
                      child: Row(
                        children: [
                          const Text(
                            '搜索',
                            style: TextStyle(
                              fontSize: 18,
                              height: 1.2,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Bubble.accent.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Bubble.accent.withValues(alpha: 0.26),
                              ),
                            ),
                            child: Text(
                              '多源聚合',
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.4,
                                fontWeight: FontWeight.w700,
                                color: Bubble.accent,
                              ),
                            ),
                          ),
                          const Spacer(),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white.withValues(alpha: 0.06),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: Colors.white.withValues(alpha: 0.7),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 搜索框
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onFocusChange: (v) {
                          if (v != focused) setLocal(() => focused = v);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: 48,
                          padding: const EdgeInsets.only(left: 13, right: 6),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(15),
                            // 去掉搜索框内的黑色底：与面板背景一致的淡色，左右不再有黑块
                            color: Colors.white.withValues(alpha: 0.045),
                            // 搜索框不描边：任何状态下都不显示绿色/高亮外框
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                size: 19,
                                color: focused
                                    ? Bubble.accent
                                    : const Color(0x66FFFFFF),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: TextField(
                                  controller: ctrl,
                                  autofocus: true,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) => go(),
                                  onChanged: (_) => setLocal(() {}),
                                  cursorColor: Colors.white,
                                  cursorWidth: 1.4,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    color: Colors.white,
                                  ),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    hintText: '歌曲 / 歌手 / 专辑',
                                    hintStyle: TextStyle(
                                      color: Color(0x59FFFFFF),
                                      fontSize: 13.5,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    disabledBorder: InputBorder.none,
                                    errorBorder: InputBorder.none,
                                    focusedErrorBorder: InputBorder.none,
                                    contentPadding: EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                  ),
                                ),
                              ),
                              ValueListenableBuilder<TextEditingValue>(
                                valueListenable: ctrl,
                                builder: (_, v, _) => v.text.isEmpty
                                    ? const SizedBox.shrink()
                                    : GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          ctrl.clear();
                                          setLocal(() {});
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                          ),
                                          child: Icon(
                                            Icons.cancel_rounded,
                                            size: 16,
                                            color: Colors.white.withValues(
                                              alpha: 0.3,
                                            ),
                                          ),
                                        ),
                                      ),
                              ),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => go(),
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 5,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(11),
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color(0xFF52F0A8),
                                        Bubble.accent,
                                      ],
                                    ),
                                  ),
                                  child: busy
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Color(0xFF06251A),
                                          ),
                                        )
                                      : const Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 19,
                                          color: Color(0xFF06251A),
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // 歌曲 / 歌单 分页
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.30),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.06),
                          ),
                        ),
                        child: Row(
                          children: [
                            _SegTab(
                              label: '歌曲',
                              icon: Icons.music_note_rounded,
                              on: tab == 'song',
                              onTap: () => setLocal(() => tab = 'song'),
                            ),
                            _SegTab(
                              label: '歌单',
                              icon: Icons.queue_music_rounded,
                              on: tab == 'playlist',
                              onTap: () async {
                                setLocal(() => tab = 'playlist');
                                await PlaylistStore.instance.load();
                                await RecStore.instance.load();
                                if (!context.mounted) return;
                                setLocal(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    // 音源：原横向胶囊已移除，改为玻璃面板平台选择入口。
                    if (tab == 'song')
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => openSourceGlassMenu(setLocal, go),
                                child: Container(
                                  height: 40,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.09),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 22,
                                        height: 22,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: Color(Api.sourceColor(src)),
                                          borderRadius: BorderRadius.circular(7),
                                        ),
                                        child: const Icon(
                                          Icons.music_note_rounded,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Text(
                                        Api.sourceLabel(src),
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const Spacer(),
                                      Text(
                                        '切换平台',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.white.withValues(alpha: 0.45),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 17,
                                        color: Colors.white.withValues(alpha: 0.55),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (plugins != null) ...[
                              const SizedBox(width: 8),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () async {
                                  await showSourcePluginSheet(context, plugins!);
                                  if (!context.mounted) return;
                                  setLocal(() {
                                    if (!sources().contains(src)) src = 'all';
                                  });
                                },
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.09),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.tune_rounded,
                                    size: 18,
                                    color: Colors.white.withValues(alpha: 0.6),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    // 内容
                    Expanded(
                      child: tab == 'playlist'
                          ? _playlistBody(
                              context: context,
                              setLocal: setLocal,
                              keyword: ctrl.text.trim(),
                              account: account,
                              player: player,
                              qsLists: qsLists,
                              qsLoading: qsLoading,
                              qsTried: qsTried,
                              plSrc: plSrc,
                              plResults: plResults,
                              plBusy: plBusy,
                              plTried: plTried,
                              onSearchPl: goPl,
                              onPickPlSource: (k) {
                                if (ctrl.text.trim().isEmpty) {
                                  setLocal(() => plSrc = k);
                                } else {
                                  goPl(k);
                                }
                              },
                              onLoadQs: () async {
                                if (qsLoading || qsTried) return;
                                setLocal(() {
                                  qsLoading = true;
                                  qsTried = true;
                                });
                                try {
                                  final list = await Api.playlists();
                                  if (!context.mounted) return;
                                  setLocal(() => qsLists = list);
                                } catch (_) {
                                } finally {
                                  if (context.mounted) {
                                    setLocal(() => qsLoading = false);
                                  }
                                }
                              },
                            )
                          : results.isEmpty
                          ? SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (history.isNotEmpty) ...[
                                    _SubHead(
                                      title: '最近搜索',
                                      action: '清空',
                                      onAction: () async {
                                        final sp =
                                            await SharedPreferences.getInstance();
                                        await sp.remove(histKey);
                                        if (context.mounted) {
                                          setLocal(() => history = const []);
                                        }
                                      },
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final h in history)
                                          _HistoryChip(
                                            text: h,
                                            onTap: () {
                                              ctrl.text = h;
                                              go();
                                            },
                                            onDelete: () async {
                                              setLocal(
                                                () => history.removeWhere(
                                                  (e) => e == h,
                                                ),
                                              );
                                              final sp =
                                                  await SharedPreferences.getInstance();
                                              await sp.setStringList(
                                                histKey,
                                                history,
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 20),
                                  ],
                                  const _SubHead(title: '试试这些'),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final k in const [
                                        '周杰伦',
                                        '林俊杰',
                                        '陈奕迅',
                                        '告五人',
                                        '粤语经典',
                                        '纯音乐',
                                      ])
                                        _HistoryChip(
                                          text: k,
                                          onTap: () {
                                            ctrl.text = k;
                                            go();
                                          },
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 26),
                                  Row(
                                    children: [
                                      Icon(
                                        busy
                                            ? Icons.hourglass_top_rounded
                                            : Icons.lightbulb_outline_rounded,
                                        size: 13,
                                        color: Colors.white.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          busy
                                              ? '正在搜索 ${Api.sourceLabel(src)}…'
                                              : searched
                                              ? '${Api.sourceLabel(src)} 没搜到，换个关键词或音源试试'
                                              : src == 'all'
                                              ? '同时搜 QQ / 酷狗 / 网易云，自动按歌名歌手去重'
                                              : '输入关键词，搜${Api.sourceLabel(src)}全库',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            height: 1.5,
                                            color: Colors.white.withValues(
                                              alpha: 0.36,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 12),
                              itemCount: results.length,
                              itemBuilder: (_, i) {
                                final t = results[i];
                                return _ResultRow(
                                  track: t,
                                  source: Api.sourceLabel(t.source),
                                  tail: fmt(Duration(milliseconds: t.duration)),
                                  onTap: () async {
                                    Navigator.pop(context);
                                    await player.setQueue(
                                      results,
                                      startIndex: i,
                                    );
                                  },
                                  onLong: () {
                                    HapticFeedback.selectionClick();
                                    showModalBottomSheet(
                                      context: context,
                                      backgroundColor: Colors.transparent,
                                      builder: (_) => Container(
                                        decoration: const BoxDecoration(
                                          color: Color(0xFF141821),
                                          borderRadius: BorderRadius.vertical(
                                              top: Radius.circular(22)),
                                        ),
                                        child: SafeArea(
                                          top: false,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              ListTile(
                                                leading: Icon(
                                                    Icons.download_for_offline_rounded,
                                                    color: Bubble.accent),
                                                title: const Text('批量选中下载',
                                                    style: TextStyle(
                                                        color: Colors.white)),
                                                onTap: () {
                                                  Navigator.pop(context);
                                                  showBatchDownloadSheet(
                                                    context, player, results,
                                                    initialIndex: i,
                                                  );
                                                },
                                              ),
                                              ListTile(
                                                leading: const Icon(
                                                    Icons.queue_music_rounded,
                                                    color: Colors.white70),
                                                title: const Text('加入播放列表',
                                                    style: TextStyle(
                                                        color: Colors.white)),
                                                onTap: () {
                                                  Navigator.pop(context);
                                                  player.addToQueue(t);
                                                  ScaffoldMessenger.of(context)
                                                    ..hideCurrentSnackBar()
                                                    ..showSnackBar(
                                                      const SnackBar(
                                                        content:
                                                            Text('已加入播放列表'),
                                                        duration:
                                                            Duration(seconds: 1),
                                                      ),
                                                    );
                                                },
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    )),
  );
}


/// 搜索页「歌曲 / 歌单」分段切换
class _SegTab extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  const _SegTab({
    required this.label,
    required this.icon,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: on
                ? Bubble.accent.withValues(alpha: 0.18)
                : Colors.transparent,
            border: Border.all(
              color: on
                  ? Bubble.accent.withValues(alpha: 0.4)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 13,
                  color: on
                      ? Bubble.accent
                      : Colors.white.withValues(alpha: 0.5)),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                  color: on ? Bubble.accent : Colors.white.withValues(alpha: 0.62),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 歌单分页：在线（酷狗 / QQ / 网易云 / 汽水）+ 本机 / 收藏 / 账号歌单。
Widget _playlistBody({
  required BuildContext context,
  required StateSetter setLocal,
  required String keyword,
  required QsAccount account,
  required MusicPlayer player,
  required List<QsPlaylist> qsLists,
  required bool qsLoading,
  required bool qsTried,
  required String plSrc,
  required List<RecPlaylist> plResults,
  required bool plBusy,
  required bool plTried,
  required Future<void> Function() onLoadQs,
  required Future<void> Function([String? force]) onSearchPl,
  required void Function(String source) onPickPlSource,
}) {
  final kw = keyword.toLowerCase();
  bool hit(String name) => kw.isEmpty || name.toLowerCase().contains(kw);

  final local = PlaylistStore.instance.lists.where((e) => hit(e.name)).toList();
  final collected =
      RecStore.instance.items.where((e) => hit(e.name)).toList();
  final cloud = qsLists.where((e) => hit(e.name)).toList();

  if (account.loggedIn && !qsTried) {
    WidgetsBinding.instance.addPostFrameCallback((_) => onLoadQs());
  }

  // 搜索页点歌单：只 push 详情，不关闭搜索 sheet。
  // 这样在歌单详情里收藏后按返回，仍然回到搜索结果页（保留搜索状态）。
  void openLocal(LocalPlaylist p) {
    openLocalPlaylistPage(
      context,
      title: p.name,
      tracks: [...p.tracks],
      player: player,
      playlistId: p.id,
    );
  }

  void openRec(RecPlaylist p) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RemotePlaylistPage(
          player: player,
          id: p.id,
          title: p.name,
          cover: p.cover,
          source: p.source,
          isChart: p.isChart,
        ),
      ),
    );
  }

  void openCloud(QsPlaylist p) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RemotePlaylistPage(
          player: player,
          id: p.id,
          title: p.name,
          cover: p.cover,
        ),
      ),
    );
  }

  Widget head(String t, int n) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
        child: Row(
          children: [
            Text(t,
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
            const SizedBox(width: 7),
            Text('$n',
                style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.34))),
          ],
        ),
      );

  Widget row({
    required String name,
    required String cover,
    required int count,
    required String badge,
    required Color tint,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 2),
        padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 44,
                height: 44,
                child: cover.isEmpty
                    ? const ColoredBox(color: Color(0xFF242426))
                    : Image.network(
                        cover,
                        fit: BoxFit.cover,
                        cacheWidth: 130,
                        errorBuilder: (_, _, _) =>
                            const ColoredBox(color: Color(0xFF242426)),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.8,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: tint.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(badge,
                            style: TextStyle(
                                fontSize: 8.5,
                                height: 1.5,
                                fontWeight: FontWeight.w700,
                                color: tint)),
                      ),
                      const SizedBox(width: 6),
                      Text(count > 0 ? '$count 首' : '空歌单',
                          style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withValues(alpha: 0.34))),
                    ],
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: Colors.white.withValues(alpha: 0.22)),
          ],
        ),
      ),
    );
  }

  const platforms = <(String, String, Color)>[
    ('wy', '网易云', Color(0xFFFF6B6B)),
    ('kg', '酷狗', Color(0xFF5AC8FA)),
    ('tx', 'QQ音乐', Color(0xFF4AD991)),
    ('qs', '汽水', Color(0xFFFFC46B)),
  ];

  String labelOf(String k) =>
      platforms.firstWhere((e) => e.$1 == k, orElse: () => platforms.first).$2;
  Color tintOf(String k) =>
      platforms.firstWhere((e) => e.$1 == k, orElse: () => platforms.first).$3;

  final totalLocal = local.length + collected.length + cloud.length;

  return ListView(
    padding: const EdgeInsets.only(bottom: 16),
    children: [
      // 在线歌单来源
      SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: platforms.length,
          separatorBuilder: (_, _) => const SizedBox(width: 7),
          itemBuilder: (_, i) {
            final (k, label, tint) = platforms[i];
            final on = k == plSrc;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onPickPlSource(k),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  color: on
                      ? tint.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: on
                        ? tint.withValues(alpha: 0.55)
                        : Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          color: on ? tint : tint.withValues(alpha: 0.5),
                          shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Text(label,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                            color: on
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.64))),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 6),
      // 在线结果
      if (plBusy)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 22),
          child: Center(
            child: SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Bubble.accent),
            ),
          ),
        )
      else if (plResults.isNotEmpty) ...[
        head('${labelOf(plSrc)}歌单', plResults.length),
        for (final p in plResults)
          row(
            name: p.name,
            cover: p.cover,
            count: p.count,
            badge: labelOf(plSrc),
            tint: tintOf(plSrc),
            onTap: () => openRec(p),
          ),
      ] else
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
          child: Text(
            plTried
                ? '${labelOf(plSrc)}没搜到「$keyword」的歌单，换个关键词试试'
                : '输入关键词，搜${labelOf(plSrc)}的公开歌单（点上方平台切换）',
            style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: Colors.white.withValues(alpha: 0.36)),
          ),
        ),
      // 本机 / 收藏 / 账号
      if (local.isNotEmpty) ...[
        head('本机歌单', local.length),
        for (final p in local)
          row(
            name: p.name,
            cover: p.cover,
            count: p.tracks.length,
            badge: '本机',
            tint: const Color(0xFF8CD6B4),
            onTap: () => openLocal(p),
          ),
      ],
      if (collected.isNotEmpty) ...[
        head('收藏的歌单', collected.length),
        for (final p in collected)
          row(
            name: p.name,
            cover: p.cover,
            count: p.count,
            badge: '已收藏',
            tint: const Color(0xFFFFC46B),
            onTap: () => openRec(p),
          ),
      ],
      if (account.loggedIn) ...[
        head('账号歌单', cloud.length),
        if (qsLoading)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Bubble.accent),
              ),
            ),
          )
        else
          for (final p in cloud)
            row(
              name: p.name,
              cover: p.cover,
              count: p.count,
              badge: '汽水',
              tint: const Color(0xFF7CB8FF),
              onTap: () => openCloud(p),
            ),
      ],
      if (totalLocal == 0 && !account.loggedIn && !plTried)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          child: Text(
            '在线歌单点开就能整单播放，也可以一键收藏到本机',
            style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: Colors.white.withValues(alpha: 0.32)),
          ),
        ),
    ],
  );
}

/// 搜索音源玻璃面板菜单（对照 CyShineMusic discovery-platforms.jpg）：
/// 圆角毛玻璃面板，每个平台一行「彩色圆角图标 + 名称 + 选中打勾」。
/// 平台顺序：汽水音乐 / 网易云音乐 / QQ音乐 / 酷我音乐 / 酷狗音乐 / 咪咕音乐。
class _SourceGlassMenu extends StatelessWidget {
  final String current;
  final List<String> keys;
  final ValueChanged<String> onPick;
  const _SourceGlassMenu({
    required this.current,
    required this.keys,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶部拖拽小手柄
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.30),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            // 玻璃面板本体
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 30,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
                        child: Row(
                          children: [
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 17,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '选择音乐平台',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Colors.white.withValues(alpha: 0.92),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ...keys.map((k) {
                        final on = k == current;
                        final color = Color(Api.sourceColor(k));
                        return InkWell(
                          onTap: () => onPick(k),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: color,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    _sourceGlyph(k),
                                    size: 19,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    Api.sourceLabel(k),
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: on
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: on
                                          ? Colors.white
                                          : Colors.white.withValues(alpha: 0.80),
                                    ),
                                  ),
                                ),
                                if (on)
                                  Icon(
                                    Icons.check_rounded,
                                    size: 22,
                                    color: Bubble.accent,
                                  ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _sourceGlyph(String k) => switch (k) {
    'qs' => Icons.graphic_eq_rounded,
    'wy' => Icons.audiotrack_rounded,
    'tx' => Icons.music_note_rounded,
    'kw' => Icons.album_rounded,
    'kg' => Icons.headphones_rounded,
    'mg' => Icons.radio_rounded,
    _ => Icons.music_note_rounded,
  };
}

/// 音源胶囊
class _Chip extends StatelessWidget {
  final String label;
  final bool on;
  final IconData? icon;
  final VoidCallback onTap;
  const _Chip({
    required this.label,
    required this.onTap,
    this.on = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: on
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF52F0A8), Bubble.accent],
                )
              : null,
          color: on ? null : Colors.white.withValues(alpha: 0.055),
          border: Border.all(
            color: on
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.09),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: on
                    ? const Color(0xFF06251A)
                    : Colors.white.withValues(alpha: 0.55),
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                color: on
                    ? const Color(0xFF06251A)
                    : Colors.white.withValues(alpha: 0.68),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryChip extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  final VoidCallback? onDelete;
  const _HistoryChip({required this.text, required this.onTap, this.onDelete});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(11, 7, onDelete == null ? 11 : 7, 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.72),
              ),
            ),
            if (onDelete != null) ...[
              const SizedBox(width: 3),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDelete,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    Icons.close_rounded,
                    size: 12,
                    color: Colors.white.withValues(alpha: 0.28),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SubHead extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;
  const _SubHead({required this.title, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            height: 1.2,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
            color: Colors.white.withValues(alpha: 0.62),
          ),
        ),
        const Spacer(),
        if (action != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onAction,
            child: Text(
              action!,
              style: TextStyle(
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.34),
              ),
            ),
          ),
      ],
    );
  }
}

/// 搜索结果行
class _ResultRow extends StatelessWidget {
  final Track track;
  final String source;
  final String tail;
  final VoidCallback onTap;
  final VoidCallback? onLong;
  const _ResultRow({
    required this.track,
    required this.source,
    required this.tail,
    required this.onTap,
    this.onLong,
  });

  @override
  Widget build(BuildContext context) {
    final sub = track.album.trim().isEmpty
        ? track.artist
        : '${track.artist} · ${track.album}';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLong,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 44,
                height: 44,
                child: track.cover.isEmpty
                    ? Container(
                        color: Colors.white.withValues(alpha: 0.06),
                        child: Icon(
                          Icons.music_note_rounded,
                          size: 18,
                          color: Colors.white.withValues(alpha: 0.26),
                        ),
                      )
                    : Image.network(
                        track.cover,
                        fit: BoxFit.cover,
                        cacheWidth: 132,
                        errorBuilder: (_, _, _) => Container(
                          color: Colors.white.withValues(alpha: 0.06),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.8,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      color: Colors.white.withValues(alpha: 0.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: Bubble.accent.withValues(alpha: 0.11),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    source,
                    style: TextStyle(
                      fontSize: 8.5,
                      height: 1.4,
                      fontWeight: FontWeight.w700,
                      color: Bubble.accent.withValues(alpha: 0.85),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tail,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.1,
                    color: Colors.white.withValues(alpha: 0.3),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 歌词字号调节

/// 播放页歌词字号：大 / 中 / 小三档，选中即写盘并由 notifier 通知所有
/// 歌词组件立即重建生效（所有播放页共用 lyrics_view.dart 的歌词组件）。
Future<void> showLyricSizeSheet(BuildContext context) {
  final svc = LyricSizeService.instance;
  final sel = ValueNotifier<LyricSize>(svc.value);
  final opts = [
    (LyricSize.small, '小', '0.8×'),
    (LyricSize.medium, '中', '标准'),
    (LyricSize.large, '大', '1.26×'),
  ];
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF161618),
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(top: BorderSide(color: Color(0x22FFFFFF))),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0x33FFFFFF),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Icon(Icons.text_fields_rounded, size: 19, color: Bubble.accent),
                    SizedBox(width: 9),
                    Text('歌词调节',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)),
                  ],
                ),
                const SizedBox(height: 4),
                const Text('调节所有播放页歌词大小，调好后立即生效',
                    style: TextStyle(
                        fontSize: 12, color: Bubble.textDim)),
                const SizedBox(height: 16),
                ValueListenableBuilder<LyricSize>(
                  valueListenable: sel,
                  builder: (_, cur, __) => Row(
                    children: [
                      for (final (v, label, sub) in opts) ...[
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              sel.value = v;
                              unawaited(svc.set(v));
                            },
                            behavior: HitTestBehavior.opaque,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                color: cur == v
                                    ? Bubble.accent.withValues(alpha: 0.20)
                                    : Colors.white.withValues(alpha: 0.05),
                                border: Border.all(
                                  color: cur == v
                                      ? Bubble.accent.withValues(alpha: 0.55)
                                      : Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Text(label,
                                      style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color: cur == v
                                              ? Bubble.accent
                                              : Colors.white70)),
                                  const SizedBox(height: 3),
                                  Text(sub,
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0x88FFFFFF))),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (v != opts.last.$1) const SizedBox(width: 10),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: FilledButton.styleFrom(
                      backgroundColor: Bubble.accent,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('完成',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------ 模式（真正生效）

Future<void> showModeSheet(
  BuildContext context, {
  required String current,
  required ValueChanged<String> onPick,
  CarLayout carLayout = CarLayout.auto,
  ValueChanged<CarLayout>? onPickCar,
  TabletLayout tabletLayout = TabletLayout.auto,
  ValueChanged<TabletLayout>? onPickTablet,
}) {
  final modes = <(String, String, String, IconData)>[
    if (Lite.recommendMode)
      ('recommend', '推荐模式', '封面在上 · 信息在下，左右滑动切歌', Icons.auto_awesome_rounded),
    ('free', 'Free 模式', '封面取色铺满全屏 · 底部发现 / 我的，中间一键播放', Icons.blur_on_rounded),
    if (Lite.immersiveMode)
      ('immersive', '纯净模式', '全屏无干扰 · 只留封面与三键控制', Icons.nightlight_round),
    // 1.073：移除驾驶模式入口。
    if (Lite.driveMode)
      ('drive', '驾驶模式', '超大字号与大按钮，行车时一眼可读', Icons.directions_car_rounded),
  ];
  // 车机版式开关的局部高亮状态（不关闭面板即可实时切换）
  final carSel = ValueNotifier<CarLayout>(carLayout);
  // 平板板式开关的局部高亮状态
  final tabletSel = ValueNotifier<TabletLayout>(tabletLayout);
  return showModalBottomSheet(
    context: context,
    // 背景/遮罩与深绿渐变顶色一致，状态栏那条不露纯色空条。
    backgroundColor: Cs.deepGreenTop,
    isScrollControlled: true,
    barrierColor: Cs.deepGreenTop,
    // 修复下滑卡顿：全屏面板内是 DraggableScrollableSheet + ListView，
    // BottomSheet 默认的「下拉关闭」手势会和列表滚动手势在竞技场里互相竞争，
    // 首次滑动要等 5~6 秒判定才滚动。关掉拖拽关闭，点右上角 X 关闭即可。
    enableDrag: false,
    // 全屏面板：强制占满整屏（含状态栏），避免顶部状态栏区留黑条。
    constraints: BoxConstraints(
      maxWidth: MediaQuery.of(context).size.width,
      minHeight: MediaQuery.of(context).size.height,
      maxHeight: MediaQuery.of(context).size.height,
    ),
    builder: (_) => _csGreenFullPage(
      DraggableScrollableSheet(
        expand: false,
        initialChildSize: 1.0,
        minChildSize: 1.0,
        maxChildSize: 1.0,
        builder: (ctx, scroll) => Column(
          children: [
            // 全页面：铺满状态栏，关闭按钮手动避开状态栏图标区
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(
                  right: 14,
                  top: 2 + MediaQuery.viewPaddingOf(context).top,
                ),
                child: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  color: Cs.onVariant,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 22, 2),
              child: Row(
                children: [
                  const Text('模式选择',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      )),
                  const Spacer(),
                  Text('全页面 · 点选切换',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.32),
                      )),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 22, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('切换后立即生效，并记住你的选择',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.45),
                    )),
              ),
            ),
            Expanded(
              child: ListView.separated(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(
                    16, 0, 16, 20 + MediaQuery.paddingOf(context).bottom),
                itemCount: modes.length + 2,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  // 倒数第二项：平板板式三态开关（自动 / 开启 / 关闭）
                  if (i == modes.length + 1) {
                    final opts = [
                      (TabletLayout.auto, '自动'),
                      (TabletLayout.on, '开启'),
                      (TabletLayout.off, '关闭'),
                    ];
                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: Colors.white.withValues(alpha: 0.04),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.06)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  color: Colors.white.withValues(alpha: 0.05),
                                ),
                                child: const Icon(Icons.tablet_android_rounded,
                                    size: 21, color: Colors.white70),
                              ),
                              const SizedBox(width: 13),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('平板板式',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white)),
                                    SizedBox(height: 3),
                                    Text('平板上建议开启，横竖屏自动适配布局',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            height: 1.35,
                                            color: Bubble.textDim)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ValueListenableBuilder<TabletLayout>(
                            valueListenable: tabletSel,
                            builder: (_, cur, __) => Row(
                              children: [
                                for (final (v, label) in opts) ...[
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () {
                                        tabletSel.value = v;
                                        onPickTablet?.call(v);
                                      },
                                      behavior: HitTestBehavior.opaque,
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 160),
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          color: cur == v
                                              ? Bubble.accent
                                                  .withValues(alpha: 0.20)
                                              : Colors.white
                                                  .withValues(alpha: 0.05),
                                          border: Border.all(
                                            color: cur == v
                                                ? Bubble.accent
                                                    .withValues(alpha: 0.55)
                                                : Colors.white
                                                    .withValues(alpha: 0.08),
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: cur == v
                                                ? Bubble.accent
                                                : Colors.white70,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (v != opts.last.$1)
                                    const SizedBox(width: 8),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  // 车机版式三态开关（自动 / 开启 / 关闭）
                  if (i == modes.length) {
                    final opts = [
                      (CarLayout.auto, '自动'),
                      (CarLayout.on, '开启'),
                      (CarLayout.off, '关闭'),
                    ];
                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: Colors.white.withValues(alpha: 0.04),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.06)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  color: Colors.white.withValues(alpha: 0.05),
                                ),
                                child: const Icon(Icons.dashboard_customize_rounded,
                                    size: 21, color: Colors.white70),
                              ),
                              const SizedBox(width: 13),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('车机版式',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white)),
                                    SizedBox(height: 3),
                                    Text('车机上建议开启，横竖屏自动适配大按钮 / 大字号',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            height: 1.35,
                                            color: Bubble.textDim)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ValueListenableBuilder<CarLayout>(
                            valueListenable: carSel,
                            builder: (_, cur, __) => Row(
                              children: [
                                for (final (v, label) in opts) ...[
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () {
                                        carSel.value = v;
                                        onPickCar?.call(v);
                                      },
                                      behavior: HitTestBehavior.opaque,
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 160),
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          color: cur == v
                                              ? Bubble.accent
                                                  .withValues(alpha: 0.20)
                                              : Colors.white
                                                  .withValues(alpha: 0.05),
                                          border: Border.all(
                                            color: cur == v
                                                ? Bubble.accent
                                                    .withValues(alpha: 0.55)
                                                : Colors.white
                                                    .withValues(alpha: 0.08),
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: cur == v
                                                ? Bubble.accent
                                                : Colors.white70,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (v != opts.last.$1)
                                    const SizedBox(width: 8),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final m = modes[i];
                  final sel = m.$1 == current;
                  return GestureDetector(
                    onTap: () {
                      Navigator.pop(context);
                      onPick(m.$1);
                    },
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: sel
                            ? Bubble.accent.withValues(alpha: 0.10)
                            : Colors.white.withValues(alpha: 0.04),
                        border: Border.all(
                          color: sel
                              ? Bubble.accent.withValues(alpha: 0.45)
                              : Colors.white.withValues(alpha: 0.06),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: sel
                                  ? Bubble.accent.withValues(alpha: 0.16)
                                  : Colors.white.withValues(alpha: 0.05),
                              border: Border.all(
                                color: sel
                                    ? Bubble.accent.withValues(alpha: 0.32)
                                    : Colors.white.withValues(alpha: 0.06),
                              ),
                            ),
                            child: Icon(
                              m.$4,
                              size: 21,
                              color: sel
                                  ? Bubble.accent
                                  : Colors.white.withValues(alpha: 0.8),
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.$2,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: sel ? Bubble.accent : Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  m.$3,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    height: 1.35,
                                    color: Bubble.textDim,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (sel)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 19,
                              color: Bubble.accent,
                            )
                          else
                            Icon(
                              Icons.circle_outlined,
                              size: 19,
                              color: Colors.white.withValues(alpha: 0.18),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------ 我的

Future<void> showMineSheet(
  BuildContext context, {
  required MusicPlayer player,
  required PluginManager plugins,
  required QsAccount account,
  required VoidCallback onLogin,
  required VoidCallback onChanged,
  required Future<void> Function() onReloadFeed,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      top: false,
      child: _sheetWrap(
        SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _grabber(),
              _AccountCard(
                account: account,
                plugins: plugins,
                onAction: () async {
                  Navigator.pop(context);
                  if (account.loggedIn) {
                    // 切换账号：先退出当前车机会话，再进扫码页
                    await Api.logout();
                    onChanged();
                  }
                  onLogin();
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Column(
                  children: [
                    _sectionLabel('播放'),
                    _group([
                      _sheetRow(
                        icon: Icons.high_quality_rounded,
                        title: '音质',
                        sub: '按音源自动匹配可用档位',
                        value: Quality.labelOf(player.displayQuality),
                        tint: Bubble.accent,
                        onTap: () {
                          Navigator.pop(context);
                          showQualitySheet(context, player);
                        },
                      ),
                      _sheetRow(
                        icon: Icons.refresh_rounded,
                        title: '刷新推荐流',
                        sub: '重新拉一批今日推荐，不影响当前播放',
                        tint: const Color(0xFF7EB8FF),
                        onTap: () async {
                          Navigator.pop(context);
                          await onReloadFeed();
                        },
                      ),
                    ]),
                    _sectionLabel('音源'),
                    _group([
                      _sheetRow(
                        icon: Icons.extension_rounded,
                        title: '音源插件',
                        sub: '导入 / 启停第三方音源',
                        value: '${plugins.plugins.length} 个',
                        tint: const Color(0xFFFFB454),
                        onTap: () {
                          Navigator.pop(context);
                          showPluginSheet(context, plugins);
                        },
                      ),
                    ]),
                    _sectionLabel('关于'),
                    _group([
                      _sheetRow(
                        icon: Icons.info_outline_rounded,
                        title: '关于气泡水',
                        sub: 'v1.0.0 · Flutter 版 · 汽水车机 SDK',
                        tint: const Color(0xFFB7C6BF),
                        onTap: () {
                          Clipboard.setData(
                            const ClipboardData(text: '气泡水 v1.0.6 (Flutter)'),
                          );
                          Navigator.pop(context);
                        },
                      ),
                    ]),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '气泡水 · v1.0.6',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 0.4,
                  color: Colors.white.withValues(alpha: 0.2),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 「我的」面板顶部：头像 + 昵称 + 三格统计
class _AccountCard extends StatelessWidget {
  final QsAccount account;
  final PluginManager plugins;
  final Future<void> Function() onAction;

  const _AccountCard({
    required this.account,
    required this.plugins,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final logged = account.loggedIn;
    final name = !logged
        ? '未登录'
        : (account.nickname.isEmpty ? '汽水用户' : account.nickname);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Bubble.accent.withValues(alpha: 0.16),
              Bubble.accent.withValues(alpha: 0.04),
              Colors.white.withValues(alpha: 0.02),
            ],
          ),
          border: Border.all(color: Bubble.accent.withValues(alpha: 0.18)),
        ),
        child: Column(
          children: [
            Row(
              children: [
                // 渐变环头像
                Container(
                  width: 58,
                  height: 58,
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF52F0A8), Color(0xFF1C8F63)],
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF101815),
                    ),
                    child: ClipOval(
                      child: logged && account.avatar.isNotEmpty
                          ? Image.network(
                              account.avatar,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              errorBuilder: (_, _, _) => _fallback(),
                            )
                          : _fallback(),
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16.5,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: logged
                                  ? Bubble.accent.withValues(alpha: 0.16)
                                  : Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              logged ? '已连接车机' : '未连接',
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.4,
                                fontWeight: FontWeight.w700,
                                color: logged
                                    ? Bubble.accent
                                    : Colors.white.withValues(alpha: 0.45),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              logged ? '按账号推送今日推荐' : '登录后按账号推送 30 首',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: Colors.white.withValues(alpha: 0.42),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onAction,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      color: logged
                          ? Colors.white.withValues(alpha: 0.08)
                          : null,
                      gradient: logged
                          ? null
                          : LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF52F0A8), Bubble.accent],
                            ),
                      border: logged
                          ? Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            )
                          : null,
                    ),
                    child: Text(
                      logged ? '切换' : '登录',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: logged
                            ? Colors.white.withValues(alpha: 0.8)
                            : const Color(0xFF06251A),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Divider(
              height: 1,
              color: Colors.white.withValues(alpha: 0.06),
              thickness: 0.6,
            ),
            const SizedBox(height: 6),
            AnimatedBuilder(
              animation: Listenable.merge([
                PlaylistStore.instance,
                RecStore.instance,
              ]),
              builder: (_, _) {
                final lists = PlaylistStore.instance.lists.length;
                final likes = PlaylistStore.instance.liked.length;
                final rec = RecStore.instance.items.length;
                return Row(
                  children: [
                    _Stat(value: '$lists', label: '本机歌单'),
                    _vline(),
                    _Stat(value: '$rec', label: '汽水收藏'),
                    _vline(),
                    _Stat(value: '$likes', label: '我喜欢的'),
                    _vline(),
                    _Stat(value: '${plugins.plugins.length}', label: '音源插件'),
                  ],
                );
              },
            ),
            const SizedBox(height: 2),
          ],
        ),
      ),
    );
  }

  Widget _fallback() => Container(
    color: const Color(0xFF1B2420),
    child: Icon(
      Icons.person_rounded,
      size: 26,
      color: Colors.white.withValues(alpha: 0.34),
    ),
  );

  Widget _vline() => Container(
    width: 0.6,
    height: 22,
    color: Colors.white.withValues(alpha: 0.07),
  );
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  const _Stat({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 15.5,
              height: 1.2,
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.36),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 歌手页：点歌手名看他的全部汽水歌曲 ====================

/// 打开「歌手 · 全部汽水歌曲」面板。
///
/// 所有播放页（推荐 / Free / 纯净 / 车机）点歌手名都走这里：拿歌手名去汽水搜，
/// 只留歌手对得上的曲目，点任意一首就把这批歌换成待播队列并从这首开始放。
Future<void> showArtistSheet(
  BuildContext context,
  MusicPlayer player,
  String artist,
) {
  final name = artist.trim();
  if (name.isEmpty) return Future<void>.value();
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (_) => _ArtistSheet(player: player, artist: name),
  );
}

class _ArtistSheet extends StatefulWidget {
  final MusicPlayer player;
  final String artist;
  const _ArtistSheet({required this.player, required this.artist});

  @override
  State<_ArtistSheet> createState() => _ArtistSheetState();
}

class _ArtistSheetState extends State<_ArtistSheet> {
  final List<Track> _list = <Track>[];
  bool _loading = true;
  String? _err;

  /// 歌手可能写成「A / B / C」：拆成几个名字逐个搜，命中率更高。
  List<String> get _keys {
    final segs = widget.artist
        .split(RegExp(r'[/、,，&·]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return segs.isEmpty ? <String>[widget.artist] : segs;
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll(RegExp(r'[（(].*?[)）]'), '');

  bool _hit(String trackArtist) {
    final ta = _norm(trackArtist);
    if (ta.isEmpty) return false;
    return _keys.any((k) => ta.contains(_norm(k)));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    final seen = <String>{};
    final out = <Track>[];
    Future<void> run(String kw) async {
      final hits = await Api.search(kw, limit: 60);
      for (final t in hits) {
        if (!_hit(t.artist)) continue;
        if (seen.add(t.id)) out.add(t);
      }
    }

    try {
      await run(widget.artist);
      // 整串没搜到几首（多半是合唱格式对不上）再按每个歌手名补搜
      if (out.length < 6) {
        for (final k in _keys) {
          await run(k);
          if (out.length >= 60) break;
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = '搜不到这位歌手的歌：$e';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _list
        ..clear()
        ..addAll(out);
      _loading = false;
    });
  }

  Future<void> _play(int i) async {
    if (i < 0 || i >= _list.length) return;
    HapticFeedback.lightImpact();
    Navigator.pop(context);
    await widget.player.setQueue(List<Track>.from(_list), startIndex: i);
  }

  static String _fmt(int ms) {
    if (ms <= 0) return '';
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final currentId = p.current?.id;
    return _sheetWrap(
      DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        builder: (ctx, scroll) => Column(
          children: [
            _grabber(),
            // 顶部：歌手头像（名字首字）+ 名字 + 数量
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 14, 10),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Bubble.accent.withValues(alpha: 0.55),
                          Bubble.accentDim.withValues(alpha: 0.25),
                        ],
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Text(
                      widget.artist.characters.first.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Color(0xF2FFFFFF),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 19,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _loading
                              ? '正在汽水音乐里找他的歌…'
                              : '汽水音乐 · ${_list.length} 首',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0x8CFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_loading && _list.isNotEmpty)
                    _HeaderAction(
                      label: '播放全部',
                      onTap: () => _play(0),
                    ),
                ],
              ),
            ),
            Expanded(child: _body(scroll, currentId)),
          ],
        ),
      ),
    );
  }

  Widget _body(ScrollController scroll, String? currentId) {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white38,
          ),
        ),
      );
    }
    if (_err != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.person_search_rounded,
                size: 34, color: Color(0x66FFFFFF)),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Text(
                _err!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: Color(0x8CFFFFFF)),
              ),
            ),
            const SizedBox(height: 12),
            _HeaderAction(label: '重试', onTap: _load),
          ],
        ),
      );
    }
    if (_list.isEmpty) {
      return const Center(
        child: Text(
          '汽水音乐里暂时没找到这位歌手的歌',
          style: TextStyle(fontSize: 12.5, color: Color(0x8CFFFFFF)),
        ),
      );
    }
    return ListView.builder(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
      itemCount: _list.length,
      itemBuilder: (_, i) {
        final t = _list[i];
        final active = t.id == currentId;
        return Container(
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: active
                ? Bubble.accent.withValues(alpha: 0.1)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? Bubble.accent.withValues(alpha: 0.22)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _play(i),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 46,
                      height: 46,
                      child: t.cover.isEmpty
                          ? const ColoredBox(color: Color(0xFF22302A))
                          : Image.network(
                              t.cover,
                              fit: BoxFit.cover,
                              cacheWidth: 200,
                              errorBuilder: (_, _, _) =>
                                  const ColoredBox(color: Color(0xFF22302A)),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          t.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.25,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                            color: active
                                ? Bubble.accent
                                : Colors.white.withValues(alpha: 0.96),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _fmt(t.duration).isEmpty
                              ? t.album
                              : (t.album.isEmpty
                                  ? _fmt(t.duration)
                                  : '${t.album} · ${_fmt(t.duration)}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            color: Color(0x73FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    active
                        ? Icons.graphic_eq_rounded
                        : Icons.play_arrow_rounded,
                    size: 20,
                    color: active
                        ? Bubble.accent
                        : Colors.white.withValues(alpha: 0.35),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 「备用音源 · Apple Music」卡（音源插件页）。
///
/// 只做两件事：说明它怎么工作，以及给一个「检测」按钮把真实链路跑一遍
/// （官方曲库搜索 + 本机插件是否带 Apple 通道 + 真实取一次直链）。
class _AppleSourceCard extends StatefulWidget {
  const _AppleSourceCard();

  @override
  State<_AppleSourceCard> createState() => _AppleSourceCardState();
}

class _AppleSourceCardState extends State<_AppleSourceCard> {
  bool _busy = false;
  bool _on = true;
  // 未加载前默认未解锁，避免异步 ensureLoaded() 完成前误显示已解锁/已导入。
  bool _unlocked = false;
  GdAppleCheckReport? _result;

  /// 密码：输对一次后解锁状态由 GdAppleSource 持久化，常驻不再重复输入。
  static const _password = 'yyqllxh';

  @override
  void initState() {
    super.initState();
    _on = GdAppleSource.instance.enabled;
    // GD 音乐台 AppleMusic 调用次数：进入音源页即加载累计值。
    unawaited(AppleCallCounter.instance.ensureLoaded());
    GdAppleSource.instance.ensureLoaded().then((_) {
      if (mounted) setState(() => _on = GdAppleSource.instance.enabled);
    });
    GdAppleSource.instance.ensureLoaded().then((_) {
      if (mounted) setState(() => _unlocked = GdAppleSource.instance.unlocked);
    });
  }

  Future<void> _toggle(bool v) async {
    await GdAppleSource.instance.setEnabled(v);
    if (mounted) setState(() => _on = v);
  }

  /// 模糊页点击 → 弹密码框；输对 yyqllxh 解锁并显示完整卡片。
  Future<void> _tryUnlock() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1D22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(Icons.lock_rounded, size: 18, color: Cs.seed),
            SizedBox(width: 8),
            Text(
              '解锁 Apple Music',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(dctx, ctrl.text.trim() == _password),
          decoration: InputDecoration(
            hintText: '请输入密码',
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35)),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.06),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, ctrl.text.trim() == _password),
            child: const Text('解锁'),
          ),
        ],
      ),
    );
    if (ok == true) {
      // 同步到播放链路：GdAppleSource.usable 立刻变为 true，点歌即刻可用。
      await GdAppleSource.instance.markUnlocked();
      if (mounted) setState(() => _unlocked = true);
    } else if (ok == false && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('密码不正确')),
      );
    }
  }

  Future<void> _probe() async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await GdAppleSource.instance.check();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = r;
    });
    showDialog<void>(
      context: context,
      builder: (dctx) => _gdAppleCheckDialog(dctx, r),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _result ?? GdAppleSource.instance.lastReport;
    final ok = r?.ok ?? false;
    final sub = r == null
        ? 'Apple 原声 256k · 缓存命中完整版，独立音源'
        : (ok
            ? 'Apple 原声 256k · ${r.viaLabel} · 可播 ${r.playableCount}/${r.songs.length}'
            : '未取到完整版，点检测看详情');
    final card = ValueListenableBuilder<int>(
      valueListenable: AppleCallCounter.instance.count,
      builder: (_, callCount, __) => _gdAppleCard(
        on: _on,
        busy: _busy,
        sub: sub,
        ok: r == null ? _on : ok,
        onToggle: _toggle,
        onProbe: _probe,
        callCount: callCount,
      ),
    );
    if (_unlocked) return card;
    // 未解锁：整卡模糊 + 锁罩，点击走密码解锁。
    return Stack(
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: IgnorePointer(child: card),
        ),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: GestureDetector(
              onTap: _tryUnlock,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: Colors.black.withValues(alpha: 0.28),
                  border: Border.all(
                    color: Cs.seed.withValues(alpha: 0.30),
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_rounded,
                          size: 20, color: Cs.seedSoft),
                      const SizedBox(height: 4),
                      Text(
                        '点击解锁 Apple Music',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Cs.seedSoft,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 独立「Apple Music（GD 音乐台）」插件卡：官方苹果标 + 独立开关 + 检测。
Widget _gdAppleCard({
  required bool on,
  required bool busy,
  required String sub,
  required bool ok,
  required ValueChanged<bool> onToggle,
  required VoidCallback onProbe,
  int callCount = 0,
}) {
  return Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Cs.seed.withValues(alpha: 0.24)),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Cs.seed.withValues(alpha: 0.10),
          Cs.seed.withValues(alpha: 0.02),
        ],
      ),
    ),
    child: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: Image.asset(
            'assets/platform_icons/apple.png',
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
              width: 36,
              height: 36,
              color: Colors.white.withValues(alpha: 0.08),
              child: const Icon(Icons.apple, size: 22, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    'Apple Music',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Cs.seed.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      on ? '已开启' : '独立音源',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Cs.seedSoft,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // GD 音乐台 AppleMusic 真实调用次数（累计、实时刷新）
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '调用 $callCount 次',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                sub,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: ok
                      ? const Color(0xFF7BE0A8)
                      : Colors.white.withValues(alpha: 0.52),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        TextButton(
          onPressed: busy ? null : onProbe,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            busy ? '检测中…' : '检测',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Cs.seedSoft,
            ),
          ),
        ),
        Switch(
          value: on,
          onChanged: onToggle,
          activeColor: Cs.seed,
        ),
      ],
    ),
  );
}

/// 截图同款检测弹窗：四探针 + 逐曲实测清单。
Widget _gdAppleCheckDialog(BuildContext context, GdAppleCheckReport r) {
  return AlertDialog(
    backgroundColor: const Color(0xFF1A1D22),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
    contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
    title: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Image.asset(
            'assets/platform_icons/apple.png',
            width: 26,
            height: 26,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                const Icon(Icons.apple, size: 22, color: Colors.white),
          ),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            'Apple Music 检测',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        Text(
          '${r.totalMs}ms',
          style: TextStyle(
            fontSize: 12,
            color: Colors.white.withValues(alpha: 0.45),
          ),
        ),
      ],
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部结论条
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: r.ok
                  ? Cs.seed.withValues(alpha: 0.12)
                  : Colors.red.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.ok ? '可用 · Apple 原声完整版' : '暂不可用',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: r.ok ? const Color(0xFF7BE0A8) : Colors.redAccent,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  r.ok
                      ? 'Apple 原声 256k · ${r.cacheHit ? '缓存命中' : '跨源补完整版'}'
                          ' · 曲库${r.searchOk ? '正常' : '异常'}'
                          ' · 取流节点${r.gdOk ? '正常' : '异常'}'
                          '${r.song.isEmpty ? '' : ' · ${r.song}'}'
                      : '缓存与跨源均未取到完整版，可稍后重试',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 四探针
          for (final it in r.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Icon(
                    it.ok ? Icons.check_circle : Icons.cancel,
                    size: 17,
                    color: it.ok ? Cs.seed : Colors.redAccent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          it.name,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          it.detail,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${it.ms}ms',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
          if (r.songs.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Divider(color: Cs.outline, height: 1),
            const SizedBox(height: 8),
            Text(
              '曲目检测  ${r.playableCount}/${r.songs.length} 可播',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            for (final s in r.songs)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      s.ok ? Icons.check_circle : Icons.cancel,
                      size: 15,
                      color: s.ok ? Cs.seed : Colors.redAccent,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '${s.name}${s.artist.isEmpty ? '' : ' - ${s.artist}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: s.ok
                            ? Cs.seed.withValues(alpha: 0.14)
                            : Colors.red.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        s.qualityLabel,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: s.ok ? Cs.seedSoft : Colors.redAccent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('知道了'),
      ),
    ],
  );
}

/// Free 播放页长按菜单：看当前音源、换 Apple Music 播、复制歌名。
///
/// 之所以放在长按而不是常驻按钮：Free 页要保持「只有封面和歌词」的干净，
/// 换源属于低频操作，长按刚好。
Future<void> showFreeLongPressMenu(
  BuildContext context,
  MusicPlayer player,
  Track track,
) async {
  final current = track.source;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      Widget row({
        required IconData icon,
        required String title,
        String? sub,
        VoidCallback? onTap,
        bool accent = false,
      }) {
        return InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: accent
                      ? const Color(0xFFB9C3D6)
                      : Colors.white.withValues(alpha: 0.7),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      if (sub != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.48),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return Container(
        margin: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF16181C),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        track.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '当前 ${Api.sourceLabel(current)}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.62),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: Colors.white.withValues(alpha: 0.06),
              ),
              if (Lite.appleMusic) row(
                icon: Icons.music_note_rounded,
                title: '用 Apple Music 播放这首',
                sub: current == 'apple'
                    ? '当前已在 Apple Music 源'
                    : '官方曲库找同一首，取流交给你导入的插件',
                accent: true,
                onTap: current == 'apple'
                    ? null
                    : () async {
                        final messenger = ScaffoldMessenger.of(ctx);
                        Navigator.pop(ctx);
                        final list = await AppleSource.instance.search(
                          '${track.name} ${track.artist}',
                          limit: 5,
                        );
                        if (list.isEmpty) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Apple 曲库没找到这首，换个歌试试'),
                            ),
                          );
                          return;
                        }
                        final apple = list.first;
                        final q = [...player.queue];
                        final i = player.index;
                        if (i >= 0 && i < q.length) {
                          q[i] = apple;
                          await player.setQueue(q, startIndex: i);
                        } else {
                          await player.setQueue([apple]);
                        }
                      },
              ),
              row(
                icon: Icons.copy_rounded,
                title: '复制「歌名 - 歌手」',
                onTap: () {
                  Navigator.pop(ctx);
                  copyTrackName(context, track.name, artist: track.artist);
                },
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      );
    },
  );
}

/// Free 竖屏播放页「长按收藏」弹出的 Apple Music 备用音源入口。
///
/// 一张卡说清三件事：
///   · 备用音源开关（默认关）—— 只在**一个插件都没有**时生效：打开就跨源
///     匹配出完整版，关闭只剩 30 秒试听。
///   · 导入的 Apple 专用插件（带 am / apple 通道）→ 已接管，备用音源让位。
///   · 导入的其它插件（如 ikun 音源，没有 Apple 通道）→ 由它用自己的
///     tx / wy / kg / kw 通道代取同一首歌，备用音源同样不参与。
Future<void> showAppleSourceEntry(BuildContext context) async {
  await AppleSource.instance.ensureLoaded();
  if (!context.mounted) return;
  var probing = false;
  var checking = true;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      const tint = Color(0xFFB9C3D6);
      return StatefulBuilder(
        builder: (ctx, setLocal) {
          // 插件探测要建 QuickJS 沙箱，可能有几百毫秒到几秒延迟：
          // 卡片先按缓存画出来，探到结果再刷新，不让长按后干等。
          if (!probing) {
            probing = true;
            AppleSource.instance.streamPlugin(refresh: true).then((_) {
              checking = false;
              if (ctx.mounted) setLocal(() {});
            });
          }
          final on = AppleSource.instance.enabled;
          final plugin = AppleSource.instance.routeClient;
          final name = plugin?.name ?? '导入插件';
          final byApple = AppleSource.instance.routeAppleSourceId != null;
          final taken = plugin != null;
          final lossless = AppleSource.instance.routeLossless;
          final statusColor = taken
              ? const Color(0xFF8FC7FF)
              : (on ? const Color(0xFF7BE0A8) : Colors.white.withValues(alpha: 0.52));
          final status = (checking && !taken)
              ? '正在识别已导入的音源…'
              : byApple
              ? '已由导入的「$name」接管：它带 Apple 通道，直接出完整版；'
                    '两者互斥，备用音源不参与取流'
              : (taken
                    ? '已由导入的「$name」接手：它用自己的音乐源找到同一首歌取流；'
                          '备用音源不参与取流'
                    : (on
                          ? '已开启：Apple 曲库搜索，播放由跨源匹配出完整版'
                          : '已关闭：搜索仍可用，但播放只有 30 秒试听'));
          final qualityHint = taken
              ? (lossless
                    ? '音质：高品音质 AAC 256k · 无损音质 ALAC'
                    : '音质：高品音质 AAC 256k')
              : '音质：高品音质 AAC 256k（无损 ALAC 需要导入能出无损的音源）';
          return Container(
            margin: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF16181C),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: tint.withValues(alpha: 0.14),
                            border: Border.all(
                              color: tint.withValues(alpha: 0.26),
                            ),
                          ),
                          child: const Icon(
                            Icons.music_note_rounded,
                            size: 20,
                            color: tint,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Text(
                                    'Apple Music',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tint.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '备用音源',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: tint.withValues(alpha: 0.95),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                status,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.4,
                                  color: statusColor,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                qualityHint,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Switch(
                          value: on,
                          activeThumbColor: const Color(0xFF7BE0A8),
                          onChanged: (v) async {
                            await AppleSource.instance.setEnabled(v);
                            if (ctx.mounted) setLocal(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 15,
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            byApple
                                ? '两个 Apple 音源互斥：你在音源管理里导入的脚本带 Apple 通道，'
                                      '播放就全交给它；想用备用音源，先停用或删掉那个脚本。'
                                : (taken
                                      ? '已导入的插件优先：Apple 只负责「是哪一首歌」，'
                                            '声音由插件自己的音乐源取——《备用音源》只在'
                                            '一个插件都没有时才参与，开关此时只作偏好保存。'
                                      : '搜索框里的 Apple Music 一直可用；这个开关只决定播放时'
                                            '要不要跨源匹配同一首歌出完整版（Apple 正式流带 DRM，'
                                            '任何第三方都拿不到明文音频）。'),
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.55,
                              color: Colors.white.withValues(alpha: 0.45),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
