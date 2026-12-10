import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// 收藏的汽水歌单 / 榜单（只存元信息，打开时再拉曲目）。
class RecStore extends ChangeNotifier {
  RecStore._();
  static final RecStore instance = RecStore._();

  static const _key = 'bubble_rec_collected_v1';

  final List<RecPlaylist> _items = [];
  bool _loaded = false;

  List<RecPlaylist> get items => List.unmodifiable(_items);
  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final arr = jsonDecode(raw);
        if (arr is List) {
          for (final e in arr.whereType<Map>()) {
            _items.add(RecPlaylist.fromJson(e.cast<String, dynamic>()));
          }
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  bool isCollected(String id) => _items.any((e) => e.id == id);

  Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
          _key, jsonEncode(_items.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  /// 收藏 / 取消收藏，返回 true = 现在已收藏
  Future<bool> toggle(RecPlaylist p) async {
    final i = _items.indexWhere((e) => e.id == p.id);
    if (i >= 0) {
      _items.removeAt(i);
      notifyListeners();
      await _save();
      return false;
    }
    _items.insert(0, p);
    notifyListeners();
    await _save();
    return true;
  }

  Future<void> remove(String id) async {
    _items.removeWhere((e) => e.id == id);
    notifyListeners();
    await _save();
  }

  /// 旧收藏兜底修正：确认某条其实是汽水榜单后，回写标记，
  /// 以后打开就不用再试错一次歌单接口。
  Future<void> markChart(String id) async {
    final i = _items.indexWhere((e) => e.id == id);
    if (i < 0) return;
    final it = _items[i];
    if (it.isChart) return;
    _items[i] = RecPlaylist(
      id: it.id,
      name: it.name,
      cover: it.cover,
      count: it.count,
      desc: it.desc,
      owner: it.owner,
      source: it.source,
      isChart: true,
    );
    notifyListeners();
    await _save();
  }
}
