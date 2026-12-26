import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/builtin_source.dart';
import '../core/secrets.dart';
import '../core/script_text.dart';
import 'apple_source.dart';
import 'lx_client.dart';
import 'musicfree_client.dart';
import 'plugin_parser.dart';
import '../core/models.dart';

/// 音源插件管理：落雪（lx）自定义源 + MusicFree 插件。
/// 支持 URL 导入、本地文件导入、粘贴脚本文本导入。
/// 导入时会做结构校验，只有被判定为合法插件才会写入本地并放行首页。
///
/// **软件不内置任何音源插件**：列表里出现的每一条都来自用户手动导入。
/// 老版本曾预置过一个「究极全塞空壳调试插件」，升级后按名字识别并自动清掉，
/// 免得它在列表里占位、还让人以为播放失败是它导致的。
class PluginManager {
  static const _key = 'bubble_plugins_v1';

  /// 历史调试插件名字里带的关键字：命中即视为残留，加载时删除。
  static const List<String> _debugKeywords = ['究极', '全塞', '空壳', '调试'];

  /// 「汽水·万象」是否在搜索框里露出来（默认显示，填了 key 才有结果）。
  static const _wxKey = 'bubble_wx_source_visible_v1';

  final List<MusicPlugin> _plugins = [];
  bool _loaded = false;
  /// 1.075：默认关闭「汽水·万象」内置音源，改由内置 CIT 插件（带 key）取流。
  // 2026-12-21：用户要求恢复原先取流方式，汽水·万象默认开启。
  bool _wxEnabled = true;

  /// 状态变化（开关 / 增删插件）回调，交给外层重建门禁。
  VoidCallback? onChanged;

  List<MusicPlugin> get plugins => List.unmodifiable(_plugins);
  bool get loaded => _loaded;
  bool get hasPlugin => _plugins.isNotEmpty;
  bool get hasLx => _plugins.any((p) => p.type == 'lx');
  bool get hasMusicFree => _plugins.any((p) => p.type == 'musicfree');

  /// 「汽水·万象」音源开关（默认开）。
  bool get wxEnabled => _wxEnabled;

