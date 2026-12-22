package com.pearsonmedia.seddly.data.settings

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import javax.inject.Inject
import javax.inject.Singleton

private val Context.settingsStore by preferencesDataStore(
    name = "seddly_settings",
    corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() }
)

data class SettingsSnapshot(
    val remindersEnabled: Boolean = true,
    val autoScanEnabled: Boolean = false,
    /** Explicit opt-in: detected screenshots go to the AI without a per-item review. */
    val autoAnalyzeEnabled: Boolean = false,
    val notificationPermissionAsked: Boolean = false,
    /** Capture time of the newest screenshot already queued. */
    val scanCursor: Long? = null,
    val lastSyncAt: Long? = null
)

/** Preferences that are not secret. Tokens live in SecureStorageService. */
@Singleton
class AppSettings(private val store: DataStore<Preferences>) {

    @Inject
    constructor(@ApplicationContext context: Context) : this(context.settingsStore)

    val snapshot: Flow<SettingsSnapshot> = store.data.map { p ->
        SettingsSnapshot(
            remindersEnabled = p[REMINDERS] ?: true,
            autoScanEnabled = p[AUTO_SCAN] ?: false,
            autoAnalyzeEnabled = p[AUTO_ANALYZE] ?: false,
            notificationPermissionAsked = p[NOTIFICATION_ASKED] ?: false,
            scanCursor = p[SCAN_CURSOR],
            lastSyncAt = p[LAST_SYNC]
        )
    }.distinctUntilChanged()

    suspend fun current(): SettingsSnapshot = snapshot.first()

    suspend fun setRemindersEnabled(value: Boolean) = store.edit { it[REMINDERS] = value }
    suspend fun setAutoScanEnabled(value: Boolean) = store.edit { it[AUTO_SCAN] = value }
    suspend fun setAutoAnalyzeEnabled(value: Boolean) = store.edit { it[AUTO_ANALYZE] = value }
    suspend fun setNotificationPermissionAsked() = store.edit { it[NOTIFICATION_ASKED] = true }
    suspend fun setScanCursor(value: Long) = store.edit { it[SCAN_CURSOR] = value }
    suspend fun setLastSyncAt(value: Long) = store.edit { it[LAST_SYNC] = value }
    suspend fun clear() = store.edit { it.clear() }

    private companion object {
        val REMINDERS = booleanPreferencesKey("reminders_enabled")
        val AUTO_SCAN = booleanPreferencesKey("auto_scan_enabled")
        val AUTO_ANALYZE = booleanPreferencesKey("auto_analyze_enabled")
        val NOTIFICATION_ASKED = booleanPreferencesKey("notification_permission_asked")
        val SCAN_CURSOR = longPreferencesKey("scan_cursor")
        val LAST_SYNC = longPreferencesKey("last_sync_at")
    }
}
