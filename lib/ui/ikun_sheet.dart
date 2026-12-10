import 'package:flutter/material.dart';

import '../core/ikun_key.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import '../plugin/gd_apple_source.dart';
import '../plugin/plugin_manager.dart';
import 'cyshine.dart';
import 'sheets.dart';

/// iKun 整合面板：卡密导入 + iKun 接口搜索 + 歌词 + CIT 取流源。
/// 由播放页「更多」菜单进入，调用方需先过密码解锁门（yyqllxh）。
Future<void> showIkunSheet(
  BuildContext context,
  MusicPlayer player,
  QsAccount account, {
  PluginManager? plugins,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _IkunSheet(player: player, account: account, plugins: plugins),
  );
}

class _IkunSheet extends StatefulWidget {
  const _IkunSheet({
    required this.player,
    required this.account,
    this.plugins,
  });

  final MusicPlayer player;
  final QsAccount account;
  final PluginManager? plugins;

  @override
  State<_IkunSheet> createState() => _IkunSheetState();
}

class _IkunSheetState extends State<_IkunSheet> {
  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _card({
    required IconData icon,
    required String title,
    required String sub,
    required Color tint,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: Cs.sLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tint.withValues(alpha: 0.22)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: tint, size: 21),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: Cs.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(sub,
                        style: TextStyle(
                            color: Cs.onSurface.withValues(alpha: 0.55),
                            fontSize: 12)),
                  ],
                ),
              ),
              ?trailing,
              const Icon(Icons.chevron_right_rounded,
                  color: Colors.white30, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  void _openSearch(BuildContext context) {
    final nav = Navigator.of(context);
    nav.pop();
    // 关闭本面板后，传入的 context 即将失效。showSearchSheet 的参数里要读
    // MediaQuery.of(context)（全屏 constraints / viewInsets），若继续用失效的
    // context，release 包里搜索页 build 会静默失败，表现为整页灰色空白。
    // 改用始终有效的 Navigator.context，从根上规避。
    showSearchSheet(
      nav.context,
      widget.player,
      widget.account,
      plugins: widget.plugins,
      initialSource: 'apple', // 默认 Apple 胶囊 → 走 ikun /music/search
    );
  }

  void _openLyrics(BuildContext context) {
    final t = widget.player.current;
    final nav = Navigator.of(context);
    nav.pop();
    if (t == null) {
      ScaffoldMessenger.of(nav.context).showSnackBar(
        const SnackBar(content: Text('请先播放一首歌，再打开歌词')),
      );
      return;
    }
    showLyricsSheet(nav.context, widget.player, t);
  }

  /// 真正输入 iKun 卡密的对话框：粘贴 IKM- 卡密 → 校验 → 保存。
  void _openCardDialog(BuildContext context) {
    final ctrl = TextEditingController();
    bool busy = false;
    String err = '';
    showDialog<void>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF1B1E24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.vpn_key_rounded, color: Color(0xFF7BE8C0), size: 21),
              SizedBox(width: 9),
              Text('导入星文卡密',
                  style: TextStyle(color: Colors.white, fontSize: 18)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '粘贴 IKM- 开头的卡密，验证通过后即刻生效：搜索 / 歌词走扩展音源接口，'
                '取流仍走 CIT。卡密独立于音源插件，两者互不干扰。',
                style: TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'IKM-P00000000-xxxxxxxx-xx',
                  hintStyle: const TextStyle(
                      color: Color(0x66FFFFFF), fontSize: 12.5),
                  filled: true,
                  fillColor: Colors.black.withValues(alpha: 0.3),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              if (err.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(err,
                    style: const TextStyle(
                        color: Color(0xFFFF9AA2), fontSize: 12)),
              ],
              const SizedBox(height: 10),
              Text(
                '当前：${IkunKeyStore.isCustom ? IkunKeyStore.mask : "内置 key"}',
                style: const TextStyle(color: Colors.white54, fontSize: 11.5),
              ),
              const SizedBox(height: 4),
              const Text('卡密仅存本机，不会上传、也不会打进安装包。',
                  style: TextStyle(color: Colors.white38, fontSize: 11)),
            ],
          ),
          actions: [
            if (IkunKeyStore.isCustom)
              TextButton(
                onPressed: () async {
                  await IkunKeyStore.instance.clear();
                  if (dctx.mounted) Navigator.pop(dctx);
                  setState(() {});
                  _toast('已恢复内置 key');
                },
                child: const Text('恢复默认'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final key = ctrl.text.trim();
                      if (!key.startsWith('IKM-')) {
                        setS(() => err = '卡密需以 IKM- 开头');
                        return;
                      }
                      setS(() {
                        busy = true;
                        err = '';
                      });
                      final ok = await IkunKeyStore.validate(key);
                      if (!ok) {
                        setS(() {
                          busy = false;
                          err = '卡密无效或网络异常，请检查后重试';
                        });
                        return;
                      }
                      await IkunKeyStore.instance.save(key);
                      if (dctx.mounted) Navigator.pop(dctx);
                      setState(() {});
                      _toast('星文卡密已生效');
                    },
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('验证并导入'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = GdAppleSource.instance.unlocked;
    return Container(
      decoration: const BoxDecoration(
        color: Cs.sLowest,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 18,
        right: 18,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + 28,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: Cs.seed, size: 22),
              const SizedBox(width: 10),
              const Text('星文音源',
                  style: TextStyle(
                      color: Cs.onSurface,
                      fontSize: 19,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Cs.seed.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(unlocked ? '已解锁' : '未解锁',
                    style: TextStyle(
                        color: unlocked ? Cs.seed : Colors.white54,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('卡导入 · 扩展音源搜索 · 逐字歌词',
              style: TextStyle(
                  color: Cs.onSurface.withValues(alpha: 0.5), fontSize: 12.5)),
          const SizedBox(height: 18),
          _card(
            icon: Icons.vpn_key_rounded,
            title: '导入星文卡密',
            sub: IkunKeyStore.isCustom
                ? '已用自定义卡密 ${IkunKeyStore.mask} · 点击更换'
                : '粘贴 IKM- 卡密 · 搜索/歌词走扩展音源接口',
            tint: const Color(0xFF7BE8C0),
            onTap: () => _openCardDialog(context),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: IkunKeyStore.isCustom
                    ? const Color(0xFF7BE8C0).withValues(alpha: 0.18)
                    : Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(IkunKeyStore.isCustom ? '已导入' : '内置',
                  style: TextStyle(
                      color: IkunKeyStore.isCustom
                          ? const Color(0xFF7BE8C0)
                          : Colors.white54,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 10),
          _card(
            icon: Icons.search_rounded,
            title: '扩展音源搜索',
            sub: 'Apple 曲库聚合 · /music/search',
            tint: const Color(0xFFFF9AA2),
            onTap: () => _openSearch(context),
          ),
          const SizedBox(height: 10),
          _card(
            icon: Icons.lyrics_rounded,
            title: '歌词',
            sub: '逐字歌词 · /music/lyric',
            tint: const Color(0xFFB79CFF),
            onTap: () => _openLyrics(context),
          ),
          const SizedBox(height: 14),
          // AppleMusic 链路说明：取流走 CIT srv=1 服务端解密，搜索/歌词走 ikun。
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: const Color(0xFF1B1E24),
              borderRadius: BorderRadius.circular(16),
              border:
                  Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.apple_rounded,
                        size: 18, color: Color(0xFFFF9AA2)),
                    const SizedBox(width: 8),
                    const Text('Apple Music · CIT 源',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 9),
                _chainLine('取流', 'CIT srv=1 服务端解密 · 原声完整版'),
                _chainLine('搜索', '/music/search · Apple 曲库'),
                _chainLine('歌词', '/music/lyric · 逐字歌词'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chainLine(String label, String desc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: Cs.seed.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(label,
                style: TextStyle(
                    color: Cs.seedSoft,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(desc,
                style: TextStyle(
                    color: Cs.onSurface.withValues(alpha: 0.62),
                    fontSize: 11.5)),
          ),
        ],
      ),
    );
  }
}
