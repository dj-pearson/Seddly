package com.pearsonmedia.seddly.service.ocr

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.Log
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.FileNotFoundException
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Reads the text in an image. An image without text gives an empty string, not a failure. */
fun interface TextReader {
    suspend fun read(image: Uri): ApiResult<String>
}

/**
 * ML Kit with the model bundled in the app. Images and text are processed on
 * the device; ML Kit itself reports device data and usage metrics to Google.
 */
@Singleton
class OCRService @Inject constructor(
    @ApplicationContext private val context: Context
) : TextReader {
    private val recognizer by lazy { TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS) }

    override suspend fun read(image: Uri): ApiResult<String> {
        val bitmap = try {
            withContext(Dispatchers.IO) { decode(image) }
        } catch (e: FileNotFoundException) {
            return failure(ServiceFailure.PHOTO_UNAVAILABLE, e)
        } catch (e: SecurityException) {
            return failure(ServiceFailure.PHOTO_UNAVAILABLE, e)
        } catch (e: IOException) {
            return failure(ServiceFailure.UNREADABLE_IMAGE, e)
        }
        return try {
            ApiResult.Success(recognize(bitmap))
        } catch (e: MlKitException) {
            failure(ServiceFailure.UNREADABLE_IMAGE, e)
        } finally {
            bitmap.recycle()
        }
    }

    private fun failure(reason: ServiceFailure, cause: Exception): ApiResult.Failure {
        Log.w(TAG, "Could not read image: $reason", cause)
        return ApiResult.Failure(reason)
    }

    private suspend fun recognize(bitmap: Bitmap): String = suspendCancellableCoroutine { continuation ->
        recognizer.process(InputImage.fromBitmap(bitmap, 0))
            .addOnSuccessListener { if (continuation.isActive) continuation.resume(it.text.trim()) }
            .addOnFailureListener { if (continuation.isActive) continuation.resumeWithException(it) }
    }

    /** Scales while decoding, so a very large image never has to fit in memory whole. */
    private fun decode(uri: Uri): Bitmap =
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val longest = maxOf(info.size.width, info.size.height)
            if (longest > MAX_DIMENSION) {
                val scale = MAX_DIMENSION.toFloat() / longest
                decoder.setTargetSize(
                    (info.size.width * scale).toInt().coerceAtLeast(1),
                    (info.size.height * scale).toInt().coerceAtLeast(1)
                )
            }
        }

    private companion object {
        const val TAG = "OCRService"

        /** Tall chat screenshots need more than ML Kit's usual size to stay legible. */
        const val MAX_DIMENSION = 3072
    }
}
