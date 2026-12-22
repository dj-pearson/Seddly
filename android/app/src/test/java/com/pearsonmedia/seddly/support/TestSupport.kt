package com.pearsonmedia.seddly.support

import android.app.Activity
import android.content.Context
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.remote.BackendConfig
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.repository.ReminderScheduler
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.auth.SecureStore
import com.pearsonmedia.seddly.service.auth.Session
import com.pearsonmedia.seddly.service.billing.BillingFailure
import com.pearsonmedia.seddly.service.billing.BillingGateway
import com.pearsonmedia.seddly.service.billing.BillingOutcome
import com.pearsonmedia.seddly.service.billing.OwnedPurchase
import com.pearsonmedia.seddly.service.billing.PlanOffer
import com.pearsonmedia.seddly.service.billing.Replacement
import com.pearsonmedia.seddly.ui.UndoableChanges
import com.pearsonmedia.seddly.ui.UserMessages
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.rules.ExternalResource
import org.junit.rules.TestWatcher
import org.junit.runner.Description
import java.io.File
import java.time.LocalDate
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

val context: Context get() = ApplicationProvider.getApplicationContext()

/** Real dispatchers, because Room and OkHttp use their own threads. */
fun runTimed(block: suspend () -> Unit) = runBlocking { withTimeout(20_000) { block() } }

fun day(offset: Long): Long = DeadlineRules.toMillis(LocalDate.now().plusDays(offset))

fun commitment(
    id: String = java.util.UUID.randomUUID().toString(),
    entityName: String = "Acme",
    summary: String = "Fix the heater",
    deadline: Long? = null,
    status: String = "pending"
) = CommitmentEntity(id = id, entityName = entityName, summary = summary, deadline = deadline, status = status)

class FakeTier(tier: SubscriptionTier = SubscriptionTier.FREE) : TierProvider {
    override val currentTier = MutableStateFlow(tier)
    override suspend fun load() = currentTier.value
}

class FakeReminders : ReminderScheduler {
    /** Last known state per id; removed on cancel. */
    val scheduled = ConcurrentHashMap<String, CommitmentEntity>()
    val cancelled = CopyOnWriteArrayList<String>()

    override suspend fun reconcile(commitment: CommitmentEntity) {
        scheduled[commitment.id] = commitment
    }

    override suspend fun cancel(commitmentId: String) {
        scheduled.remove(commitmentId)
        cancelled += commitmentId
    }
}

class MemoryStore : SecureStore {
    val values = ConcurrentHashMap<String, String>()
    override fun getString(key: String) = values[key]
    override fun putString(key: String, value: String) {
        values[key] = value
    }

    override fun remove(key: String) {
        values.remove(key)
    }

    override fun clearAll() = values.clear()
}

class FakeGateway(
    var owned: List<OwnedPurchase> = emptyList(),
    var plans: BillingOutcome<List<PlanOffer>> = BillingOutcome.Success(emptyList())
) : BillingGateway {
    data class Launch(val offer: PlanOffer, val accountId: String, val replacing: Replacement?)

    override val updates = MutableSharedFlow<BillingOutcome<List<OwnedPurchase>>>(extraBufferCapacity = 8)
    val launches = mutableListOf<Launch>()
    val acknowledged = CopyOnWriteArrayList<String>()
    var isReachable = true
    var acceptsAcknowledgement = true

    override suspend fun offers() = plans
    override suspend fun purchases() =
        if (isReachable) BillingOutcome.Success(owned) else BillingOutcome.Failure(BillingFailure.UNAVAILABLE)

    override suspend fun acknowledge(token: String): Boolean {
        acknowledged += token
        return acceptsAcknowledgement
    }

    override suspend fun launch(activity: Activity, offer: PlanOffer, accountId: String, replacing: Replacement?): BillingOutcome<Unit> {
        launches += Launch(offer, accountId, replacing)
        return BillingOutcome.Success(Unit)
    }
}

/** A Supabase stand-in. Each path gets a handler; anything else fails the request with 404. */
class FakeBackend : ExternalResource() {
    private val server = MockWebServer()
    private val handlers = ConcurrentHashMap<String, (RecordedRequest) -> MockResponse>()
    val requests = CopyOnWriteArrayList<RecordedRequest>()
    val store = MemoryStore()
    lateinit var config: BackendConfig
    lateinit var client: SupabaseClient
    lateinit var auth: AuthService

    override fun before() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                requests += request
                val path = request.requestUrl!!.encodedPath
                return handlers["${request.method} $path"]?.invoke(request)
                    ?: MockResponse().setResponseCode(404).setBody("""{"error":"not_found"}""")
            }
        }
        server.start()
        config = BackendConfig(server.url("/").toString().trimEnd('/'), "anon-key", "")
        client = SupabaseClient(config, OkHttpClient())
        auth = AuthService(client, store)
    }

    override fun after() = server.shutdown()

    fun on(route: String, handler: (RecordedRequest) -> MockResponse) {
        handlers[route] = handler
    }

    fun reply(route: String, body: String, status: Int = 200) = on(route) { json(body, status) }

    fun sent(route: String) = requests.filter { "${it.method} ${it.requestUrl!!.encodedPath}" == route }

    fun signIn(userId: String = USER_ID, isAnonymous: Boolean = false, expiresInMs: Long = 3_600_000) {
        val session = Session("access-1", "refresh-1", System.currentTimeMillis() + expiresInMs, userId, isAnonymous = isAnonymous)
        store.putString("session", SupabaseClient.json.encodeToString(session))
    }

    fun shutDown() = server.shutdown()

    companion object {
        const val USER_ID = "5e0f8a3c-6d21-4a77-8b1e-2f9c4d7e1a60"

        fun json(body: String, status: Int = 200): MockResponse =
            MockResponse().setResponseCode(status).setHeader("Content-Type", "application/json").setBody(body)

        fun session(userId: String = USER_ID, isAnonymous: Boolean = true, access: String = "access-2") =
            """{"access_token":"$access","refresh_token":"refresh-2","expires_in":3600,"user":{"id":"$userId","is_anonymous":$isAnonymous}}"""
    }
}

/** An in-memory database with everything the repository needs around it. */
class TestStorage(tier: SubscriptionTier = SubscriptionTier.FREE) : ExternalResource() {
    val tier = FakeTier(tier)
    val reminders = FakeReminders()
    var syncRequests = 0
    private var settingsFile: File? = null
    lateinit var database: SeddlyDatabase
    lateinit var settings: AppSettings
    lateinit var repository: CommitmentRepository
    val messages = UserMessages()
    val changes get() = UndoableChanges(repository, messages)

    override fun before() {
        database = Room.inMemoryDatabaseBuilder(context, SeddlyDatabase::class.java).allowMainThreadQueries().build()
        val file = File.createTempFile("settings", ".preferences_pb").also { it.delete() }
        settingsFile = file
        settings = AppSettings(PreferenceDataStoreFactory.create { file })
        repository = CommitmentRepository(database, tier, reminders) { syncRequests++ }
    }

    override fun after() {
        database.close()
        settingsFile?.delete()
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class MainDispatcherRule : TestWatcher() {
    override fun starting(description: Description) = Dispatchers.setMain(UnconfinedTestDispatcher())
    override fun finished(description: Description) = Dispatchers.resetMain()
}

fun fixture(name: String): String =
    checkNotNull(FakeBackend::class.java.classLoader!!.getResource(name)) { "Missing fixture $name" }.readText()
