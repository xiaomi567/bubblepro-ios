import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// 一条播放历史：歌 + 最后一次播放的时间。
class HistoryEntry {
  final Track track;
  final int at;

  const HistoryEntry(this.track, this.at);

  Map<String, dynamic> toJson() => {'t': track.toJson(), 'at': at};

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        Track.fromJson(((j['t'] as Map?) ?? const {}).cast<String, dynamic>()),
        (j['at'] as num?)?.toInt() ?? 0,
      );
}

/// 播放历史：只存本机，最多 300 条，同一首重复播放只更新时间并提到最前。
class HistoryStore extends ChangeNotifier {
  HistoryStore._();
  static final HistoryStore instance = HistoryStore._();

  static const _key = 'bubble_play_history';
  static const _max = 300;

  final List<HistoryEntry> _items = [];
  bool _loaded = false;

  List<HistoryEntry> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final arr = jsonDecode(raw);
        if (arr is List) {
          for (final e in arr.whereType<Map>()) {
            _items.add(HistoryEntry.fromJson(e.cast<String, dynamic>()));
          }
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
          _key, jsonEncode(_items.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  /// 起播时记一笔。同一首歌（同源同 id）不会刷出一堆重复项。
  Future<void> record(Track t) async {
    await load();
    if (t.id.isEmpty) return;
    final key = '${t.source}:${t.id}';
    final at = DateTime.now().millisecondsSinceEpoch;
    _items.removeWhere((e) => '${e.track.source}:${e.track.id}' == key);
    _items.insert(0, HistoryEntry(t, at));
    if (_items.length > _max) _items.removeRange(_max, _items.length);
    notifyListeners();
    await _save();
  }

  Future<void> removeAt(int i) async {
    if (i < 0 || i >= _items.length) return;
    _items.removeAt(i);
    notifyListeners();
    await _save();
  }

  Future<void> clear() async {
    _items.clear();
    notifyListeners();
    await _save();
  }

  /// 今天 / 昨天 / 更早，历史页分组用。
  static String dayLabel(int ms) {
    if (ms <= 0) return '更早';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return '今天';
    if (diff == 1) return '昨天';
    if (diff < 7) return '$diff 天前';
    return '${d.month} 月 ${d.day} 日';
  }
}
