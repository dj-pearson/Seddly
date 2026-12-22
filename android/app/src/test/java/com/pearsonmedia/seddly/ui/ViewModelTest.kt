package com.pearsonmedia.seddly.ui

import android.net.Uri
import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.domain.DeadlineRules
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
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerStats
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerViewModel
import com.pearsonmedia.seddly.ui.screens.ledger.SortOption
import com.pearsonmedia.seddly.ui.screens.manual.ManualEntryViewModel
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
import java.io.File
import java.time.LocalDate
import java.time.ZoneId

@RunWith(AndroidJUnit4::class)
class ViewModelTest {
    @get:Rule
    val main = MainDispatcherRule()

    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage()

    private fun ledger() = LedgerViewModel(storage.repository, storage.database.processingQueueDao())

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
        viewModel.bulkUpdateStatus(CommitmentStatus.FULFILLED)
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
        viewModel.onStatusFilterChanged(CommitmentStatus.OVERDUE)
        val filtered = viewModel.uiState.first { it.selectedStatus != null }
        assertEquals(listOf("missed"), filtered.commitments.map { it.id })
        assertEquals(1, filtered.overdueCount)
        assertEquals(3, filtered.totalCount)
    }

    @Test
    fun `streak and week use the user's own days`() {
        val zone = ZoneId.of("Pacific/Auckland")
        val today = LocalDate.of(2026, 3, 10)
        fun done(daysAgo: Long, hour: Int) = commitment(status = "fulfilled")
            .copy(fulfilledAt = today.minusDays(daysAgo).atTime(hour, 30).atZone(zone).toInstant().toEpochMilli())
        val now = today.atTime(7, 0).atZone(zone).toInstant().toEpochMilli()
        val stats = LedgerStats.from(listOf(done(1, 23), done(2, 0), done(2, 12), done(4, 9), done(30, 9)), now, zone)
        assertEquals(2, stats.streakDays)
        assertEquals(listOf(0, 0, 1, 0, 2, 1, 0), stats.weekly)
        assertEquals(4, stats.fulfilledThisWeek)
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

    @Test
    fun `detail edits are saved and a deleted row shows as gone`() = runTimed {
        storage.repository.create(commitment(id = "a", deadline = day(-2)))
        val viewModel = CommitmentDetailViewModel(
            storage.repository, CoroutineScope(Dispatchers.Default), SavedStateHandle(mapOf("commitmentId" to "a"))
        )
        assertEquals("overdue", viewModel.uiState.first { !it.isLoading }.commitment?.status)
        viewModel.updateDeadline(day(2))
        viewModel.uiState.first { it.commitment?.status == "pending" }
        viewModel.updateSummary("   ")
        viewModel.updateSummary(" New text ")
        viewModel.uiState.first { it.commitment?.summary == "New text" }
        viewModel.delete()
        viewModel.uiState.first { !it.isLoading && it.commitment == null }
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
}
