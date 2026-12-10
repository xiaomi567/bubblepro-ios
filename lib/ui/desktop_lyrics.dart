import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'theme.dart';

/// 桌面歌词：App 内悬浮歌词窗 + 设置面板。
///
/// 所有配置落盘到 SharedPreferences，入口在播放页「更多 - 查看歌词 - 桌面歌词」。
/// 悬浮窗是 App 内的 Overlay（切到别的播放页 / 后台仍在 App 内可见），
/// 可拖动定位、锁定、多行显示、调宽度；这些控件全部即时生效并持久化。
class DesktopLyrics {
  DesktopLyrics._();

  static const _kEnabled = 'desktop_lyrics_enabled';
  static const _kLocked = 'desktop_lyrics_locked';
  static const _kMulti = 'desktop_lyrics_multi';
  static const _kX = 'desktop_lyrics_x';
  static const _kY = 'desktop_lyrics_y';
  static const _kWidth = 'desktop_lyrics_width';

  static bool enabled = false;
  static bool locked = false;
  static bool multiLine = false;
  static double x = 24;
  static double y = 120;
  static double width = 320;

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      enabled = sp.getBool(_kEnabled) ?? false;
      locked = sp.getBool(_kLocked) ?? false;
      multiLine = sp.getBool(_kMulti) ?? false;
      x = (sp.getDouble(_kX) ?? 24).clamp(0, 4000);
      y = (sp.getDouble(_kY) ?? 120).clamp(0, 4000);
      width = (sp.getDouble(_kWidth) ?? 320).clamp(160, 800);
      revision.value++;
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_kEnabled, enabled);
      await sp.setBool(_kLocked, locked);
      await sp.setBool(_kMulti, multiLine);
      await sp.setDouble(_kX, x);
      await sp.setDouble(_kY, y);
      await sp.setDouble(_kWidth, width);
    } catch (_) {}
    revision.value++;
  }

  static Future<void> setEnabled(bool v) async {
    enabled = v;
    await _save();
    if (v) {
      await DesktopLyricsBridge.sync();
    } else {
      await DesktopLyricsBridge.hide();
    }
  }
  static Future<void> setLocked(bool v) async {
    locked = v;
    await _save();
    await DesktopLyricsBridge.config();
  }
  static Future<void> setMulti(bool v) async {
    multiLine = v;
    await _save();
    // 多行切换后行数变化，清掉推送签名让下一 tick 立即重推
    DesktopLyricsBridge.invalidate();
  }
  static Future<void> setPos(double nx, double ny) async {
    x = nx;
    y = ny;
    await _save();
    await DesktopLyricsBridge.config();
  }
  static Future<void> setWidth(double w) async {
    width = w;
    await _save();
    await DesktopLyricsBridge.config();
  }
}

/// 系统悬浮窗桥：有 SYSTEM_ALERT_WINDOW 权限时用原生 WindowManager 渲染，
/// 退到后台 / 回桌面仍显示歌词；无权限时降级回上面的 App 内叠层。
class DesktopLyricsBridge {
  DesktopLyricsBridge._();

  static const MethodChannel _ch = MethodChannel('bubble/lyricfloat');
  static bool _granted = false;
  static bool _shown = false;
  static String _lastSig = '';

  /// 是否走系统悬浮窗（已授权）。App 内叠层据此决定要不要让位。
  static bool get useSystem => DesktopLyrics.enabled && _granted && _shown;
  static bool get granted => _granted;

