package com.pearsonmedia.seddly.ui

import android.net.Uri
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.Snooze
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.capture.CaptureStore
import com.pearsonmedia.seddly.service.ocr.TextReader
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.MainDispatcherRule
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.support.runTimed
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import com.pearsonmedia.seddly.ui.screens.capture.AiState
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewViewModel
import com.pearsonmedia.seddly.ui.screens.detail.CommitmentDetailViewModel
import com.pearsonmedia.seddly.ui.screens.detail.EditCommitmentViewModel
import com.pearsonmedia.seddly.ui.screens.dispute.DisputeSummaryViewModel
import com.pearsonmedia.seddly.ui.screens.dispute.SummaryStep
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerFilter
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerViewModel
import com.pearsonmedia.seddly.ui.screens.ledger.SortOption
import com.pearsonmedia.seddly.ui.screens.manual.ManualEntryViewModel
import com.pearsonmedia.seddly.ui.screens.people.PersonViewModel
import java.io.File
import java.time.LocalDate
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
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

@RunWith(AndroidJUnit4::class)
class ViewModelTest {
    @get:Rule
    val main = MainDispatcherRule()

    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage()

    private fun ledger() = LedgerViewModel(storage.repository, storage.changes, storage.database.processingQueueDao(), storage.tier)

    @Test
    fun `selection reaches the screen at once and acts only on visible rows`() = runTimed {
        storage.repository.create(commitment(id = "a", entityName = "Acme"))
        storage.repository.create(commitment(id = "b", entityName = "Zed"))
        val viewModel = ledger()
        viewModel.startSelection("a")
        viewModel.toggleSelection("b")
        assertEquals(setOf("a", "b"), viewModel.uiState.first { it.isSelectionMode && !it.isLoading }.selectedIds)

        viewModel.onSearchQueryChanged("zed")
        assertEquals(setOf("b"), viewModel.uiState.first { it.searchQuery == "zed" }.selectedIds)
        viewModel.finishSelected(CommitmentStatus.FULFILLED)
        storage.repository.observeById("b").first { it?.status == "fulfilled" }
        assertEquals("pending", storage.repository.getById("a")?.status)
        assertFalse(viewModel.uiState.first { !it.isSelectionMode }.isSelectionMode)
    }

    @Test
    fun `deselecting the last row leaves selection mode`() = runTimed {
        val viewModel = ledger()
        viewModel.startSelection("a")
        viewModel.uiState.first { it.isSelectionMode }
        viewModel.toggleSelection("a")
        viewModel.uiState.first { !it.isSelectionMode && !it.isLoading }
    }

    @Test
    fun `sorting and filtering`() = runTimed {
        storage.repository.create(commitment(id = "late", entityName = "b", deadline = day(9)))
        storage.repository.create(commitment(id = "none", entityName = "A"))
        storage.repository.create(commitment(id = "missed", entityName = "c", deadline = day(-1)))
        val viewModel = ledger()
        viewModel.onSortChanged(SortOption.DEADLINE)
        assertEquals(
            listOf("missed", "late", "none"),
            viewModel.uiState.first { it.sort == SortOption.DEADLINE && !it.isLoading }.commitments.map { it.id }
        )
        viewModel.onSortChanged(SortOption.ENTITY)
        assertEquals(listOf("none", "late", "missed"), viewModel.uiState.first { it.sort == SortOption.ENTITY }.commitments.map { it.id })
        viewModel.onFilterChanged(LedgerFilter.OVERDUE)
        val filtered = viewModel.uiState.first { it.filter == LedgerFilter.OVERDUE }
        assertEquals(listOf("missed"), filtered.commitments.map { it.id })
        assertEquals(1, filtered.overdueCount)
        assertEquals(3, filtered.totalCount)
    }

