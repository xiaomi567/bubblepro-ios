package com.ikunshare.music.platform.am

import android.content.Context
import android.util.Log
import androidx.media3.datasource.DataSource
import com.google.gson.Gson
import com.google.gson.JsonObject
import com.ikunshare.music.manager.MediaDataSourceBridgeFactory
import com.ikunshare.music.utils.HTTPUtils
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * 气泡水Pro · AppleMusic 客户端解密桥接层。
 *
 * 把坤音(kunyin)的 FairPlay 客户端解密内核（temari + fMP4 重组 + ALAC 解码）
 * 暴露给 Dart：
 *   · prepare(url, adamId, key, quality) -> 组装 PreparedAppleTrack 并缓存，返回 trackKey
 *   · just_audio 播放时用 appleDataSourceFactory(trackKey) 拿到 media3 DataSource.Factory
 *
 * 全程不联网取流以外的任何东西；密钥/模板走 ikun（c.wwwweb.top /music/key）。
 */
object AppleMusicBridge {
    private const val TAG = "BubAppleBridge"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val cache = ConcurrentHashMap<String, PreparedAppleTrack>()
    private var appContext: Context? = null

    fun init(context: Context) {
        appContext = context.applicationContext
    }

    /** 供 just_audio 的 buildDataSourceFactory 判断并注入解密数据源。 */
    fun isAppleKey(trackKey: String?): Boolean =
        trackKey != null && cache.containsKey(trackKey)

    /**
     * 交给 just_audio 的 DataSource.Factory。trackKey 由 prepare 返回。
     * ALAC 档把解密 ALAC 包实时解成 PCM + WAV 头（Android 无系统 ALAC 解码器）；
     * AAC 档直接把解密后的扁平 fMP4 喂给系统解码器。
     */
    fun dataSourceFactory(trackKey: String): DataSource.Factory? {
        val source = cache[trackKey] ?: return null
        return try {
            if (source.init.metadata.isAlac && source.init.metadata.alacCookie != null) {
                val meta = source.init.metadata
                val realFrameLength = source.header.sampleDurations.firstOrNull()?.let { duration ->
                    if (meta.timescale == meta.sampleRate.toLong() || meta.timescale <= 0L) duration
                    else (duration.toDouble() * meta.sampleRate / meta.timescale).toLong()
                }?.coerceIn(1L, 16384L)?.toInt() ?: meta.frameLength.coerceIn(1L, 16384L).toInt()
                val fixedCookie = repairAlacCookie(meta.alacCookie!!, realFrameLength, meta.sampleRate)
                val decoder = AlacNativeTemplate(fixedCookie)
                val reader = source.newReader()
                val pcm = AppleAlacPcmSource(
                    decoder = decoder,
                    sampleOffsets = source.header.sampleOffsets,
                    sampleSizes = source.header.sampleSizes,
                    sampleDurations = source.header.sampleDurations,
                    timescale = meta.timescale,
                    sampleRate = meta.sampleRate,
                    readPacket = { offset, size -> kotlinx.coroutines.runBlocking { reader.read(offset, size) } },
                    onClose = {
                        runCatching { kotlinx.coroutines.runBlocking { reader.close() } }
                        runCatching { source.close() }
                    }
                )
                MediaDataSourceBridgeFactory(pcm)
            } else {
                AppleDataSourceFactory { source.newReader() }
            }
        } catch (e: Throwable) {
            Log.e(TAG, "创建 Apple 数据源失败: ${e.message}", e)
            null
        }
    }

    /// Dart 传来的 templates 是 List<Map>，每项 {uri, tpl:{ctx,state,...}}。
    /// MethodChannel 解码后是 List<*> / Map<*, *>，用 Gson 统一转成 JsonObject。
    private fun parsePresetTemplates(raw: List<*>?): Map<String, JsonObject> {
        if (raw.isNullOrEmpty()) return emptyMap()
        val gson = Gson()
        val out = LinkedHashMap<String, JsonObject>()
        for (item in raw) {
            val map = item as? Map<*, *> ?: continue
            val uri = map["uri"] as? String ?: continue
            if (uri.isEmpty()) continue
            val tpl = map["tpl"] ?: continue
            val json = try {
                gson.toJsonTree(tpl).asJsonObject
            } catch (e: Throwable) {
                Log.w(TAG, "配套模板 tpl 转换失败: ${e.message}")
                continue
            }
            out[uri] = json
        }
        return out
    }

    fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "prepare" -> {
                val url = call.argument<String>("url")
                val adamId = call.argument<String>("adamId")
                val key = call.argument<String>("key")
                val quality = call.argument<String>("quality") ?: "320k"
                if (url.isNullOrEmpty() || adamId.isNullOrEmpty() || key.isNullOrEmpty()) {
                    result.error("ARG", "url/adamId/key 不能为空", null)
                    return
                }
                AppleTemplateLoader.DEFAULT_KEY = key
                // CIT 随 m3u8 一起返回的配套模板：keyUri -> tpl。
                // 这些 ctx/state/contentKey 与 m3u8 同一次请求生成，必须优先用，
                // 否则去 ikun 二次请求拿到的模板 contentKey 不同 → 解密出噪声 → 无声。
                val preset = parsePresetTemplates(call.argument<List<*>>("templates"))
                if (preset.isNotEmpty()) {
                    Log.i(TAG, "使用 CIT 配套模板 ${preset.size} 份: ${preset.keys}")
                }
                val trackKey = UUID.randomUUID().toString()
                scope.launch {
                    try {
                        val spec = AppleAudioSpec(
                            url = url,
                            adamId = adamId,
                            keyEndpoint = "/music/key"
                        )
                        val preparer = AppleTrackPreparer(
                            templateLoader = AppleTemplateLoader(
                                factory = { TemariTemplate(it) },
                                authst = { key },
                                preset = preset
                            ),
                            cache = null // 无损档不缓存；AAC 档缓存交给上层，这里简化为不缓存
                        )
                        val source = preparer.prepare(spec)
                        if (source !is PreparedAppleTrack) {
                            result.error("PREPARE", "未得到可播放曲目", null)
                            return@launch
                        }
                        cache[trackKey] = source
                        val meta = source.init.metadata
                        result.success(mapOf(
                            "trackKey" to trackKey,
                            "isAlac" to meta.isAlac,
                            "sampleRate" to meta.sampleRate,
                            "channels" to if (meta.isAlac) {
                                runCatching { AlacNativeTemplate(repairAlacCookie(meta.alacCookie!!, 4096, meta.sampleRate)).use { it.channels } }.getOrDefault(2)
                            } else 2,
                            "durationUs" to (source.header.trackDuration * 1_000_000L / meta.timescale.coerceAtLeast(1L))
                        ))
                    } catch (e: Throwable) {
                        Log.e(TAG, "prepare 失败: ${e.message}", e)
                        result.error("PREPARE", e.message ?: "准备失败", null)
                    }
                }
            }
            "release" -> {
                val trackKey = call.argument<String>("trackKey")
                if (trackKey != null) {
                    cache.remove(trackKey)?.let { runCatching { it.close() } }
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }
}