  static Future<void> init() async {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onMoved') {
        final a = Map<dynamic, dynamic>.from(call.arguments as Map);
        await DesktopLyrics.setPos(
          (a['x'] as num?)?.toDouble() ?? DesktopLyrics.x,
          (a['y'] as num?)?.toDouble() ?? DesktopLyrics.y,
        );
      }
    });
    await refresh();
    // 启动即恢复：配置里已启用且已授权，自动拉起系统窗。
    await sync();
  }

  static Future<void> refresh() async {
    try {
      _granted = await _ch.invokeMethod<bool>('canDraw') ?? false;
    } catch (_) {
      _granted = false;
    }
  }

  static Future<bool> requestPermission() async {
    try {
      _granted = await _ch.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      _granted = false;
    }
    return _granted;
  }

  /// 清掉推送签名：多行切换等场景需要下一 tick 立即重推歌词。
  static void invalidate() {
    _lastSig = '';
  }

  /// App 回到前台 / 开关变化时调用：按当前状态显示或隐藏系统窗。
  static Future<void> sync() async {
    if (!DesktopLyrics.enabled || !_granted) {
      await hide();
      return;
    }
    final ok = await _ch.invokeMethod<bool>('show', _cfg()) ?? false;
    _shown = ok;
    if (ok) {
      _lastSig = '';
      DesktopLyrics.revision.value++;
    }
  }

  static Future<void> hide() async {
    if (!_shown && _lastSig.isEmpty) return;
    try {
      await _ch.invokeMethod('hide');
    } catch (_) {}
    _shown = false;
    _lastSig = '';
    DesktopLyrics.revision.value++;
  }

  static Map<String, dynamic> _cfg() => {
        'x': DesktopLyrics.x,
        'y': DesktopLyrics.y,
        'width': DesktopLyrics.width,
        'locked': DesktopLyrics.locked,
      };

  /// 配置变化后同步位置 / 宽度 / 锁定到原生窗。
  static Future<void> config() async {
    if (!_shown) return;
    try {
      await _ch.invokeMethod('config', _cfg());
    } catch (_) {}
  }

  /// 歌词文本推送：只在内容或高亮行变化时跨通道，避免每秒刷新。
  static Future<void> push(List<String> lines, int active) async {
    if (!_shown) return;
    final sig = '$active|${lines.join('\u0001')}';
    if (sig == _lastSig) return;
    _lastSig = sig;
    try {
      await _ch.invokeMethod('update', {
        'lines': lines,
        'index': active,
        'locked': DesktopLyrics.locked,
      });
    } catch (_) {}
  }
}

/// 悬浮歌词层：供 App 根 Stack 直接叠在页面之上。
///
/// 之前用 Overlay.of(context, rootOverlay: true) 插入 OverlayEntry，但
/// MaterialApp.builder 的 context 位于 Navigator 之上，沿祖先链找不到
/// Overlay，导致开关打开后歌词窗根本不会出现。改为由根 Stack 直接叠一层，
/// 不依赖 Overlay，稳定生效。
class DesktopLyricsLayer extends StatelessWidget {
  final MusicPlayer player;
  const DesktopLyricsLayer({super.key, required this.player});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: DesktopLyrics.revision,
      builder: (_, __, ___) {
        if (!DesktopLyrics.enabled) return const SizedBox.shrink();
        return _DesktopLyricLayer(player: player, bound: (_) {});
      },
    );
  }
}

class _DesktopLyricState extends State<_DesktopLyricLayer> {
  Lyrics? _lyrics;
  String _loadedId = '';
  Timer? _timer;
  int _index = -1;
  Offset? _dragStart;
  double _startX = 0, _startY = 0;

