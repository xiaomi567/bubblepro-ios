package com.ikunshare.music.utils

import com.google.gson.Gson
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume

/**
 * 气泡水Pro 精简版 HTTP 工具：只提供坤音 AppleMusic 解密内核所需的
 * getCancellable / postCancellable / get，接口与原项目保持一致。
 */
data class HTTPResponse(
    val status: Int,
    val body: String?,
    val bodyBytes: ByteArray?,
    val headers: Map<String, String>
) {
    val isSuccessful: Boolean get() = status in 200..299

    fun <T> json(clazz: Class<T>): T? = try {
        Gson().fromJson(body, clazz)
    } catch (_: Exception) {
        null
    }
}

object HTTPUtils {
    private val gson = Gson()
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
    private val cancellableClient = client.newBuilder().callTimeout(30, TimeUnit.SECONDS).build()
    private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

    suspend fun getCancellable(url: String, headers: Map<String, String>? = null): HTTPResponse {
        val request = Request.Builder().url(url)
        headers?.forEach { (k, v) -> request.addHeader(k, v) }
        return executeCancellable(request.build())
    }

    suspend fun postCancellable(
        url: String,
        headers: Map<String, String>? = null,
        body: Any? = null
    ): HTTPResponse {
        val request = Request.Builder().url(url)
        headers?.forEach { (k, v) -> request.addHeader(k, v) }
        val requestBody = when (body) {
            is String -> body.toRequestBody(null)
            is ByteArray -> body.toRequestBody(null)
            null -> "".toRequestBody(null)
            else -> gson.toJson(body).toRequestBody(JSON_MEDIA_TYPE)
        }
        return executeCancellable(request.post(requestBody).build())
    }

    fun get(url: String, headers: Map<String, String>? = null): HTTPResponse {
        val request = Request.Builder().url(url)
        headers?.forEach { (k, v) -> request.addHeader(k, v) }
        val call = client.newCall(request.build())
        return try {
            call.execute().use { response ->
                val bytes = response.body!!.bytes()
                HTTPResponse(response.code, String(bytes, Charsets.UTF_8), null, emptyMap())
            }
        } catch (e: IOException) {
            HTTPResponse(0, e.message, null, emptyMap())
        }
    }

    private suspend fun executeCancellable(
        request: Request,
        includeText: Boolean = true
    ): HTTPResponse = suspendCancellableCoroutine { continuation ->
        val call = cancellableClient.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resume(HTTPResponse(0, e.message, null, emptyMap()))
            }

            override fun onResponse(call: Call, response: Response) {
                val result = try {
                    response.use {
                        val bytes = it.body!!.bytes()
                        val text = if (includeText) String(bytes, Charsets.UTF_8) else null
                        HTTPResponse(it.code, text, null, emptyMap())
                    }
                } catch (failure: IOException) {
                    HTTPResponse(0, failure.message, null, emptyMap())
                }
                if (continuation.isActive) continuation.resume(result)
            }
        })
    }
}
