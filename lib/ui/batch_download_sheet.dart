import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/downloader.dart';
import '../core/models.dart';
import '../core/storage_perm.dart';
import '../player/music_player.dart';
import 'theme.dart';

/// 批量下载面板：搜索结果长按 / 歌单长按进入，多选后一次性下载。
///
/// [tracks] 是可选曲目；[initialIndex] 是从哪一首长按进来的（默认预选它）。
/// 下载质量沿用播放器当前档位；灰歌自动走兜底取流。
Future<void> showBatchDownloadSheet(
  BuildContext context,
  MusicPlayer player,
  List<Track> tracks, {
  int initialIndex = -1,
}) async {
  if (tracks.isEmpty) return;
  final selected = <int>{};
  if (initialIndex >= 0 && initialIndex < tracks.length) {
    selected.add(initialIndex);
  } else {
    for (var i = 0; i < tracks.length; i++) {
      selected.add(i);
    }
  }

  // 自定义下载音质：默认沿用播放器当前档位，用户可在面板里改。
  String chosenQuality = player.quality;
  // 通用档位表（覆盖汽水五档 + QQ/酷狗/网易云档位），供批量下载自选。
  const qualityOptions = <(String key, String label)>[
    ('atmos', '超清全景声'),
    ('hi_res', '录音室/母带'),
    ('lossless', '无损 FLAC'),
    ('highest', '高品质/超高'),
    ('higher', '较高 192K'),
    ('standard', '标准'),
  ];

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => StatefulBuilder(
      builder: (context, setLocal) {
        var busy = false;
        var doneCount = 0;
        var failCount = 0;
        String stage = '';

        Future<void> pickQuality() async {
          if (busy) return;
          final picked = await showModalBottomSheet<String>(
            context: context,
            backgroundColor: const Color(0xFF141821),
            builder: (_) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('选择下载音质',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700)),
                  ),
                  ...qualityOptions.map((o) => ListTile(
                        leading: Icon(
                          o.$1 == chosenQuality
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          color: Bubble.accent,
                          size: 20,
                        ),
                        title: Text(o.$2,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14)),
                        onTap: () => Navigator.of(context).pop(o.$1),
                      )),
                ],
              ),
            ),
          );
          if (picked != null) setLocal(() => chosenQuality = picked);
        }

        Future<void> runDownload() async {
          if (busy || selected.isEmpty) return;
          // 没拿到公共存储权限时下载器会自动回退到应用专属目录，不阻断。
          if (!await StoragePerm.has()) {
            await StoragePerm.request();
          }
          setLocal(() {
            busy = true;
            doneCount = 0;
            failCount = 0;
            stage = '准备中…';
          });
          final indices = selected.toList()..sort();
          String? lastError;
          for (final i in indices) {
            final t = tracks[i];
            setLocal(() => stage = '正在下载 ${t.name}');
            try {
              // 关键修复：不再强制 fallback=true。汽水/咪咕/QQ 等源本身有
              // 完整取流链路（含 CIT 真无损），强制兜底会跳过它、改去其它
              // 音源按歌名瞎找（实测 27 秒且只拿到网易云 320k），表现就是
              // 「点了下载半天没反应 / 下下来的不是无损」。
              // fallback=false 时 Downloader 内部在取不到流时仍会自动兜底。
              await Downloader.download(t, chosenQuality, fallback: false);
              setLocal(() => doneCount++);
            } catch (e) {
              lastError = e.toString();
              setLocal(() => failCount++);
            }
          }
          // 全部失败时把真实原因显示出来，别静默失败让用户以为没反应。
          if (doneCount == 0 && failCount > 0 && lastError != null) {
            stage = '下载失败：$lastError';
          }
          if (context.mounted) {
            HapticFeedback.mediumImpact();
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(
                content: Text('批量下载完成：成功 $doneCount 首'
                    '${failCount > 0 ? '，失败 $failCount 首' : ''}'),
                duration: const Duration(seconds: 3),
              ));
            Navigator.of(context).pop();
          }
        }

        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.82,
          ),
          decoration: const BoxDecoration(
            color: Color(0xFF141821),
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 14, 10),
                  child: Row(
                    children: [
                      Icon(Icons.download_for_offline_rounded,
                          color: Bubble.accent, size: 20),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text('批量下载',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w800)),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () {
                                setLocal(() {
                                  if (selected.length == tracks.length) {
                                    selected.clear();
                                  } else {
                                    for (var i = 0; i < tracks.length; i++) {
                                      selected.add(i);
                                    }
                                  }
                                });
                              },
                        child: Text(selected.length == tracks.length
                            ? '全不选'
                            : '全选'),
                      ),
                    ],
                  ),
                ),
                if (busy)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$stage · 成功 $doneCount / 失败 $failCount',
                            style: const TextStyle(
                                color: Bubble.textDim, fontSize: 12),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                Flexible(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                    itemCount: tracks.length,
                    itemBuilder: (_, i) {
                      final t = tracks[i];
                      final on = selected.contains(i);
                      return InkWell(
                        onTap: busy
                            ? null
                            : () => setLocal(() {
                                if (on) {
                                  selected.remove(i);
                                } else {
                                  selected.add(i);
                                }
                              }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: Row(
                            children: [
                              Icon(
                                on
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: on ? Bubble.accent : Colors.white38,
                                size: 22,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(t.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: Colors.white, fontSize: 13.5)),
                                    const SizedBox(height: 2),
                                    Text(t.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: Bubble.textDim, fontSize: 11)),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                  child: SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton.icon(
                      onPressed: busy || selected.isEmpty ? null : runDownload,
                      style: FilledButton.styleFrom(
                        backgroundColor: Bubble.accent,
                        foregroundColor: const Color(0xFF06251A),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text('下载选中 ${selected.length} 首'
                          '（${qualityOptions.where((o) => o.$1 == chosenQuality).map((o) => o.$2).firstOrNull ?? chosenQuality}）'),
                    ),
                  ),
                ),
                // 自定义音质：长按批量选择时也能改下载档位。
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                  child: InkWell(
                    onTap: busy ? null : pickQuality,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.high_quality_rounded,
                              color: Bubble.accent, size: 18),
                          const SizedBox(width: 10),
                          const Text('下载音质',
                              style: TextStyle(
                                  color: Colors.white, fontSize: 13.5)),
                          const Spacer(),
                          Text(
                            qualityOptions
                                    .where((o) => o.$1 == chosenQuality)
                                    .map((o) => o.$2)
                                    .firstOrNull ??
                                chosenQuality,
                            style: TextStyle(
                                color: Bubble.accent, fontSize: 13),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right,
                              color: Colors.white38, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
