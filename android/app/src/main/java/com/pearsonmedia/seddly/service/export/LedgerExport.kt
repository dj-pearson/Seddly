package com.pearsonmedia.seddly.service.export

import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.remote.WireDate
import com.pearsonmedia.seddly.domain.DeadlineRules
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.math.BigDecimal
import java.time.ZoneId

/** The whole ledger as a file. Times are UTC; a deadline is a day, so it has no time. */
enum class LedgerFormat(val extension: String, val mimeType: String) {
    CSV("csv", "text/csv"),
    JSON("json", "application/json");

    fun fileName(now: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault()): String =
        "seddly-${DeadlineRules.toLocalDate(now, zone)}.$extension"

    fun export(commitments: List<CommitmentEntity>, now: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault()): Export {
        val text = if (this == CSV) LedgerExport.csv(commitments, zone) else LedgerExport.json(commitments, now, zone)
        return Export(fileName(now, zone), mimeType) { it.write(text.toByteArray()) }
    }
}

object LedgerExport {
    // The same columns, in the same order, as the iPhone app.
    private val COLUMNS = listOf(
        "ID", "Entity", "Summary", "Deadline", "Amount", "Status", "Confidence", "Source",
        "Category", "Screenshot Date", "Notes", "Created", "Updated"
    )

    fun csv(commitments: List<CommitmentEntity>, zone: ZoneId = ZoneId.systemDefault()): String {
        val rows = commitments.map { c ->
            listOf(
                c.id, guarded(c.entityName), guarded(c.summary), c.deadline?.let { day(it, zone) }, c.dollarAmount?.let(::plain), c.status,
                c.confidenceScore.toString(), c.source, c.category, c.screenshotDate?.let(WireDate::format),
                c.notes?.let(::guarded), WireDate.format(c.createdAt), WireDate.format(c.updatedAt)
            )
        }
        return (listOf<List<String?>>(COLUMNS) + rows).joinToString("") { row -> row.joinToString(",", postfix = "\r\n") { quoted(it.orEmpty()) } }
    }

    fun json(commitments: List<CommitmentEntity>, now: Long, zone: ZoneId = ZoneId.systemDefault()): String =
        json.encodeToString(
            Ledger(
                WireDate.format(now),
                commitments.map { c ->
                    Row(
                        c.id, c.entityName, c.summary, c.fullText, c.deadline?.let { day(it, zone) }, c.dollarAmount, c.status, c.confidenceScore,
                        c.aiReasoning, c.source, c.category, c.screenshotDate?.let(WireDate::format), c.notes,
                        c.fulfilledAt?.let(WireDate::format), WireDate.format(c.createdAt), WireDate.format(c.updatedAt)
                    )
                }
            )
        )

    private fun day(deadline: Long, zone: ZoneId) = DeadlineRules.toLocalDate(deadline, zone).toString()

    private fun plain(amount: Double) = BigDecimal.valueOf(amount).toPlainString()

    /** A name such as "=1+1" would otherwise run as a formula when the file is opened in a spreadsheet. */
    private fun guarded(text: String) = if (text.firstOrNull() in FORMULA_STARTS) "'$text" else text

    private fun quoted(text: String) =
        if (text.any { it == ',' || it == '"' || it == '\n' || it == '\r' }) "\"${text.replace("\"", "\"\"")}\"" else text

    private val FORMULA_STARTS = setOf('=', '+', '-', '@', '\t', '\r')

    private val json = Json {
        prettyPrint = true
        encodeDefaults = true
    }

    @Serializable
    private data class Ledger(@SerialName("exported_at") val exportedAt: String, val commitments: List<Row>)

    @Serializable
    private data class Row(
        val id: String,
        val entity: String,
        val summary: String,
        @SerialName("full_text") val fullText: String,
        val deadline: String?,
        @SerialName("dollar_amount") val amount: Double?,
        val status: String,
        val confidence: Int,
        @SerialName("ai_reasoning") val reasoning: String?,
        val source: String,
        val category: String,
        @SerialName("screenshot_date") val screenshotDate: String?,
        val notes: String?,
        @SerialName("fulfilled_at") val fulfilledAt: String?,
        @SerialName("created_at") val createdAt: String,
        @SerialName("updated_at") val updatedAt: String
    )
}
