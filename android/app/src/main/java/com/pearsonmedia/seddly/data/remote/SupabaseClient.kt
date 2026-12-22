package com.pearsonmedia.seddly.data.remote

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

data class ApiResponse(val status: Int, val body: String, val retryAfterSeconds: Long?) {
    val isSuccessful: Boolean get() = status in 200..299
}

/** Headers, status mapping and cancellation for every Supabase request. Knows nothing about sessions. */
@Singleton
class SupabaseClient @Inject constructor(
    private val config: BackendConfig,
    private val http: OkHttpClient
) {
    val isConfigured: Boolean get() = config.isConfigured

    /** Null when the build carries no backend settings. */
    fun url(path: String, query: List<Pair<String, String>> = emptyList()): HttpUrl? {
        if (!config.isConfigured) return null
        val builder = "${config.supabaseUrl}/$path".toHttpUrlOrNull()?.newBuilder() ?: return null
        query.forEach { (name, value) -> builder.addQueryParameter(name, value) }
        return builder.build()
    }

    /**
     * @param token the user's access token, or null for the sign-in endpoints.
     *   The anon key goes in `apikey` only and is never a Bearer token.
     */
    suspend fun send(
        method: String,
        path: String,
        token: String?,
        body: String? = null,
        query: List<Pair<String, String>> = emptyList(),
        headers: Map<String, String> = emptyMap(),
        timeoutSeconds: Long = 60
    ): ApiResult<ApiResponse> {
        val url = url(path, query) ?: return ApiResult.Failure(ServiceFailure.NOT_CONFIGURED)
        val request = Request.Builder()
            .url(url)
            .method(method, body?.toRequestBody(JSON_TYPE))
            .header("apikey", config.anonKey)
            .header("Accept", "application/json")
            .header("X-Request-ID", UUID.randomUUID().toString())
            .apply {
                if (token != null) header("Authorization", "Bearer $token")
                headers.forEach { (name, value) -> header(name, value) }
            }
            .build()
        val response = try {
            http.newCall(request).apply { timeout().timeout(timeoutSeconds, TimeUnit.SECONDS) }.await()
        } catch (_: IOException) {
            return ApiResult.Failure(ServiceFailure.OFFLINE)
        }
        return if (response.isSuccessful) {
            ApiResult.Success(response)
        } else {
            ApiResult.Failure(
                ServiceFailure.fromResponse(response.status, field(response.body, "error")),
                response.retryAfterSeconds,
                takenId = if (field(response.body, "message") == "id_taken") field(response.body, "details") else null,
                status = response.status
            )
        }
    }

    private fun field(body: String, name: String): String? = try {
        ((json.parseToJsonElement(body) as? JsonObject)?.get(name) as? JsonPrimitive)?.contentOrNull
    } catch (_: SerializationException) {
        null
    }

    companion object {
        private val JSON_TYPE = "application/json; charset=utf-8".toMediaType()

        val json = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
            explicitNulls = true
        }

        /** Runs [decode] and turns a malformed body into a failure instead of an empty result. */
        inline fun <T> decode(response: ApiResponse, decode: Json.(String) -> T): ApiResult<T> = try {
            ApiResult.Success(json.decode(response.body))
        } catch (_: IllegalArgumentException) {
            ApiResult.Failure(ServiceFailure.BAD_RESPONSE)
        }
    }
}

private suspend fun Call.await(): ApiResponse = withContext(Dispatchers.IO) {
    suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation { cancel() }
        enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                val result = runCatching {
                    response.use {
                        ApiResponse(it.code, it.body?.string().orEmpty(), it.header("Retry-After")?.trim()?.toLongOrNull())
                    }
                }
                if (continuation.isActive) {
                    result.fold(continuation::resume, continuation::resumeWithException)
                }
            }
        })
    }
}
