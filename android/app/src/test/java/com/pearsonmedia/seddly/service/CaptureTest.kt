package com.pearsonmedia.seddly.service

import android.Manifest
import android.app.Application
import android.net.Uri
import androidx.core.net.toUri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.capture.CaptureStore
import com.pearsonmedia.seddly.service.capture.FoundImage
import com.pearsonmedia.seddly.service.capture.ImageLibrary
import com.pearsonmedia.seddly.service.capture.MediaStoreLibrary
import com.pearsonmedia.seddly.service.capture.PhotoAccess
import com.pearsonmedia.seddly.service.capture.ScreenshotProcessor
import com.pearsonmedia.seddly.service.capture.ScreenshotScanner
import com.pearsonmedia.seddly.service.ocr.TextReader
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.support.runTimed
import java.io.File
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
class CaptureTest {
    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage(SubscriptionTier.PRO)

    private val queue get() = storage.database.processingQueueDao()
    private val promise = "Mike\nI will fix the heater by Friday, guaranteed."
    private var text: ApiResult<String> = ApiResult.Success(promise)
    private var reads = 0

    private class FakeLibrary(var access: PhotoAccess, var all: List<FoundImage>) : ImageLibrary {
        var since: Long? = null
        var screenshotsOnly = false
        override fun access() = access
        override suspend fun images(since: Long?, screenshotsOnly: Boolean): List<FoundImage> {
            this.since = since
            this.screenshotsOnly = screenshotsOnly
            return all.filter { since == null || it.addedAt >= since }
        }
    }

    private val processor by lazy {
        val reader = TextReader {
            reads++
            text
        }
        val ai = AIExtractionService(backend.client, backend.auth, storage.tier, backend.config, storage.database.privacyAuditDao())
        ScreenshotProcessor(context, storage.database, reader, ai, storage.repository, storage.settings, storage.tier)
    }

    private fun images(count: Int, from: Long) = List(count) { FoundImage("content://media/$it".toUri(), from + it * 1000L) }
    private suspend fun enqueue(id: String = "q") = queue.insert(ProcessingQueueEntry(id = id, screenshotUri = "content://media/$id", screenshotDate = 1))
    private suspend fun status(id: String = "q") = queue.getById(id)?.processingStatus

    @Test
    fun `scanning resumes where it stopped and queues nothing twice`() = runTimed {
        val now = System.currentTimeMillis()
        val library = FakeLibrary(PhotoAccess.FULL, images(130, now - 200_000))
        val scanner = ScreenshotScanner(library, queue, storage.settings)
        assertEquals(100, scanner.scan(now))
        assertEquals(now - TimeUnit.DAYS.toMillis(7), library.since)
        assertTrue(library.screenshotsOnly)
        assertEquals(30, scanner.scan(now))
        assertEquals(0, scanner.scan(now))
        assertEquals(130, queue.countPending())
    }

    @Test
    fun `partial access scans exactly the chosen photos`() = runTimed {
        val library = FakeLibrary(PhotoAccess.PARTIAL, images(3, 1_000))
        val scanner = ScreenshotScanner(library, queue, storage.settings)
        assertEquals(3, scanner.scan())
        assertNull(library.since)
        assertFalse(library.screenshotsOnly)
        assertNull("A later full grant starts its own cursor", storage.settings.current().scanCursor)
        library.access = PhotoAccess.NONE
        assertEquals(0, scanner.scan())
    }

