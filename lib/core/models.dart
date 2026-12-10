/// 气泡水音乐 · 数据模型
library;

/// 歌曲
class Track {
  final String id;
  final String name;
  final String artist;
  final String album;
  final String cover;
  final int duration;
  final int? commentCount;

  /// 音源：qs=汽水（默认）/ tx=QQ / kg=酷狗 / wy=网易云 / wx=汽水·万象
  final String source;

  /// 部分聚合源会回 30 秒试听地址，这里存 previewUrl
  final String preview;

  const Track({
    required this.id,
    required this.name,
    required this.artist,
    required this.album,
    required this.cover,
    this.duration = 0,
    this.commentCount,
    this.source = 'qs',
    this.preview = '',
  });

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? '未知歌曲'}',
        artist: '${j['artist'] ?? '未知歌手'}',
        album: '${j['album'] ?? ''}',
        cover: '${j['cover'] ?? ''}',
        duration: (j['duration'] as num?)?.toInt() ?? 0,
        commentCount: (j['commentCount'] as num?)?.toInt(),
        source: '${j['source'] ?? 'qs'}',
        preview: '${j['preview'] ?? ''}',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'artist': artist,
        'album': album,
        'cover': cover,
        'duration': duration,
        'source': source,
        'preview': preview,
      };
}

/// 音质
class Quality {
  final String key;
  final String label;
  final String badge;
  const Quality(this.key, this.label, this.badge);

  static const all = <Quality>[
    Quality('standard', '标准', '128k'),
    Quality('higher', '较高', '192k'),
    Quality('highest', '高品质', '320k'),
    Quality('lossless', '无损', 'SQ'),
    Quality('hi_res', '录音室', 'Hi-Res'),
    // 聚合源母带档（QQ 臻品母带 / 192kHz 24bit），与 hi_res(HI-Res) 分开，
    // 下载页要能分别列出「臻品母带」和「Master 母带」两档。
    Quality('master', '臻品母带', 'MASTER'),
    // QQ 音乐 DTS:X 空间音频档（CIT/LX 协议 dts，5.1 声道无损）
    Quality('dts', 'DTS:X空间音频', 'DTS:X'),
    Quality('spatial', '全景声', 'Audio Vivid'),
    Quality('atmos', '杜比全景声', 'Dolby'),
    // Apple Music 专用两档：只在 Apple 源出现，别的源会自动折算回去
    Quality('aac256', '高品音质', 'AAC 256k'),
    Quality('alac', '无损音质', 'ALAC'),
  ];

  static String labelOf(String key) =>
      all.firstWhere((q) => q.key == key, orElse: () => all[2]).label;
  static String badgeOf(String key) =>
      all.firstWhere((q) => q.key == key, orElse: () => all[2]).badge;
}

/// 汽水账号
class QsAccount {
  final bool loggedIn;
  final String nickname;
  final String avatar;
  final String userId;
  const QsAccount({
    this.loggedIn = false,
    this.nickname = '',
    this.avatar = '',
    this.userId = '',
  });

  factory QsAccount.fromJson(Map<String, dynamic> j) {
    final user = (j['user'] as Map?)?.cast<String, dynamic>();
    return QsAccount(
      loggedIn: j['loggedIn'] == true || j['logged_in'] == true,
      nickname: '${user?['nickname'] ?? j['nickname'] ?? ''}',
      avatar: '${user?['avatar'] ?? j['avatar'] ?? ''}',
      userId: '${user?['id'] ?? ''}',
    );
  }

  static const guest = QsAccount();
}

/// 评论
class Comment {
  final String user;
  final String avatar;
  final String text;
  final int likes;
  final String time;
  const Comment({
    required this.user,
    this.avatar = '',
    required this.text,
    this.likes = 0,
    this.time = '',
  });
}

/// 扫码登录会话
class QrSession {
  final String? image;
  final String? key;
  const QrSession(this.image, this.key);
}

/// 导入的音源插件
class MusicPlugin {
  final String id;
  final String name;
  final String version;
  final String author;
  /// lx = 落雪自定义源；musicfree = MusicFree 插件
  final String type;
  /// url / local / text
  final String origin;
  final String location;
  final String script;
  /// 插件声明支持的平台，如 ['kw','kg','tx','wy','mg']
  final List<String> sources;
  final int addedAt;
  /// 单插件开关：关掉后只跳过这一个插件，其余插件照常使用。
  final bool enabled;
  /// 服务端登记后的插件 id（脚本 sha1 前 16 位）。为空表示还没登记，
  /// 取流时服务端不认这个插件，会回退到平台适配链路。
  final String pid;

