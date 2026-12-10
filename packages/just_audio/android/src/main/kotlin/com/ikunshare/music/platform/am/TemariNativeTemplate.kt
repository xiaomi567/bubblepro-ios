package com.ikunshare.music.platform.am

import com.google.gson.JsonObject

class TemariTemplate(json: String) : AppleSampleDecryptor {
    constructor(data: JsonObject) : this(data.toString())

    private var handle = nativeCreate(json.toByteArray(Charsets.UTF_8)).also {
        require(it != 0L) { "Temari 密钥模板无效" }
    }

    @Synchronized
    override fun decrypt(sample: ByteArray): ByteArray {
        check(handle != 0L) { "Temari 模板已关闭" }
        return nativeDecrypt(handle, sample)
    }

    @Synchronized
    override fun close() {
        if (handle != 0L) {
            nativeDestroy(handle)
            handle = 0L
        }
    }

    private external fun nativeCreate(json: ByteArray): Long
    private external fun nativeDecrypt(handle: Long, sample: ByteArray): ByteArray
    private external fun nativeDestroy(handle: Long)

    companion object {
        init {
            // libTemariJni.so 通过 DT_NEEDED 依赖 libc++_shared.so（std::__ndk1::call_once）。
            // 真机上若 linker 未能从 nativeLibraryDir 自动解析，会抛 UnsatisfiedLinkError，
            // 导致 AAC 档解密模板创建失败 → 客户端解密整条路失效 → 播放不出声。
            // 显式先加载运行库，确保 TemariJni 能加载成功。重复 loadLibrary 是安全的。
            try { System.loadLibrary("c++_shared") } catch (_: Throwable) {}
            System.loadLibrary("temari")
            System.loadLibrary("TemariJni")
        }
    }
}
