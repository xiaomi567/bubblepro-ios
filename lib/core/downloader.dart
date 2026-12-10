import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// 下载设置：目录 / 格式 / 是否内嵌封面歌词。
///
/// 成品格式默认 m4a：源是 MP3 / FLAC 也统一转 m4a 容器
/// （FLAC → ALAC 无损、AAC → 直接复用、MP3 → AAC 256K）；
/// 另留一个「MP3 备用」档，给只认 mp3 的老车机 / 播放器。
class DlConfig {
  static const _kDir = 'bubble_dl_dir';
  static const _kFmt = 'bubble_dl_fmt';
  static const _kEmbed = 'bubble_dl_embed';
  static const _kNameTpl = 'bubble_dl_name_tpl';

  /// 文件名模板支持的占位符（下载时逐个替换）：
  ///  %t 歌曲名 / %s 歌手 / %a 专辑 / %u 平台 / %q 音质 / %d 日期
  static const nameTokens = <String, String>{
    '%t': '歌曲名称',
    '%s': '歌手',
    '%a': '专辑',
    '%u': '平台',
    '%q': '音质',
    '%d': '日期',
  };
  static const defaultNameTpl = '%s-%t';

  /// 用户选择的目录；空串 = 用默认（外部存储/ Music / 气泡水Pro）
  static String dir = '';
  static String format = 'm4a';
  static bool embed = true;
  /// 下载文件名模板；空串回退默认 %s-%t。
  static String nameTemplate = defaultNameTpl;

  static Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      dir = sp.getString(_kDir) ?? '';
      format = sp.getString(_kFmt) ?? 'm4a';
      // 只认两种：m4a（默认）与 mp3（备用，给老车机 / 只认 mp3 的播放器）
      if (format != 'mp3') format = 'm4a';
      embed = sp.getBool(_kEmbed) ?? true;
      final tpl = sp.getString(_kNameTpl) ?? '';
      nameTemplate = tpl.trim().isEmpty ? defaultNameTpl : tpl;
    } catch (_) {}
  }

  static Future<void> save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      if (dir.isEmpty) {
        await sp.remove(_kDir);
      } else {
        await sp.setString(_kDir, dir);
      }
      await sp.setString(_kFmt, format);
      await sp.setBool(_kEmbed, embed);
      await sp.setString(_kNameTpl, nameTemplate);
    } catch (_) {}
  }

  /// 按模板把占位符替换成实际值；未做任何替换（模板为空/非法）时回退默认。
  static String formatName({
    required String title,
    required String artist,
    required String album,
    required String platform,
    required String quality,
    String? template,
  }) {
    var tpl = (template ?? nameTemplate).trim();
    if (tpl.isEmpty) tpl = defaultNameTpl;
    final now = DateTime.now();
    final date = '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}';
    final qName = <String, String>{
      'standard': '标准', 'higher': '较高', 'highest': '超高',
      'lossless': '无损', 'hi_res': '录音室', 'master': '母带',
      'atmos': '全景声', 'spatial': '空间音频', 'dts': 'DTS',
      'alac': '无损', 'aac256': '高品',
    }[quality] ?? quality;
    tpl = tpl
        .replaceAll('%t', title)
        .replaceAll('%s', artist.isEmpty ? '未知歌手' : artist)
        .replaceAll('%a', album.isEmpty ? '未知专辑' : album)
        .replaceAll('%u', platform.isEmpty ? '未知平台' : platform)
        .replaceAll('%q', qName)
        .replaceAll('%d', date);
    return tpl.trim().isEmpty ? defaultNameTpl : tpl;
  }

  /// 默认目录：优先公共 Music（车机能扫到），建不出来再退回应用目录
  static Future<String> defaultDir() async {
    final root = await _externalRoot();
    return '$root/Music/气泡水Pro';
  }

  static Future<String> _externalRoot() async {
    try {
      final d = await getExternalStorageDirectory();
      if (d != null) {
        // /storage/emulated/0/Android/data/<pkg>/files → /storage/emulated/0
        final p = d.path;
        final i = p.indexOf('/Android/');
        if (i > 0) return p.substring(0, i);
        return p;
      }
    } catch (_) {}
    final doc = await getApplicationDocumentsDirectory();
    return doc.parent.path;
  }

  /// 生效目录（确保存在）
  static Future<Directory> ensureDir() async {
    final target = dir.trim().isEmpty ? await defaultDir() : dir.trim();
    var d = Directory(target);
    try {
      if (!await d.exists()) await d.create(recursive: true);
      // 真正写一个探针文件，确认不是「建得出来但写不进去」
      final probe = File('${d.path}/.bw_write_test');
      await probe.writeAsString('ok');
      await probe.delete();
      return d;
    } catch (_) {
      final fallback = Directory(
          '${(await getApplicationDocumentsDirectory()).path}/气泡水下载');
      if (!await fallback.exists()) await fallback.create(recursive: true);
      return fallback;
    }
  }
}

