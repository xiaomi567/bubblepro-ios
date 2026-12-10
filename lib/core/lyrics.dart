/// LRC / KRC 歌词解析
///
/// 逐字歌词现在有四种来源，格式各不相同，解析器统一成 LyricLine：
///   · 汽水　`[起始ms,时长ms]<字偏移ms,字时长ms,0>字…`（酷狗 KRC 同款尖括号）
///   · QQ　　`[起始ms,时长ms]字(字偏移ms,字时长ms)字…`（QRC，圆括号、相对时间）
///   · 网易云 `[起始ms,时长ms](起始ms,时长ms,0)字…`（YRC，圆括号、绝对时间）
///   · 普通音源 `[mm:ss.xx]整行`（LRC）
/// 中文翻译：汽水是同格式 KRC，QQ/网易云给的是标准 LRC，酷狗塞在 KRC 的
/// `[language:]` 里、由服务端转成 LRC 再下发。
library;

/// 逐字信息：相对行首的偏移 + 时长
class LyricWord {
  final Duration time;
  final Duration dur;
  final String text;
  const LyricWord(this.time, this.dur, this.text);
}

class LyricLine {
  final Duration time;
  final String text;

  /// 逐字时间轴：空表示这行只有整行时间（普通 LRC）
  final List<LyricWord> words;

  /// 中文翻译（接口给了才有）
  final String translation;

  const LyricLine(
    this.time,
    this.text, {
    this.words = const [],
    this.translation = '',
  });

  bool get hasWords => words.isNotEmpty;
}

class Lyrics {
  final List<LyricLine> lines;
  const Lyrics(this.lines);

  bool get isEmpty => lines.isEmpty;

  /// 任意一行带逐字时间轴
  bool get hasWords => lines.any((e) => e.hasWords);

  /// 任意一行带翻译
  bool get hasTranslation => lines.any((e) => e.translation.isNotEmpty);

  static final _tag = RegExp(r'\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]');
  static final _krcHead = RegExp(r'^\[(\d+),(\d+)\](.*)$');

  /// 尖括号逐字标签：酷狗 KRC / 汽水
  static final _wordTag = RegExp(r'<(\d+),(\d+)(?:,(-?\d+))?>');

  /// 圆括号逐字标签：QQ QRC（两段）/ 网易云 YRC（三段）
  static final _wordTagP = RegExp(r'\((\d+),(\d+)(?:,(-?\d+))?\)');

  /// 纯 LRC（也兼容 KRC 原文，只是不带翻译）
  static Lyrics parse(String raw) {
    if (raw.trim().isEmpty) return const Lyrics([]);
    final out = <LyricLine>[];
    for (final line in raw.split('\n')) {
      final t = _krcHead.firstMatch(line.trim());
      if (t != null) {
        final start = int.tryParse(t.group(1)!) ?? 0;
        final body = t.group(3) ?? '';
        final text = body
            .replaceAll(_wordTag, '')
            .replaceAll(_wordTagP, '')
            .trim();
        if (text.isEmpty) continue;
        out.add(
          LyricLine(
            Duration(milliseconds: start),
            text,
            words: _words(body, start),
          ),
        );
        continue;
      }
      final matches = _tag.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final text = line.replaceAll(_tag, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final min = int.tryParse(m.group(1) ?? '') ?? 0;
        final secRaw = m.group(2) ?? '0';
        final sec = double.tryParse(secRaw.replaceAll(':', '.')) ?? 0;
        out.add(
          LyricLine(
            Duration(milliseconds: (min * 60 * 1000 + sec * 1000).round()),
            text,
          ),
        );
      }
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return Lyrics(out);
  }

  /// KRC 原文 + 中文翻译
  static Lyrics parseRich(String content, String translation) {
    final base = parse(content);
    if (base.isEmpty || translation.trim().isEmpty) return base;
    final tr = <Duration, String>{};
    for (final rawLine in translation.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      // 汽水：`[起始,时长]译文`；QQ / 网易云：`[mm:ss.xxx]译文`
      final krc = _krcHead.firstMatch(line);
      if (krc != null) {
        final ms = int.tryParse(krc.group(1)!) ?? 0;
        final text = (krc.group(3) ?? '')
            .replaceAll(_wordTag, '')
            .replaceAll(_wordTagP, '')
            .trim();
        if (text.isEmpty) continue;
        tr[Duration(milliseconds: ms)] = text;
        continue;
      }
      final matches = _tag.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final text = line.replaceAll(_tag, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final min = int.tryParse(m.group(1) ?? '') ?? 0;
        final sec =
            double.tryParse((m.group(2) ?? '0').replaceAll(':', '.')) ?? 0;
        tr[Duration(milliseconds: (min * 60 * 1000 + sec * 1000).round())] =
            text;
      }
    }
    if (tr.isEmpty) return base;
    final keys = tr.keys.toList();
    final merged = <LyricLine>[];
    for (final l in base.lines) {
      var hit = tr[l.time];
      if (hit == null) {
        // 翻译与原文时间轴偶尔差几十毫秒：就近匹配
        Duration? best;
        var bestDiff = const Duration(milliseconds: 600);
        for (final k in keys) {
          final d = k > l.time ? k - l.time : l.time - k;
          if (d < bestDiff) {
            bestDiff = d;
            best = k;
          }
        }
        if (best != null) hit = tr[best];
      }
      merged.add(
        LyricLine(l.time, l.text, words: l.words, translation: hit ?? ''),
      );
    }
    return Lyrics(merged);
  }

  static List<LyricWord> _words(String body, int lineStart) {
    // 两种标签混排时按出现位置排序，逐字轴才不会错位
    final tags = <RegExpMatch>[
      ..._wordTag.allMatches(body),
      ..._wordTagP.allMatches(body),
    ]..sort((a, b) => a.start.compareTo(b.start));
    if (tags.isEmpty) return const [];
    final offsets = <int>[];
    for (final m in tags) {
      offsets.add(int.tryParse(m.group(1) ?? '') ?? 0);
    }
    // 网易云 YRC 给的是绝对时间，QQ/酷狗是相对行首的偏移
    final absolute = lineStart > 0 && offsets.any((e) => e >= lineStart * 0.8);
    final out = <LyricWord>[];
    for (var i = 0; i < tags.length; i++) {
      final m = tags[i];
      final off = offsets[i];
      final dur = int.tryParse(m.group(2) ?? '') ?? 0;
      // 语序不同：酷狗 / 网易云是「标签+字」，QQ QRC 是「字+标签」
      final bool prefix = body.startsWith('<') || body.startsWith('(');
      final String text;
      if (prefix) {
        final end = i + 1 < tags.length ? tags[i + 1].start : body.length;
        text = body.substring(m.end, end);
      } else {
        final start = i == 0 ? 0 : tags[i - 1].end;
        text = body.substring(start, m.start);
      }
      if (text.isEmpty) continue;
      out.add(
        LyricWord(
          Duration(milliseconds: absolute ? off : lineStart + off),
          Duration(milliseconds: dur),
          text,
        ),
      );
    }
    return out;
  }

  /// 当前时间对应的行号；没有则返回 -1
  int indexAt(Duration pos) {
    if (lines.isEmpty) return -1;
    var lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].time <= pos) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}