    @Test
    fun `finishing, snoozing and deleting can all be undone`() = runTimed {
        storage.repository.create(commitment(id = "a", deadline = day(-1)))
        val row = checkNotNull(storage.repository.getById("a"))
        suspend fun undoLast() = assertEquals(true, storage.messages.messages.first().undo?.invoke())

        storage.changes.finish(listOf(row), CommitmentStatus.FULFILLED)
        assertEquals("fulfilled", storage.repository.getById("a")?.status)
        undoLast()
        assertEquals("overdue", storage.repository.getById("a")?.status)
        assertNull(storage.repository.getById("a")?.fulfilledAt)

        storage.changes.snooze(row, Snooze.days(3))
        assertEquals(true, storage.repository.getById("a")?.isSnoozed())
        undoLast()
        assertEquals(false, storage.repository.getById("a")?.isSnoozed())

        storage.changes.delete("a")
        assertNull(storage.repository.getById("a"))
        undoLast()
        assertEquals("overdue", storage.repository.getById("a")?.status)
    }

    @Test
    fun `snoozed rows leave the ledger but not the search`() = runTimed {
        storage.repository.create(commitment(id = "a", entityName = "Acme"))
        storage.repository.create(commitment(id = "b", entityName = "Zed"))
        storage.repository.snooze("a", Snooze.days(1))
        val viewModel = ledger()
        assertEquals(listOf("b"), viewModel.uiState.first { !it.isLoading }.commitments.map { it.id })
        viewModel.onFilterChanged(LedgerFilter.SNOOZED)
        assertEquals(listOf("a"), viewModel.uiState.first { it.filter == LedgerFilter.SNOOZED }.commitments.map { it.id })
        viewModel.onFilterChanged(LedgerFilter.ALL)
        viewModel.onSearchQueryChanged("acme")
        assertEquals(listOf("a"), viewModel.uiState.first { it.searchQuery == "acme" }.commitments.map { it.id })
    }

    @Test
    fun `manual entry needs a valid form and saves the picked day and amount`() = runTimed {
        val viewModel = ManualEntryViewModel(storage.repository, SavedStateHandle())
        viewModel.onFormChange(CommitmentFormState(entityName = "Acme", summary = "Pay", amount = "12x"))
        viewModel.save()
        assertTrue(viewModel.uiState.value.showMissing)
        assertFalse(viewModel.uiState.value.isSaved)

        val picked = DeadlineRules.fromPicker(DeadlineRules.toPicker(day(3)))
        viewModel.onFormChange(CommitmentFormState(entityName = " Acme ", summary = "Pay", amount = "1,234.56", deadline = picked))
        viewModel.save()
        viewModel.uiState.first { it.isSaved }
        val saved = storage.repository.observeAll().first().single()
        assertEquals("Acme", saved.entityName)
        assertEquals(1234.56, saved.dollarAmount)
        assertEquals(LocalDate.now().plusDays(3), DeadlineRules.toLocalDate(saved.deadline!!))
        assertEquals(10, saved.confidenceScore)
    }

    @Test
    fun `the sixth commitment asks for a plan instead of saving`() = runTimed {
        repeat(5) { storage.repository.create(commitment()) }
        val viewModel = ManualEntryViewModel(storage.repository, SavedStateHandle())
        viewModel.onFormChange(CommitmentFormState(entityName = "Acme", summary = "Pay"))
        viewModel.save()
        assertFalse(viewModel.uiState.first { it.limitReached }.isSaved)
        assertEquals(5, storage.repository.observeAll().first().size)
    }

    private val detailId = SavedStateHandle(mapOf(CommitmentDetailViewModel.ARG_ID to "a"))

    private fun detail() = CommitmentDetailViewModel(
        storage.repository, storage.changes, storage.database.entityDao(), CoroutineScope(Dispatchers.Default), detailId
    )

    @Test
    fun `detail changes status, respects the free limit and shows a deleted row as gone`() = runTimed {
        storage.repository.create(commitment(id = "a", deadline = day(-2)))
        val viewModel = detail()
        val loaded = viewModel.uiState.first { !it.isLoading }
        assertEquals("overdue", loaded.commitment?.status)
        assertEquals(storage.database.entityDao().getAll().single().id, loaded.personId)
        viewModel.setStatus(CommitmentStatus.FULFILLED)
        viewModel.uiState.first { it.commitment?.status == "fulfilled" }
        repeat(5) { storage.repository.create(commitment()) }
        viewModel.setStatus(CommitmentStatus.PENDING)
        assertEquals("fulfilled", viewModel.uiState.first { it.limitReached }.commitment?.status)
        viewModel.delete()
        viewModel.uiState.first { !it.isLoading && it.commitment == null }
    }

