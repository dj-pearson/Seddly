package com.pearsonmedia.seddly.data.remote

import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime

/** ISO 8601 UTC for the wire. */
object WireDate {
    fun format(millis: Long): String = Instant.ofEpochMilli(millis).toString()

    /** Accepts Postgres' microseconds and numeric offset. Throws IllegalArgumentException on anything else. */
    fun parse(text: String): Long = try {
        OffsetDateTime.parse(text.replace(' ', 'T')).toInstant().toEpochMilli()
    } catch (e: DateTimeException) {
        throw IllegalArgumentException("Not an ISO 8601 timestamp: $text", e)
    }

    /** "yyyy-MM-dd" as the AI returns it. Null when it is not a real day. */
    fun parseDay(text: String?): LocalDate? = try {
        text?.take(10)?.let(LocalDate::parse)
    } catch (_: DateTimeException) {
        null
    }
}
