package com.pearsonmedia.seddly.di

import android.content.Context
import androidx.room.Room
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.local.dao.PrivacyAuditDao
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.remote.BackendConfig
import com.pearsonmedia.seddly.data.repository.ReminderScheduler
import com.pearsonmedia.seddly.data.repository.SyncRequester
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.auth.KeystoreKey
import com.pearsonmedia.seddly.service.auth.SecureStorageService
import com.pearsonmedia.seddly.service.auth.SecureStore
import com.pearsonmedia.seddly.service.auth.StorageKey
import com.pearsonmedia.seddly.service.billing.BillingGateway
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.billing.PlayBillingGateway
import com.pearsonmedia.seddly.service.billing.VerificationRetry
import com.pearsonmedia.seddly.service.billing.VerificationScheduler
import com.pearsonmedia.seddly.service.capture.ImageLibrary
import com.pearsonmedia.seddly.service.capture.MediaStoreLibrary
import com.pearsonmedia.seddly.service.notification.NotificationScheduler
import com.pearsonmedia.seddly.service.ocr.OCRService
import com.pearsonmedia.seddly.service.ocr.TextReader
import com.pearsonmedia.seddly.service.sync.SyncScheduler
import dagger.Binds
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit
import javax.inject.Qualifier
import javax.inject.Singleton

/** Lives as long as the process. */
@Qualifier
@Retention(AnnotationRetention.BINARY)
annotation class ApplicationScope

@Module
@InstallIn(SingletonComponent::class)
object AppModule {

    // No destructive fallback: a missing migration must fail loudly rather than
    // silently erase someone's evidence.
    @Provides
    @Singleton
    fun provideDatabase(@ApplicationContext context: Context): SeddlyDatabase =
        Room.databaseBuilder(context, SeddlyDatabase::class.java, SeddlyDatabase.DATABASE_NAME).build()

    @Provides
    fun provideCommitmentDao(db: SeddlyDatabase): CommitmentDao = db.commitmentDao()

    @Provides
    fun provideEntityDao(db: SeddlyDatabase): EntityDao = db.entityDao()

    @Provides
    fun provideProcessingQueueDao(db: SeddlyDatabase): ProcessingQueueDao = db.processingQueueDao()

    @Provides
    fun providePrivacyAuditDao(db: SeddlyDatabase): PrivacyAuditDao = db.privacyAuditDao()

    @Provides
    @Singleton
    fun provideBackendConfig(): BackendConfig = BackendConfig()

    @Provides
    @Singleton
    @ApplicationScope
    fun provideApplicationScope(): CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    // SupabaseClient bounds each call as a whole. The AI answers in one piece
    // after a long silence, so the read timeout only has to stay out of its way.
    @Provides
    @Singleton
    fun provideOkHttpClient(): OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(150, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .build()
}

@Module
@InstallIn(SingletonComponent::class)
interface BindingModule {
    @Binds fun tierProvider(service: BillingService): TierProvider
    @Binds fun storageKey(key: KeystoreKey): StorageKey
    @Binds fun secureStore(service: SecureStorageService): SecureStore
    @Binds fun billingGateway(gateway: PlayBillingGateway): BillingGateway
    @Binds fun verificationRetry(scheduler: VerificationScheduler): VerificationRetry
    @Binds fun reminderScheduler(scheduler: NotificationScheduler): ReminderScheduler
    @Binds fun syncRequester(scheduler: SyncScheduler): SyncRequester
    @Binds fun textReader(service: OCRService): TextReader
    @Binds fun imageLibrary(library: MediaStoreLibrary): ImageLibrary
}
