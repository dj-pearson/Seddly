package com.pearsonmedia.seddly.service.account

import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import com.pearsonmedia.seddly.service.DataWipeService
import com.pearsonmedia.seddly.service.WipeStep
import com.pearsonmedia.seddly.service.auth.AuthService
import kotlinx.serialization.Serializable
import javax.inject.Inject
import javax.inject.Singleton

/** Deletes the account on the server and then everything on this phone. */
@Singleton
class AccountDeletionService @Inject constructor(
    private val client: SupabaseClient,
    private val auth: AuthService,
    private val wipe: DataWipeService
) {
    @Serializable
    private data class Response(val deleted: Boolean)

    /**
     * Local data is touched only after the server confirmed that nothing is
     * left there. On success, holds what could not be removed from the phone.
     */
    suspend fun deleteAccount(): ApiResult<Set<WipeStep>> {
        val response = auth.authorized { token -> client.send("DELETE", "functions/v1/delete-account", token) }
        val answer = when (response) {
            is ApiResult.Failure -> return response
            is ApiResult.Success -> SupabaseClient.decode(response.value) { decodeFromString<Response>(it) }
        }
        return when {
            answer is ApiResult.Failure -> answer
            answer is ApiResult.Success && answer.value.deleted -> ApiResult.Success(wipe.wipe())
            else -> ApiResult.Failure(ServiceFailure.SERVICE_UNAVAILABLE)
        }
    }
}
