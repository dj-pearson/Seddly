package com.pearsonmedia.seddly.service.capture

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.settings.AppSettings
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

enum class PhotoAccess {
    NONE,

    /** Android 14 and later: only the photos the user picked. */
    PARTIAL,
    FULL
}

data class FoundImage(val uri: Uri, val addedAt: Long)

/** What this app may see of the photo library. */
interface ImageLibrary {
    fun access(): PhotoAccess

    /** Oldest first. [since] is inclusive because MediaStore counts whole seconds. */
    suspend fun images(since: Long?, screenshotsOnly: Boolean): List<FoundImage>
}

@Singleton
class MediaStoreLibrary @Inject constructor(@ApplicationContext private val context: Context) : ImageLibrary {

    override fun access(): PhotoAccess = when {
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ->
            if (granted(Manifest.permission.READ_EXTERNAL_STORAGE)) PhotoAccess.FULL else PhotoAccess.NONE
        granted(Manifest.permission.READ_MEDIA_IMAGES) -> PhotoAccess.FULL
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> PhotoAccess.PARTIAL
        else -> PhotoAccess.NONE
    }

    private fun granted(permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    override suspend fun images(since: Long?, screenshotsOnly: Boolean): List<FoundImage> = withContext(Dispatchers.IO) {
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        val conditions = mutableListOf<String>()
        val arguments = mutableListOf<String>()
        if (screenshotsOnly) {
            conditions += "${MediaStore.Images.Media.RELATIVE_PATH} LIKE ?"
            arguments += "%Screenshot%"
        }
        if (since != null) {
            conditions += "${MediaStore.Images.Media.DATE_ADDED} >= ?"
            arguments += (since / 1000).toString()
        }
        val found = mutableListOf<FoundImage>()
        context.contentResolver.query(
            collection,
            arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.DATE_ADDED),
            conditions.joinToString(" AND ").ifEmpty { null },
            arguments.toTypedArray().ifEmpty { null },
            "${MediaStore.Images.Media.DATE_ADDED} ASC, ${MediaStore.Images.Media._ID} ASC"
        )?.use { cursor ->
            val id = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val added = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_ADDED)
            while (cursor.moveToNext()) {
                found += FoundImage(ContentUris.withAppendedId(collection, cursor.getLong(id)), cursor.getLong(added) * 1000)
            }
        }
        found
    }
}

/**
 * Queues new screenshots, oldest first. The cursor is the time of the newest
 * screenshot recorded, never "now", so an interrupted scan loses nothing.
 */
@Singleton
class ScreenshotScanner @Inject constructor(
    private val library: ImageLibrary,
    private val queue: ProcessingQueueDao,
    private val settings: AppSettings
) {
    /** Returns how many screenshots were added to the queue. */
    suspend fun scan(now: Long = System.currentTimeMillis()): Int {
        val access = library.access()
        if (access == PhotoAccess.NONE) return 0
        // Someone who picks single photos means exactly those, wherever they are
        // stored and however old they are.
        val isFull = access == PhotoAccess.FULL
        val since = if (isFull) settings.current().scanCursor ?: (now - FIRST_SCAN_WINDOW_MS) else null

        var queued = 0
        var cursor: Long? = null
        for (image in library.images(since, screenshotsOnly = isFull)) {
            val entry = ProcessingQueueEntry(screenshotUri = image.uri.toString(), screenshotDate = image.addedAt)
            if (queue.insert(entry) != -1L) queued++
            cursor = image.addedAt
            if (queued == BATCH_SIZE) break
        }
        if (isFull && cursor != null) settings.setScanCursor(cursor)
        return queued
    }

    companion object {
        const val BATCH_SIZE = 100

        /** Turning scanning on looks at recent promises, not at years of screenshots. */
        val FIRST_SCAN_WINDOW_MS = TimeUnit.DAYS.toMillis(7)
    }
}
