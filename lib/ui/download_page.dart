import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/downloader.dart';
import '../core/models.dart';
import '../core/storage_perm.dart';
import '../player/music_player.dart';
import '../plugin/apple_source.dart';
import 'cover_color.dart';
import 'cyshine.dart';

/// 下载歌曲页：一眼看清「下的是哪首 / 什么音质 / 存到哪 / 什么格式」。
///
/// 成品由服务端 ffmpeg 处理（转 MP3、写入封面 / 歌词 / 翻译），
/// 这里只负责选择与落盘进度。
class DownloadPage extends StatefulWidget {
  final Track track;
  final MusicPlayer player;

  /// 「汽水灰歌曲」页复用：汽水取不到流，改去其它音源按歌名找整首，
  /// 同时允许自选音质（128K / 192K / 320K / 无损）。
  final bool fallback;

  const DownloadPage({
    super.key,
    required this.track,
    required this.player,
    this.fallback = false,
  });

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  Color _accent = const Color(0xFF2F7A5E);
  bool _busy = false;
  bool _done = false;
  String _stage = '';
  double? _pct;
  String _path = '';
  String _dirText = '';
  bool _perm = true;
  // 下载音质：普通歌曲默认跟随当前播放档位，灰歌默认直接要最高
  // （取不到服务端会自己往下降，不会卡住）
  // 汽水五档与播放页完全一致：atmos 超清全景声 / hi_res 录音室 /
  // lossless 无损 / highest 超高 / standard 标准。
  String _q = 'highest';
  // 下载页真实可下大小（来自服务端 /lx/dlsizes）：已去掉被 free box 撑大的
  // 假体积，显示多少就下下来多少；trueLossless=false 时无损档如实标注。
  DlSizes _dl = const DlSizes.empty();
  // 实际取到流的来源（灰歌才用）：下载前就告诉用户「来自网易云」

  static String _srcName(String s) => switch (s) {
        'tx' || 'qq' => 'QQ音乐',
        'wy' || 'netease' => '网易云',
        'kg' || 'kugou' => '酷狗',
        'qs' || 'sd' || 'qishui' => '汽水',
        _ => '',
      };

  @override
  void initState() {
    super.initState();
    _accent = CoverColors.of(widget.track.cover);
    CoverColors.ensure(widget.track.cover).then((_) {
      if (!mounted) return;
      setState(() => _accent = CoverColors.of(widget.track.cover));
    });
    _q = widget.fallback ? 'highest' : _tierOf(widget.player.quality);
    // QQ 五档表里没有汽水的 atmos/spatial 等档：全局档位落到 QQ 时要换成
    // 它支持的档，否则下载页会出现「一个都没选中」的尴尬状态。
    if (widget.track.source == 'tx' &&
        !_dlTiersTx.any((t) => t.$1 == _q)) {
      _q = 'master';
    }
    // 拉汽水五档「真实可下大小」：去掉填充的假体积，显示多少下下来多少。
    // 非汽水（灰歌兜底）拿不到也无妨，档位卡回退到档名副标题。
    if (!widget.fallback) {
      final sid = widget.track.id;
      if (sid.isNotEmpty) {
        Api.dlSizes(sid,
            name: widget.track.name,
            artist: widget.track.artist,
            source: widget.track.source,
            duration: widget.track.duration / 1000.0).then((d) {
          if (!mounted) return;
          setState(() => _dl = d);
        });
      }
    }
    DlConfig.load().then((_) async {
      final d = await DlConfig.ensureDir();
      final p = await StoragePerm.has();
      if (!mounted) return;
      setState(() {
        _dirText = d.path;
        _perm = p;
      });
    });
  }

  /// 下载页现在与播放页同为汽水五档，档位 key 直接沿用，
  /// 不再把「录音室 / 全景声」折叠成无损——下载取流走官方 PC 派生链路，
  /// 五档都能拿到与官方大小一致的整首文件。
  static String _tierOf(String k) => switch (k) {
        'standard' || 'higher' || 'highest' || 'lossless' ||
        'hi_res' || 'master' || 'dts' || 'atmos' || 'spatial' => k,
        _ => 'highest',
      };

