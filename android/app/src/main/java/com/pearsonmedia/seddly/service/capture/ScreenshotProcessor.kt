package com.pearsonmedia.seddly.service.capture

import android.content.Context
import androidx.core.net.toUri
import androidx.room.withTransaction
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingStatus
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.repository.SaveResult
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.RuleFilter
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.ocr.TextReader
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Works through queued screenshots: read on the device, drop what holds no
 * promise, then either wait for the user or, only with their explicit opt-in,
 * send the text to the AI. An item counts as completed only when its results
 * are saved.
 */
@Singleton
class ScreenshotProcessor @Inject constructor(
    @ApplicationContext private val context: Context,
    private val database: SeddlyDatabase,
    private val reader: TextReader,
    private val ai: AIExtractionService,
    private val repository: CommitmentRepository,
    private val settings: AppSettings,
    private val tier: TierProvider
) {
    private val queue = database.processingQueueDao()

    /**
     * @property readyForReview items that newly need the user.
     * @property retryLater something is still pending that time or a network may fix.
     */
    data class Outcome(val readyForReview: Int, val retryLater: Boolean)

    suspend fun processPending(shouldStop: () -> Boolean = { false }): Outcome {
        if (!tier.load().isAutoScanEnabled) return Outcome(0, retryLater = false)
        queue.resetInterrupted()
        var ready = 0
        val tried = mutableSetOf<String>()
        while (!shouldStop()) {
            // Failed items stay pending, so ask past the ones already tried.
            val item = queue.getPending(tried.size + 1).firstOrNull { it.id !in tried } ?: break
            tried += item.id
            queue.updateStatus(item.id, ProcessingStatus.PROCESSING.value)
            when (val failure = process(item)) {
                null -> if (queue.getById(item.id)?.processingStatus == ProcessingStatus.AWAITING_REVIEW.value) ready++
                else -> {
                    recordFailure(item, failure)
                    // The rest would meet the same wall.
                    if (failure in STOPS_RUN) break
                }
            }
        }
        return Outcome(ready, retryLater = queue.countPending() > 0)
    }

    /** Null on success. */
    private suspend fun process(item: ProcessingQueueEntry): ServiceFailure? {
        val text = item.extractedText ?: when (val read = reader.read(item.screenshotUri.toUri())) {
            is ApiResult.Failure -> return read.reason
            is ApiResult.Success -> read.value
        }
        val score = RuleFilter.score(text)
        val current = item.copy(extractedText = text, ruleBasedScore = score, lastError = null)
        if (score < RuleFilter.THRESHOLD) {
            queue.update(current.copy(extractedText = null, processingStatus = ProcessingStatus.SKIPPED.value))
            return null
        }
        if (!settings.current().autoAnalyzeEnabled) {
            queue.update(current.copy(processingStatus = ProcessingStatus.AWAITING_REVIEW.value))
            return null
        }
        // Saved first, so a retry does not have to read the image again.
        queue.update(current.copy(processingStatus = ProcessingStatus.PROCESSING.value))
        val found = when (val result = ai.extractCommitments(text.take(AIExtractionService.MAX_TEXT_LENGTH))) {
            is ApiResult.Failure -> return result.reason
            is ApiResult.Success -> result.value
        }
        val commitments = found.map {
            CommitmentDraft.fromAI(it, text).toCommitment(
                CommitmentSource.AUTO, item.screenshotUri, item.screenshotDate,
                fallbackName = context.getString(R.string.unknown_sender)
            )
        }
        // One transaction, so a crash cannot save the results and then repeat them.
        return database.withTransaction {
            // The plan can end between the check at the start and here.
            if (commitments.isNotEmpty() && repository.create(commitments) is SaveResult.LimitReached) {
                return@withTransaction ServiceFailure.SUBSCRIPTION_REQUIRED
            }
            queue.update(current.copy(extractedText = null, processingStatus = ProcessingStatus.COMPLETED.value))
            null
        }
    }

    private suspend fun recordFailure(item: ProcessingQueueEntry, reason: ServiceFailure) {
        val saved = queue.getById(item.id) ?: return
        // Waiting for a network is not the item's fault and does not use up its attempts.
        val attempts = saved.attemptCount + if (reason == ServiceFailure.OFFLINE) 0 else 1
        val gaveUp = !reason.retriesAutomatically || attempts >= MAX_AUTOMATIC_ATTEMPTS
        queue.update(
            saved.copy(
                attemptCount = attempts,
                lastError = reason.name,
                processingStatus = (if (gaveUp) ProcessingStatus.FAILED else ProcessingStatus.PENDING).value
            )
        )
    }

    companion object {
        const val MAX_AUTOMATIC_ATTEMPTS = 8
        private val STOPS_RUN = setOf(
            ServiceFailure.OFFLINE, ServiceFailure.RATE_LIMITED, ServiceFailure.SERVICE_UNAVAILABLE,
            ServiceFailure.SIGNED_OUT, ServiceFailure.SUBSCRIPTION_REQUIRED, ServiceFailure.NOT_CONFIGURED
        )
    }
}
