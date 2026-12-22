package com.pearsonmedia.seddly.service.auth

import com.pearsonmedia.seddly.data.remote.ApiResponse
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import javax.inject.Inject
import javax.inject.Singleton

@Serializable
data class Session(
    val accessToken: String,
    val refreshToken: String,
    val expiresAt: Long,
    val userId: String,
    val email: String? = null,
    val isAnonymous: Boolean
)

@Serializable
private data class TokenResponse(
    @SerialName("access_token") val accessToken: String,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("expires_in") val expiresIn: Long,
    val user: User
) {
    @Serializable
    data class User(
        val id: String,
        val email: String? = null,
        @SerialName("is_anonymous") val isAnonymous: Boolean = false
    )
}

/**
 * The Supabase identity, following the Identity section of docs/BACKEND_CONTRACT.md.
 *
 * Free users never get one. Pro uses a silent anonymous identity; Pro+ sync
 * needs a Google account. Only a definitive 400 or 401 from the refresh
 * endpoint ends a session: being offline or idle never does.
 */
@Singleton
class AuthService @Inject constructor(
    private val client: SupabaseClient,
    private val storage: SecureStore
) {
    private val mutex = Mutex()
    private var loaded = false
    private val _session = MutableStateFlow<Session?>(null)
    val session: StateFlow<Session?> = _session.asStateFlow()

    /** Reads the stored session. Decryption is slow, so never call this from the main thread's hot path. */
    suspend fun load(): Session? = mutex.withLock { loadLocked() }

    /** The current identity, creating an anonymous one if there is none. */
    suspend fun ensureIdentity(): ApiResult<Session> = mutex.withLock {
        loadLocked()?.let { return ApiResult.Success(it) }
        store(client.send("POST", "auth/v1/signup", token = null, body = "{}"), previous = null)
    }

    /** Exchanges a Google ID token. [rawNonce] is the value whose SHA-256 was given to Google. */
    suspend fun signInWithGoogle(idToken: String, rawNonce: String): ApiResult<Session> = mutex.withLock {
        val body = buildJsonObject {
            put("provider", "google")
            put("id_token", idToken)
            put("nonce", rawNonce)
        }.toString()
        store(
            client.send("POST", "auth/v1/token", token = null, body = body, query = listOf("grant_type" to "id_token")),
            previous = null
        )
    }

    suspend fun signOut() = mutex.withLock { clearLocked() }

    /**
     * Sends a request as the current user. A 401 refreshes the token once and
     * retries; every other failure is returned as it is.
     *
     * With [userId], only as that user: when someone else signs in meanwhile,
     * nothing more is sent, and an answer that still arrives is not handed on.
     */
    suspend fun authorized(
        userId: String? = null,
        send: suspend (token: String) -> ApiResult<ApiResponse>
    ): ApiResult<ApiResponse> {
        val result = authorizedAs(userId, send)
        return if (isStill(userId)) result else ApiResult.Failure(ServiceFailure.SIGNED_OUT)
    }

    /** Whether [userId] is still the one signed in. True without one. */
    fun isStill(userId: String?): Boolean = userId == null || _session.value?.userId == userId

    private suspend fun authorizedAs(
        userId: String?,
        send: suspend (token: String) -> ApiResult<ApiResponse>
    ): ApiResult<ApiResponse> {
        val token = when (val result = accessToken(userId)) {
            is ApiResult.Success -> result.value
            is ApiResult.Failure -> return result
        }
        val first = send(token)
        if (first !is ApiResult.Failure || first.reason != ServiceFailure.SIGNED_OUT) return first
        return when (val refreshed = accessToken(userId, rejected = token)) {
            is ApiResult.Success -> send(refreshed.value)
            is ApiResult.Failure -> refreshed
        }
    }

    private suspend fun accessToken(userId: String?, rejected: String? = null): ApiResult<String> = mutex.withLock {
        if (!client.isConfigured) return ApiResult.Failure(ServiceFailure.NOT_CONFIGURED)
        val current = loadLocked() ?: return ApiResult.Failure(ServiceFailure.SIGNED_OUT)
        if (!isStill(userId)) return ApiResult.Failure(ServiceFailure.SIGNED_OUT)
        // Another caller may have refreshed while this one waited for the lock.
        val stillValid = current.expiresAt - System.currentTimeMillis() > REFRESH_BUFFER_MS
        if (stillValid && current.accessToken != rejected) return ApiResult.Success(current.accessToken)

        val body = buildJsonObject { put("refresh_token", current.refreshToken) }.toString()
        val response = client.send(
            "POST", "auth/v1/token", token = null, body = body, query = listOf("grant_type" to "refresh_token")
        )
        if (response is ApiResult.Failure && (response.status == 400 || response.status == 401)) {
            clearLocked()
            return ApiResult.Failure(ServiceFailure.SIGNED_OUT)
        }
        return when (val stored = store(response, previous = current)) {
            is ApiResult.Success -> ApiResult.Success(stored.value.accessToken)
            is ApiResult.Failure -> stored
        }
    }

    private suspend fun store(response: ApiResult<ApiResponse>, previous: Session?): ApiResult<Session> {
        val tokens = when (response) {
            is ApiResult.Failure -> return response
            is ApiResult.Success -> SupabaseClient.decode(response.value) { decodeFromString<TokenResponse>(it) }
        }
        return when (tokens) {
            is ApiResult.Failure -> tokens
            is ApiResult.Success -> {
                val value = tokens.value
                val session = Session(
                    accessToken = value.accessToken,
                    refreshToken = value.refreshToken,
                    expiresAt = System.currentTimeMillis() + value.expiresIn * 1000,
                    userId = value.user.id,
                    email = value.user.email?.ifBlank { null } ?: previous?.email,
                    isAnonymous = value.user.isAnonymous
                )
                withContext(Dispatchers.IO) {
                    storage.putString(KEY_SESSION, SupabaseClient.json.encodeToString(session))
                }
                loaded = true
                _session.value = session
                ApiResult.Success(session)
            }
        }
    }

    private suspend fun loadLocked(): Session? {
        if (!loaded) {
            _session.value = withContext(Dispatchers.IO) { storage.getString(KEY_SESSION) }?.let { raw ->
                runCatching { SupabaseClient.json.decodeFromString<Session>(raw) }.getOrNull()
            }
            loaded = true
        }
        return _session.value
    }

    private suspend fun clearLocked() {
        withContext(Dispatchers.IO) { storage.remove(KEY_SESSION) }
        loaded = true
        _session.value = null
    }

    private companion object {
        const val KEY_SESSION = "session"
        const val REFRESH_BUFFER_MS = 60_000L
    }
}