  Future<void> _pickDir() async {
    final ctrl = TextEditingController(text: _dirText);
    final presets = <String>[
      _dirText,
      '/storage/emulated/0/Music/气泡水Pro',
      '/storage/emulated/0/Download/气泡水Pro',
      '/storage/emulated/0/音乐/气泡水Pro',
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: Color(0xFF161618),
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(
              top: BorderSide(color: Color(0x22FFFFFF)),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10),
                  decoration: BoxDecoration(
                    color: const Color(0x33FFFFFF),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(22, 16, 22, 4),
                  child: Row(
                    children: [
                      Icon(Icons.folder_special_rounded,
                          size: 18, color: Cs.seed),
                      SizedBox(width: 8),
                      Text('下载文件夹',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
                  child: TextField(
                    controller: ctrl,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '输入完整路径',
                      filled: true,
                      fillColor: const Color(0xFF0E0E10),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: Color(0x22FFFFFF)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: Color(0x1AFFFFFF)),
                      ),
                    ),
                  ),
                ),
                for (final p in presets.toSet())
                  ListTile(
                    dense: true,
                    leading: Icon(
                      p == _dirText
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 18,
                      color: p == _dirText ? Cs.seed : const Color(0x55FFFFFF),
                    ),
                    title: Text(p,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5)),
                    onTap: () => Navigator.pop(ctx, p),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xCCFFFFFF),
                            side: const BorderSide(color: Color(0x22FFFFFF)),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          child: const Text('取消'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          onPressed: () =>
                              Navigator.pop(ctx, ctrl.text.trim()),
                          style: FilledButton.styleFrom(
                            backgroundColor: Cs.seed,
                            foregroundColor: const Color(0xFF06251A),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          child: const Text('用这个文件夹',
                              style: TextStyle(fontWeight: FontWeight.w800)),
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
    if (picked == null) return;
    DlConfig.dir = picked;
    await DlConfig.save();
    final d = await DlConfig.ensureDir();
    if (!mounted) return;
    setState(() {
      _dirText = d.path;
      if (d.path != picked) {
        _stage = '该目录不可写，已回退到：${d.path}';
      }
    });
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _done = false;
      _pct = null;
      _stage = '准备中…';
      _path = '';
    });
    try {
      final path = await Downloader.download(
        widget.track,
        _q,
        fallback: widget.fallback,
        onStage: (s) {
          if (mounted) setState(() => _stage = s);
        },
        onSource: (src, q) {},
        onProgress: (got, total) {
          if (!mounted) return;
          setState(() {
            _pct = total == null || total <= 0 ? null : got / total;
            _stage = total == null
                ? '正在下载 ${(got / 1048576).toStringAsFixed(1)} MB'
                : '正在下载 ${(got * 100 / total).toStringAsFixed(0)}%';
          });
        },
      );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _busy = false;
        _done = true;
        _pct = 1;
        _path = path;
        _stage = '已保存';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _stage = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    // 取色与竖屏播放页完全一致的配方（顶部提亮、中段略暗、底部深），
    // 保证同一封面下歌词页 / 音质页 / 播放页观感统一。
    final topC = Color.lerp(_accent, const Color(0xFFF2F4F6), 0.34)!;
    final midC = Color.lerp(_accent, const Color(0xFF22262B), 0.34)!;
    final botC = Color.lerp(_accent, const Color(0xFF14171A), 0.62)!;
    return Scaffold(
      backgroundColor: Cs.sLowest,
      body: Stack(
        children: [
          // 背景：封面取色 + 模糊封面
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [topC, midC, botC],
                  stops: const [0, 0.5, 1],
                ),
              ),
            ),
          ),
          if (t.cover.isNotEmpty)
            Positioned.fill(
              child: Opacity(
                opacity: 0.10,
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 70, sigmaY: 70),
                  child: Image.network(t.cover,
                      fit: BoxFit.cover,
                      cacheWidth: 260,
                      errorBuilder: (_, _, _) => const SizedBox.shrink()),
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                _bar(),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                    children: [
                      _hero(t),
                      const SizedBox(height: 18),
                      _label('保存到'),
                      _card([
                        _dirRow(),
                      ]),
                      if (!_perm) ...[
                        const SizedBox(height: 10),
                        _permHint(),
                      ],
                      const SizedBox(height: 16),
                      _label('格式'),
                      _card([
                        _formatRow('m4a', 'M4A（推荐）',
                            '选无损时 = ALAC 真无损；普通档 MP3 源走 AAC 256K，统一 .m4a'),
                        _divider(),
                        _formatRow('mp3', 'MP3 / 无损（兼容）',
                            '普通档 = 320K mp3 给老车机；选「无损」时改为 .flac 真无损（约 30MB+）'),
                      ]),
                      const SizedBox(height: 16),
                      _label('文件名格式'),
                      _card([
                        _nameTplRow(),
                      ]),
                      const SizedBox(height: 16),
                      _label('内嵌信息'),
                      _card([
                        _embedRow(),
                      ]),
                      const SizedBox(height: 16),
                      _label('音质'),
                      _card([_qualityPicker()]),
                      if (_stage.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        _status(),
                      ],
                      const SizedBox(height: 18),
                      _button(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar() => Padding(
        padding: const EdgeInsets.fromLTRB(6, 2, 14, 4),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
              color: const Color(0xE6FFFFFF),
            ),
            const Text('下载歌曲',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2)),
            const Spacer(),
            if (_done)
              Row(children: [
                Icon(Icons.check_circle_rounded, size: 15, color: Cs.seed),
                SizedBox(width: 5),
                Text('已完成',
                    style: TextStyle(fontSize: 12, color: Cs.seed)),
              ]),
          ],
        ),
      );

