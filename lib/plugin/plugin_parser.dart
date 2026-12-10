/// 音源插件结构解析（纯 Dart，无 Flutter 依赖，便于校验与单测）。
library;

class PluginProbe {
  final String type;
  final String name;
  final String version;
  final String author;
  final List<String> sources;

  PluginProbe({
    required this.type,
    required this.name,
    required this.version,
    required this.author,
    required this.sources,
  });
}

/// 解析脚本，识别落雪（lx）/ MusicFree 插件；无法识别返回 null。
/// [hint] 是导入来源（URL / 文件名），脚本被强混淆时用它补足平台线索。
PluginProbe? parsePlugin(String raw, {String hint = ''}) {
  final s = raw.trim();
  if (s.length < 40) return null;

  final isLx = s.contains('globalThis.lx') ||
      s.contains('lx.EVENT_NAMES') ||
      RegExp(r'\blx\s*\.\s*(send|on|request|utils)\b').hasMatch(s) ||
      s.contains('EVENT_NAMES.inited');
  // MusicFree 是 CommonJS：module.exports 或混淆后的 module['exports']；
  // jsjiami 会把 `module.exports` 拆成 `module[_0x..]`，但 module[ / exports /
  // require( 与导出方法名仍在。放宽识别，别把强混淆插件误判成落雪或拒收。
  final hasMfModule =
      s.contains('module.exports') ||
      RegExp(r'module\s*\[').hasMatch(s) ||
      (s.contains('exports') && s.contains('require('));
  final isMf = hasMfModule &&
      (s.contains('getMediaSource') ||
          s.contains('platform') ||
          s.contains('getTopLists') ||
          s.contains('getLyric') ||
          s.contains('search'));

  // 部分落雪源做了加密/混淆（IIFE，无 globalThis.lx 字面量），
  // 只能靠文件头的 @name + @version 标记识别。
  final hasHeader = RegExp(r'@name\s+\S+').hasMatch(s) &&
      RegExp(r'@version\s+\S+').hasMatch(s);
  final isLxEnc = !isLx && !isMf && hasHeader && !s.contains('module.exports');

  if (!isLx && !isMf && !isLxEnc) return null;

  final type = (isLx || isLxEnc) ? 'lx' : 'musicfree';

  String pick(List<RegExp> regs, String fallback) {
    for (final r in regs) {
      final m = r.firstMatch(s);
      if (m != null) {
        final v = (m.groupCount >= 1 ? m.group(1) : null)?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return fallback;
  }

  final name = pick([
    RegExp(r'''@name\s+([^\s\r\n*]{1,40})'''),
    RegExp(r'''\*\s*([^\r\n*]{2,40}?插件[^\r\n*]{0,8})'''),
    RegExp(r'''name\s*:\s*["']([^"']{1,40})["']'''),
  ], type == 'lx' ? '落雪自定义源' : 'MusicFree 插件');

  final version = pick([
    RegExp(r'''@version\s+([0-9][^\s\r\n*]*)'''),
    RegExp(r'''version\s*:\s*["']([0-9][^"']{0,19})["']'''),
  ], '未知版本');

  final author = pick([
    RegExp(r'''@author\s+([^\r\n*]{1,30})'''),
    RegExp(r'''author\s*:\s*["']([^"']{1,30})["']'''),
  ], '未知作者');

  // 平台列表：落雪 sources: { kw:{...}, kg:{...} } / MusicFree platform 字段
  final sources = <String>{};
  final block =
      RegExp(r'sources\s*[:=]\s*\{([\s\S]{0,4000}?)\n\s*\}').firstMatch(s);
  if (block != null) {
    for (final m in RegExp(r'''([a-zA-Z_]{2,12})\s*:\s*\{''')
        .allMatches(block.group(1)!)) {
      sources.add(m.group(1)!);
    }
  }
  if (sources.isEmpty) {
    // 还有一类源（典型是 CIT）压根不写 sources，而是把「平台 → 音质档位」
    // 列成 JSON 常量：MUSIC_QUALITY = JSON.parse('{"kg":["128k",…],"kw":[…]}')，
    // 再用 Object.keys 动态生成 sources。这里按「键: 数组」的形态把它认出来。
    for (final m in RegExp(
            r'''["'](kw|kg|tx|wy|qs|mg|bili|bd|am|jo|qishui)["']\s*:\s*\[''')
        .allMatches(s)) {
      sources.add(m.group(1)!);
    }
  }
  if (sources.isEmpty) {
    // 有些脚本把 sources 写在一行里（{kw:{...},kg:{...}}），上面按换行收尾的正则
    // 会失配；这里在 sources 附近开个窗口按「键:」再扫一遍，平台图标才不至于全丢。
    final at = s.indexOf('sources');
    final win = at >= 0
        ? s.substring(at, (at + 1600).clamp(0, s.length))
        : s;
    for (final m in RegExp(
            r'''["']?(kw|kg|tx|wy|mg|qishui|bilibili|local)["']?\s*:''')
        .allMatches(win)) {
      sources.add(m.group(1)!);
    }
  }
  if (sources.isEmpty) {
    for (final p in const [
      'kw',
      'kg',
      'tx',
      'wy',
      'mg',
      'local',
      'bilibili',
      'qishui',
      'am',
    ]) {
      if (RegExp("['\"]$p['\"]").hasMatch(s)) sources.add(p);
    }
  }

  // 强混淆的单平台 MusicFree 插件（如汽水 qishui.js）把 platform 值也编码了，
  // 上面正则抓不到。用导入来源 URL / 文件名补平台线索。
  final probeHint = hint.toLowerCase();
  if (type == 'musicfree' && (probeHint.contains('qishui') ||
      probeHint.contains('soda') || probeHint.contains('汽水'))) {
    sources.add('qs');
  }
  // MusicFree 单平台插件若仍一个 source 都没提取到，给一套常见候选：
  // 搜索时插件没结果会自动回退服务端，多给候选不会误伤；但能让这类插件
  // 至少有机会参与各音源搜索（过去它们因 sources 为空被完全跳过）。
  if (type == 'musicfree' && sources.isEmpty) {
    sources.addAll(const ['qs', 'wy', 'tx', 'kg', 'kw', 'mg']);
  }

  // ikun 音源（c.wwwweb.top）等 Apple 增强插件：脚本里 am 藏在动态拼接的
  // MUSIC_QUALITY/函数里，正则常抓不到，但宿主确实支持 Apple Music 取流。
  // 按名称 / 域名特征识别后强制补一条 am，插件卡才会显示苹果官方图标。
  final probeName = name.toLowerCase();
  final isIkun = probeName.contains('ikun') ||
      s.contains('wwwweb.top') ||
      s.contains('IKM-');
  if (isIkun) sources.add('am');

  return PluginProbe(
    type: type,
    name: name,
    version: version,
    author: author,
    sources: sources.toList(),
  );
}
