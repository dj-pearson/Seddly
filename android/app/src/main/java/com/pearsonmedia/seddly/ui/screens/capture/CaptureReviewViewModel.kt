package com.pearsonmedia.seddly.ui.screens.capture

import android.net.Uri
import androidx.core.net.toUri
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.local.entity.ProcessingStatus
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.repository.SaveResult
import com.pearsonmedia.seddly.di.ApplicationScope
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.capture.CaptureStore
import com.pearsonmedia.seddly.service.capture.CommitmentDraft
import com.pearsonmedia.seddly.service.ocr.TextReader
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.math.BigDecimal
import java.math.RoundingMode
import javax.inject.Inject

/** One commitment being reviewed: what was read, and what the user made of it. */
data class ReviewItem(val draft: CommitmentDraft, val form: CommitmentFormState)

sealed interface AiState {
    data object Idle : AiState
    data object Running : AiState
    data object NothingFound : AiState
    data class Failed(val reason: ServiceFailure) : AiState
}

data class CaptureUiState(
    val isReading: Boolean = true,
    val image: Uri? = null,
    /** Why the image could not be read. Entering the details by hand still works. */
    val readFailure: ServiceFailure? = null,
    val text: String = "",
    val items: List<ReviewItem> = emptyList(),
    val canUseAi: Boolean = false,
    val showAiUpsell: Boolean = false,
    val ai: AiState = AiState.Idle,
    val showMissing: Boolean = false,
    val isSaving: Boolean = false,
    val limitReached: Boolean = false,
    /** Set only after everything is in the database. */
    val isSaved: Boolean = false
) {
    val hasDeadline: Boolean get() = items.any { it.form.deadline != null }
}

/**
 * Review of one image, either shared or picked ([ARG_URI]) or found by a scan
 * ([ARG_QUEUE_ID]). Nothing is saved or sent until the user says so.
 */
