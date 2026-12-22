package com.pearsonmedia.seddly.ui

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import androidx.activity.ComponentActivity
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.settings.SettingsSnapshot
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.auth.Session
import com.pearsonmedia.seddly.service.billing.BillingFailure
import com.pearsonmedia.seddly.service.billing.OffersState
import com.pearsonmedia.seddly.service.billing.PlanOffer
import com.pearsonmedia.seddly.service.billing.Products
import com.pearsonmedia.seddly.service.billing.PurchaseState
import com.pearsonmedia.seddly.service.capture.CommitmentDraft
import com.pearsonmedia.seddly.service.capture.PhotoAccess
import com.pearsonmedia.seddly.support.MainDispatcherRule
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import com.pearsonmedia.seddly.ui.components.CommitmentRow
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewContent
import com.pearsonmedia.seddly.ui.screens.capture.CaptureUiState
import com.pearsonmedia.seddly.ui.screens.capture.ReviewItem
import com.pearsonmedia.seddly.ui.screens.detail.DetailActions
import com.pearsonmedia.seddly.ui.screens.detail.DetailContent
import com.pearsonmedia.seddly.ui.screens.detail.DetailUiState
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerScreen
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerViewModel
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallContent
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallUiState
import com.pearsonmedia.seddly.ui.screens.review.ReviewQueueContent
import com.pearsonmedia.seddly.ui.screens.review.ReviewQueueUiState
import com.pearsonmedia.seddly.ui.screens.settings.SettingsActions
import com.pearsonmedia.seddly.ui.screens.settings.SettingsActivityState
import com.pearsonmedia.seddly.ui.screens.settings.SettingsContent
import com.pearsonmedia.seddly.ui.screens.settings.SettingsUiState
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * Drives the real screens. Each one is also drawn to
 * build/outputs/screens/<name>.png so a person can look at it.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h891dp-xhdpi")
class ScreenTest {
    @get:Rule(order = 0)
    val main = MainDispatcherRule()

    @get:Rule(order = 1)
    val storage = TestStorage(SubscriptionTier.PRO)

    @get:Rule(order = 2)
    val compose = createAndroidComposeRule<ComponentActivity>()

    private fun show(dark: Boolean = false, content: @Composable () -> Unit) = compose.setContent { SeddlyTheme(dark) { Surface(color = MaterialTheme.colorScheme.background, content = content) } }

