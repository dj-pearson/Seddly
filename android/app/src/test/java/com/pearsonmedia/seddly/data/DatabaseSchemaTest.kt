package com.pearsonmedia.seddly.data

import androidx.room.Room
import androidx.room.testing.MigrationTestHelper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.coroutines.flow.first
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Opens a database made from the committed schema with today's code. Room
 * compares every table and throws on a difference, so an entity change without
 * a version bump, a migration and a new JSON file fails here.
 */
@RunWith(AndroidJUnit4::class)
class DatabaseSchemaTest {
    @get:Rule
    val helper = MigrationTestHelper(InstrumentationRegistry.getInstrumentation(), SeddlyDatabase::class.java)

    @Test
    fun `the oldest committed schema opens with the current code and keeps its rows`() = runTimed {
        helper.createDatabase(NAME, 1).use { db ->
            db.execSQL(
                """
                INSERT INTO commitments (id, entity_name, summary, full_text, status, confidence_score, source, category, calendar_event_id, created_at, updated_at)
                VALUES ('a', 'Acme', 'Fix the heater', '', 'pending', 10, 'manual', 'housing', '7', 1, 1)
                """
            )
            db.execSQL(
                """
                INSERT INTO privacy_audit_log (id, timestamp, event_type, destination, data_summary, text_length_sent)
                VALUES ('x', 1, 'cloud_sync', 'https://example.com', '3 commitments', 40)
                """
            )
        }
        val database = Room.databaseBuilder(context, SeddlyDatabase::class.java, NAME).build()
        try {
            val row = checkNotNull(database.commitmentDao().getById("a"))
            assertEquals("Fix the heater", row.summary)
            assertEquals(true, row.needsSync)
            assertEquals(null, row.snoozedUntil)
            assertEquals(40, database.privacyAuditDao().observeAll().first().single().textLengthSent)
            database.commitmentDao().insert(commitment(id = "b"))
            assertEquals(2, database.commitmentDao().getAllIds().size)
        } finally {
            database.close()
        }
    }

    private companion object {
        const val NAME = "schema-test"
    }
}
