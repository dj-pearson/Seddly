package com.pearsonmedia.seddly.service

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.service.auth.SecureStorageService
import com.pearsonmedia.seddly.service.auth.StorageKey
import com.pearsonmedia.seddly.support.context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.security.ProviderException
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

@RunWith(AndroidJUnit4::class)
class SecureStorageTest {
    private class FakeKey : StorageKey {
        var key: SecretKey? = null
        var isBroken = false
        private fun check() {
            if (isBroken) throw ProviderException("Keystore is busy")
        }

        override fun load(): SecretKey? = key.also { check() }
        override fun create(): SecretKey {
            check()
            return KeyGenerator.getInstance("AES").apply { init(256) }.generateKey().also { key = it }
        }

        override fun delete() {
            check()
            key = null
        }
    }

    private val key = FakeKey()
    private fun open() = SecureStorageService(context, key)
    private val file get() = context.getSharedPreferences("seddly_secure", Context.MODE_PRIVATE)

    @Test
    fun `values survive a restart and are not readable in the file`() {
        open().putString("session", "secret-token")
        assertEquals("secret-token", open().getString("session"))
        assertFalse(file.all.toString().contains("secret-token"))
    }

    @Test
    fun `a missing or replaced key empties the store, which then works again`() {
        listOf<() -> Unit>({ key.key = null }, { key.create() }).forEach { lose ->
            open().putString("session", "a")
            open().putString("tier", "pro")
            lose()
            val store = open()
            assertNull(store.getString("session"))
            assertTrue(file.all.isEmpty())
            store.putString("session", "b")
            assertEquals("b", open().getString("session"))
            assertNull(open().getString("tier"))
        }
    }

    @Test
    fun `writing first after the key was lost also recovers`() {
        open().putString("session", "a")
        key.key = null
        open().putString("tier", "free")
        assertNull(open().getString("session"))
        assertEquals("free", open().getString("tier"))
    }

    @Test
    fun `a busy keystore keeps the file and holds new values in memory only`() {
        open().putString("session", "a")
        key.isBroken = true
        val store = open()
        assertNull(store.getString("session"))
        store.putString("session", "b")
        assertEquals("b", store.getString("session"))
        assertFalse(file.all.values.contains("b"))
        store.clearAll()
        assertNull(store.getString("session"))

        key.isBroken = false
        assertNotNull(open().also { it.putString("x", "y") }.getString("x"))
    }

    @Test
    fun `a damaged or swapped entry is not accepted`() {
        val store = open()
        store.putString("a", "one")
        store.putString("b", "two")
        val raw = file.getString("a", null)
        file.edit().putString("b", raw).commit()
        assertNull(open().getString("b"))
        file.edit().putString("a", "not base64!").commit()
        assertNull(open().getString("a"))
    }
}