    private fun draw(name: String) {
        compose.waitForIdle()
        // captureToImage waits for a frame that Robolectric never reports.
        val window = compose.activity.window
        val image = Bitmap.createBitmap(window.decorView.width, window.decorView.height, Bitmap.Config.ARGB_8888)
        PixelCopy.request(window, image, {}, Handler(Looper.getMainLooper()))
        shadowOf(Looper.getMainLooper()).idle()
        val file = File("build/outputs/screens/$name.png").apply { parentFile!!.mkdirs() }
        file.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private val offers = OffersState.Ready(
        listOf(
            Triple(Products.PRO_MONTHLY, "€4,99", 4_990_000L), Triple(Products.PRO_YEARLY, "€39,99", 39_990_000L),
            Triple(Products.PRO_PLUS_MONTHLY, "€9,99", 9_990_000L), Triple(Products.PRO_PLUS_YEARLY, "€79,99", 79_990_000L)
        ).map { (id, price, micros) -> PlanOffer(id, Products.tierOf(id), Products.isYearly(id), price, micros) }
    )

    @Composable
    private fun Paywall(state: PaywallUiState, onBuy: (PlanOffer) -> Unit = {}) =
        PaywallContent(state, {}, {}, onBuy, {}, {}, {})

    @Test
    fun `paywall shows Play's prices and the renewal terms`() {
        var bought: PlanOffer? = null
        show { Paywall(PaywallUiState(offers)) { bought = it } }
        compose.onNodeWithText("€39,99").assertIsDisplayed()
        compose.onNodeWithText("33%", substring = true).assertIsDisplayed()
        draw("paywall")
        compose.onNodeWithText("Subscribe to Pro+", substring = true).performScrollTo().performClick()
        assertEquals(Products.PRO_PLUS_YEARLY, bought?.productId)
        compose.onNodeWithText("Restore", substring = true).performScrollTo().assertIsDisplayed()
        draw("paywall_bottom")
    }

    @Test
    fun `paywall marks the running plan and explains a failure`() {
        show(dark = true) {
            Paywall(
                PaywallUiState(
                    offers, currentTier = SubscriptionTier.PRO, activeProductId = Products.PRO_YEARLY,
                    purchase = PurchaseState.Failed(BillingFailure.SERVER_UNAVAILABLE)
                )
            )
        }
        compose.onNodeWithText("no purchase was started", substring = true).assertIsDisplayed()
        draw("paywall_active_dark")
        compose.onNodeWithText("Switch to Pro+", substring = true).performScrollTo().assertIsEnabled()
    }

    @Test
    fun `paywall without prices offers a retry`() {
        show { Paywall(PaywallUiState(OffersState.Unavailable)) }
        compose.onNodeWithText("Try again").assertIsDisplayed()
    }

    @Test
    fun `the consent step shows the text and sends only what is left in it`() {
        var sent: String? = null
        val text = "Mike Landlord\nI will return your deposit of $1,800 by Friday."
        val draft = CommitmentDraft(
            "Mike Landlord", "I will return your deposit of $1,800 by Friday.", text, day(3), 1800.0,
            CommitmentCategory.HOUSING, null, 7
        )
        val form = CommitmentFormState("Mike Landlord", draft.summary, CommitmentCategory.HOUSING, day(3), "1800.00")
        show {
            CaptureReviewContent(
                CaptureUiState(isReading = false, text = text, items = listOf(ReviewItem(draft, form)), canUseAi = true),
                { _, _ -> }, {}, { sent = it }, {}, {}, {}
            )
        }
        draw("capture")
        compose.onNodeWithText("Analyze with AI", substring = true, ignoreCase = true).performClick()
        assertEquals(null, sent)
        draw("consent")
        compose.onNodeWithText("Mike Landlord\nI will", substring = true).performTextReplacement("I will return your deposit.")
        compose.onNodeWithText("Send text").performClick()
        assertEquals("I will return your deposit.", sent)
    }

    @Test
    fun `review queue`() {
        show {
            ReviewQueueContent(
                ReviewQueueUiState(
                    isLoading = false,
                    screenshots = listOf(
                        ProcessingQueueEntry(screenshotUri = "a", extractedText = "I will send the keys tomorrow", processingStatus = "awaiting_review"),
                        ProcessingQueueEntry(screenshotUri = "b", processingStatus = "failed", lastError = ServiceFailure.UNREADABLE_IMAGE.name)
                    ),
                    commitments = listOf(commitment(deadline = day(2)).copy(needsReview = true, confidenceScore = 5))
                ),
                {}, {}, {}, {}, {}, {}, {}
            )
        }
        compose.onNodeWithText("Try again").assertIsDisplayed()
        draw("review")
    }

    @Test
    fun `settings per plan`() {
        var plans = 0
        show { SettingsContent(SettingsUiState(), SettingsActions(onSeePlans = { plans++ })) }
        compose.onAllNodesWithText("Sync", substring = true)[0].assertExists()
        draw("settings_free")
        compose.onNodeWithText("Free").performClick()
        assertEquals(1, plans)
    }

    @Test
    fun `settings for a signed-in Pro+ user`() {
        var deleted = false
        show(dark = true) {
            SettingsContent(
                SettingsUiState(
                    SubscriptionTier.PRO_PLUS, SettingsSnapshot(autoScanEnabled = true),
                    Session("a", "b", 0, "u", "sam@example.com", isAnonymous = false), isSignInAvailable = true, isAiAvailable = true,
                    activity = SettingsActivityState(photoAccess = PhotoAccess.PARTIAL, syncFailure = ServiceFailure.OFFLINE)
                ),
                SettingsActions(onDeleteAll = { deleted = true })
            )
        }
        compose.onNodeWithText("sam@example.com", substring = true).assertExists()
        draw("settings_pro_plus_dark")
        compose.onNodeWithText("Delete all data", ignoreCase = true).performScrollTo().performClick()
        compose.onNode(isDialog()).assertExists()
        assertEquals(false, deleted)
        compose.onNodeWithText("Delete everything", ignoreCase = true).performClick()
        assertEquals(true, deleted)
    }

    @Test
    fun `ledger with rows, a banner and selection`() {
        runBlocking {
            storage.repository.create(commitment(id = "a", entityName = "Mike Landlord", deadline = day(-2)).copy(dollarAmount = 1800.0))
            storage.repository.create(commitment(id = "b", entityName = "Acme", summary = "Send keys", deadline = day(1)).copy(source = "auto", confidenceScore = 9))
            storage.repository.create(commitment().copy(needsReview = true))
        }
        val viewModel = LedgerViewModel(storage.repository, storage.changes, storage.database.processingQueueDao(), storage.tier)
        show { LedgerScreen({}, {}, {}, {}, {}, viewModel) }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Send keys").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("1 item to review").assertExists()
        draw("ledger")
        viewModel.startSelection("a")
        compose.waitUntil(5_000) { compose.onAllNodesWithText("1 selected").fetchSemanticsNodes().isNotEmpty() }
        draw("ledger_selection")
    }

    @Test
    fun `empty ledger offers both ways to start`() {
        val viewModel = LedgerViewModel(storage.repository, storage.changes, storage.database.processingQueueDao(), storage.tier)
        show { LedgerScreen({}, {}, {}, {}, {}, viewModel) }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("No commitments yet").fetchSemanticsNodes().isNotEmpty() }
        draw("ledger_empty")
    }

    @Test
    fun `TalkBack can do what a swipe does`() {
        val row = commitment(deadline = day(-2))
        val done = mutableListOf<String>()
        show { CommitmentRow(row, false, false, {}, { done += "select" }, { done += "fulfil" }, { done += "dismiss" }, { done += "snooze" }) }
        val actions = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions))
            .fetchSemanticsNode().config[SemanticsActions.CustomActions]
        assertEquals(listOf("Mark fulfilled", "Dismiss", "Snooze for 3 days", "Select"), actions.map { it.label })
        actions.forEach { it.action() }
        assertEquals(listOf("fulfil", "dismiss", "snooze", "select"), done)
    }

    @Test
    fun `detail offers status changes and the calendar`() {
        val calls = mutableListOf<Any>()
        val row = commitment(deadline = day(-2), status = "overdue").copy(dollarAmount = 1800.0)
        show { DetailContent(DetailUiState(row, "p", isLoading = false), DetailActions(onStatus = { calls += it }, onAddToCalendar = { calls += "calendar"; true })) }
        compose.onNodeWithText("$1,800").assertExists()
        compose.onNodeWithText("Mark fulfilled").performScrollTo().performClick()
        compose.onNodeWithText("Add to calendar").performScrollTo().performClick()
        assertEquals(listOf(CommitmentStatus.FULFILLED, "calendar"), calls)
    }
}