    @Test
    fun `editing changes every field, keeps the rest and asks before losing changes`() = runTimed {
        storage.repository.create(commitment(id = "a", deadline = day(-2)).copy(source = "auto", fullText = "original"))
        val viewModel = EditCommitmentViewModel(storage.repository, detailId)
        val form = checkNotNull(viewModel.form.first { it != null })
        assertFalse(viewModel.hasChanges)
        viewModel.onFormChange(form.copy(summary = "  "))
        assertTrue(viewModel.hasChanges)
        viewModel.save()
        assertTrue(viewModel.uiState.value.showMissing)

        viewModel.onFormChange(CommitmentFormState("Zed", " New text ", CommitmentCategory.HOUSING, day(2), "12.50", "note"))
        viewModel.save()
        assertTrue(viewModel.uiState.first { it.isDone }.isDeadlineNew)
        val saved = checkNotNull(storage.repository.getById("a"))
        assertEquals(listOf("Zed", "New text", "housing", "note", "pending", "auto", "original"), saved.run { listOf(entityName, summary, category, notes, status, source, fullText) })
        assertEquals(12.5, saved.dollarAmount)
        assertEquals(day(2), saved.deadline)
    }

    private fun dispute(personId: String) = DisputeSummaryViewModel(
        storage.database.entityDao(), storage.repository, storage.tier,
        AIExtractionService(backend.client, backend.auth, storage.tier, backend.config, storage.database.privacyAuditDao()),
        SavedStateHandle(mapOf(PersonViewModel.ARG_ID to personId))
    )

    @Test
    fun `a dispute summary sends only what is ticked and falls back to a timeline`() = runTimed {
        storage.tier.currentTier.value = SubscriptionTier.PRO_PLUS
        backend.signIn()
        storage.repository.create(commitment(id = "a", summary = "Fix the heater", deadline = day(-2)))
        storage.repository.create(commitment(id = "b", summary = "Private matter"))
        val route = "POST /functions/v1/generate-dispute-summary"
        backend.reply(route, """{"error":"ai_unavailable"}""", 503)
        val viewModel = dispute(storage.database.entityDao().getAll().single().id)
        viewModel.uiState.first { !it.isLoading }
        viewModel.toggle("b")
        viewModel.uiState.first { it.chosen.size == 1 }
        assertTrue(backend.requests.isEmpty())
        viewModel.write()
        val timeline = viewModel.uiState.first { it.step is SummaryStep.Timeline }.step as SummaryStep.Timeline
        assertEquals(ServiceFailure.SERVICE_UNAVAILABLE, timeline.failure)
        assertEquals(listOf("a"), timeline.items.map { it.id })
        assertFalse("Private" in backend.sent(route).single().body.readUtf8())

        val answer = Json.parseToJsonElement(fixture("generate-dispute-summary.json")).jsonObject["response"].toString()
        backend.reply(route, answer)
        viewModel.write()
        val written = viewModel.uiState.first { it.step is SummaryStep.Written }.step as SummaryStep.Written
        assertTrue(written.text.startsWith("Timeline of commitments"))
        assertEquals(listOf(1, 1), storage.database.privacyAuditDao().observeAll().first().map { it.itemCount })
    }

    private fun capture(text: ApiResult<String>, uri: Uri = image()): CaptureReviewViewModel = CaptureReviewViewModel(
        SavedStateHandle(mapOf(CaptureReviewViewModel.ARG_URI to uri.toString())),
        CaptureStore(context), TextReader { text },
        AIExtractionService(backend.client, backend.auth, storage.tier, backend.config, storage.database.privacyAuditDao()),
        storage.repository, storage.database.processingQueueDao(), storage.tier, CoroutineScope(Dispatchers.Default)
    )

    private fun image(): Uri = Uri.fromFile(File(context.cacheDir, "shot.png").apply { writeText("x") })

    @Test
    fun `a shared image opens a filled form without any network call`() = runTimed {
        val viewModel = capture(ApiResult.Success("Mike Landlord\nI will return your deposit of $1,800 by tomorrow."))
        val state = viewModel.uiState.first { !it.isReading }
        val form = state.items.single().form
        assertEquals("Mike Landlord", form.entityName)
        assertEquals("1800.00", form.amount)
        assertEquals(day(1), form.deadline)
        assertTrue(state.showAiUpsell)

        viewModel.save()
        viewModel.uiState.first { it.isSaved }
        val saved = storage.repository.observeAll().first().single()
        assertEquals("share_sheet", saved.source)
        assertTrue(File(Uri.parse(saved.screenshotUri).path!!).exists())
        assertTrue(backend.requests.isEmpty())
    }