  Future<void> setWxEnabled(bool v) async {
    if (_wxEnabled == v) return;
    _wxEnabled = v;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_wxKey, v);
    } catch (_) {}
    onChanged?.call();
  }

  /// 当前真正生效的插件（单插件开关打开的那些）。
  List<MusicPlugin> get activePlugins =>
      List.unmodifiable(_plugins.where((p) => p.enabled));

  /// 进入首页的门禁：有启用插件、或「汽水·万象」开启、或压根没导入过插件，
  /// 都放行。
  ///
  /// 2026-11-27：用户要求「关闭全部音源插件，打开万象插件仍可继续播放汽水，
  /// 不受限制、无需重新导入」。万象是 App 内置音源，开启即视为有可用音源，
  /// 不该被门禁挡住；汽水（qs）取流走 CIT / 平台链路，本就不依赖导入插件。
  bool get gatePassed => _plugins.isEmpty ||
      _wxEnabled ||
      _plugins.any((p) => p.enabled);

  /// 单插件开关：只影响这一个插件，其余插件不受牵连。
  Future<void> setEnabled(String id, bool v) async {
    AppleSource.instance.invalidatePluginCache();
    final i = _plugins.indexWhere((p) => p.id == id);
    if (i < 0 || _plugins[i].enabled == v) return;
    _dropMfClient(id);
    _plugins[i] = _plugins[i].copyWith(enabled: v);
    await _persist();
    onChanged?.call();
  }

  /// 一键启用全部（门禁页兜底用）
  Future<void> enableAll() async {
    AppleSource.instance.invalidatePluginCache();
    var changed = false;
    for (var i = 0; i < _plugins.length; i++) {
      if (!_plugins[i].enabled) {
        _plugins[i] = _plugins[i].copyWith(enabled: true);
        changed = true;
      }
    }
    if (!changed) return;
    await _persist();
    onChanged?.call();
  }

  /// 是否 CIT 源。历史版本每次点「导入 CIT」都会生成新 id，堆出多个 lx-cit，
  /// 这里作为统一识别口子，用于去重（导入幂等 + 加载收敛）。
  bool _isCitPlugin(MusicPlugin p) {
    final loc = p.location.toLowerCase();
    final name = p.name.toLowerCase().trim();
    return loc.contains('anime.xisb.cn') || name == 'lx-cit';
  }

  /// CIT 源去重：无论过去导入过多少次，只保留一个。
  /// 保留「最近导入、且已启用」的那条，其余连同本地沙箱一起清掉。
  void _dedupCitPlugins() {
    final idx = <int>[];
    for (var i = 0; i < _plugins.length; i++) {
      if (_isCitPlugin(_plugins[i])) idx.add(i);
    }
    if (idx.length < 2) return;
    MusicPlugin keep = _plugins[idx.first];
    for (final i in idx) {
      final p = _plugins[i];
      final better = p.addedAt > keep.addedAt ||
          (p.addedAt == keep.addedAt && p.enabled && !keep.enabled);
      if (better) keep = p;
    }
    final drop = <MusicPlugin>{};
    for (final i in idx) {
      final p = _plugins[i];
      if (p == keep) continue;
      drop.add(p);
      _dropMfClient(p.id);
      final c = _clients.remove(p.id);
      if (c != null) unawaited(c.dispose());
    }
    _plugins.removeWhere(drop.contains);
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final sp = await SharedPreferences.getInstance();
      // 2026-12-21：恢复默认开启汽水·万象（取消内置 key 后走服务端取流）。
      _wxEnabled = sp.getBool(_wxKey) ?? true;
      final raw = sp.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final arr = jsonDecode(raw);
        if (arr is List) {
          _plugins
            ..clear()
            ..addAll(arr
                .whereType<Map>()
                .map((e) => MusicPlugin.fromJson(e.cast<String, dynamic>())));
        }
      }
    } catch (_) {}
    // 清掉历史版本预置的调试空壳插件（用户自己导入的同名插件不受影响时
    // 也只是被移除，可随时重新导入，不会影响取流）。
    final before = _plugins.length;
    _plugins.removeWhere(
        (p) => _debugKeywords.any((k) => p.name.contains(k)));
    // 云下发的「落雪 Lx / 星海」内置音源已下线：彻底移除，不再自动出现在列表里。
    // 用户通过二维码 / 链接 / 文件手动导入的同类插件（origin != cloud）不受影响。
    _plugins.removeWhere(
        (p) => p.origin == 'cloud' || p.location.startsWith('/xinghai.js'));
    // 收敛历史重复导入的 CIT 源：无论堆了多少个 lx-cit，只保留一个。
    _dedupCitPlugins();
    if (_plugins.length != before) await _persist();
    // 老版本导入的插件没存平台列表（或当时没解析出来），
    // 这里用缓存的脚本文本补一次，插件卡的平台图标才不会空着。
    var backfilled = false;
    for (var i = 0; i < _plugins.length; i++) {
      final p = _plugins[i];
      if (p.sources.isNotEmpty || p.script.isEmpty) continue;
      final probe = parsePlugin(p.script, hint: p.location);
      if (probe == null || probe.sources.isEmpty) continue;
      _plugins[i] = p.copyWith(sources: probe.sources);
      backfilled = true;
    }
    if (backfilled) await _persist();
    // 1.075：内置 CIT 音源插件（含 key），安装即用、免导入。
    // 首次启动 / 用户删掉后自动补回；已存在则不重复添加。
    await _seedBuiltinCit();
    _loaded = true;
  }

  /// 内嵌 CIT 插件的固定 id（保证幂等，用户删掉后仍能恢复）。
  static const _builtinCitId = 'lx_builtin_cit_cn';

  /// 把内置 CIT 脚本登记为启用插件（origin='builtin'，不走云下发清理）。
  Future<void> _seedBuiltinCit() async {
    if (_plugins.any((p) => p.id == _builtinCitId)) return;
    final script = BuiltinSource.citScript;
    final parsed = parsePlugin(script, hint: BuiltinSource.citSourceUrl);
    if (parsed == null) return;
    final p = MusicPlugin(
      id: _builtinCitId,
      name: parsed.name,
      version: parsed.version,
      author: parsed.author,
      type: parsed.type,
      origin: 'builtin',
      location: BuiltinSource.citSourceUrl,
      script: script,
      sources: parsed.sources,
      addedAt: DateTime.now().millisecondsSinceEpoch,
      enabled: true,
    );
    _plugins.insert(0, p);
    await _persist();
    // 后台登记 + 预热，用户点播放即可用（不阻塞首屏）。
    unawaited(() async {
      try {
        await ensurePids();
      } catch (_) {}
    }());
    unawaited(warmUp());
  }

  /// 已登记好、可以立刻用于取流的插件 pid（同步、零等待）。
  List<String> get readyPids => _plugins
      .where((p) => p.enabled && p.type == 'lx' && p.pid.isNotEmpty)
      .map((p) => p.pid)
      .toList();

  Future<List<String>>? _pidTask;

  /// 播放时用：有 pid 立刻给；正在登记就最多等 5 秒，绝不把播放卡死
  /// （插件脚本几百 KB，慢网下上传要十几秒，不能让用户点播放干等）。
  Future<List<String>> pidsForPlayback() async {
    final cur = readyPids;
    if (cur.isNotEmpty) return cur;
    final t = _pidTask;
    if (t == null) return cur;
    try {
      return await t.timeout(const Duration(seconds: 5));
    } catch (_) {
      return readyPids;
    }
  }

  /// 确保已启用插件都在服务端登记过，返回可用的 pid 列表（列表顺序即优先级）。
  ///
  /// 登记过一次就把 pid 记在插件上（持久化），之后取流只传 pid，不再重传
  /// 几百 KB 的脚本。并发调用共享同一个任务，不会重复上传。
  /// 预热本机沙箱：App 启动后后台把「已启用插件」的 QuickJS 跑起来。
  ///
  /// 不预热的话，用户第一次点播放 / 第一次下载时要现场装载脚本 + zlib +
  /// runtime，耗时可能超过取流预算，被判成「插件取不到流」，结果又退回
  /// 服务端那条依赖共享 key 的老链路。这里提前跑好，取流时只剩发请求。
  Future<void> warmUp() async {
    for (final p in _plugins) {
      if (!p.enabled) continue;
      if (p.script.trim().length < 32) continue;
      try {
        if (p.type == 'lx') {
          await clientFor(p);
        } else if (p.type == 'musicfree') {
          await clientForMusicFree(p);
        }
      } catch (_) {}
    }
  }

  Future<List<String>> ensurePids() {
    final running = _pidTask;
    if (running != null) return running;
    final f = _ensurePidsImpl();
    _pidTask = f;
    return f.whenComplete(() {
      _pidTask = null;
    });
  }

  Future<List<String>> _ensurePidsImpl() async {
    final out = <String>[];
    var changed = false;
    for (var i = 0; i < _plugins.length; i++) {
      final p = _plugins[i];
      if (!p.enabled) continue;
      // 服务端插件宿主跑的是落雪（lx）自定义源；MusicFree 插件结构不同。
      if (p.type != 'lx') continue;
      if (p.script.trim().length < 32) continue;
      var pid = p.pid;
      if (pid.isEmpty) {
        final got = await Api.registerPlugin(p.script);
        if (got != null && got.isNotEmpty) {
          pid = got;
          _plugins[i] = p.copyWith(pid: pid);
          changed = true;
        }
      }
      if (pid.isNotEmpty) out.add(pid);
    }
    if (changed) await _persist();
    return out;
  }


  // ------------------------------------------------- 客户端插件执行（本地取流）
  //
  // 导入的落雪脚本以前是上传给服务端宿主跑的，客户端只拿 pid。脚本里的
  // key 过期、服务端抖一下，App 就整个放不出歌。这里改成**脚本在本机跑**：
  // 每份脚本一个 QuickJS 沙箱，取流完全本地完成，不依赖任何服务端 key。

  final Map<String, LxClient> _clients = <String, LxClient>{};
  final Map<String, Future<LxClient?>> _clientTasks = <String, Future<LxClient?>>{};

  /// 某个插件对应的客户端执行器（懒创建、失败缓存 10 秒避免反复重建）。
  Future<LxClient?> clientFor(MusicPlugin p) {
    if (p.type != 'lx' || p.script.trim().length < 16) return Future.value(null);
    final ready = _clients[p.id];
    if (ready != null && ready.isReady) return Future.value(ready);
    final running = _clientTasks[p.id];
    if (running != null) return running;
    final task = () async {
      final old = _clients.remove(p.id);
      if (old != null) unawaited(old.dispose());
      final c = LxClient(script: p.script, label: p.name);
      try {
        await c.init();
        _clients[p.id] = c;
        return c;
      } catch (e) {
        debugPrint('[PluginManager] 「${p.name}」本地沙箱失败：$e');
        unawaited(c.dispose());
        return null;
      }
    }();
    _clientTasks[p.id] = task;
    return task.whenComplete(() {
      _clientTasks.remove(p.id);
    });
  }

  // --------------------------------------------- MusicFree 插件执行（本地）
  //
  // MusicFree 插件是 CommonJS（module.exports），由 prelude 注入的
  // __mfCall / __mfMetaOf 驱动。这里为每个插件维护一个独立沙箱，
  // 让「导入的 MusicFree 插件」真正参与搜索与取流，而不只是显示图标。

  final Map<String, MusicFreeClient> _mfClients = <String, MusicFreeClient>{};
  final Map<String, Future<MusicFreeClient?>> _mfClientTasks =
      <String, Future<MusicFreeClient?>>{};

  Future<MusicFreeClient?> clientForMusicFree(MusicPlugin p) {
    if (p.type != 'musicfree' || p.script.trim().length < 16) {
      return Future.value(null);
    }
    final ready = _mfClients[p.id];
    if (ready != null && ready.isReady) return Future.value(ready);
    final running = _mfClientTasks[p.id];
    if (running != null) return running;
    final task = () async {
      final old = _mfClients.remove(p.id);
      if (old != null) unawaited(old.dispose());
      final c = MusicFreeClient(script: p.script, label: p.name);
      try {
        await c.init();
        _mfClients[p.id] = c;
        return c;
      } catch (e) {
        debugPrint('[PluginManager] 「${p.name}」MusicFree 沙箱失败：$e');
        unawaited(c.dispose());
        return null;
      }
    }();
    _mfClientTasks[p.id] = task;
    return task.whenComplete(() {
      _mfClientTasks.remove(p.id);
    });
  }

  /// 丢弃某个插件的 MusicFree 沙箱（开关切换 / 删除 / 覆盖导入时调用）。
  void _dropMfClient(String id) {
    final c = _mfClients.remove(id);
    if (c != null) unawaited(c.dispose());
    _mfClientTasks.remove(id);
  }

  /// 找到声明了指定音源之一的 MusicFree 客户端。
  Future<MusicFreeClient?> musicFreeDeclaring(List<String> sourceIds) async {
    for (final p in _plugins) {
      if (!p.enabled || p.type != 'musicfree') continue;
      final c = await clientForMusicFree(p);
      if (c == null) continue;
      if (c.declaresAny(sourceIds)) return c;
    }
    return null;
  }

  /// MusicFree 插件本地搜索：第一个声明该 source 的插件来搜。
  /// 返回原始结果（id/title/artist/artwork），由调用方转成 Track。
  Future<List<Map<String, dynamic>>> searchViaMusicFree(
    String source,
    String kw, {
    int page = 1,
  }) async {
    for (final p in _plugins) {
      if (!p.enabled || p.type != 'musicfree') continue;
      final c = await clientForMusicFree(p);
      if (c == null || !c.declaresAny(<String>[source])) continue;
      // v1.04.2：移除搜不到时顺延下一个，只试第一个声明该音源的插件。
      try {
        final r = await c.search(kw, page: page);
        if (r.isNotEmpty) return r;
      } catch (e) {
        debugPrint('[PluginManager] 「${p.name}」MusicFree 搜索失败（不顺延）：$e');
      }
      return const <Map<String, dynamic>>[];
    }
    return const <Map<String, dynamic>>[];
  }

  /// MusicFree 插件本地取流。
  Future<String?> resolveMusicFreeUrl({
    required String source,
    required Map<String, dynamic> item,
    required String quality,
  }) async {
    for (final p in _plugins) {
      if (!p.enabled || p.type != 'musicfree') continue;
      final c = await clientForMusicFree(p);
      if (c == null || !c.declaresAny(<String>[source])) continue;
      // v1.04.2：移除失败顺延，只试第一个声明该音源的启用插件。
      try {
        final url = await c.getMediaSource(item, quality);
        if (url != null && url.isNotEmpty) return url;
      } catch (e) {
        debugPrint('[PluginManager] 「${p.name}」MusicFree 取流失败（不顺延）：$e');
      }
      return null;
    }
    return null;
  }

  /// 找到「声明了指定音源」的客户端执行器（例如 Apple 通道 am / apple）。
  Future<LxClient?> clientDeclaring(List<String> sourceIds) async {
    for (final p in _plugins) {
      if (!p.enabled) continue;
      if (p.type != 'lx') continue;
      final c = await clientFor(p);
      if (c == null) continue;
      for (final id in sourceIds) {
        if (c.sourceById(id) != null) return c;
      }
    }
    return null;
  }

  /// 任一「已启用、能取流」的插件执行器。
  ///
  /// 给 Apple 曲目用：插件没有 am / apple 专用通道时（如 ikun 音源），
  /// 由它用自己的 tx / wy / kg / kw 通道把同一首歌找出来再取流。
  Future<LxClient?> anyStreamClient() async {
    for (final p in _plugins) {
      if (!p.enabled) continue;
      if (p.type != 'lx') continue;
      if (p.script.trim().length < 16) continue;
      final c = await clientFor(p);
      if (c == null || c.sources.isEmpty) continue;
      return c;
    }
    return null;
  }

  /// 客户端本地取流：有插件声明了这个 source 就本地跑，返回直链。  ///
  /// 这是「真正用上导入的音源插件」的入口：不传 pid、不经过服务端，
  /// 脚本里的接口与 key 原样由手机自己使用。
  Future<String?> resolveLocally({
    required String source,
    required Map<String, dynamic> musicInfo,
    required String quality,
  }) async {
    if (_plugins.isEmpty) return null;
    // v1.04.2：移除「失败自动顺延」。只认第一个声明该音源的启用插件：
    // 取到就用，取不到/报错直接返回 null，不再自动试下一个插件。
    for (final p in _plugins) {
      if (!p.enabled || p.type != 'lx') continue;
      final c = await clientFor(p);
      if (c == null) continue;
      if (c.sourceById(source) == null) continue;
      try {
        final url = await c.resolveUrl(
          source: source,
          musicInfo: musicInfo,
          quality: quality,
        );
        if (url != null && url.isNotEmpty) return url;
      } catch (e) {
        debugPrint('[PluginManager] 「${p.name}」落雪取流失败（不顺延）：$e');
      }
      // 已试过当前启用插件，无论成败都不再顺延下一个。
      return null;
    }
    // 落雪插件没有声明该音源 → 才试 MusicFree 插件（同样只试第一个）。
    final mfUrl = await resolveMusicFreeUrl(
      source: source,
      item: musicInfo,
      quality: quality,
    );
    if (mfUrl != null && mfUrl.isNotEmpty) return mfUrl;
    return null;
  }

  /// 这个 source 是否有本地插件声明（决定要不要先试本地）。
  Future<bool> hasLocalSource(String source) async {
    final c = await clientDeclaring(<String>[source]);
    return c != null;
  }

  Future<void> disposeClients() async {
    for (final c in _clients.values) {
      unawaited(c.dispose());
    }
    _clients.clear();
    for (final c in _mfClients.values) {
      unawaited(c.dispose());
    }
    _mfClients.clear();
  }

  Future<void> _persist() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
          _key, jsonEncode(_plugins.map((p) => p.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> add(MusicPlugin p) async {
    AppleSource.instance.invalidatePluginCache();
    _dropMfClient(p.id);
    _plugins.removeWhere((e) => e.id == p.id);
    // CIT 源幂等：再次导入视为「更新同一个源」，先把旧的 CIT 清掉，
    // 避免每点一次就多一个 lx-cit（用户不再需要手动去删重复项）。
    if (_isCitPlugin(p)) {
      final old = _plugins.where(_isCitPlugin).toList();
      for (final e in old) {
        _dropMfClient(e.id);
        final c = _clients.remove(e.id);
        if (c != null) unawaited(c.dispose());
      }
      _plugins.removeWhere(_isCitPlugin);
    }
    _plugins.insert(0, p);
    await _persist();
    onChanged?.call();
  }

  Future<void> remove(String id) async {
    AppleSource.instance.invalidatePluginCache();
    _dropMfClient(id);
    _plugins.removeWhere((e) => e.id == id);
    await _persist();
    onChanged?.call();
  }

  Future<void> clear() async {
    AppleSource.instance.invalidatePluginCache();
    for (final p in _plugins) {
      _dropMfClient(p.id);
    }
    _plugins.clear();
    await _persist();
    onChanged?.call();
  }

  // ---------------------------------------------------------------- 云下发脚本

  /// 云下发脚本入口（已停用，见下方说明）。
  Future<void> ensureCloudScript(String url, String version, String name) async {
    // 云下发的「落雪 Lx / 星海」内置音源已彻底下线。
    // 这里保留空实现以兼容 main.dart 的调用签名：即使服务端仍在下发，也不再
    // 自动导入、不再每次打开 App 都把它显示到音源插件列表里。
    // 用户仍可通过「扫码 / 链接 / 本地文件」自行导入任何音源插件。
  }

  // ---------------------------------------------------------------- 导入入口

  /// 从 URL 导入
  Future<MusicPlugin> importFromUrl(String url) async {
    var target = url.trim();

    // CIT 新源链接（如 https://anime.xisb.cn/kfz）是「取流 API」，返回的是
    // JSON 而非 JS 脚本，直接喂给 parsePlugin 会报「未识别到合法的落雪插件」。
    // 这里把这类链接映射到 CIT 官方落雪脚本地址，让「链接导入」框填它也能
    // 正常导入为可用的 CIT 音源插件（脚本本身仍由官方 /cit/lx/ 提供）。
    final mapped = _citScriptUrl(target);
    if (mapped != null) target = mapped;

    final script = await Api.fetchScript(target);
    if (script == null || script.trim().isEmpty) {
      throw PluginException('脚本下载失败，检查网络或链接是否可直连');
    }
    return importFromScript(script,
        origin: 'url', location: target, hintUrl: url);
  }

  /// 识别 anime.xisb.cn 的 CIT 系列链接（/kfz、/cit、/qps、/cit/lx 等），
  /// 返回官方落雪脚本地址；URL 里若带 key= 就沿用，否则用 App 内置 CIT key。
  /// 非 CIT 链接返回 null（走原样下载）。
  String? _citScriptUrl(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return null;
    final host = u.host.toLowerCase();
    if (!host.contains('anime.xisb.cn')) return null;
    final path = u.path.toLowerCase();
    final isCit = path == '/kfz' ||
        path.startsWith('/kfz/') ||
        path.contains('/cit') ||
        path.contains('/qps');
    if (!isCit) return null;
    // 优先沿用用户 URL 里显式给的 key，避免和内置 key 不一致。
    final key = u.queryParameters['key']?.isNotEmpty == true
        ? u.queryParameters['key']!
        : Secrets.citKey;
    return 'https://anime.xisb.cn/cit/lx/?key=${Uri.encodeComponent(key)}';
  }

  /// 从本地文件导入
  Future<MusicPlugin> importFromFile(File file) async {
    String script;
    try {
      // 第三方脚本常是 GBK / UTF-16 存的，直接 utf8 会整段乱码
      script = decodeScriptBytes(await file.readAsBytes());
    } catch (e) {
      throw PluginException('读取文件失败：$e');
    }
    return importFromScript(script, origin: 'local', location: file.path);
  }

  /// 从粘贴的脚本文本导入
  Future<MusicPlugin> importFromScript(String script,
      {String origin = 'text', String location = '', String? hintUrl}) async {
    final parsed = parsePlugin(script, hint: hintUrl ?? location);
    if (parsed == null) {
      throw PluginException('未识别到合法的落雪（lx）或 MusicFree 插件结构');
    }
    final p = MusicPlugin(
      id: '${parsed.type}_${DateTime.now().millisecondsSinceEpoch}',
      name: parsed.name,
      version: parsed.version,
      author: parsed.author,
      type: parsed.type,
      origin: origin,
      location: location,
      script: script,
      sources: parsed.sources,
      addedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await add(p);
    // 缓存一份脚本，便于离线回看/导出
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/plugin_${p.id}.js');
      await f.writeAsString(script);
    } catch (_) {}
    // 导入后立刻在服务端登记（后台跑），用户接着点播放就能直接走插件。
    unawaited(() async {
      try {
        await ensurePids();
      } catch (_) {}
    }());
    // 同时把新脚本在本机跑起来，取流不必等首次装载。
    unawaited(warmUp());
    return p;
  }
}

class PluginException implements Exception {
  final String message;
  PluginException(this.message);
  @override
  String toString() => message;
}
