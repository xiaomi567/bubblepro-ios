import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../plugin/plugin_manager.dart';
import 'qr_import_page.dart';
import 'theme.dart';

/// 首次启动门禁：必须先导入落雪（lx）自定义音源插件，成功后进入首页。
class GateScreen extends StatefulWidget {
  final PluginManager plugins;
  final VoidCallback onEnter;
  const GateScreen({super.key, required this.plugins, required this.onEnter});

  @override
  State<GateScreen> createState() => _GateScreenState();
}

class _GateScreenState extends State<GateScreen> with SingleTickerProviderStateMixin {
  final _urlCtrl = TextEditingController();
  final _textCtrl = TextEditingController();
  bool _busy = false;
  String? _msg;
  bool _msgErr = false;
  int _mode = 0; // 0 链接 1 本地 2 粘贴 3 扫码
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
        ..forward();

  @override
  void dispose() {
    _urlCtrl.dispose();
    _textCtrl.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _toast(String s, {bool err = false}) {
    setState(() {
      _msg = s;
      _msgErr = err;
    });
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task();
    } on PluginException catch (e) {
      _toast(e.message, err: true);
    } catch (e) {
      _toast('导入失败：$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importUrl() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      _toast('请先填写插件链接', err: true);
      return;
    }
    await _run(() async {
      final p = await widget.plugins.importFromUrl(url);
      _toast('已导入：${p.name} ${p.version}');
    });
  }

  Future<void> _importFile() async {
    await _run(() async {
      final res = await FilePicker.pickFiles(type: FileType.any);
      final path = res.isEmpty ? null : res.first.path;
      if (path == null) {
        _toast('未选择文件', err: true);
        return;
      }
      final p = await widget.plugins.importFromFile(File(path));
      _toast('已导入：${p.name} ${p.version}');
    });
  }

  Future<void> _importText() async {
    final txt = _textCtrl.text.trim();
    if (txt.isEmpty) {
      _toast('请先粘贴脚本内容', err: true);
      return;
    }
    await _run(() async {
      final p = await widget.plugins.importFromScript(txt);
      _toast('已导入：${p.name} ${p.version}');
    });
  }

  /// 扫码导入：打开扫码页，扫到链接/脚本后交给插件管理器（与其它入口同一校验）。
  Future<void> _importQr() async {
    final v = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const QrImportPage()),
    );
    if (v == null || v.trim().isEmpty || !mounted) return;
    await _run(() async {
      final t = v.trim();
      final p = t.startsWith('http://') || t.startsWith('https://')
          ? await widget.plugins.importFromUrl(t)
          : await widget.plugins.importFromScript(
              t,
              origin: 'qr',
              location: '扫码导入',
            );
      _toast('已导入：${p.name} ${p.version}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.plugins.plugins;
    final ok = widget.plugins.gatePassed;
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF16241D), Color(0xFF0C0C0E), Color(0xFF08080A)],
            stops: [0, 0.42, 1],
          ),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 28, 22, 28),
            children: [
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [Color(0xFF57F0B0), Color(0xFF12A86E)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Bubble.accent.withValues(alpha: 0.35),
                          blurRadius: 22,
                          spreadRadius: 1,
                        )
                      ],
                    ),
                    child: const Center(
                      child: Text('🫧', style: TextStyle(fontSize: 22)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('气泡水Pro',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.2)),
                      SizedBox(height: 2),
                      Text('导入音源插件后开始听歌',
                          style: TextStyle(fontSize: 12, color: Bubble.textDim)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 26),
              if (list.isNotEmpty && !widget.plugins.gatePassed) ...[
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    color: Bubble.accent.withValues(alpha: 0.10),
                    border: Border.all(
                        color: Bubble.accent.withValues(alpha: 0.30)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.power_off_rounded,
                              size: 17, color: Bubble.accent),
                          const SizedBox(width: 7),
                          const Text('所有音源插件都已关闭',
                              style: TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w700)),
                          const Spacer(),
                          TextButton(
                            onPressed: () async {
                              await widget.plugins.enableAll();
                              if (!mounted) return;
                              setState(() {});
                              widget.onEnter();
                            },
                            child: Text('全部启用',
                                style: TextStyle(
                                    fontSize: 13, color: Bubble.accent)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '插件都在列表里，只是开关被关掉了。'
                        '在「更多 - 音源插件」里把要用的那个打开即可，也可以点右上角一键全部启用。',
                        style: TextStyle(
                            fontSize: 12, color: Bubble.textDim, height: 1.6),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
              ],
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: 0.07),
                      Colors.white.withValues(alpha: 0.02),
                    ],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('第一步 · 导入落雪插件',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    const Text(
                      '支持落雪（lx）自定义音源与 MusicFree 插件；'
                      '可填 https 链接、选择本地 .js 文件，或直接粘贴脚本。',
                      style: TextStyle(fontSize: 12.5, color: Bubble.textDim, height: 1.6),
                    ),
                    const SizedBox(height: 16),
                    _SegTabs(
                      index: _mode,
                      onChanged: (i) => setState(() => _mode = i),
                    ),
                    const SizedBox(height: 14),
                    if (_mode == 0) ...[
                      _field(
                        controller: _urlCtrl,
                        hint: 'https://music.cwo.cc.cd/plugins/qishui.js',
                        keyboard: TextInputType.url,
                      ),
                      const SizedBox(height: 12),
                      _primary('导入并校验', _importUrl),
                    ] else if (_mode == 1) ...[
                      _ghostButton(
                        icon: Icons.folder_open_rounded,
                        label: '选择本地插件文件（.js / .json）',
                        onTap: _importFile,
                      ),
                      const SizedBox(height: 10),
                      const Text('从手机存储中选择落雪自定义源文件',
                          style: TextStyle(fontSize: 11.5, color: Bubble.textDim)),
                    ] else if (_mode == 2) ...[
                      TextField(
                        controller: _textCtrl,
                        maxLines: 6,
                        style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                        decoration: InputDecoration(
                          hintText: "globalThis.lx = { ... }",
                          hintStyle: const TextStyle(color: Color(0x55FFFFFF), fontSize: 12),
                          filled: true,
                          fillColor: Colors.black.withValues(alpha: 0.35),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _primary('导入并校验', _importText),
                    ] else ...[
                      _ghostButton(
                        icon: Icons.qr_code_scanner_rounded,
                        label: '扫描气泡水生成的音源二维码',
                        onTap: _importQr,
                      ),
                      const SizedBox(height: 10),
                      const Text('扫别人用本 App「生成二维码」分享的码，识别后自动校验导入；'
                          '普通音源链接请用「链接导入」',
                          style: TextStyle(fontSize: 11.5, color: Bubble.textDim)),
                    ],
                    if (_msg != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Icon(_msgErr ? Icons.error_outline : Icons.check_circle_outline,
                              size: 16,
                              color: _msgErr ? const Color(0xFFFF8A80) : Bubble.accent),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(_msg!,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: _msgErr
                                        ? const Color(0xFFFF8A80)
                                        : Bubble.accent)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (list.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('已导入插件',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                ...list.map((p) => _PluginTile(
                      plugin: p,
                      onDelete: () async {
                        await widget.plugins.remove(p.id);
                        setState(() {});
                      },
                    )),
              ],
              const SizedBox(height: 22),
              Opacity(
                opacity: ok ? 1 : 0.45,
                child: SizedBox(
                  height: 54,
                  child: ElevatedButton(
                    onPressed: ok ? widget.onEnter : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Bubble.accent,
                      foregroundColor: const Color(0xFF06251A),
                      disabledBackgroundColor: Colors.white.withValues(alpha: 0.12),
                      disabledForegroundColor: Colors.white54,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: Text(
                      ok
                          ? '进入气泡水Pro'
                          : (list.isNotEmpty ? '至少启用一个插件后进入' : '导入成功后即可进入'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  ok
                      ? '已就绪 · 插件在本地保存，卸载前一直有效'
                      : (list.isNotEmpty
                          ? '所有插件都已关闭 · 启用一个即可进入'
                          : '未导入插件无法进入 App'),
                  style: const TextStyle(fontSize: 11.5, color: Color(0x66FFFFFF)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboard,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboard,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0x55FFFFFF), fontSize: 12.5),
        prefixIcon: const Icon(Icons.link_rounded, size: 18, color: Bubble.textDim),
        filled: true,
        fillColor: Colors.black.withValues(alpha: 0.35),
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _primary(String label, VoidCallback onTap) {
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _busy ? null : onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white.withValues(alpha: 0.14),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _ghostButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: _busy ? null : onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 52,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          color: Colors.white.withValues(alpha: 0.05),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(fontSize: 13.5)),
          ],
        ),
      ),
    );
  }
}

class _SegTabs extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;
  const _SegTabs({required this.index, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    const labels = ['链接导入', '本地文件', '粘贴脚本', '扫码'];
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: List.generate(labels.length, (i) {
          final sel = i == index;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: sel ? Colors.white.withValues(alpha: 0.14) : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Center(
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                      color: sel ? Colors.white : Bubble.textDim,
                    ),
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

class _PluginTile extends StatelessWidget {
  final MusicPlugin plugin;
  final VoidCallback onDelete;
  const _PluginTile({required this.plugin, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Bubble.accent.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              plugin.type == 'lx' ? Icons.extension_rounded : Icons.widgets_rounded,
              size: 18,
              color: Bubble.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(plugin.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(
                  '${plugin.type == 'lx' ? '落雪源' : 'MusicFree'} · ${plugin.version}'
                  '${plugin.sources.isEmpty ? '' : ' · ${plugin.sources.take(4).join('/')}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Color(0x8AFFFFFF)),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0x66FFFFFF)),
          ),
        ],
      ),
    );
  }
}
