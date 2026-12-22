package com.pearsonmedia.seddly.service.auth

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import androidx.core.content.edit
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.ProviderException
import java.security.UnrecoverableKeyException
import javax.crypto.BadPaddingException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.inject.Inject
import javax.inject.Singleton

/** Small secrets, encrypted at rest. Calls do disk and crypto work, so keep them off the main thread. */
interface SecureStore {
    fun getString(key: String): String?
    fun putString(key: String, value: String)
    fun remove(key: String)
    fun clearAll()
}

/** Holds the one key that encrypts [SecureStorageService]. */
interface StorageKey {
    /** The existing key, or null when there is none. */
    fun load(): SecretKey?
    fun create(): SecretKey
    fun delete()
}

/** An AES key that never leaves the Android Keystore. It works before the first unlock and needs no fingerprint. */
class KeystoreKey @Inject constructor() : StorageKey {
    private val keyStore: KeyStore by lazy { KeyStore.getInstance(PROVIDER).apply { load(null) } }

    override fun load(): SecretKey? = keyStore.getKey(ALIAS, null) as SecretKey?

    override fun create(): SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).run {
        init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        generateKey()
    }

    override fun delete() = keyStore.deleteEntry(ALIAS)

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "seddly_storage"
    }
}

/**
 * AES-GCM over a preferences file that backups leave out. When the key is lost
 * the file can never be read again, so it is emptied: that costs one sign-in,
 * and Google Play returns the purchase. A Keystore that is only busy changes
 * nothing on disk.
 */
@Singleton
class SecureStorageService @Inject constructor(
    @ApplicationContext context: Context,
    private val keys: StorageKey
) : SecureStore {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /** Values the Keystore refused to encrypt. They last until the process ends rather than being stored in the clear. */
    private val unsaved = mutableMapOf<String, String>()

    @Synchronized
    override fun getString(key: String): String? {
        unsaved[key]?.let { return it }
        val stored = prefs.getString(key, null) ?: return null
        return try {
            val secret = keys.load() ?: throw UnrecoverableKeyException("The key is missing")
            decrypt(secret, key, stored)
        } catch (e: Exception) {
            when {
                e.isKeyLoss -> reset(e)
                e.isKeystoreFailure -> Log.w(TAG, "The Keystore could not read $key", e)
                else -> throw e
            }
            null
        }
    }

    @Synchronized
    override fun putString(key: String, value: String) {
        val encrypted = try {
            encrypt(keys.load() ?: newKey(), key, value)
        } catch (e: Exception) {
            if (!e.isKeystoreFailure) throw e
            retryWithNewKey(e, key, value)
        }
        if (encrypted == null) {
            unsaved[key] = value
        } else {
            unsaved.remove(key)
            prefs.edit(commit = true) { putString(key, encrypted) }
        }
    }

    @Synchronized
    override fun remove(key: String) {
        unsaved.remove(key)
        prefs.edit(commit = true) { remove(key) }
    }

    @Synchronized
    override fun clearAll() {
        unsaved.clear()
        prefs.edit(commit = true) { clear() }
        try {
            keys.delete()
        } catch (e: Exception) {
            // The file is empty, so a key that stays behind protects nothing.
            if (!e.isKeystoreFailure) throw e
            Log.w(TAG, "The storage key could not be deleted", e)
        }
    }

    private fun retryWithNewKey(cause: Exception, key: String, value: String): String? {
        if (!cause.isKeyLoss) {
            Log.w(TAG, "The Keystore could not save $key", cause)
            return null
        }
        return try {
            reset(cause)
            encrypt(newKey(), key, value)
        } catch (e: Exception) {
            if (!e.isKeystoreFailure) throw e
            Log.w(TAG, "The Keystore could not save $key", e)
            null
        }
    }

    /** Whatever an older key encrypted is unreadable from here on. */
    private fun newKey(): SecretKey {
        prefs.edit(commit = true) { clear() }
        return keys.create()
    }

    private fun reset(cause: Exception) {
        Log.w(TAG, "Secure storage was unreadable and has been reset", cause)
        clearAll()
    }

    private fun encrypt(secret: SecretKey, name: String, value: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, secret) }
        cipher.updateAAD(name.toByteArray())
        return Base64.encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()), Base64.NO_WRAP)
    }

    private fun decrypt(secret: SecretKey, name: String, stored: String): String {
        val bytes = try {
            Base64.decode(stored, Base64.NO_WRAP)
        } catch (e: IllegalArgumentException) {
            throw BadPaddingException("Damaged entry").apply { initCause(e) }
        }
        if (bytes.size <= IV_BYTES) throw BadPaddingException("Damaged entry")
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(TAG_BITS, bytes, 0, IV_BYTES))
        // The name is authenticated too, so entries cannot be swapped.
        cipher.updateAAD(name.toByteArray())
        return String(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES))
    }

    private val Exception.isKeyLoss: Boolean
        get() = this is UnrecoverableKeyException || this is KeyPermanentlyInvalidatedException || this is BadPaddingException

    private val Exception.isKeystoreFailure: Boolean
        get() = this is GeneralSecurityException || this is ProviderException || this is IOException

    private companion object {
        const val TAG = "SecureStorageService"
        const val PREFS_NAME = "seddly_secure"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_BYTES = 12
        const val TAG_BITS = 128
    }
}