    @Test
    @Config(sdk = [34])
    fun `partial access is recognised on Android 14`() {
        val app = shadowOf(context as Application)
        val library = MediaStoreLibrary(context)
        assertEquals(PhotoAccess.NONE, library.access())
        app.grantPermissions(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        assertEquals(PhotoAccess.PARTIAL, library.access())
        app.grantPermissions(Manifest.permission.READ_MEDIA_IMAGES)
        assertEquals(PhotoAccess.FULL, library.access())
    }

    @Test
    fun `without the opt-in a promise waits for the user and nothing is sent`() = runTimed {
        backend.signIn()
        enqueue()
        assertEquals(ScreenshotProcessor.Outcome(readyForReview = 1, retryLater = false), processor.processPending())
        assertEquals("awaiting_review", status())
        assertEquals(promise, queue.getById("q")?.extractedText)
        assertTrue(backend.requests.isEmpty())
    }

    @Test
    fun `text without a promise is skipped and not kept`() = runTimed {
        text = ApiResult.Success("Nice weather today")
        enqueue()
        processor.processPending()
        assertEquals("skipped", status())
        assertNull(queue.getById("q")?.extractedText)
    }

    @Test
    fun `with the opt-in results are saved, unsure ones for review`() = runTimed {
        backend.signIn()
        storage.settings.setAutoAnalyzeEnabled(true)
        val answer = Json.parseToJsonElement(fixture("extract-commitments.json")).jsonObject["response"].toString()
        backend.reply("POST /functions/v1/extract-commitments", answer)
        enqueue()
        processor.processPending()
        assertEquals("completed", status())
        assertEquals("I'll fix the heater by Friday.", storage.repository.observeAll().first().single().summary)
        assertEquals("Rent is $1,200", storage.repository.observeNeedingReview().first().single().summary)
    }

    @Test
    fun `a failed analysis is retried without reading again and never completed`() = runTimed {
        backend.signIn()
        storage.settings.setAutoAnalyzeEnabled(true)
        backend.reply("POST /functions/v1/extract-commitments", """{"error":"ai_unavailable"}""", 502)
        enqueue()
        repeat(7) {
            assertTrue(processor.processPending().retryLater)
            assertEquals("pending", status())
        }
        assertFalse(processor.processPending().retryLater)
        assertEquals("failed", status())
        assertEquals("SERVICE_UNAVAILABLE", queue.getById("q")?.lastError)
        assertEquals(1, reads)
        assertEquals(listOf("q"), queue.observeNeedingUser().first().map { it.id })
        queue.retry("q")
        assertEquals("pending", status())
        assertEquals(0, queue.getById("q")?.attemptCount)
    }

    @Test
    fun `being offline does not use up attempts`() = runTimed {
        backend.signIn()
        storage.settings.setAutoAnalyzeEnabled(true)
        backend.shutDown()
        enqueue()
        processor.processPending()
        assertEquals(0, queue.getById("q")?.attemptCount)
        assertEquals("OFFLINE", queue.getById("q")?.lastError)
    }

    @Test
    fun `one unreadable image does not hold up the rest, and an interrupted item is picked up again`() = runTimed {
        text = ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE)
        enqueue("a")
        enqueue("b")
        queue.updateStatus("b", "processing")
        assertFalse(processor.processPending().retryLater)
        assertEquals("failed", status("a"))
        assertEquals("failed", status("b"))
    }

    @Test
    fun `shared images are copied and only own copies are deleted`() = runTimed {
        val store = CaptureStore(context)
        val source = File(context.cacheDir, "shared.png").apply { writeText("image") }
        val copy = (store.import(Uri.fromFile(source)) as ApiResult.Success).value
        source.delete()
        assertEquals("image", File(copy.path!!).readText())
        val other = File(context.filesDir, "other").apply { writeText("x") }
        assertFalse(store.delete(Uri.fromFile(other)))
        assertTrue(store.delete(copy))
        assertEquals(ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE), store.import(Uri.fromFile(source)))
    }

    @Test
    fun `an app that shares a broken image cannot crash the import`() = runTimed {
        val uri = "content://hostile/1".toUri()
        shadowOf(context.contentResolver).registerInputStreamSupplier(uri) { throw IllegalStateException("hostile") }
        assertEquals(ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE), CaptureStore(context).import(uri))
        val reading = "content://hostile/2".toUri()
        shadowOf(context.contentResolver).registerInputStream(reading, object : java.io.InputStream() {
            override fun read(): Int = throw UnsupportedOperationException()
        })
        assertEquals(ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE), CaptureStore(context).import(reading))
    }
}
