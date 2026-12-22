package com.pearsonmedia.seddly.ui

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.PrivacyAuditEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.settings.SettingsSnapshot
import com.pearsonmedia.seddly.domain.History
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.auth.Session
import com.pearsonmedia.seddly.service.billing.OffersState
import com.pearsonmedia.seddly.service.billing.PlanOffer
import com.pearsonmedia.seddly.service.billing.Products
import com.pearsonmedia.seddly.service.capture.CommitmentDraft
import com.pearsonmedia.seddly.service.capture.PhotoAccess
import com.pearsonmedia.seddly.service.export.LedgerFormat
import com.pearsonmedia.seddly.support.MainDispatcherRule
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import com.pearsonmedia.seddly.ui.navigation.BottomTabs
import com.pearsonmedia.seddly.ui.navigation.SideTabs
import com.pearsonmedia.seddly.ui.navigation.Tab
import com.pearsonmedia.seddly.ui.screens.audit.AuditLogContent
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewContent
import com.pearsonmedia.seddly.ui.screens.capture.CaptureUiState
import com.pearsonmedia.seddly.ui.screens.capture.ReviewItem
import com.pearsonmedia.seddly.ui.screens.detail.DetailActions
import com.pearsonmedia.seddly.ui.screens.detail.DetailContent
import com.pearsonmedia.seddly.ui.screens.detail.DetailUiState
import com.pearsonmedia.seddly.ui.screens.dispute.DisputeContent
import com.pearsonmedia.seddly.ui.screens.dispute.DisputeUiState
import com.pearsonmedia.seddly.ui.screens.dispute.SummaryStep
import com.pearsonmedia.seddly.ui.screens.export.ExportContent
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerScreen
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerViewModel
import com.pearsonmedia.seddly.ui.screens.letter.LetterContent
import com.pearsonmedia.seddly.ui.screens.letter.LetterUiState
import com.pearsonmedia.seddly.ui.screens.lock.LockContent
import com.pearsonmedia.seddly.ui.screens.manual.CommitmentFormPage
import com.pearsonmedia.seddly.ui.screens.onboarding.OnboardingContent
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallContent
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallUiState
import com.pearsonmedia.seddly.ui.screens.people.PeopleContent
import com.pearsonmedia.seddly.ui.screens.people.PeopleUiState
import com.pearsonmedia.seddly.ui.screens.people.PersonContent
import com.pearsonmedia.seddly.ui.screens.people.PersonUiState
import com.pearsonmedia.seddly.ui.screens.review.ReviewQueueContent
import com.pearsonmedia.seddly.ui.screens.review.ReviewQueueUiState
import com.pearsonmedia.seddly.ui.screens.settings.SettingsActions
import com.pearsonmedia.seddly.ui.screens.settings.SettingsActivityState
import com.pearsonmedia.seddly.ui.screens.settings.SettingsContent
import com.pearsonmedia.seddly.ui.screens.settings.SettingsUiState
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * Draws every screen in both themes, with the largest common text size and on
 * a tablet, to build/outputs/screens/<variant>/. Fails when something that can
 * be tapped is smaller than 48dp or has nothing to read out.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GalleryTest(private val variant: Variant) {
    enum class Variant(val qualifiers: String, val isDark: Boolean = false, val fontScale: Float = 1f) {
        PHONE("w411dp-h891dp-xhdpi"),
        PHONE_DARK("w411dp-h891dp-night-xhdpi", isDark = true),
        LARGE_TEXT("w411dp-h1900dp-xhdpi", fontScale = 2f),
        TABLET_DARK("w840dp-h1100dp-night-xhdpi", isDark = true)
    }

    @get:Rule(order = 0)
    val main = MainDispatcherRule()

    @get:Rule(order = 1)
    val device = object : ExternalResource() {
        override fun before() {
            RuntimeEnvironment.setQualifiers(variant.qualifiers)
            RuntimeEnvironment.setFontScale(variant.fontScale)
        }
    }

    @get:Rule(order = 2)
    val storage = TestStorage(SubscriptionTier.PRO)

    @get:Rule(order = 3)
    val compose = createAndroidComposeRule<ComponentActivity>()

    private fun row(id: String, name: String, summary: String, status: String, deadline: Long?, amount: Double? = null, category: String = "uncategorized") =
        CommitmentEntity(
            id = id, entityName = name, summary = summary, status = status, deadline = deadline, dollarAmount = amount,
            category = category, createdAt = day(-6), fulfilledAt = if (status == "fulfilled") day(-1) else null
        )

    private val rows = listOf(
        row("a", "Marlow Property Management", "Return the full deposit within 14 days of move-out", "overdue", day(-4), 1800.0, "housing"),
        row("b", "Northbeam Internet", "Credit the account for the March outage", "pending", day(2), 42.5, "utilities"),
        row("c", "Priya", "Send the signed copy of the lease addendum", "pending", null),
        row("d", "Marlow Property Management", "Repair the bathroom fan", "disputed", day(-20), category = "housing"),
        row("e", "Marlow Property Management", "Replace the front door lock", "fulfilled", day(-2), category = "housing")
    )
    private val person = PersonSummary("p", "Marlow Property Management", rows.filter { it.entityName.startsWith("Marlow") })
    private val priya = PersonSummary("q", "Priya", rows.filter { it.entityName == "Priya" })
    private val offers = OffersState.Ready(
        listOf(
            Triple(Products.PRO_MONTHLY, "€4,99", 4_990_000L), Triple(Products.PRO_YEARLY, "€39,99", 39_990_000L),
            Triple(Products.PRO_PLUS_MONTHLY, "€9,99", 9_990_000L), Triple(Products.PRO_PLUS_YEARLY, "€79,99", 79_990_000L)
        ).map { (id, price, micros) -> PlanOffer(id, Products.tierOf(id), Products.isYearly(id), price, micros) }
    )
    private val summary by lazy {
        Json.parseToJsonElement(fixture("generate-dispute-summary.json")).jsonObject.getValue("response")
            .jsonObject.getValue("summary").jsonPrimitive.content
    }

    @Composable
    private fun WithTabs(tab: Tab, content: @Composable () -> Unit) {
        val isWide = variant == Variant.TABLET_DARK
        Row {
            if (isWide) SideTabs(tab) {}
            Scaffold(bottomBar = { if (!isWide) BottomTabs(tab) {} }) { Box(Modifier.padding(it)) { content() } }
        }
    }

    @Composable
    private fun Dispute(step: SummaryStep, excluded: Set<String> = emptySet()) =
        DisputeContent(DisputeUiState(person, excluded, step, isIncluded = true, isLoading = false), {}, {}, {}, {}, {}, {})

    private fun screens(ledger: LedgerViewModel): Map<String, @Composable () -> Unit> {
        val text = "Mike Landlord\nI will return your deposit of $1,800 by Friday."
        val draft = CommitmentDraft("Mike Landlord", "I will return your deposit of $1,800 by Friday.", text, day(3), 1800.0, CommitmentCategory.HOUSING, null, 7)
        val form = CommitmentFormState("Mike Landlord", draft.summary, CommitmentCategory.HOUSING, day(3), "1800.00")
        val account = Session("a", "b", 0, "u", "sam@example.com", isAnonymous = false)
        return linkedMapOf(
            "onboarding_1" to { OnboardingContent(rememberPagerState(0) { 3 }, SnackbarHostState()) {} },
            "onboarding_2" to { OnboardingContent(rememberPagerState(1) { 3 }, SnackbarHostState()) {} },
            "onboarding_3" to { OnboardingContent(rememberPagerState(2) { 3 }, SnackbarHostState()) {} },
            "lock" to { LockContent(true, null, {}, {}) },
            "lock_problem" to { LockContent(false, "Too many attempts. Try again later.", {}, {}) },
            "ledger" to { WithTabs(Tab.LEDGER) { LedgerScreen({}, {}, {}, {}, {}, ledger) } },
            "detail" to { DetailContent(DetailUiState(rows[0].copy(notes = "Asked twice by email.", source = "auto", confidenceScore = 8), "p", isLoading = false), DetailActions()) },
            "detail_done_limit" to { DetailContent(DetailUiState(rows[4], "p", limitReached = true, isLoading = false), DetailActions()) },
            "form" to { CommitmentFormPage("Edit commitment", form.copy(summary = ""), showMissing = true, isSaving = false, {}, {}, {}) },
            "people" to { WithTabs(Tab.PEOPLE) { PeopleContent(PeopleUiState(listOf(person, priya), person to person.copy(id = "r", name = "Marlow Property"), isLoading = false), {}, { _, _ -> }, {}) } },
            "people_empty" to { WithTabs(Tab.PEOPLE) { PeopleContent(PeopleUiState(isLoading = false), {}, { _, _ -> }, {}) } },
            "person" to { PersonContent(PersonUiState(person, History(person.commitments, 2), hasDisputeTools = true, isLoading = false), {}, {}, {}, {}, {}) },
            "person_no_data" to { PersonContent(PersonUiState(priya, History(priya.commitments, 0), isLoading = false), {}, {}, {}, {}, {}) },
            "dispute_choose" to { Dispute(SummaryStep.Choosing, setOf("e")) },
            "dispute_writing" to { Dispute(SummaryStep.Writing) },
            "dispute_written" to { Dispute(SummaryStep.Written(summary, person.commitments)) },
            "dispute_timeline" to { Dispute(SummaryStep.Timeline(person.commitments, ServiceFailure.OFFLINE)) },
            "dispute_plan" to { DisputeContent(DisputeUiState(person, isLoading = false), {}, {}, {}, {}, {}, {}) },
            "letter" to { LetterContent(LetterUiState(person, CommitmentCategory.HOUSING, "Sam Doe", isIncluded = true, isLoading = false), {}, {}, {}, {}) },
            "export" to { ExportContent(12, {}) { LedgerFormat.CSV.export(rows) } },
            "audit" to {
                AuditLogContent(
                    listOf(
                        PrivacyAuditEntry(timestamp = day(0), eventType = "cloud_sync", destination = "https://example.supabase.co", itemCount = 3, textLengthSent = 1840),
                        PrivacyAuditEntry(timestamp = day(0) - 1, eventType = "ai_extraction", destination = "https://example.supabase.co", textLengthSent = 412),
                        PrivacyAuditEntry(timestamp = day(-3), eventType = "dispute_summary", destination = "https://example.supabase.co", itemCount = 4, textLengthSent = 903)
                    )
                ) {}
            },
            "audit_empty" to { AuditLogContent(emptyList()) {} },
            "capture" to { CaptureReviewContent(CaptureUiState(isReading = false, text = text, items = listOf(ReviewItem(draft, form)), canUseAi = true), { _, _ -> }, {}, {}, {}, {}, {}) },
            "review" to {
                ReviewQueueContent(
                    ReviewQueueUiState(
                        isLoading = false,
                        screenshots = listOf(
                            ProcessingQueueEntry(screenshotUri = "a", extractedText = "I will send the keys tomorrow", processingStatus = "awaiting_review"),
                            ProcessingQueueEntry(screenshotUri = "b", processingStatus = "failed", lastError = ServiceFailure.UNREADABLE_IMAGE.name)
                        ),
                        commitments = listOf(rows[1].copy(needsReview = true, confidenceScore = 5))
                    ), {}, {}, {}, {}, {}, {}, {}
                )
            },
            "settings_free" to { WithTabs(Tab.SETTINGS) { SettingsContent(SettingsUiState(), SettingsActions()) } },
            "settings_pro_plus" to {
                WithTabs(Tab.SETTINGS) {
                    SettingsContent(
                        SettingsUiState(
                            SubscriptionTier.PRO_PLUS, SettingsSnapshot(autoScanEnabled = true, appLockEnabled = true, lastSyncAt = day(0)), account,
                            hasServerData = true, isSignInAvailable = true, isAiAvailable = true,
                            activity = SettingsActivityState(photoAccess = PhotoAccess.PARTIAL, syncFailure = ServiceFailure.OFFLINE, isLockAvailable = true)
                        ),
                        SettingsActions()
                    )
                }
            },
            "paywall" to { PaywallContent(PaywallUiState(offers), {}, {}, {}, {}, {}, {}) },
            "paywall_active" to { PaywallContent(PaywallUiState(offers, currentTier = SubscriptionTier.PRO, activeProductId = Products.PRO_YEARLY), {}, {}, {}, {}, {}, {}) }
        )
    }

    @Test
    fun `every screen`() {
        runBlocking {
            rows.forEach { storage.repository.create(it) }
            storage.repository.create(rows[2].copy(id = "f", needsReview = true))
        }
        val ledger = LedgerViewModel(storage.repository, storage.changes, storage.database.processingQueueDao(), storage.tier)
        val screens = screens(ledger)
        var shown by mutableStateOf(screens.keys.first())
        compose.setContent {
            SeddlyTheme(variant.isDark) {
                Surface(color = MaterialTheme.colorScheme.background) { key(shown) { screens.getValue(shown)() } }
            }
        }
        val problems = screens.keys.flatMap { name ->
            shown = name
            compose.waitForIdle()
            if (name == "ledger") compose.waitUntil(5_000) { ledger.uiState.value.commitments.isNotEmpty() }
            compose.waitForIdle()
            draw(name)
            compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsActions.OnClick)).fetchSemanticsNodes().mapNotNull { problem(it) }.map { "$name: $it" }
        }
        assertEquals(emptyList<String>(), problems)
    }

    private fun problem(node: SemanticsNode): String? {
        val density = compose.activity.resources.displayMetrics.density
        val label = listOfNotNull(
            node.config.getOrElseNullable(SemanticsProperties.ContentDescription) { null }?.joinToString(),
            node.config.getOrElseNullable(SemanticsProperties.Text) { null }?.joinToString(),
            node.config.getOrElseNullable(SemanticsProperties.EditableText) { null }?.text
        ).joinToString()
        val area: Rect = node.touchBoundsInRoot
        // Rows cut off by the edge of a scrolling page only look small.
        val isWhole = node.boundsInRoot.height >= node.size.height && node.boundsInRoot.width >= node.size.width
        val isField = SemanticsActions.SetText in node.config
        return when {
            label.isBlank() && !isField -> "nothing to read out at $area"
            isWhole && (area.width < 47.9f * density || area.height < 47.9f * density) -> "\"$label\" is ${area.width / density} x ${area.height / density}"
            else -> null
        }
    }

    private fun draw(name: String) {
        val window = compose.activity.window
        // captureToImage waits for a frame that Robolectric never reports.
        val image = Bitmap.createBitmap(window.decorView.width, window.decorView.height, Bitmap.Config.ARGB_8888)
        PixelCopy.request(window, image, {}, Handler(Looper.getMainLooper()))
        shadowOf(Looper.getMainLooper()).idle()
        val file = File("build/outputs/screens/${variant.name.lowercase()}/$name.png").apply { parentFile!!.mkdirs() }
        file.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun variants() = Variant.entries.map { arrayOf<Any>(it) }
    }
}
