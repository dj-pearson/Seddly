package com.pearsonmedia.seddly.service

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.service.account.AccountDeletionService
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AccountDeletionTest {
    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage()

    private val route = "DELETE /functions/v1/delete-account"

    @Test
    fun `the phone is wiped only once the server has deleted everything`() = runTimed {
        backend.signIn()
        storage.repository.create(commitment(id = "a"))
        val service = AccountDeletionService(backend.client, backend.auth, wipeService(backend, storage))

        backend.reply(route, """{"error":"internal_error"}""", 500)
        assertEquals(ServiceFailure.SERVICE_UNAVAILABLE, (service.deleteAccount() as ApiResult.Failure).reason)
        backend.reply(route, """{"deleted":false}""")
        assertEquals(ServiceFailure.SERVICE_UNAVAILABLE, (service.deleteAccount() as ApiResult.Failure).reason)
        assertNotNull(storage.repository.getById("a"))
        assertNotNull(backend.auth.session.value)

        val responses = Json.parseToJsonElement(fixture("delete-account.json")).jsonObject.getValue("responses").jsonObject
        backend.reply(route, responses.getValue("no_apple").toString())
        assertEquals(ApiResult.Success(emptySet<WipeStep>()), service.deleteAccount())
        assertNull(storage.repository.getById("a"))
        assertNull(backend.auth.session.value)
        assertEquals("Bearer access-1", backend.sent(route).last().getHeader("Authorization"))
    }
}
