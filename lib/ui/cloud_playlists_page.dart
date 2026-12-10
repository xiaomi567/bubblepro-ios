import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'cloud_playlist_detail_page.dart';
import 'qq_web_login_page.dart';
import 'theme.dart';

/// 云端歌单（网易云 / 酷狗 / QQ）。
///
/// 网易云 / 酷狗扫码登录走服务端 /api/qyjh/*（weapi、web 签名），
/// QQ 走内嵌官方 y.qq.com 网页登录（同栖音），收集 uin/qm_keyst 后交给
/// 服务端 /api/qyjh/save 保存。三方登录态均存在服务端 qyjh_session，
/// 客户端只负责登录交互与拉歌单。
class CloudPlaylistsPage extends StatefulWidget {
  final MusicPlayer player;
  final VoidCallback onPlayTrack;
  const CloudPlaylistsPage({
    super.key,
    required this.player,
    required this.onPlayTrack,
  });

  @override
  State<CloudPlaylistsPage> createState() => _CloudPlaylistsPageState();
}

const List<String> _platforms = ['wy', 'kg', 'tx'];
const Map<String, String> _names = {
  'wy': '网易云',
  'kg': '酷狗',
  'tx': 'QQ',
};
const Map<String, Color> _colors = {
  'wy': Color(0xFFE8464B),
  'kg': Color(0xFF3CA9F0),
  'tx': Color(0xFF31C27C),
};

enum _Sort { added, name, count }