  @override
  void initState() {
    super.initState();
    _loadLyrics();
    widget.player.addListener(_onPlayer);
    _timer = Timer.periodic(const Duration(milliseconds: 400), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.player.removeListener(_onPlayer);
    super.dispose();
  }

  void _onPlayer() {
    final id = widget.player.current?.id ?? '';
    if (id != _loadedId) _loadLyrics();
    _tick();
  }

  Future<void> _loadLyrics() async {
    final t = widget.player.current;
    if (t == null) return;
    _loadedId = t.id;
    try {
      final rich = await Api.lyricRich(t);
      final parsed = rich.content.trim().isNotEmpty
          ? Lyrics.parseRich(rich.content, rich.translation)
          : Lyrics.parse(await Api.lyric(t.id));
      if (!mounted || _loadedId != t.id) return;
      setState(() => _lyrics = parsed);
      _tick();
    } catch (_) {}
  }

  void _tick() {
    final l = _lyrics;
    if (l == null || l.lines.isEmpty || !mounted) return;
    final ms = widget.player.position.inMilliseconds;
    int idx = 0;
    for (var i = 0; i < l.lines.length; i++) {
      if (l.lines[i].time.inMilliseconds <= ms) idx = i; else break;
    }
    if (idx != _index) setState(() => _index = idx);
    // 无论当前用哪种渲染，都持续把歌词推给系统悬浮窗（桥内自行去重）。
    // 这样退到后台 / 回桌面时，原生窗已持有最新歌词，能独立继续显示。
    final start = DesktopLyrics.multiLine
        ? (idx - 1).clamp(0, l.lines.length - 1)
        : idx;
    final end = DesktopLyrics.multiLine
        ? (idx + 1).clamp(0, l.lines.length - 1)
        : idx;
    final texts = <String>[];
    for (var i = start; i <= end && i < l.lines.length; i++) {
      texts.add(l.lines[i].text);
    }
    DesktopLyricsBridge.push(texts, idx - start);
  }

  @override
  Widget build(BuildContext context) {
    // 系统悬浮窗已接管显示时，App 内这一层让位，避免桌面/前台双重歌词。
    if (DesktopLyricsBridge.useSystem) return const SizedBox.shrink();
    final l = _lyrics;
    final lines = l?.lines ?? const <LyricLine>[];
    final start = DesktopLyrics.multiLine ? (_index - 1).clamp(0, lines.isEmpty ? 0 : lines.length - 1) : _index;
    final end = DesktopLyrics.multiLine
        ? (_index + 1).clamp(0, lines.isEmpty ? 0 : lines.length - 1)
        : _index;

    return Positioned(
      left: DesktopLyrics.x,
      top: DesktopLyrics.y,
      width: DesktopLyrics.width,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: DesktopLyrics.locked
            ? null
            : (d) {
                _dragStart = d.globalPosition;
                _startX = DesktopLyrics.x;
                _startY = DesktopLyrics.y;
              },
        onPanUpdate: DesktopLyrics.locked
            ? null
            : (d) {
                if (_dragStart == null) return;
                final dx = d.globalPosition.dx - _dragStart!.dx;
                final dy = d.globalPosition.dy - _dragStart!.dy;
                DesktopLyrics.x = _startX + dx;
                DesktopLyrics.y = _startY + dy;
                DesktopLyrics.revision.value++;
              },
        onPanEnd: DesktopLyrics.locked
            ? null
            : (_) async {
                _dragStart = null;
                await DesktopLyrics.setPos(DesktopLyrics.x, DesktopLyrics.y);
              },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          // 去掉深色大黑框与描边，仅文字 + 阴影保证任意背景可读
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = start; i <= end && i < lines.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    lines[i].text,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: i == _index ? 15 : 12,
                      fontWeight: i == _index ? FontWeight.w700 : FontWeight.w400,
                      // 当前行深白色，其余行半透明白，不再是取色/黄色
                      color: i == _index
                          ? const Color(0xFFF7F8FA)
                          : Colors.white.withValues(alpha: 0.5),
                      // 去黑框后用阴影保证浅色背景下白字仍清晰
                      shadows: const [
                        Shadow(
                          color: Color(0xCC000000),
                          blurRadius: 6,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              if (lines.isEmpty)
                const Text(
                  '暂无歌词',
                  style: TextStyle(fontSize: 12, color: Color(0x9AFFFFFF)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopLyricLayer extends StatefulWidget {
  final MusicPlayer player;
  final void Function(_DesktopLyricState state) bound;
  const _DesktopLyricLayer({required this.player, required this.bound});

  @override
  State<_DesktopLyricLayer> createState() {
    final s = _DesktopLyricState();
    WidgetsBinding.instance.addPostFrameCallback((_) => bound(s));
    return s;
  }
}

/// 桌面歌词设置面板：启用 / 锁定 / 多行 / 位置与宽度。
Future<void> showDesktopLyricsSheet(
  BuildContext context,
  MusicPlayer player,
  Track track,
) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => StatefulBuilder(
      builder: (context, setLocal) {
        Future<void> refresh() async {
          await DesktopLyrics.load();
          setLocal(() {});
        }

        Widget sw(bool value, Future<void> Function(bool v) onChanged) =>
            Switch.adaptive(
              value: value,
              activeTrackColor: Bubble.accent.withValues(alpha: 0.85),
              onChanged: (v) async {
                await onChanged(v);
                setLocal(() {});
              },
            );

        return _desktopSheetWrap(
          SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.8,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const Text(
                      '桌面歌词',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFF3F6F4),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _dRow(
                      Icons.extension_rounded,
                      '启用桌面歌词',
                      DesktopLyricsBridge.granted
                          ? '悬浮于桌面，退到后台 / 回桌面仍显示'
                          : '仅 App 内显示；开启下方权限可悬浮到桌面',
                      sw(DesktopLyrics.enabled, DesktopLyrics.setEnabled),
                    ),
                    // 后台悬浮权限：SYSTEM_ALERT_WINDOW。授权后歌词窗挂到系统层，
                    // 退出 App / 回桌面依然显示；不授权则降级为 App 内叠层。
                    if (!DesktopLyricsBridge.granted)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(31, 0, 0, 6),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () async {
                            final ok =
                                await DesktopLyricsBridge.requestPermission();
                            if (ok) await DesktopLyricsBridge.sync();
                            if (context.mounted) setLocal(() {});
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(ok
                                  ? '已获得悬浮窗权限，歌词可悬浮到桌面'
                                  : '请在系统设置里允许「显示在其他应用上层」'),
                              behavior: SnackBarBehavior.floating,
                            ));
                          },
                          child: Row(
                            children: [
                              Icon(Icons.front_hand_outlined,
                                  size: 16, color: Bubble.accent),
                              const SizedBox(width: 6),
                              Text('开启后台悬浮权限（退到桌面仍显示）',
                                  style: TextStyle(
                                      fontSize: 12, color: Bubble.accent)),
                            ],
                          ),
                        ),
                      ),
                    _dRow(
                      Icons.lock_outline_rounded,
                      '锁定歌词窗',
                      '锁定后不可拖动，防止误触',
                      sw(DesktopLyrics.locked, DesktopLyrics.setLocked),
                    ),
                    _dRow(
                      Icons.subject_rounded,
                      '多行显示',
                      '同时显示上一句 / 当前句 / 下一句',
                      sw(DesktopLyrics.multiLine, DesktopLyrics.setMulti),
                    ),
                    const SizedBox(height: 8),
                    _slider(
                      label: '宽度',
                      value: DesktopLyrics.width,
                      min: 160,
                      max: 800,
                      onChanged: (v) async {
                        await DesktopLyrics.setWidth(v);
                        setLocal(() {});
                      },
                    ),
                    const SizedBox(height: 4),
                    _posPad(refresh),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

Widget _desktopSheetWrap(Widget child) => Container(
      decoration: BoxDecoration(
        color: const Color(0xFF14181C),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: child,
    );

Widget _dRow(IconData icon, String title, String sub, Widget trailing) =>
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 19, color: Bubble.accent.withValues(alpha: 0.9)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 14, color: Color(0xFFF3F6F4))),
                const SizedBox(height: 2),
                Text(sub,
                    style: TextStyle(
                        fontSize: 11, color: Colors.white.withValues(alpha: 0.4))),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );

Widget _slider({
  required String label,
  required double value,
  required double min,
  required double max,
  required Future<void> Function(double v) onChanged,
}) =>
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style: const TextStyle(fontSize: 13, color: Color(0xFFCFD6D2))),
            Text('${value.round()}',
                style: TextStyle(
                    fontSize: 12, color: Bubble.accent)),
          ],
        ),
        Slider.adaptive(
          value: value.clamp(min, max),
          min: min,
          max: max,
          activeColor: Bubble.accent,
          onChanged: (v) => onChanged(v),
        ),
      ],
    );

Widget _posPad(VoidCallback onRelease) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('位置（左右上下微调）',
          style: TextStyle(fontSize: 13, color: Color(0xFFCFD6D2))),
      const SizedBox(height: 8),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_left_rounded),
            onPressed: () async {
              await DesktopLyrics.setPos(DesktopLyrics.x - 16, DesktopLyrics.y);
              onRelease();
            },
          ),
          Column(
            children: [
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
                onPressed: () async {
                  await DesktopLyrics.setPos(DesktopLyrics.x, DesktopLyrics.y - 16);
                  onRelease();
                },
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onPressed: () async {
                  await DesktopLyrics.setPos(DesktopLyrics.x, DesktopLyrics.y + 16);
                  onRelease();
                },
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_right_rounded),
            onPressed: () async {
              await DesktopLyrics.setPos(DesktopLyrics.x + 16, DesktopLyrics.y);
              onRelease();
            },
          ),
        ],
      ),
    ],
  );
}
