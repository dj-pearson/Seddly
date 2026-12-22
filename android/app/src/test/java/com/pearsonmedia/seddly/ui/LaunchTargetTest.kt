package com.pearsonmedia.seddly.ui

import android.content.Intent
import androidx.core.net.toUri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.ui.navigation.LaunchTarget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LaunchTargetTest {
    private val id = "7f1c2a9e-3b54-4d1a-9c55-0a6f3c1d2e4b"
    private fun share(uri: String) =
        LaunchTarget.from(Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uri.toUri()), "com.pearsonmedia.seddly")

    @Test
    fun `the same links as iOS`() {
        assertEquals(LaunchTarget.Commitment(id), LaunchTarget.fromLink("seddly://commitment/${id.uppercase()}"))
        assertEquals(LaunchTarget.Commitment("7f1c2a9e"), LaunchTarget.fromLink("https://www.seddly.com/c/7f1c2a9e"))
        assertEquals(LaunchTarget.Review, LaunchTarget.fromLink("seddly://review"))
        assertEquals(LaunchTarget.Ledger, LaunchTarget.fromLink("seddly://ledger"))
        assertEquals(LaunchTarget.Subscription, LaunchTarget.fromLink("seddly://subscription"))
    }

    @Test
    fun `anything else is ignored`() {
        listOf(
            "seddly://commitment/%25", "seddly://commitment/abc", "seddly://commitment/$id/x", "https://evil.com/c/7f1c2a9e",
            "http://seddly.com/c/7f1c2a9e", "https://seddly.com/pricing", "seddly://other"
        ).forEach { assertNull(it, LaunchTarget.fromLink(it)) }
    }

    @Test
    fun `only images from other apps are accepted`() {
        assertEquals(LaunchTarget.SharedImage("content://media/external/1".toUri()), share("content://media/external/1"))
        assertNull(share("file:///data/data/com.pearsonmedia.seddly/databases/seddly_db"))
        assertNull(share("content://com.pearsonmedia.seddly.fileprovider/exports/all.csv"))
        assertNull(share("content://0@com.pearsonmedia.seddly.fileprovider/exports/all.csv"))
    }
}
