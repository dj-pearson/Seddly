package com.pearsonmedia.seddly.data.remote

import androidx.annotation.StringRes
import com.pearsonmedia.seddly.R

/**
 * Why a network or capture step did not finish. Stored with queued items,
 * shown to the user, and used to decide whether trying again can help.
 * Same cases as ServiceFailure on iOS.
 */
enum class ServiceFailure(
    /** The app may retry by itself. The rest wait for the user. */
    val retriesAutomatically: Boolean,
    @StringRes val message: Int
) {
    OFFLINE(true, R.string.failure_offline),
    SIGNED_OUT(true, R.string.failure_signed_out),
    SUBSCRIPTION_REQUIRED(false, R.string.failure_subscription_required),
    RATE_LIMITED(true, R.string.failure_rate_limited),
    SERVICE_UNAVAILABLE(true, R.string.failure_service_unavailable),
    INVALID_REQUEST(false, R.string.failure_invalid_request),
    BAD_RESPONSE(true, R.string.failure_bad_response),
    NOT_CONFIGURED(false, R.string.failure_not_configured),
    UNREADABLE_IMAGE(true, R.string.failure_unreadable_image),
    PHOTO_UNAVAILABLE(false, R.string.failure_photo_unavailable);

    companion object {
        fun fromName(name: String?): ServiceFailure? = entries.firstOrNull { it.name == name }

        fun fromResponse(status: Int, code: String?): ServiceFailure = when (code) {
            "unauthorized" -> SIGNED_OUT
            "subscription_required" -> SUBSCRIPTION_REQUIRED
            "invalid_request" -> INVALID_REQUEST
            "rate_limited" -> RATE_LIMITED
            "ai_unavailable", "internal" -> SERVICE_UNAVAILABLE
            else -> when (status) {
                401 -> SIGNED_OUT
                403 -> SUBSCRIPTION_REQUIRED
                408, 429 -> RATE_LIMITED
                in 500..599 -> SERVICE_UNAVAILABLE
                in 400..499 -> INVALID_REQUEST
                else -> BAD_RESPONSE
            }
        }
    }
}

sealed interface ApiResult<out T> {
    data class Success<T>(val value: T) : ApiResult<T>
    data class Failure(
        val reason: ServiceFailure,
        val retryAfterSeconds: Long? = null,
        /** The pushed row whose id belongs to another account. It needs a new id. */
        val takenId: String? = null,
        /** The HTTP status, or null when no answer arrived. */
        val status: Int? = null
    ) : ApiResult<Nothing>
}

inline fun <T, R> ApiResult<T>.map(transform: (T) -> R): ApiResult<R> = when (this) {
    is ApiResult.Success -> ApiResult.Success(transform(value))
    is ApiResult.Failure -> this
}
