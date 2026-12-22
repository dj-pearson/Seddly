package com.pearsonmedia.seddly.service

import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.BackendConfig
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.auth.GoogleSignInService
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.MemoryStore
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class AuthServiceTest {
    @get:Rule
    val backend = FakeBackend()
    private val auth get() = backend.auth

    @Test
    fun `an anonymous identity is created once and kept`() = runTimed {
        backend.reply("POST /auth/v1/signup", FakeBackend.session())
        val session = (auth.ensureIdentity() as ApiResult.Success).value
        auth.ensureIdentity()
        assertTrue(session.isAnonymous)
        val request = backend.sent("POST /auth/v1/signup").single()
        assertEquals("{}", request.body.readUtf8())
        assertEquals("anon-key", request.getHeader("apikey"))
        assertNull("The anon key is never a Bearer token", request.getHeader("Authorization"))
        assertEquals(FakeBackend.USER_ID, AuthService(backend.client, backend.store).load()?.userId)
    }

    @Test
    fun `google sign-in sends the token and the raw nonce`() = runTimed {
        backend.reply("POST /auth/v1/token", FakeBackend.session(isAnonymous = false))
        val session = (auth.signInWithGoogle("id-token", "raw") as ApiResult.Success).value
        assertEquals(false, session.isAnonymous)
        val request = backend.sent("POST /auth/v1/token").single()
        assertEquals("id_token", request.requestUrl?.queryParameter("grant_type"))
        assertEquals("""{"provider":"google","id_token":"id-token","nonce":"raw"}""", request.body.readUtf8())
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", GoogleSignInService.sha256("abc"))
    }

    @Test
    fun `concurrent requests share one refresh`() = runTimed {
        backend.signIn(expiresInMs = 1_000)
        backend.reply("POST /auth/v1/token", FakeBackend.session())
        backend.reply("GET /ping", "{}")
        coroutineScope {
            List(6) { async(Dispatchers.IO) { auth.authorized { backend.client.send("GET", "ping", it) } } }.awaitAll()
        }
        assertEquals(1, backend.sent("POST /auth/v1/token").size)
        assertTrue(backend.sent("GET /ping").all { it.getHeader("Authorization") == "Bearer access-2" })
    }

    @Test
    fun `a rejected token is refreshed and the request repeated once`() = runTimed {
        backend.signIn()
        backend.reply("POST /auth/v1/token", FakeBackend.session())
        backend.on("GET /ping") {
            if (it.getHeader("Authorization") == "Bearer access-2") FakeBackend.json("{}") else FakeBackend.json("{}", 401)
        }
        assertTrue(auth.authorized { backend.client.send("GET", "ping", it) } is ApiResult.Success)
        assertEquals(2, backend.sent("GET /ping").size)
    }

    @Test
    fun `only a definitive refusal signs out`() = runTimed {
        backend.signIn(expiresInMs = 0)
        backend.reply("POST /auth/v1/token", "{}", 503)
        assertEquals(
            ApiResult.Failure(ServiceFailure.SERVICE_UNAVAILABLE, status = 503),
            auth.authorized { error("must not be sent") }
        )
        assertNotNull(auth.session.value)

        backend.reply("POST /auth/v1/token", """{"error":"invalid_grant"}""", 400)
        assertEquals(ApiResult.Failure(ServiceFailure.SIGNED_OUT), auth.authorized { error("must not be sent") })
        assertNull(auth.session.value)
        assertNull(backend.store.getString("session"))
    }

    @Test
    fun `being offline keeps the session`() = runTimed {
        backend.signIn(expiresInMs = 0)
        backend.shutDown()
        assertEquals(ApiResult.Failure(ServiceFailure.OFFLINE), auth.authorized { error("must not be sent") })
        assertNotNull(auth.session.value)
    }

    @Test
    fun `a build without settings reports itself unavailable`() = runTimed {
        val blank = AuthService(SupabaseClient(BackendConfig("", "", ""), OkHttpClient()), MemoryStore())
        assertEquals(ApiResult.Failure(ServiceFailure.NOT_CONFIGURED), blank.ensureIdentity())
        assertEquals(ApiResult.Failure(ServiceFailure.NOT_CONFIGURED), blank.authorized { error("must not be sent") })
    }

    @Test
    fun `an answer that is not a refusal keeps the session`() = runTimed {
        backend.signIn(expiresInMs = 0)
        listOf(403, 404, 405, 422).forEach { status ->
            backend.reply("POST /auth/v1/token", "{}", status)
            assertTrue(auth.authorized { error("must not be sent") } is ApiResult.Failure)
            assertNotNull("Status $status", auth.session.value)
        }
    }
}
