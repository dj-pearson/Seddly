package com.pearsonmedia.seddly.service.export

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.io.OutputStream

/** A finished document on its way out of the app. */
class Export(val fileName: String, val mimeType: String, val write: (OutputStream) -> Unit)

/** Hands documents to a place the user picks, or to another app. */
class ExportFiles(private val context: Context) {

    /** False when the destination could not be written, for example because storage is full. */
    suspend fun save(export: Export, destination: Uri): Boolean = attempt {
        // "wt" empties a file that is being replaced.
        val stream = context.contentResolver.openOutputStream(destination, "wt") ?: throw IOException("No stream for the destination")
        stream.use(export.write)
    } != null

    /**
     * Null when the file could not be written. Only the newest one is kept, in the
     * cache, because the receiving app reads it after this call has returned.
     */
    suspend fun share(export: Export, title: String): Intent? = attempt {
        val directory = File(context.cacheDir, DIRECTORY)
        directory.deleteRecursively()
        if (!directory.mkdirs()) throw IOException("No export directory")
        val file = File(directory, export.fileName)
        file.outputStream().use(export.write)
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val send = Intent(Intent.ACTION_SEND).setType(export.mimeType).putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // The chooser passes the permission on only through the clip data.
        send.clipData = ClipData.newRawUri(null, uri)
        Intent.createChooser(send, title).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    private suspend fun <T : Any> attempt(block: () -> T): T? = withContext(Dispatchers.IO) {
        try {
            block()
        } catch (e: IOException) {
            Log.e(TAG, "Export failed", e)
            null
        } catch (e: SecurityException) {
            Log.e(TAG, "Export destination refused", e)
            null
        }
    }

    companion object {
        /** Named in res/xml/file_paths.xml and emptied by "Delete all data". */
        const val DIRECTORY = "exports"
        private const val TAG = "ExportFiles"
    }
}
