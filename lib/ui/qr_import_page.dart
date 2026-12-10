import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/api.dart';
import 'theme.dart';

/// 气泡水音乐 · 扫码导入音源。
///
/// 与栖音同款交互，但走气泡水专属端点 `/api/bqr/*`：
///   · 生成的二维码载荷是 `bubble://qr/<id>`，只有气泡水 App（带
///     `X-Bubble-App` 头）能换回真身，别的软件扫到只是一段打不开的字符；
///   · 真正的脚本 / 链接留在服务端，避免把几百 KB 脚本塞进二维码导致乱码。
class QrImportPage extends StatefulWidget {
  const QrImportPage({super.key, this.initialText});

  final String? initialText;

  @override
  State<QrImportPage> createState() => _QrImportPageState();
}

class _QrImportPageState extends State<QrImportPage> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialText ?? '');
  String _qrText = '';
  bool _uploading = false;
  String? _fromFile;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _ScanPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    final v = await _resolvePayload(code.trim());
    if (v == null || v.isEmpty || !mounted) return;
    Navigator.of(context).pop(v);
  }

  Future<void> _scanFromGallery() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
          builder: (_) => const _ScanPage(autoPick: true)),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    final v = await _resolvePayload(code.trim());
    if (v == null || v.isEmpty || !mounted) return;
    Navigator.of(context).pop(v);
  }

  /// 二维码载荷解析：`bubble://qr/<id>` → 带 X-Bubble-App 头换回真身。
  Future<String?> _resolvePayload(String code) async {
    // 直接是 http 链接（用户自己贴的、或旧格式）：交给导入流程直接拉。
    if (code.startsWith('http://') || code.startsWith('https://')) {
      // 若指向本站 /api/bqr/view，则仍需换真身（那是脚本的壳）。
      if (code.contains('/api/bqr/view')) {
        final id = _idFromUrl(code);
        if (id.isNotEmpty) return _resolveId(id);
        return null;
      }
      return code;
    }
    const prefix = 'bubble://qr/';
    if (!code.startsWith(prefix)) return code;
    final id = code.substring(prefix.length).trim();
    if (id.isEmpty) {
      _toast('这个二维码不是气泡水音乐的音源码');
      return null;
    }
    return _resolveId(id);
  }

  static String _idFromUrl(String url) {
    try {
      final u = Uri.parse(url);
      return (u.queryParameters['id'] ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  Future<String?> _resolveId(String id) async {
    try {
      final r = await http.get(
        Uri.parse('${Api.base}/api/bqr/resolve?id=$id&sharecode=${Api.sharecode}'),
        headers: {'X-Bubble-App': '1'},
      ).timeout(const Duration(seconds: 20));
      final d = (jsonDecode(utf8.decode(r.bodyBytes)) as Map?) ?? const {};
      final v = (d['value'] as String?) ?? '';
      if (d['ok'] == true && v.isNotEmpty) {
        // 「生成的二维码」里脚本类（kind=code）解析出的是 /api/bqr/view 壳链接。
        // 必须再带 X-Bubble-App 头取一次才是脚本原文；若直接把这个壳链接丢给
        // importFromUrl，它会带 BubbleWater UA 请求、被卡密门禁拦成 426，
        // 表现就是「扫生成的二维码没反应」（而普通音源链接不受影响）。
        if (v.contains('/api/bqr/view')) {
          final rv = await http.get(
            Uri.parse(v),
            headers: {'X-Bubble-App': '1'},
          ).timeout(const Duration(seconds: 20));
          if (rv.statusCode == 200) {
            final script = utf8.decode(rv.bodyBytes, allowMalformed: true);
            if (script.trim().isNotEmpty) return script;
          }
          _toast('读取二维码里的音源脚本失败，请让分享的人重新生成');
          return null;
        }
        return v;
      }
      _toast((d['err'] as String?) ?? '二维码已失效，请让分享的人重新生成');
    } catch (e) {
      _toast('二维码解析失败：$e');
    }
    return null;
  }

  /// 选本地 .js 脚本 → 上传换短链 → 生成二维码。
  Future<void> _qrFromJsFile() async {
    if (_uploading) return;
    final picked = await FilePicker.pickFiles(type: FileType.any);
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || path.isEmpty) return;
    if (!path.toLowerCase().endsWith('.js') &&
        !path.toLowerCase().endsWith('.txt')) {
      _toast('请选择 .js 音源脚本文件');
      return;
    }
    String code;
    try {
      final f = File(path);
      if (await f.length() > 6 * 1024 * 1024) {
        _toast('脚本太大（上限 6MB）');
        return;
      }
      code = utf8.decode(await f.readAsBytes(), allowMalformed: true);
    } catch (e) {
      _toast('读取文件失败：$e');
      return;
    }
    if (code.trim().length < 16) {
      _toast('这个文件看起来不是音源脚本');
      return;
    }
    setState(() => _uploading = true);
    try {
      // 公网网关 WAF 会把脚本里的 btoa( / decodeURIComponent( 等编码函数
      // 当成注入攻击特征拦截，返回 403 HTML 页 → 客户端 jsonDecode 失败 →
      // 误报「上传失败」。先把脚本文本 base64 编码再传：编码后的 body 不含
      // 这些特征，能正常过闸；服务端按 enc=base64 解码回原文保存。
      final encoded = base64Encode(utf8.encode(code));
      final r = await http
          .post(
            Uri.parse('${Api.base}/api/bqr/upload?sharecode=${Api.sharecode}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'name': path.split('/').last,
              'code': encoded,
              'enc': 'base64',
            }),
          )
          .timeout(const Duration(seconds: 30));
      _handleUploadResp(r, path.split('/').last, fromFile: true);
    } catch (e) {
      _toast('上传失败：$e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _makeQr() async {
    if (_uploading) return;
    final t = _normalize(_ctrl.text);
    if (t.isEmpty) {
      _toast('先粘贴音源链接');
      return;
    }
    final isLink = t.startsWith('http://') || t.startsWith('https://');
    if (!isLink && t.length < 16) {
      _toast('内容太短，不像音源脚本');
      return;
    }
    setState(() => _uploading = true);
    try {
      final r = await http
          .post(
            Uri.parse('${Api.base}/api/bqr/upload?sharecode=${Api.sharecode}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(isLink
                ? {'name': 'link', 'url': t}
                : {'name': 'plugin.js', 'code': t}),
          )
          .timeout(const Duration(seconds: 30));
      _handleUploadResp(r, null, fromFile: false);
    } catch (e) {
      _toast('生成失败：$e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _handleUploadResp(http.Response r, String? fileName,
      {required bool fromFile}) {
    Map d = const {};
    try {
      d = (jsonDecode(utf8.decode(r.bodyBytes)) as Map?) ?? const {};
    } catch (_) {}
    final payload = ((d['payload'] as String?) ?? (d['url'] as String?) ?? '').trim();
    if (d['ok'] != true || payload.isEmpty) {
      _toast((d['err'] as String?) ?? '上传失败，请稍后重试');
      return;
    }
    if (!mounted) return;
    setState(() {
      _fromFile = fromFile ? fileName : null;
      _qrText = payload;
    });
  }

  static String _normalize(String raw) {
    var t = raw
        .replaceAll('\r', '')
        .replaceAll('\n', '')
        .replaceAll('\t', '')
        .replaceAll('\u3000', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('％', '%')
        .trim();
    final m = RegExp(r'https?://\S+').firstMatch(t);
    if (m != null) t = m.group(0)!;
    if (t.isNotEmpty &&
        !t.startsWith('http://') &&
        !t.startsWith('https://') &&
        RegExp(r'^[\w-]+(\.[\w-]+)+').hasMatch(t)) {
      t = 'https://$t';
    }
    return t;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C0C0E),
      appBar: AppBar(
        title: const Text('扫码导入'),
        backgroundColor: const Color(0xFF0C0C0E),
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _card(
            icon: Icons.qr_code_scanner_rounded,
            title: '扫描二维码导入',
            desc: '用相机扫另一台设备上的音源二维码，识别后直接导入；'
                '截图里存着的二维码也可以直接从相册选出来识别',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: _scan,
                  icon: const Icon(Icons.camera_alt_rounded, size: 18),
                  label: const Text('打开相机扫码'),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: _scanFromGallery,
                  icon: const Icon(Icons.photo_library_rounded, size: 18),
                  label: const Text('从相册选图识别'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _card(
            icon: Icons.qr_code_rounded,
            title: '把音源链接 / 脚本变成二维码',
            desc: '粘贴音源链接，或直接选一个 .js 音源脚本 —— 生成仅气泡水可识别的'
                '短链二维码，另一台设备扫码即可导入（脚本不会塞进二维码里，不会乱码）',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ctrl,
                  minLines: 1,
                  maxLines: 3,
                  keyboardType: TextInputType.url,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'https://example.com/lx/script?key=...',
                    hintStyle: const TextStyle(
                        color: Color(0x66FFFFFF), fontSize: 12.5),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.black.withValues(alpha: 0.3),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton(
                          onPressed: _uploading ? null : _makeQr,
                          style: FilledButton.styleFrom(
                            backgroundColor: Bubble.accent,
                            foregroundColor: const Color(0xFF06251A),
                          ),
                          child: const Text('生成二维码'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton.tonal(
                          onPressed: _uploading ? null : _qrFromJsFile,
                          child: _uploading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Text('选 JS 文件'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton.filledTonal(
                      tooltip: '粘贴',
                      onPressed: () async {
                        final data =
                            await Clipboard.getData(Clipboard.kTextPlain);
                        final t = data?.text?.trim() ?? '';
                        if (t.isEmpty) return;
                        _ctrl.text = t;
                        setState(() {
                          _qrText = '';
                          _fromFile = null;
                        });
                      },
                      icon: const Icon(Icons.content_paste_rounded, size: 18),
                    ),
                  ],
                ),
                if (_fromFile != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          size: 15, color: Bubble.accent),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text('已上传：$_fromFile',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11.5, color: Bubble.textDim)),
                      ),
                    ],
                  ),
                ],
                if (_qrText.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: QrImageView(
                        data: _qrText,
                        size: 260,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                        gapless: true,
                        backgroundColor: Colors.white,
                        eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: Color(0xFF14161C),
                        ),
                        dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: Color(0xFF14161C),
                        ),
                        errorStateBuilder: (context, error) => const SizedBox(
                          width: 260,
                          height: 260,
                          child: Center(
                            child: Text('内容太长或格式不对，生成二维码失败。\n'
                                '请改用链接，或换一个体积更小的脚本。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: Color(0xFF7A7A85),
                                    fontSize: 12,
                                    height: 1.6)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Center(
                    child: Text('让另一台设备打开「扫描二维码导入」扫这张图',
                        style:
                            TextStyle(color: Bubble.textDim, fontSize: 12)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card({
    required IconData icon,
    required String title,
    required String desc,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Bubble.card,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: Bubble.accent),
              const SizedBox(width: 8),
              Text(title,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 6),
          Text(desc,
              style: const TextStyle(
                  color: Bubble.textDim, fontSize: 12, height: 1.5)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// 相机扫码页：识别到第一个二维码就返回。
class _ScanPage extends StatefulWidget {
  const _ScanPage({this.autoPick = false});
  final bool autoPick;

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoPick) {
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        if (mounted) _pickFromGallery();
      });
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      final path = picked.isEmpty ? null : picked.first.path;
      if (path == null || path.isEmpty) return;
      final capture = await _controller.analyzeImage(
        path,
        formats: const [BarcodeFormat.qrCode],
      );
      var code = '';
      for (final b in capture?.barcodes ?? const <Barcode>[]) {
        final v = _QrImportPageState._normalize(b.rawValue ?? '');
        if (v.isNotEmpty) {
          code = v;
          break;
        }
      }
      if (code.isEmpty) {
        _toast('这张图里没识别到二维码，换一张清楚的试试');
        return;
      }
      _done = true;
      if (mounted) Navigator.of(context).pop(code);
    } catch (e) {
      _toast('识别失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final code = _QrImportPageState._normalize(b.rawValue ?? '');
      if (code.isEmpty) continue;
      _done = true;
      Navigator.of(context).pop(code);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('扫描二维码'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: '从相册选图',
            onPressed: _busy ? null : _pickFromGallery,
            icon: const Icon(Icons.photo_library_rounded, size: 20),
          ),
          IconButton(
            onPressed: () => _controller.toggleTorch(),
            icon: const Icon(Icons.flashlight_on_rounded, size: 20),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '相机不可用：${error.errorCode.name}\n'
                  '请到系统设置里允许本应用使用相机',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.6),
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 40),
              child: _busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('把二维码放进取景框 · 也可点右上角相册选图',
                      style: TextStyle(color: Colors.white70, fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }
}