@HiltViewModel
class CaptureReviewViewModel @Inject constructor(
    private val savedState: SavedStateHandle,
    private val captures: CaptureStore,
    private val reader: TextReader,
    private val ai: AIExtractionService,
    private val repository: CommitmentRepository,
    private val queue: ProcessingQueueDao,
    private val tier: TierProvider,
    @ApplicationScope private val appScope: CoroutineScope
) : ViewModel() {

    private val _uiState = MutableStateFlow(CaptureUiState())
    val uiState: StateFlow<CaptureUiState> = _uiState.asStateFlow()

    private var capturedAt = System.currentTimeMillis()
    private var source = CommitmentSource.SHARE_SHEET
    private val queueId: String? = savedState[ARG_QUEUE_ID]

    init {
        viewModelScope.launch { load() }
        viewModelScope.launch {
            tier.load()
            tier.currentTier.collect { current ->
                _uiState.update {
                    it.copy(
                        canUseAi = current.isAIExtractionEnabled && ai.isConfigured,
                        showAiUpsell = !current.isAIExtractionEnabled && ai.isConfigured
                    )
                }
            }
        }
    }

    private suspend fun load() {
        val queued = queueId?.let { queue.getById(it) }
        if (queued != null) {
            source = CommitmentSource.AUTO
            capturedAt = queued.screenshotDate
            _uiState.update { it.copy(image = queued.screenshotUri.toUri()) }
            queued.extractedText?.let { return showText(it) }
            return read(queued.screenshotUri.toUri())
        }
        // The copy made earlier, if the app was killed in the meantime.
        val copy: String? = savedState[KEY_COPY]
        if (copy != null) return read(copy.toUri())
        val shared = savedState.get<String>(ARG_URI)?.toUri() ?: return showFailure(ServiceFailure.PHOTO_UNAVAILABLE)
        when (val imported = captures.import(shared)) {
            is ApiResult.Failure -> showFailure(imported.reason)
            is ApiResult.Success -> {
                savedState[KEY_COPY] = imported.value.toString()
                read(imported.value)
            }
        }
    }

    private suspend fun read(image: Uri) {
        _uiState.update { it.copy(image = image) }
        when (val result = reader.read(image)) {
            is ApiResult.Failure -> showFailure(result.reason)
            is ApiResult.Success -> showText(result.value)
        }
    }

    private fun showText(text: String) = _uiState.update {
        it.copy(isReading = false, text = text, items = listOf(item(CommitmentDraft.onDevice(text, capturedAt) ?: blank(text))))
    }

    private fun showFailure(reason: ServiceFailure) = _uiState.update {
        val image = it.image.takeIf { reason != ServiceFailure.PHOTO_UNAVAILABLE }
        it.copy(isReading = false, readFailure = reason, image = image, items = listOf(item(blank(""))))
    }

    /** A person fills this one in, so its confidence is that of a manual entry. */
    private fun blank(text: String) = CommitmentDraft(
        entityName = null, summary = "", fullText = text, deadline = null, dollarAmount = null,
        category = CommitmentCategory.UNCATEGORIZED, type = null, confidence = 10
    )

    private fun item(draft: CommitmentDraft) = ReviewItem(
        draft = draft,
        form = CommitmentFormState(
            entityName = draft.entityName.orEmpty().take(CommitmentFormState.MAX_ENTITY),
            summary = draft.summary.take(CommitmentFormState.MAX_SUMMARY),
            category = draft.category,
            deadline = draft.deadline,
            amount = draft.dollarAmount
                ?.let { BigDecimal.valueOf(it).setScale(2, RoundingMode.HALF_UP).toPlainString() }.orEmpty()
        )
    )

    fun onFormChange(index: Int, form: CommitmentFormState) = _uiState.update { state ->
        state.copy(items = state.items.mapIndexed { i, item -> if (i == index) item.copy(form = form) else item })
    }

    fun removeItem(index: Int) = _uiState.update { state ->
        if (state.items.size <= 1) state else state.copy(items = state.items.filterIndexed { i, _ -> i != index })
    }

    /** [approvedText] is exactly what the consent dialog showed and is all that is sent. */
    fun analyzeWithAi(approvedText: String) {
        if (_uiState.value.ai == AiState.Running) return
        _uiState.update { it.copy(ai = AiState.Running) }
        viewModelScope.launch {
            val result = ai.extractCommitments(approvedText)
            _uiState.update { state ->
                when (result) {
                    is ApiResult.Failure -> state.copy(ai = AiState.Failed(result.reason))
                    is ApiResult.Success ->
                        if (result.value.isEmpty()) state.copy(ai = AiState.NothingFound)
                        else state.copy(
                            ai = AiState.Idle,
                            items = result.value.map { item(CommitmentDraft.fromAI(it, state.text)) }
                        )
                }
            }
        }
    }

    fun save() {
        val state = _uiState.value
        if (state.isSaving || state.isReading) return
        if (state.items.any { !it.form.isValid }) {
            _uiState.update { it.copy(showMissing = true) }
            return
        }
        _uiState.update { it.copy(isSaving = true) }
        // Finishes even if the screen closes, or the screenshot and the queue would be left as if nothing was saved.
        viewModelScope.launch {
            withContext(NonCancellable) {
                val commitments = state.items.map { (draft, form) ->
                    // The user has checked it, so it does not go to the review queue.
                    draft.copy(
                        entityName = form.entityName.trim(),
                        summary = form.summary.trim(),
                        deadline = form.deadline,
                        dollarAmount = form.dollarAmount,
                        category = form.category,
                        needsReview = false
                    ).toCommitment(source, state.image?.toString(), capturedAt, fallbackName = form.entityName.trim())
                        .copy(notes = form.notes.trim().ifEmpty { null })
                }
                when (repository.create(commitments)) {
                    is SaveResult.LimitReached -> _uiState.update { it.copy(isSaving = false, limitReached = true) }
                    is SaveResult.Saved -> {
                        queueId?.let { queue.updateStatus(it, ProcessingStatus.COMPLETED.value) }
                        _uiState.update { it.copy(isSaving = false, isSaved = true) }
                    }
                }
            }
        }
    }

    fun onLimitDismissed() = _uiState.update { it.copy(limitReached = false) }

    /**
     * Leaving without saving removes the private copy; a scanned item stays in
     * the queue. A save still running keeps it, and daily upkeep removes it if
     * the save was refused.
     */
    override fun onCleared() {
        val copy: String? = savedState[KEY_COPY]
        val state = _uiState.value
        if (copy != null && !state.isSaved && !state.isSaving) appScope.launch { captures.delete(copy.toUri()) }
    }

    companion object {
        const val ARG_URI = "uri"
        const val ARG_QUEUE_ID = "queueId"
        private const val KEY_COPY = "copy"
    }
}