    @Test
    fun `an unreadable image can still be filled in by hand`() = runTimed {
        val viewModel = capture(ApiResult.Failure(ServiceFailure.UNREADABLE_IMAGE))
        val state = viewModel.uiState.first { !it.isReading }
        assertEquals(ServiceFailure.UNREADABLE_IMAGE, state.readFailure)
        viewModel.save()
        assertTrue(viewModel.uiState.value.showMissing)
        viewModel.onFormChange(0, CommitmentFormState(entityName = "Mike", summary = "Pay rent"))
        viewModel.save()
        viewModel.uiState.first { it.isSaved }
        assertEquals(1, storage.repository.observeAll().first().size)
    }

    @Test
    fun `only the approved text is sent, and a failure keeps the form`() = runTimed {
        storage.tier.currentTier.value = SubscriptionTier.PRO
        backend.signIn()
        backend.reply("POST /functions/v1/extract-commitments", """{"error":"rate_limited"}""", 429)
        val viewModel = capture(ApiResult.Success("Mike\nI will pay. My card is 4111."))
        viewModel.uiState.first { !it.isReading && it.canUseAi }
        assertTrue(backend.requests.isEmpty())
        viewModel.analyzeWithAi("I will pay.")
        val failed = viewModel.uiState.first { it.ai is AiState.Failed }
        assertEquals(AiState.Failed(ServiceFailure.RATE_LIMITED), failed.ai)
        assertEquals("Mike", failed.items.single().form.entityName)
        assertEquals("""{"text":"I will pay."}""", backend.requests.single().body.readUtf8())

        val answer = Json.parseToJsonElement(fixture("extract-commitments.json")).jsonObject["response"].toString()
        backend.reply("POST /functions/v1/extract-commitments", answer)
        viewModel.analyzeWithAi("I will pay.")
        assertEquals(2, viewModel.uiState.first { it.items.size == 2 }.items.size)
        viewModel.removeItem(1)
        viewModel.save()
        viewModel.uiState.first { it.isSaved }
        assertEquals("Landlord", storage.repository.observeAll().first().single().entityName)
    }

    @Test
    fun `a missing image is explained`() = runTimed {
        val gone = Uri.fromFile(File(context.cacheDir, "missing.png"))
        val state = capture(ApiResult.Success("x"), gone).uiState.first { !it.isReading }
        assertEquals(ServiceFailure.PHOTO_UNAVAILABLE, state.readFailure)
        assertNull(state.image)
    }

    @Test
    fun `leaving right after Save keeps the commitment and its screenshot`() = runTimed {
        val viewModel = capture(ApiResult.Success("Mike Landlord\nI will pay tomorrow."))
        viewModel.uiState.first { !it.isReading }
        val owner = ViewModelStore().apply { put("capture", viewModel) }
        viewModel.save()
        owner.clear()
        val saved = storage.repository.observeAll().first { it.isNotEmpty() }.single()
        kotlinx.coroutines.delay(300)
        assertTrue(File(Uri.parse(saved.screenshotUri).path!!).exists())
    }

    @Test
    fun `editing one field keeps what another device changed meanwhile`() = runTimed {
        storage.repository.create(commitment(id = "a", summary = "Old").copy(notes = "Old", dollarAmount = 12.345))
        val viewModel = EditCommitmentViewModel(storage.repository, detailId)
        val form = checkNotNull(viewModel.form.first { it != null })
        storage.repository.update("a") { it.copy(notes = "From the tablet", deadline = day(4)) }
        viewModel.onFormChange(form.copy(summary = "New"))
        viewModel.save()
        viewModel.uiState.first { it.isDone }
        val saved = checkNotNull(storage.repository.getById("a"))
        assertEquals(listOf("New", "From the tablet", day(4), 12.345), saved.run { listOf(summary, notes, deadline, dollarAmount) })
    }
}
