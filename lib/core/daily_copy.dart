/// 1.04.5 free 模式「三个点」面板顶部的智能文案。
///
/// 全部本地生成，无需联网：
/// - 按时段问候：早上好 / 中午好 / 下午好 / 晚上好 / 夜深了
/// - 「今天宜 …」每日自动更新（按北京时间日期做种子，稳定且每天变化）
/// - 结尾固定引导语「选个模式听歌吧～」
library;

/// 一天的时段问候。按北京时间（UTC+8）小时判断。
class DailyCopy {
  /// 当前时段问候语。
  static String greeting([DateTime? now]) {
    final h = _hour(now);
    if (h >= 5 && h < 11) return '早上好';
    if (h >= 11 && h < 14) return '中午好';
    if (h >= 14 && h < 18) return '下午好';
    if (h >= 18 && h < 23) return '晚上好';
    return '夜深了';
  }

  /// 问候配的一句话氛围（随时段变化，每天固定）。
  static String greetingLine([DateTime? now]) {
    final h = _hour(now);
    if (h >= 5 && h < 11) return '新的一天，从一首好歌开始';
    if (h >= 11 && h < 14) return '歇一会儿，听听歌再出发';
    if (h >= 14 && h < 18) return '午后时光，给耳朵放个假';
    if (h >= 18 && h < 23) return '把今天的疲惫，交给旋律';
    return '夜色渐深，音量调小一点';
  }

  /// 「今天宜 …」：从文案池里按当天日期选 3 条，每天自动更新。
  static List<String> dailyYi([DateTime? now]) {
    final d = _dateSeed(now);
    // 用日期做起始偏移，取 3 条互不重复、每天滚动的宜事项。
    final start = d % _yi.length;
    return <String>[
      _yi[start % _yi.length],
      _yi[(start + 1) % _yi.length],
      _yi[(start + 2) % _yi.length],
    ];
  }

  /// 拼成完整一行：今天宜晚风，宜放空，宜小憩。
  static String yiLine([DateTime? now]) {
    final items = dailyYi(now);
    return '今天宜${items.join('，宜')}';
  }

  /// 结束引导语。
  static const String tail = '选个模式听歌吧～';

  static int _hour(DateTime? now) {
    final t = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
    return t.hour;
  }

  static int _dateSeed(DateTime? now) {
    final t = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
    return t.year * 10000 + t.month * 100 + t.day;
  }

  /// 文案池（用户给的 6 条 + 我补充的同风格文案）。
  static const List<String> _yi = <String>[
    '晚风',
    '放空',
    '小憩',
    '暖音',
    '听雨',
    '赏花',
    '心动',
    '发呆',
    '慢行',
    '晒太阳',
    '喝杯热茶',
    '翻旧歌单',
    '看云',
    '深呼吸',
    '独处',
    '写日记',
    '晒月光',
    '散步',
    '闭眼三分钟',
    '听一首老歌',
    '晒暖阳',
    '整理心情',
    '闻花香',
    '等风来',
    '偷个懒',
    '微笑',
    '晒被窝',
    '数星星',
    '喝咖啡',
    '看海',
  ];
}
