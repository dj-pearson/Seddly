package com.pearsonmedia.seddly.service

import android.app.Activity
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.billing.BillingFailure
import com.pearsonmedia.seddly.service.billing.BillingOutcome
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.billing.OffersState
import com.pearsonmedia.seddly.service.billing.OwnedPurchase
import com.pearsonmedia.seddly.service.billing.PlanOffer
import com.pearsonmedia.seddly.service.billing.Products
import com.pearsonmedia.seddly.service.billing.PurchaseState
import com.pearsonmedia.seddly.service.billing.Replacement
import com.pearsonmedia.seddly.service.billing.RestoreResult
import com.pearsonmedia.seddly.service.billing.VerificationState
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.FakeGateway
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.support.runTimed
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallUiState
import io.mockk.mockk
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class BillingServiceTest {
    @get:Rule
    val backend = FakeBackend()
    private val gateway = FakeGateway()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val activity = mockk<Activity>()
    private var retries = 0
    private val billing by lazy { service() }

    private fun service() = BillingService(gateway, backend.auth, backend.client, backend.store, { retries++ }, scope)
    private val contract = Json.parseToJsonElement(fixture("verify-purchase.json")).jsonObject
    private fun answer(name: String) = contract.getValue("responses").jsonObject.getValue(name).toString()

    private fun owned(product: String, token: String = product, purchased: Boolean = true, acknowledged: Boolean = true) =
        OwnedPurchase(token, listOf(product), purchased, acknowledged)

    private fun offer(product: String, micros: Long = 1) =
        PlanOffer(product, Products.tierOf(product), Products.isYearly(product), "price", micros)

    @After
    fun tearDown() = scope.cancel()

    @Test
    fun `without a purchase nothing touches the network`() = runTimed {
        billing.start()
        billing.refresh()
        billing.verify()
        assertEquals(RestoreResult.NOTHING_TO_RESTORE, billing.restore())
        assertEquals(SubscriptionTier.FREE, billing.load())
        assertTrue(backend.requests.isEmpty())
    }

    @Test
    fun `the highest active plan wins and a pending one does not count`() = runTimed {
        backend.reply("POST /auth/v1/signup", FakeBackend.session())
        gateway.owned = listOf(owned(Products.PRO_PLUS_YEARLY, purchased = false))
        billing.refresh()
        assertEquals(SubscriptionTier.FREE, billing.load())
        gateway.owned = listOf(owned(Products.PRO_MONTHLY), owned(Products.PRO_PLUS_YEARLY))
        billing.refresh()
        assertEquals(SubscriptionTier.PRO_PLUS, billing.load())
        assertEquals(Products.PRO_PLUS_YEARLY, billing.activeProductId.value)
        assertEquals("Known before Play answers next time", SubscriptionTier.PRO_PLUS, service().load())
    }

    @Test
    fun `an identity exists before the purchase starts`() = runTimed {
        backend.reply("POST /auth/v1/signup", FakeBackend.session())
        billing.buy(activity, offer(Products.PRO_MONTHLY))
        assertEquals(FakeGateway.Launch(offer(Products.PRO_MONTHLY), FakeBackend.USER_ID, null), gateway.launches.single())
    }

    @Test
    fun `no purchase starts when the server cannot be reached`() = runTimed {
        backend.reply("POST /auth/v1/signup", "{}", 500)
        billing.buy(activity, offer(Products.PRO_MONTHLY))
        assertTrue(gateway.launches.isEmpty())
        assertEquals(PurchaseState.Failed(BillingFailure.SERVER_UNAVAILABLE), billing.purchaseState.value)
    }

    @Test
    fun `changing plan replaces the old one`() = runTimed {
        backend.signIn()
        gateway.owned = listOf(owned(Products.PRO_MONTHLY, token = "old"))
        billing.buy(activity, offer(Products.PRO_PLUS_MONTHLY))
        assertEquals(Replacement("old", immediate = true), gateway.launches.last().replacing)
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY, token = "old"))
        billing.buy(activity, offer(Products.PRO_MONTHLY))
        assertEquals(Replacement("old", immediate = false), gateway.launches.last().replacing)
        billing.buy(activity, offer(Products.PRO_PLUS_MONTHLY))
        assertNull(gateway.launches.last().replacing)
    }

    @Test
    fun `a purchase is acknowledged and verified as the contract says`() = runTimed {
        backend.signIn()
        backend.reply("POST /functions/v1/verify-purchase", answer("active"))
        billing.start()
        gateway.updates.subscriptionCount.first { it > 0 }
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY, token = "play-token-0123456789", acknowledged = false))
        gateway.updates.emit(BillingOutcome.Success(gateway.owned))
        billing.verification.first { it is VerificationState.Verified }
        assertEquals(PurchaseState.Completed(SubscriptionTier.PRO_PLUS), billing.purchaseState.first { it is PurchaseState.Completed })
        assertEquals("play-token-0123456789", gateway.acknowledged.first())
        val request = backend.sent("POST /functions/v1/verify-purchase").first()
        assertEquals(
            contract.getValue("requests").jsonObject["google"],
            Json.parseToJsonElement(request.body.readUtf8())
        )
    }

    @Test
    fun `the server can lower the plan and every status is understood`() = runTimed {
        backend.signIn()
        gateway.owned = listOf(owned(Products.PRO_MONTHLY))
        billing.refresh()
        mapOf(
            "grace_period" to SubscriptionTier.PRO, "expired" to SubscriptionTier.FREE,
            "revoked" to SubscriptionTier.FREE, "none" to SubscriptionTier.FREE
        ).forEach { (name, tier) ->
            backend.reply("POST /functions/v1/verify-purchase", answer(name))
            billing.verify(force = true)
            assertEquals(name, VerificationState.Verified(tier), billing.verification.value)
            assertEquals(name, tier, billing.load())
        }
    }

    @Test
    fun `an unreachable server keeps the plan and tries again later`() = runTimed {
        backend.signIn()
        gateway.owned = listOf(owned(Products.PRO_MONTHLY))
        billing.refresh()
        backend.reply("POST /functions/v1/verify-purchase", """{"error":"internal"}""", 500)
        billing.verify(force = true)
        assertEquals(VerificationState.Failed(ServiceFailure.SERVICE_UNAVAILABLE), billing.verification.value)
        assertEquals(SubscriptionTier.PRO, billing.load())
        assertTrue(retries > 0)
    }

    @Test
    fun `a new identity presents the purchase again`() = runTimed {
        backend.signIn(isAnonymous = true)
        backend.reply("POST /functions/v1/verify-purchase", answer("active"))
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY))
        billing.start()
        backend.auth.load()
        billing.refresh()
        billing.verification.first { it is VerificationState.Verified }
        backend.reply("POST /auth/v1/token", FakeBackend.session(userId = "second", isAnonymous = false, access = "google"))
        backend.auth.signInWithGoogle("t", "n")
        while (backend.sent("POST /functions/v1/verify-purchase").none { it.getHeader("Authorization") == "Bearer google" }) {
            kotlinx.coroutines.delay(10)
        }
    }

    @Test
    fun `missing products are unavailable, not blank`() = runTimed {
        billing.loadOffers()
        assertEquals(OffersState.Unavailable, billing.offers.value)
        gateway.plans = BillingOutcome.Success(listOf(offer(Products.PRO_MONTHLY)))
        billing.loadOffers()
        assertTrue(billing.offers.value is OffersState.Ready)
    }

    @Test
    fun `the saving is computed from live prices`() {
        fun state(yearly: Long) = PaywallUiState(
            OffersState.Ready(
                listOf(
                    offer(Products.PRO_MONTHLY, 5_000_000), offer(Products.PRO_YEARLY, yearly),
                    offer(Products.PRO_PLUS_MONTHLY, 10_000_000), offer(Products.PRO_PLUS_YEARLY, 60_000_000)
                )
            )
        )
        assertEquals(33, state(40_000_000).yearlySavingPercent)
        assertNull(state(60_000_000).yearlySavingPercent)
        assertNull(PaywallUiState().yearlySavingPercent)
    }

    @Test
    fun `no purchase starts while the running plan is unknown`() = runTimed {
        backend.signIn()
        gateway.owned = listOf(owned(Products.PRO_MONTHLY))
        gateway.isReachable = false
        billing.buy(activity, offer(Products.PRO_PLUS_MONTHLY))
        assertTrue("Would run beside the old plan, and be paid twice", gateway.launches.isEmpty())
        assertEquals(PurchaseState.Failed(BillingFailure.UNAVAILABLE), billing.purchaseState.value)
    }

    @Test
    fun `a plan the server had ended is asked about again soon`() = runTimed {
        backend.signIn()
        val anHourAgo = System.currentTimeMillis() - 3_600_000
        backend.store.putString("verified_purchase", """{"token":"t","userId":"${FakeBackend.USER_ID}","tier":"free","at":$anHourAgo}""")
        backend.reply("POST /functions/v1/verify-purchase", answer("active"))
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY, token = "t"))
        billing.refresh()
        billing.verify()
        assertEquals(SubscriptionTier.PRO_PLUS, billing.load())
    }

    @Test
    fun `a check that ends under another identity does not count for it`() = runTimed {
        backend.signIn(isAnonymous = true)
        backend.reply("POST /auth/v1/token", FakeBackend.session(userId = "second", isAnonymous = false, access = "google"))
        backend.on("POST /functions/v1/verify-purchase") {
            if (it.getHeader("Authorization") != "Bearer google") runBlocking { backend.auth.signInWithGoogle("t", "n") }
            FakeBackend.json(answer("active"))
        }
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY, token = "t"))
        billing.refresh()
        while (backend.sent("POST /functions/v1/verify-purchase").isEmpty()) delay(10)
        backend.auth.session.first { it?.userId == "second" }
        delay(200)
        billing.verify()
        assertTrue(
            "The new account never presented the purchase",
            backend.sent("POST /functions/v1/verify-purchase").any { it.getHeader("Authorization") == "Bearer google" }
        )
    }

    @Test
    fun `an acknowledgement that failed is tried again without opening the app`() = runTimed {
        backend.signIn()
        backend.reply("POST /functions/v1/verify-purchase", answer("active"))
        gateway.acceptsAcknowledgement = false
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY, acknowledged = false))
        billing.refresh()
        assertTrue("Google refunds it after three days", retries > 0)
    }

    @Test
    fun `a change at the next renewal is not announced as done`() = runTimed {
        backend.signIn()
        backend.reply("POST /functions/v1/verify-purchase", answer("active"))
        billing.start()
        gateway.updates.subscriptionCount.first { it > 0 }
        gateway.owned = listOf(owned(Products.PRO_PLUS_MONTHLY))
        billing.buy(activity, offer(Products.PRO_MONTHLY))
        gateway.updates.emit(BillingOutcome.Success(gateway.owned))
        assertEquals(PurchaseState.Scheduled(SubscriptionTier.PRO), billing.purchaseState.first { it != PurchaseState.InProgress })
    }

    @Test
    fun `after everything was deleted an old purchase is not remembered`() = runTimed {
        backend.signIn()
        gateway.owned = listOf(owned(Products.PRO_MONTHLY))
        billing.refresh()
        gateway.isReachable = false
        billing.reset()
        assertNull(billing.activeProductId.value)
        assertEquals(SubscriptionTier.FREE, billing.load())
    }
}
