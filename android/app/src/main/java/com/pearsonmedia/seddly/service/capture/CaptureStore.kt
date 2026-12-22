package com.pearsonmedia.seddly.service.capture

import android.content.Context
import android.net.Uri
import androidx.core.net.toUri
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Private copies of shared and picked images. The access another app grants
 * ends with the share, so the original URI cannot be kept.
 */
@Singleton
class CaptureStore @Inject constructor(@ApplicationContext private val context: Context) {
    private val directory = File(context.filesDir, "captures")

    suspend fun import(source: Uri): ApiResult<Uri> = withContext(Dispatchers.IO) {
        val target = File(directory, "${UUID.randomUUID()}.img")
        try {
            directory.mkdirs()
            val input = context.contentResolver.openInputStream(source)
                ?: return@withContext ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE)
            val copied = input.use { from -> target.outputStream().use { to -> copyBounded(from, to) } }
            if (copied) {
                ApiResult.Success(target.toUri())
            } else {
                target.delete()
                ApiResult.Failure(ServiceFailure.UNREADABLE_IMAGE)
            }
        } catch (_: IOException) {
            target.delete()
            ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE)
        } catch (_: RuntimeException) {
            // The other app answers here, and whatever it throws arrives as it is.
            target.delete()
            ApiResult.Failure(ServiceFailure.PHOTO_UNAVAILABLE)
        }
    }

    /** False when the source is larger than any real screenshot. */
    private fun copyBounded(from: java.io.InputStream, to: java.io.OutputStream): Boolean {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val read = from.read(buffer)
            if (read < 0) return true
            total += read
            if (total > MAX_BYTES) return false
            to.write(buffer, 0, read)
        }
    }

    /** Only ever deletes copies this class made. */
    suspend fun delete(uri: Uri): Boolean = withContext(Dispatchers.IO) {
        val file = uri.path?.let(::File) ?: return@withContext false
        uri.scheme == "file" && file.parentFile == directory && file.delete()
    }

    /** Copies left behind by a review the user never finished. */
    suspend fun deleteUnreferenced(referenced: Collection<String>) = withContext(Dispatchers.IO) {
        val keep = referenced.mapNotNull { it.toUri().lastPathSegment }.toSet()
        val cutoff = System.currentTimeMillis() - TimeUnit.DAYS.toMillis(1)
        directory.listFiles().orEmpty()
            .filter { it.name !in keep && it.lastModified() < cutoff }
            .forEach { it.delete() }
    }

    /** False when something could not be deleted. */
    suspend fun deleteAll(): Boolean = withContext(Dispatchers.IO) {
        !directory.exists() || directory.deleteRecursively()
    }

    private companion object {
        const val MAX_BYTES = 50L * 1024 * 1024
    }
}