/// 歌曲下载：成品落到用户选的文件夹，可选内嵌封面 / 歌词 / 翻译。
class Downloader {
  static String _safe(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), '_').trim();

  /// 下载并返回本地文件路径；失败抛异常由调用方提示。
  ///
  /// [onStage] 用来把「取流 / 转码 / 落盘」阶段给 UI 显示，
  /// [onProgress] 只在直连下载时有意义（转码是服务端完成的）。
  static Future<String> download(
    Track t,
    String quality, {
    /// 灰歌专用：汽水取不到流，改去其它音源按「歌名 + 歌手」找整首
    bool fallback = false,
    void Function(int received, int? total)? onProgress,
    void Function(String stage)? onStage,

    /// 真正取到流的来源（tx / wy / kg / qs），UI 用来显示「来自网易云」
    void Function(String source, String quality)? onSource,
  }) async {
    String? url;
    // 灰歌兜底时，歌词必须跟着「实际取流的那个源」走，
    // 否则会拿到汽水那边对不上时间的歌词，出现整段错乱。
    var fbLyric = '';
    var fbTrans = '';
    var fbSource = '';
    if (fallback) {
      onStage?.call('正在其它音源找这首歌…');
      final fb = await Api.fallbackAudio(
        name: t.name,
        artist: t.artist,
        quality: quality,
      );
      if (fb == null) {
        throw '其它音源也没找到这首歌，换个关键词或稍后再试';
      }
      url = fb.url;
      fbLyric = fb.lyric;
      fbTrans = fb.translation;
      fbSource = fb.source;
      onSource?.call(fb.source, fb.quality);
    } else {
      onStage?.call('正在获取音频地址…');
      // 下载通道：服务端会为无损档放开真 FLAC（播放仍封顶 320k）。
      url = await Api.audioUrlOf(t, quality, forDownload: true)
          .timeout(const Duration(seconds: 45), onTimeout: () => null);
      if (url == null || url.isEmpty) {
        // 汽水灰歌常常就是取不到流：自动改走其它音源兜底
        onStage?.call('汽水取不到，正在其它音源找…');
        final fb = await Api.fallbackAudio(
          name: t.name,
          artist: t.artist,
          quality: quality,
        );
        url = fb?.url;
        fbLyric = fb?.lyric ?? '';
        fbTrans = fb?.translation ?? '';
        fbSource = fb?.source ?? '';
        if (url == null || url.isEmpty) throw '这首歌暂时取不到下载地址';
        onSource?.call(fbSource, fb?.quality ?? quality);
      }
    }

    final dir = await DlConfig.ensureDir();
    // 平台中文名（模板 %u 用）；取实际取流来源，灰歌兜底时跟随兜底源。
    const platName = <String, String>{
      'qs': '汽水', 'sd': '汽水', 'qishui': '汽水',
      'tx': 'QQ音乐', 'qq': 'QQ音乐',
      'wy': '网易云', 'netease': '网易云',
      'kg': '酷狗', 'kugou': '酷狗',
      'apple': 'Apple Music', 'am': 'Apple Music',
    };
    final rawSource = fbSource.isNotEmpty ? fbSource : t.source;
    final plat = platName[rawSource] ?? rawSource;
    final rawName = DlConfig.formatName(
      title: t.name,
      artist: t.artist,
      album: t.album,
      platform: plat,
      quality: quality,
    );
    // 模板可能带子目录（如 "歌手/歌曲名"），逐段清理后拼回路径。
    final name = rawName
        .split('/')
        .map((seg) => _safe(seg))
        .where((seg) => seg.isNotEmpty)
        .join('/');
    // 若模板带子目录，确保子目录存在。
    var outDir = dir;
    final slash = name.lastIndexOf('/');
    if (slash > 0) {
      outDir = Directory('${dir.path}/${name.substring(0, slash)}');
      if (!await outDir.exists()) await outDir.create(recursive: true);
    }
    final baseName = slash > 0 ? name.substring(slash + 1) : name;

    // 臻品母带 / Master 母带（192kHz/24bit 或 96kHz/24bit，单曲 100~250MB）：
    // 直接流式落盘。
    //   · 不经过服务端转码：这种体积再走 /dl/encode 既慢又容易顶到超时
    //     （表现就是「获取下载链接失败」）；
    //   · 不重编码、不二次封装：原样保存真母带 FLAC，音质零损失。
    // 若上游给的不是 FLAC（个别源 hi_res 回 m4a），仍走下面的转码通道。
    final urlPath = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    final isBigFlac = (quality == 'master' || quality == 'hi_res') &&
        !urlPath.endsWith('.m4a') &&
        !urlPath.endsWith('.mp3') &&
        !urlPath.endsWith('.aac');
    if (isBigFlac) {
      onStage?.call(quality == 'master'
          ? '正在下载臻品母带原文件…'
          : '正在下载 Master 母带原文件…');
      final file = File('${outDir.path}/$baseName.flac');
      final tmp = File('${file.path}.part');
      final sink = tmp.openWrite();
      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.userAgentHeader,
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36');
        final resp = await req.close();
        if (resp.statusCode >= 400) {
          throw '母带直链已失效（${resp.statusCode}），请重试';
        }
        final total = resp.contentLength;
        var got = 0;
        await for (final chunk in resp) {
          sink.add(chunk);
          got += chunk.length;
          onProgress?.call(got, total > 0 ? total : null);
        }
        await sink.flush();
        await sink.close();
        client.close();
        if (got < 1024 * 1024) throw '母带文件异常（仅 ${got ~/ 1024} KB）';
        if (await file.exists()) await file.delete();
        return (await tmp.rename(file.path)).path;
      } catch (e) {
        try {
          await sink.close();
        } catch (_) {}
        client.close();
        if (await tmp.exists()) {
          try {
            await tmp.delete();
          } catch (_) {}
        }
        rethrow;
      }
    }

    // 成品格式策略：
    //  · 无损档 + M4A → 服务端 FLAC 转 ALAC 无损，塞进 .m4a；
    //  · 无损档 + MP3 → MP3 容器根本装不下真无损（物理上限 320k，约 6-9MB），
    //    改走服务端 copy 通道，把真 FLAC 源原样封装成 .flac（约 30MB+），
    //    这才是用户要的「无损」。扩展名以服务端返回的 r.ext 为准。
    //  · 非无损档维持原样：M4A 档转 m4a 容器，MP3 档转 320k mp3。
    final toMp3 = DlConfig.format == 'mp3';
    // Master 母带（Hi-Res）也算无损级：mp3 选项下同样走 copy 保留 FLAC。
    final lossless = quality == 'lossless' || quality == 'hi_res';
    final reqFormat = lossless ? (toMp3 ? 'copy' : 'm4a')
                               : (toMp3 ? 'mp3' : 'm4a');
    onStage?.call(lossless
        ? (toMp3 ? '正在封装无损 FLAC 并写入封面歌词…'
                 : '正在转成 ALAC 无损 M4A 并写入封面歌词…')
        : (toMp3 ? '正在转成 MP3 320K 并写入封面歌词…'
                 : '正在转成 M4A 并写入封面歌词…'));
    // 灰歌用兜底源的歌词；普通歌曲才去汽水取逐字歌词
    var lyric = fbLyric;
    var trans = fbTrans;
    if (DlConfig.embed && lyric.trim().isEmpty) {
      try {
        final rich = await Api.lyricRich(t);
        lyric = rich.content;
        trans = rich.translation;
        if (lyric.isEmpty) lyric = await Api.lyricFor(t);
      } catch (_) {}
    }
    final r = await Api.encodeDownload(
      url: url,
      title: t.name,
      artist: t.artist,
      album: t.album,
      cover: DlConfig.embed ? t.cover : '',
      lyric: DlConfig.embed ? lyric : '',
      trans: DlConfig.embed ? trans : '',
      format: reqFormat,
    );
    if (r == null) throw '成品处理失败，稍后再试';
    // 扩展名以服务端实际返回的为准：无损档 mp3 选项会产出 .flac。
    final ext = r.ext.isEmpty ? (toMp3 ? 'mp3' : 'm4a') : r.ext;
    final file = File('${outDir.path}/$baseName.$ext');
    onStage?.call('正在写入文件…');
    final tmp = File('${file.path}.part');
    await tmp.writeAsBytes(r.bytes, flush: true);
    if (await file.exists()) await file.delete();
    return (await tmp.rename(file.path)).path;
  }
}
