package com.pearsonmedia.seddly.service.auth

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.core.content.edit
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import dagger.hilt.android.qualifiers.ApplicationContext
import java.security.GeneralSecurityException
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton

/** Small secrets, encrypted at rest. Calls do disk and crypto work, so keep them off the main thread. */
interface SecureStore {
    fun getString(key: String): String?
    fun putString(key: String, value: String)
    fun remove(key: String)
    fun clearAll()
}

/**
 * EncryptedSharedPreferences backed by the Android Keystore. Excluded from
 * backups (data_extraction_rules.xml).
 */
@Suppress("DEPRECATION") // No replacement ships in Jetpack; the format is stable and Tink-backed.
@Singleton
class SecureStorageService @Inject constructor(
    @ApplicationContext private val context: Context
) : SecureStore {

    // Lazy so a Keystore problem cannot crash whatever screen first injects this.
    private val prefs: SharedPreferences by lazy {
        try {
            open()
        } catch (e: GeneralSecurityException) {
            recreate(e)
        } catch (e: IOException) {
            recreate(e)
        }
    }

    // The Keystore key is gone or the file is corrupt, so its contents are
    // unreadable for good. Starting empty costs a sign-in; failing costs the app.
    private fun recreate(cause: Exception): SharedPreferences {
        Log.w(TAG, "Secure storage was unreadable and has been reset", cause)
        context.deleteSharedPreferences(PREFS_NAME)
        return open()
    }

    private fun open(): SharedPreferences = EncryptedSharedPreferences.create(
        context,
        PREFS_NAME,
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
    )

    override fun getString(key: String): String? = try {
        prefs.getString(key, null)
    } catch (e: SecurityException) {
        Log.w(TAG, "Could not decrypt $key", e)
        null
    }

    override fun putString(key: String, value: String) = prefs.edit(commit = true) { putString(key, value) }
    override fun remove(key: String) = prefs.edit(commit = true) { remove(key) }
    override fun clearAll() = prefs.edit(commit = true) { clear() }

    private companion object {
        const val TAG = "SecureStorageService"
        const val PREFS_NAME = "seddly_secure_prefs"
    }
}
