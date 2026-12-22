package com.pearsonmedia.seddly.service

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.service.security.AppLock
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.coroutines.flow.first
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppLockTest {
    @get:Rule
    val storage = TestStorage()
    private var now = 0L
    private fun open() = AppLock(storage.settings, { true }, { now })

    @Test
    fun `off by default and stays open right after it is turned on`() = runTimed {
        val lock = open()
        assertFalse(lock.isLocked.first())
        lock.setEnabled(true)
        assertFalse(lock.isLocked.first())
    }

    @Test
    fun `a new process starts locked until it is unlocked`() = runTimed {
        open().setEnabled(true)
        val lock = open()
        assertTrue(lock.isLocked.first())
        lock.onUnlocked()
        assertFalse(lock.isLocked.first())
    }

    @Test
    fun `leaving locks after the grace period only`() = runTimed {
        val lock = open().apply { setEnabled(true) }
        lock.onHidden()
        now += AppLock.GRACE_MS - 1
        lock.onShown()
        assertFalse(lock.isLocked.first())
        lock.onHidden()
        now += AppLock.GRACE_MS
        lock.onShown()
        assertTrue(lock.isLocked.first())
    }

    @Test
    fun `erasing the settings opens the lock`() = runTimed {
        storage.settings.setAppLockEnabled(true)
        val lock = open()
        assertTrue(lock.isLocked.first())
        storage.settings.clear()
        assertFalse(lock.isLocked.first())
    }
}