class _CloudPlaylistsPageState extends State<CloudPlaylistsPage> {
  String _platform = 'wy';
  Map<String, dynamic> _session = const {};
  List<QsPlaylist> _lists = const [];
  bool _loading = false;
  bool _checkingSession = true;
  _Sort _sort = _Sort.added;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final s = await Api.cloudSession();
    if (!mounted) return;
    setState(() {
      _session = s;
      _checkingSession = false;
    });
    await _loadLists();
  }

  bool get _loggedIn {
    final logged = _session['logged'];
    if (logged is! Map) return false;
    // UI 用 tx 表示 QQ，服务端 session 里是 qq。
    final key = Api.qyjhSource(_platform);
    return logged[key] == true;
  }

  Future<void> _loadLists() async {
    if (!_loggedIn) {
      setState(() => _lists = const []);
      return;
    }
    setState(() => _loading = true);
    final list = await Api.cloudPlaylists(_platform);
    if (!mounted) return;
    setState(() {
      _lists = list;
      _loading = false;
    });
  }

  List<QsPlaylist> get _sorted {
    final l = List<QsPlaylist>.from(_lists);
    switch (_sort) {
      case _Sort.name:
        l.sort((a, b) => a.name.compareTo(b.name));
        break;
      case _Sort.count:
        l.sort((a, b) => b.count.compareTo(a.count));
        break;
      case _Sort.added:
        break;
    }
    return l;
  }

  void _switch(String p) {
    setState(() {
      _platform = p;
      _lists = const [];
    });
    _loadLists();
  }

  @override
  Widget build(BuildContext context) {
    final color = _colors[_platform]!;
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                child: Row(
                  children: [
                    _iconBtn(Icons.arrow_back_rounded, () => Navigator.pop(context)),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        '云端歌单',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    _iconBtn(Icons.sort_rounded, _showSort),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _platformTabs(color),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _checkingSession
                    ? Center(
                        child: CircularProgressIndicator(color: Bubble.accent))
                    : _loggedIn
                        ? _listView(color)
                        : _loginPanel(color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _platformTabs(Color color) {
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.30),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Row(
        children: _platforms.map((p) {
          final sel = p == _platform;
          final pc = _colors[p]!;
          return Expanded(
            child: GestureDetector(
              onTap: () => _switch(p),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                decoration: BoxDecoration(
                  color: sel ? pc.withValues(alpha: 0.16) : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: sel
                      ? Border.all(color: pc.withValues(alpha: 0.5))
                      : null,
                ),
                child: Center(
                  child: Text(
                    _names[p]!,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                      color: sel ? pc : Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _loginPanel(Color color) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 30),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.16),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Icon(Icons.cloud_queue_rounded, size: 34, color: color),
          ),
          const SizedBox(height: 18),
          Text(
            '登录${_names[_platform]} · 同步我的歌单',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _platform == 'tx'
                ? '打开 QQ 音乐官方网页，用 QQ 音乐 App 扫一扫或手机号验证码登录，\n登录后自动同步你的云端歌单。'
                : '用${_names[_platform]} App 扫一扫登录，登录后即可在这里看到你的云端歌单。\n登录态保存在服务端，本机不再重复保存 Cookie。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 26),
          SizedBox(
              width: double.infinity,
              height: 48,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [color, color.withValues(alpha: 0.7)],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ElevatedButton.icon(
                  onPressed: () => _openLogin(_platform),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.qr_code_scanner_rounded,
                      color: Colors.white),
                  label: const Text(
                    '扫码登录',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: _init,
            child: Text(
              '已登录？点此刷新状态',
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.45),
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _listView(Color color) {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: Bubble.accent),
      );
    }
    final body = _sorted.isEmpty
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.library_music_rounded,
                    size: 46, color: Colors.white.withValues(alpha: 0.25)),
                const SizedBox(height: 12),
                Text(
                  '${_names[_platform]}账号下暂时没有歌单',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
                ),
              ],
            ),
          )
        : RefreshIndicator(
            color: Bubble.accent,
            onRefresh: _loadLists,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              itemCount: _sorted.length,
              itemBuilder: (context, i) {
                final p = _sorted[i];
                return _playlistTile(p, color);
              },
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _accountBar(color),
        Expanded(child: body),
      ],
    );
  }

  /// 已登录账号条：显示平台与昵称，提供解绑 / 换号入口。
  Widget _accountBar(Color color) {
    final nicknames = _session['nicknames'];
    final key = Api.qyjhSource(_platform);
    final rawNick = nicknames is Map ? '${nicknames[key] ?? ''}' : '';
    final display = rawNick.trim().isEmpty ? '已登录' : rawNick.trim();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: 0.16),
            color.withValues(alpha: 0.05),
          ],
        ),
        border: Border.all(color: color.withValues(alpha: 0.28)),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.12),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.22),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Icon(Icons.account_circle_rounded, size: 24, color: color),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${_names[_platform]}账号已登录',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  display,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: _unbind,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.logout_rounded,
                      size: 14, color: Colors.white.withValues(alpha: 0.75)),
                  const SizedBox(width: 5),
                  Text(
                    '解绑',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 解绑当前平台账号：二次确认 → 清服务端登录态 → 重新拉 session → 自动重新扫码。
  Future<void> _unbind() async {
    final platform = _platform;
    final name = _names[platform];
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1F1B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          '解绑$name账号',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          '解绑后会清除服务端保存的 $name 登录态，需要用 $name App 重新扫码登录。确定继续吗？',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 13,
            height: 1.55,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              '确定解绑',
              style: TextStyle(color: Bubble.accent, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _loading = true);
    final ok = await Api.cloudLogout(platform);
    final s = await Api.cloudSession();
    if (!mounted) return;
    setState(() {
      _session = s;
      _lists = const [];
      _loading = false;
    });
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('解绑失败，请稍后重试')),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已解绑$name，请重新扫码登录')),
    );
    // 解绑后自动打开对应平台的扫码登录页，避免用户再手动找入口。
    await _openLogin(platform);
  }

  Widget _playlistTile(QsPlaylist p, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openPlaylist(p),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Colors.white.withValues(alpha: 0.05),
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: p.cover.isEmpty
                      ? ColoredBox(
                          color: color.withValues(alpha: 0.18),
                          child: Icon(Icons.music_note_rounded,
                              color: color.withValues(alpha: 0.7)),
                        )
                      : Image.network(
                          Api.coverUrl(p.cover),
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                          errorBuilder: (_, _, _) => ColoredBox(
                            color: color.withValues(alpha: 0.18),
                            child: Icon(Icons.music_note_rounded,
                                color: color.withValues(alpha: 0.7)),
                          ),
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
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${p.count} 首 · ${_names[_platform]}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.16),
                  border: Border.all(color: color.withValues(alpha: 0.3)),
                ),
                child: Icon(Icons.play_arrow_rounded, size: 22, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openPlaylist(QsPlaylist p) {
    // 云端歌单走独立的「唱片卡片」详情页，与发现-精选歌单页视觉上区分开。
    // 详情页走 externalPlaylist(source, id) → /lx/playlist/tracks，
    // 与云端歌单曲目是同一个接口，已登录的私有歌单也能正常加载。
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CloudPlaylistDetailPage(
          player: widget.player,
          id: p.id,
          title: p.name,
          cover: p.cover,
          source: _platform,
        ),
      ),
    );
  }

  void _showSort() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF141915),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              const Text('歌单排序',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              for (final s in _Sort.values)
                ListTile(
                  title: Text(
                    s == _Sort.added
                        ? '默认顺序'
                        : s == _Sort.name
                            ? '按名称'
                            : '按歌曲数',
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: s == _sort
                      ? Icon(Icons.check, color: Bubble.accent)
                      : null,
                  onTap: () {
                    setState(() => _sort = s);
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openLogin(String source) async {
    Future<void> done() async {
      final s = await Api.cloudSession();
      if (!mounted) return;
      setState(() => _session = s);
      await _loadLists();
    }

    // QQ 走内嵌官方网页登录（同栖音），网易云 / 酷狗走服务端二维码。
    final page = source == 'tx'
        ? QqWebLoginPage(source: source, onDone: done)
        : _CloudQrLoginPage(source: source, onDone: done);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  Widget _iconBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.06),
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}

/// 扫码登录页：网易云用官方登录链接画二维码，酷狗用服务端下发的图片。
class _CloudQrLoginPage extends StatefulWidget {
  final String source;
  final Future<void> Function() onDone;
  const _CloudQrLoginPage({required this.source, required this.onDone});

  @override
  State<_CloudQrLoginPage> createState() => _CloudQrLoginPageState();
}

class _CloudQrLoginPageState extends State<_CloudQrLoginPage> {
  String? _key;
  String? _payload;
  Uint8List? _img;
  bool _loading = true;
  String _status = '正在获取二维码…';
  Color get _color => _colors[widget.source] ?? Bubble.accent;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _timer?.cancel();
    setState(() {
      _loading = true;
      _status = '正在获取二维码…';
      _img = null;
      _payload = null;
    });
    final r = await Api.cloudQrStart(widget.source);
    if (!mounted) return;
    if (r == null || r['ok'] != true) {
      setState(() {
        _loading = false;
        _status = '二维码获取失败，请点刷新';
      });
      return;
    }
    _key = '${r['key'] ?? ''}';
    _payload = '${r['payload'] ?? ''}';
    final img = '${r['img'] ?? ''}';
    if (img.startsWith('data:image') && img.contains('base64,')) {
      try {
        _img = base64Decode(img.split('base64,').last);
      } catch (_) {}
    }
    setState(() {
      _loading = false;
      _status = '请用${_names[widget.source]} App 扫码';
    });
    _poll();
  }

  void _poll() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 2), (t) async {
      final key = _key;
      if (key == null || key.isEmpty) return;
      final r = await Api.cloudQrCheck(widget.source, key);
      if (!mounted) return;
      final state = '${r?['state'] ?? ''}';
      if (state == 'confirmed') {
        t.cancel();
        setState(() => _status = '登录成功');
        await widget.onDone();
        if (mounted) Navigator.pop(context);
        return;
      }
      if (state == 'expired') {
        t.cancel();
        setState(() => _status = '二维码已过期，请点刷新');
        return;
      }
      if (state == 'waiting') {
        setState(() => _status = '已扫码，请在手机上确认…');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF16241D), Color(0xFF0A0A0C)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.06),
                        ),
                        child: const Icon(Icons.arrow_back_rounded,
                            color: Colors.white, size: 20),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${_names[widget.source]}扫码登录',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 26),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: _loading
                    ? SizedBox(
                        height: 220,
                        child: Center(
                          child: CircularProgressIndicator(color: Bubble.accent),
                        ),
                      )
                    : _img != null
                        ? Image.memory(_img!, width: 220, height: 220)
                        : (_payload != null && _payload!.isNotEmpty)
                            ? QrImageView(
                                data: _payload!,
                                size: 220,
                                backgroundColor: Colors.white,
                              )
                            : const SizedBox(
                                height: 220,
                                child: Center(child: Icon(Icons.qr_code, size: 80)),
                              ),
              ),
              const SizedBox(height: 22),
              Text(
                _status,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: _start,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  decoration: BoxDecoration(
                    color: _color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _color.withValues(alpha: 0.4)),
                  ),
                  child: Text('刷新二维码',
                      style: TextStyle(color: _color, fontSize: 12.5)),
                ),
              ),
              const Spacer(),
              const Padding(
                padding: EdgeInsets.only(bottom: 24),
                child: Text(
                  '扫码后请在手机上点「确认登录」',
                  style: TextStyle(color: Color(0x66FFFFFF), fontSize: 11.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