  const MusicPlugin({
    required this.id,
    required this.name,
    required this.version,
    required this.author,
    required this.type,
    required this.origin,
    required this.location,
    required this.script,
    required this.sources,
    required this.addedAt,
    this.enabled = true,
    this.pid = '',
  });

  MusicPlugin copyWith({bool? enabled, List<String>? sources, String? pid}) => MusicPlugin(
        id: id,
        name: name,
        version: version,
        author: author,
        type: type,
        origin: origin,
        location: location,
        script: script,
        sources: sources ?? this.sources,
        addedAt: addedAt,
        enabled: enabled ?? this.enabled,
        pid: pid ?? this.pid,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'author': author,
        'type': type,
        'origin': origin,
        'location': location,
        'script': script,
        'sources': sources,
        'addedAt': addedAt,
        'enabled': enabled,
        'pid': pid,
      };

  factory MusicPlugin.fromJson(Map<String, dynamic> j) => MusicPlugin(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? '未命名插件'}',
        version: '${j['version'] ?? ''}',
        author: '${j['author'] ?? ''}',
        type: '${j['type'] ?? 'lx'}',
        origin: '${j['origin'] ?? 'url'}',
        location: '${j['location'] ?? ''}',
        script: '${j['script'] ?? ''}',
        sources: ((j['sources'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
        enabled: j['enabled'] is bool ? j['enabled'] as bool : true,
        pid: '${j['pid'] ?? ''}',
      );
}

/// 汽水账号歌单
class QsPlaylist {
  final String id;
  final String name;
  final String cover;
  final int count;
  final String ownerId;

  /// 是否是「自己建的」歌单。收藏别人的歌单会返回 false。
  final bool owned;
  const QsPlaylist({
    required this.id,
    required this.name,
    this.cover = '',
    this.count = 0,
    this.ownerId = '',
    this.owned = true,
  });

  factory QsPlaylist.fromJson(Map<String, dynamic> j) => QsPlaylist(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? ''}',
        cover: '${j['cover'] ?? ''}',
        count: (j['count'] as num?)?.toInt() ?? 0,
        ownerId: '${j['ownerId'] ?? ''}',
        owned: j['owned'] != false,
      );
}

/// 汽水排行榜（发现页顶部卡片）
class RecBoard {
  final String id;
  final String name;
  final String desc;
  final String cover;
  final List<Track> preview;
  const RecBoard({
    required this.id,
    required this.name,
    this.desc = '',
    this.cover = '',
    this.preview = const [],
  });

  factory RecBoard.fromJson(Map<String, dynamic> j) => RecBoard(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? '汽水排行榜'}',
        desc: '${j['desc'] ?? ''}',
        cover: '${j['cover'] ?? ''}',
        preview: ((j['tracks'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Track.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );
}

/// 汽水精选歌单（发现页瀑布流卡片）
class RecPlaylist {
  final String id;
  final String name;
  final String cover;
  final int count;
  final String desc;
  final String owner;

  /// 外部歌单来源：wy / kg / tx / qs；汽水精选与收藏歌单为 qs / 空
  final String source;

  /// 汽水官方榜单（新歌榜 / 热歌榜 / 欧美榜…）。
  /// 榜单和普通歌单走的是两套详情接口，必须有这个标记，
  /// 否则收藏后点开会拿歌单接口去查榜单 id，直接返回空。
  final bool isChart;
  const RecPlaylist({
    required this.id,
    required this.name,
    this.cover = '',
    this.count = 0,
    this.desc = '',
    this.owner = '',
    this.source = '',
    this.isChart = false,
  });

  factory RecPlaylist.fromJson(Map<String, dynamic> j) => RecPlaylist(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? '汽水歌单'}',
        cover: '${j['cover'] ?? ''}',
        count: (j['count'] as num?)?.toInt() ?? 0,
        desc: '${j['desc'] ?? ''}',
        owner: '${j['owner'] ?? ''}',
        source: '${j['source'] ?? ''}',
        isChart: j['isChart'] == true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cover': cover,
        'count': count,
        'desc': desc,
        'owner': owner,
        'source': source,
        'isChart': isChart,
      };
}

/// 榜单 / 歌单详情
class RecDetail {
  final String id;
  final String name;
  final String desc;
  final String cover;
  final String owner;
  final int count;
  final List<Track> tracks;
  const RecDetail({
    required this.id,
    required this.name,
    this.desc = '',
    this.cover = '',
    this.owner = '',
    this.count = 0,
    this.tracks = const [],
  });
}

/// 逐字歌词（汽水 KRC 文本 + 中文翻译）
class RichLyric {
  final String content;
  final String translation;
  const RichLyric({this.content = '', this.translation = ''});
}