  Widget _hero(Track t) => Row(
        children: [
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 22,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: t.cover.isEmpty
                  ? ColoredBox(color: Color.lerp(_accent, Colors.black, 0.4)!)
                  : Image.network(t.cover,
                      fit: BoxFit.cover,
                      cacheWidth: 220,
                      errorBuilder: (_, _, _) => ColoredBox(
                          color: Color.lerp(_accent, Colors.black, 0.4)!)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(t.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18,
                        height: 1.22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3)),
                const SizedBox(height: 5),
                Text(
                  t.artist.isEmpty ? '未知歌手' : t.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5, color: Color(0xA6FFFFFF)),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _label(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(s,
            style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                color: Color(0x80FFFFFF))),
      );

  Widget _card(List<Widget> rows) => Container(
        decoration: BoxDecoration(
          color: const Color(0x14FFFFFF),
          borderRadius: BorderRadius.circular(Cs.rCard),
          border: Border.all(color: const Color(0x12FFFFFF)),
        ),
        child: Column(children: rows),
      );

  Widget _divider() => const Divider(
        height: 1,
        thickness: 1,
        indent: 14,
        endIndent: 14,
        color: Color(0x0DFFFFFF),
      );

  /// 卡片左侧的小色块图标（目录 / 音质 / 内嵌信息共用）
  Widget _tile(IconData icon, Color color) => Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.22)),
        ),
        child: Icon(icon, size: 17, color: color),
      );

  /// 汽水五档：命名与顺序和播放页音质面板完全一致。
  /// badge 是拿不到官方大小时的码率回退文案；拿到 /lx/pcsizes 后显示真实 MB。
  static const _dlTiers = <(String key, String label, String badge)>[
    ('atmos', '超清全景声', 'Spatial'),
    ('hi_res', '录音室', 'Studio'),
    ('lossless', '无损', 'FLAC'),
    ('highest', '超高', 'Exhigh'),
    ('standard', '标准', 'Standard'),
  ];

  /// QQ / 酷狗官方四档（与播放页音质面板、官方口径一致）：
  /// 标准 128K / 高品质 320K / 无损 FLAC / Master 母带。
  static const _dlTiersAgg = <(String key, String label, String badge)>[
    ('hi_res', 'Master 母带', 'Master'),
    ('lossless', '无损', 'FLAC'),
    ('highest', '高品质', '320K'),
    ('standard', '标准', '128K'),
  ];

  /// Apple Music 三档（与音质面板一致）：标准 AAC / 高品 AAC256 / 无损 ALAC。
  /// CIT 的 am 通道走 HLS m3u8，三档都能播；体积按码率 × 时长估算。
  static const _dlTiersApple = <(String key, String label, String badge)>[
    ('alac', '无损音质', 'ALAC'),
    ('aac256', '高品音质', 'AAC 256'),
    ('standard', '标准音质', 'AAC 128'),
  ];

  /// QQ 官方下载页档位（与音质面板、截图逐行一致）：
  /// DTS / 臻品母带 / Master 母带 / 无损音质 / 高品质 / 标准音质。
  static const _dlTiersTx = <(String key, String label, String badge)>[
    ('dts', 'DTS:X空间音频', 'DTS:X'),
    ('master', '臻品母带', 'MASTER'),
    ('hi_res', 'Master 母带', 'Master'),
    ('lossless', '无损', 'FLAC'),
    ('highest', '高品质', '320K'),
    ('standard', '标准', '128K'),
  ];

  /// 当前歌曲该显示的档位表：QQ 五档，酷狗/网易云四档，其余汽水五档。
  List<(String key, String label, String badge)> get _tiers {
    final s = widget.track.source;
    if (s == 'apple') return _dlTiersApple;
    if (s == 'tx') return _dlTiersTx;
    return (s == 'kg' || s == 'wy' || s == 'netease')
        ? _dlTiersAgg
        : _dlTiers;
  }

  /// 档位副标题：显示「实际能下到的真实大小」，没拿到数据时回退到档名。
  /// 无损档若上游没有真母带（trueLossless=false），副标题标成「实际 AAC」，
  /// 绝不拿被撑大的标称体积假装 30MB 无损。
  String _dlBadge(String key, String fallback) {
    // Apple 没有服务端 pcsizes，按标称码率 × 时长估算真实体积。
    if (widget.track.source == 'apple') {
      final b = AppleSource.estimateSizeBytes(key, widget.track.duration);
      final mb = b / 1048576.0;
      return mb >= 0.1 ? '${mb.toStringAsFixed(1)} MB' : fallback;
    }
    final b = _dl.sizes[Api.tierSizeKey(_dl.source, key)] ?? 0;
    // 无损档标称体积失真时才标"实际编码"；但服务端没给出 codec 时
    // （例如 CIT 已能直出真 FLAC、probe 只是没探到），别显示成"实际 "空串，
    // 直接用真实/官方大小，否则无损档大小一栏会是空白。
    if (key == 'lossless' &&
        !_dl.trueLossless &&
        _dl.losslessCodec.trim().isNotEmpty &&
        b <= 0) {
      return '实际 ${_dl.losslessCodec.toUpperCase()}';
    }
    final mb = b / 1048576.0;
    if (mb >= 0.1) return '${mb.toStringAsFixed(1)} MB';
    if (key == 'lossless' &&
        !_dl.trueLossless &&
        _dl.losslessCodec.trim().isNotEmpty) {
      return '实际 ${_dl.losslessCodec.toUpperCase()}';
    }
    return fallback;
  }

  /// 自选音质：五档与播放页一致，显示真实可下大小，取流走官方整首链路。
  Widget _qualityPicker() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _tile(Icons.graphic_eq_rounded, const Color(0xFFFFC46B)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('选择下载音质',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(
                        widget.fallback
                            ? '灰歌来自其它音源，取不到高档会自动降到可用档'
                            : '显示实际可下大小，下载多少与这里一致',
                        style: const TextStyle(
                            fontSize: 11, color: Color(0x88FFFFFF))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              for (final (k, label, badge) in _tiers) ...[
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _busy
                        ? null
                        : () => setState(() => _q = k),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
                      decoration: BoxDecoration(
                        color: _q == k
                            ? const Color(0xFFFFC46B).withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: _q == k
                              ? const Color(0xFFFFC46B)
                                  .withValues(alpha: 0.5)
                              : Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: _q == k
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: _q == k
                                      ? const Color(0xFFFFC46B)
                                      : const Color(0xCCFFFFFF))),
                          const SizedBox(height: 2),
                          Text(_dlBadge(k, badge),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 8.5,
                                  height: 1.3,
                                  color: Colors.white
                                      .withValues(alpha: _q == k ? 0.55 : 0.3))),
                        ],
                      ),
                    ),
                  ),
                ),
                if (k != 'standard') const SizedBox(width: 5),
              ],
            ],
          ),
          // 无损真实性提示：上游没有真 FLAC/ALAC 母带时如实说明，避免误导。
          if (!widget.fallback &&
              _dl.sizes.isNotEmpty &&
              !_dl.trueLossless &&
              _dl.losslessCodec.trim().isNotEmpty) ...[
            const SizedBox(height: 9),
            Text(
              '提示：这首歌曲音源未提供真无损母带，「无损」档实际为高码率 '
              '${_dl.losslessCodec.toUpperCase()}，请勿按无损体积预期。',
              style: const TextStyle(
                  fontSize: 10.5, color: Color(0x99FFC46B), height: 1.35),
            ),
          ],
        ],
      ),
    );
  }

  Widget _dirRow() => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _busy ? null : _pickDir,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            children: [
              _tile(Icons.folder_rounded, const Color(0xFFFFC46B)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('下载到',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(
                      _dirText.isEmpty ? '正在读取…' : _dirText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, height: 1.35, color: Color(0x88FFFFFF)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFC46B).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border:
                      Border.all(color: const Color(0xFFFFC46B).withValues(alpha: 0.3)),
                ),
                child: const Text('更改',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFFFC46B))),
              ),
            ],
          ),
        ),
      );

  /// 文件名格式设置行：点开编辑模板，支持占位符，实时预览。
  Widget _nameTplRow() {
    final preview = DlConfig.formatName(
      title: widget.track.name,
      artist: widget.track.artist,
      album: widget.track.album,
      platform: _srcName(widget.track.source).isEmpty
          ? widget.track.source
          : _srcName(widget.track.source),
      quality: _q,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _busy ? null : _pickNameTpl,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Row(
          children: [
            _tile(Icons.drive_file_rename_outline_rounded,
                const Color(0xFF6FC8FF)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('下载文件名格式',
                      style: TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text('预览：$preview',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0x88FFFFFF))),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: Color(0x66FFFFFF)),
          ],
        ),
      ),
    );
  }

  /// 文件名格式编辑面板：占位符标签 + 输入框 + 实时预览。
  Future<void> _pickNameTpl() async {
    final ctrl = TextEditingController(text: DlConfig.nameTemplate);
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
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
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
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
                    const Text('下载文件名格式设置',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    const Text('选择下载歌曲时要保存的文件名格式',
                        style: TextStyle(
                            fontSize: 12, color: Color(0x88FFFFFF))),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: DlConfig.nameTokens.entries.map((e) {
                        return GestureDetector(
                          onTap: () {
                            final sel = ctrl.selection;
                            final insert = e.key;
                            ctrl.text = ctrl.text.replaceRange(
                                sel.start, sel.end, insert);
                            ctrl.selection = TextSelection.collapsed(
                                offset: sel.start + insert.length);
                            setSheet(() {});
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: Cs.seed.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: Cs.seed.withValues(alpha: 0.35)),
                            ),
                            child: RichText(
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: '${e.key} ',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: Cs.seed),
                                  ),
                                  TextSpan(
                                    text: e.value,
                                    style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xCCFFFFFF)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: ctrl,
                      onChanged: (_) => setSheet(() {}),
                      style: const TextStyle(fontSize: 15),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFF0E0E10),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: Color(0x22FFFFFF)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: Color(0x1AFFFFFF)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0E0E10),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '预览：${DlConfig.formatName(
                          title: widget.track.name,
                          artist: widget.track.artist,
                          album: widget.track.album,
                          platform: _srcName(widget.track.source).isEmpty
                              ? widget.track.source
                              : _srcName(widget.track.source),
                          quality: _q,
                          template: ctrl.text,
                        )}',
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Color(0xDDFFFFFF)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xCCFFFFFF),
                              side:
                                  const BorderSide(color: Color(0x22FFFFFF)),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                            child: const Text('取消'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            onPressed: () => Navigator.pop(
                                ctx, ctrl.text.trim().isEmpty ? DlConfig.defaultNameTpl : ctrl.text.trim()),
                            style: FilledButton.styleFrom(
                              backgroundColor: Cs.seed,
                              foregroundColor: const Color(0xFF06251A),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                            child: const Text('保存',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (picked == null) return;
    setState(() => DlConfig.nameTemplate = picked);
    await DlConfig.save();
    if (mounted) setState(() {});
  }

  Widget _formatRow(String key, String title, String sub) {
    final on = DlConfig.format == key;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _busy
          ? null
          : () async {
              setState(() => DlConfig.format = key);
              await DlConfig.save();
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            _tile(
                on ? Icons.high_quality_rounded : Icons.high_quality_outlined,
                Cs.seed),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w600)),
                      if (on) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: Cs.seed.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text('已选',
                              style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: Cs.seed)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(sub,
                      style: const TextStyle(
                          fontSize: 11, height: 1.35, color: Color(0x88FFFFFF))),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? Cs.seed : Colors.transparent,
                border: Border.all(
                  color: on ? Cs.seed : const Color(0x44FFFFFF),
                  width: on ? 0 : 1.4,
                ),
              ),
              child: on
                  ? const Icon(Icons.check_rounded,
                      size: 13, color: Color(0xFF06251A))
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _embedRow() => Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        child: Row(
          children: [
            _tile(Icons.image_rounded, const Color(0xFFB18CFF)),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('内嵌封面 / 歌词 / 翻译',
                      style: TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w600)),
                  SizedBox(height: 3),
                  Text('写进音频标签，换播放器也能看到',
                      style:
                          TextStyle(fontSize: 11, color: Color(0x88FFFFFF))),
                ],
              ),
            ),
            Switch.adaptive(
              value: DlConfig.embed,
              activeTrackColor: Cs.seed.withValues(alpha: 0.85),
              onChanged: _busy
                  ? null
                  : (v) async {
                      setState(() => DlConfig.embed = v);
                      await DlConfig.save();
                      setState(() {});
                    },
            ),
          ],
        ),
      );

  Widget _status() => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0x14FFFFFF),
          borderRadius: BorderRadius.circular(Cs.rCard),
          border: Border.all(color: const Color(0x12FFFFFF)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _done
                      ? Icons.check_circle_rounded
                      : (_busy
                          ? Icons.hourglass_top_rounded
                          : Icons.error_outline_rounded),
                  size: 15,
                  color: _done
                      ? Cs.seed
                      : (_busy ? const Color(0xFFFFC46B) : const Color(0xFFFF8A8A)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_stage,
                      maxLines: 2,
                      style: const TextStyle(
                          fontSize: 12, height: 1.4, color: Color(0xCCFFFFFF))),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: _pct,
                  minHeight: 4,
                  backgroundColor: const Color(0x1FFFFFFF),
                  valueColor: AlwaysStoppedAnimation(Cs.seed),
                ),
              ),
            ],
            // 灰歌下载不再显示「来自 xxx」来源，界面更干净
            if (_done && _path.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_path,
                  maxLines: 2,
                  style: const TextStyle(
                      fontSize: 10.5, height: 1.4, color: Color(0x66FFFFFF))),
            ],
          ],
        ),
      );

  Widget _permHint() => Container(
        padding: const EdgeInsets.fromLTRB(13, 10, 8, 10),
        decoration: BoxDecoration(
          color: const Color(0x1AFFC46B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x33FFC46B)),
        ),
        child: Row(
          children: [
            const Icon(Icons.folder_off_rounded,
                size: 16, color: Color(0xFFFFC46B)),
            const SizedBox(width: 9),
            const Expanded(
              child: Text(
                '还没拿到「所有文件访问」权限：现在只能存到应用专属目录，'
                '车机 / 其它播放器可能扫不到',
                style: TextStyle(
                    fontSize: 11, height: 1.4, color: Color(0xCCFFE0AE)),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () async {
                await StoragePerm.request();
                // 设置页回来后系统不会回调，延迟一下重新读一次
                await Future.delayed(const Duration(seconds: 2));
                final ok = await StoragePerm.has();
                if (!mounted) return;
                setState(() => _perm = ok);
                if (ok) {
                  final d = await DlConfig.ensureDir();
                  if (!mounted) return;
                  setState(() => _dirText = d.path);
                }
              },
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFC46B),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text('去授权',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF3A2600))),
              ),
            ),
          ],
        ),
      );

  Widget _button() {
    final on = !_busy;
    return SizedBox(
      height: 50,
      child: FilledButton(
        onPressed: on ? _start : null,
        style: FilledButton.styleFrom(
          backgroundColor: _done ? const Color(0x1AFFFFFF) : Cs.seed,
          foregroundColor: _done ? Colors.white : const Color(0xFF06251A),
          disabledBackgroundColor: const Color(0x1AFFFFFF),
          disabledForegroundColor: const Color(0x88FFFFFF),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Color(0x88FFFFFF)),
              )
            else
              Icon(_done ? Icons.refresh_rounded : Icons.download_rounded,
                  size: 19),
            const SizedBox(width: 8),
            Text(
              _busy ? '正在处理…' : (_done ? '重新下载' : '开始下载'),
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}
