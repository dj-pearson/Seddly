package com.pearsonmedia.seddly.service.auth

import android.app.Activity
import android.util.Base64
import android.util.Log
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.android.libraries.identity.googleid.GoogleIdTokenParsingException
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.BackendConfig
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import java.security.MessageDigest
import java.security.SecureRandom
import javax.inject.Inject
import javax.inject.Singleton

sealed interface SignInResult {
    data object SignedIn : SignInResult
    data object Cancelled : SignInResult

    /** No Google account on this device. */
    data object NoAccount : SignInResult

    /** Google's own screen failed. */
    data object GoogleFailed : SignInResult
    data class ServerFailed(val reason: ServiceFailure) : SignInResult
}

/** Google sign-in through Credential Manager. Asked for only when a Pro+ user turns on sync. */
@Singleton
class GoogleSignInService @Inject constructor(
    private val config: BackendConfig,
    private val auth: AuthService
) {
    val isAvailable: Boolean get() = config.isGoogleSignInConfigured

    suspend fun signIn(activity: Activity): SignInResult {
        if (!isAvailable) return SignInResult.ServerFailed(ServiceFailure.NOT_CONFIGURED)
        val nonce = newNonce()
        val request = GetCredentialRequest.Builder()
            .addCredentialOption(
                GetSignInWithGoogleOption.Builder(config.googleWebClientId).setNonce(sha256(nonce)).build()
            )
            .build()
        val idToken = try {
            val credential = CredentialManager.create(activity).getCredential(activity, request).credential
            if (credential !is CustomCredential ||
                credential.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL
            ) {
                return SignInResult.GoogleFailed
            }
            GoogleIdTokenCredential.createFrom(credential.data).idToken
        } catch (_: GetCredentialCancellationException) {
            return SignInResult.Cancelled
        } catch (_: NoCredentialException) {
            return SignInResult.NoAccount
        } catch (e: GetCredentialException) {
            Log.w(TAG, "Google sign-in failed", e)
            return SignInResult.GoogleFailed
        } catch (e: GoogleIdTokenParsingException) {
            Log.w(TAG, "Google returned an unreadable token", e)
            return SignInResult.GoogleFailed
        }
        return when (val session = auth.signInWithGoogle(idToken, nonce)) {
            is ApiResult.Success -> SignInResult.SignedIn
            is ApiResult.Failure -> SignInResult.ServerFailed(session.reason)
        }
    }

    companion object {
        private const val TAG = "GoogleSignIn"

        private fun newNonce(): String {
            val bytes = ByteArray(32).also(SecureRandom()::nextBytes)
            return Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        }

        /** Google puts this hash in the token; Supabase hashes the raw nonce and compares. */
        internal fun sha256(value: String): String =
            MessageDigest.getInstance("SHA-256").digest(value.toByteArray()).joinToString("") { "%02x".format(it) }
    }
}
