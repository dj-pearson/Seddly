package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.CommitmentType
import java.time.LocalDate
import java.time.LocalDateTime
import java.util.Locale
import kotlin.math.abs

data class ParsedCommitment(
    val summary: String,
    /** Null when the text gives no usable name; the user is asked rather than a name invented. */
    val counterparty: String?,
    val deadline: LocalDate?,
    val amount: MoneyAmount?,
    val type: CommitmentType,
    /** Rule score, 0-100. */
    val score: Int
) {
    /** Same 0-10 scale the AI uses. */
    val confidence: Int get() = Math.round(score / 10.0).toInt().coerceIn(1, 10)

    /** The ledger stores US dollars, so other currencies are not silently relabelled. */
    val dollarAmount: Double? get() = amount?.takeIf { it.currencyCode == "USD" }?.value?.toDouble()
}

/**
 * Turns recognised text into a commitment without any network call.
 * Port of OnDeviceParser.swift; keep the two in step.
 */
object OnDeviceParser {
    private const val SUMMARY_LIMIT = 200

    fun parse(
        text: String,
        capturedAt: LocalDateTime,
        dayFirst: Boolean = DeadlineParser.localePrefersDayFirst(Locale.getDefault())
    ): ParsedCommitment? {
        val lines = text.lines().map { it.trim() }.filter { it.isNotEmpty() && !isInterfaceNoise(it) }
        if (lines.isEmpty()) return null

        val sentences = sentences(lines)
        // On a tie the earlier sentence wins, as maxByOrNull does.
        val best = sentences.indices.maxByOrNull { RuleFilter.score(sentences[it]) } ?: return null
        val dates = DeadlineParser(capturedAt, dayFirst)

        return ParsedCommitment(
            summary = shorten(sentences[best]),
            counterparty = counterparty(lines),
            deadline = nearest(best, sentences, dates::deadlineIn),
            amount = nearest(best, sentences, MoneyParser::firstAmount),
            type = if (RuleFilter.isHedged(sentences[best])) CommitmentType.SOFT_COMMITMENT else CommitmentType.FIRM_PROMISE,
            score = RuleFilter.score(lines.joinToString("\n"))
        )
    }

    private fun sentences(lines: List<String>): List<String> {
        // OCR breaks one sentence over several lines; rejoin before splitting.
        val paragraphs = mutableListOf<String>()
        for (line in lines) {
            val last = paragraphs.lastOrNull()
            val first = line.first()
            if (last != null && last.last() !in ".!?:" && (first.isLowerCase() || first.isDigit() || first == '$')) {
                paragraphs[paragraphs.lastIndex] = "$last $line"
            } else {
                paragraphs += line
            }
        }
        return paragraphs.flatMap(::splitParagraph)
    }

    private fun splitParagraph(paragraph: String): List<String> {
        val pieces = mutableListOf<String>()
        var start = 0
        for (match in SENTENCE_END.findAll(paragraph)) {
            val piece = paragraph.substring(start, match.range.last + 1).trim()
            // Keep "Mr. Lee", "Dr. Ortiz" and "St. James" in one piece.
            if (ABBREVIATION.containsMatchIn(piece)) continue
            pieces += piece
            start = match.range.last + 1
        }
        pieces += paragraph.substring(start).trim()
        return pieces.filter { it.isNotEmpty() }
    }

    private fun <T : Any> nearest(index: Int, sentences: List<String>, read: (String) -> T?): T? =
        sentences.indices.sortedBy { abs(it - index) }.firstNotNullOfOrNull { read(sentences[it]) }

    private fun shorten(sentence: String): String {
        if (sentence.length <= SUMMARY_LIMIT) return sentence
        val cut = sentence.take(SUMMARY_LIMIT - 1)
        val end = cut.lastIndexOf(' ').takeIf { it > 0 } ?: cut.length
        return cut.take(end) + "…"
    }

    /** Clock, battery, "Delivered", message timestamps and other screen furniture. */
    fun isInterfaceNoise(line: String): Boolean {
        val lower = line.lowercase()
        return lower in NOISE_WORDS || COUNTER.matches(lower) || CLOCK.matches(lower) || STAMP.matches(lower)
    }

    fun counterparty(lines: List<String>): String? {
        // An explicit sender beats position on screen.
        lines.take(12).firstNotNullOfOrNull { line ->
            FROM_HEADER.find(line)?.let { cleanName(it.groupValues[1], relaxed = true) }
        }?.let { return it }
        // Header of a chat or email: the first short name-like line.
        lines.take(4).firstNotNullOfOrNull { cleanName(it, relaxed = false) }?.let { return it }
        // SMS style: "Acme Plumbing: your appointment is confirmed".
        lines.take(6).firstNotNullOfOrNull { line ->
            SMS_PREFIX.find(line)?.let { cleanName(it.groupValues[1], relaxed = false) }
        }?.let { return it }
        // Email sign-off.
        lines.forEachIndexed { index, line ->
            SIGN_OFF.find(line)?.let { match ->
                val candidate = match.groupValues[1].ifEmpty { lines.getOrNull(index + 1) ?: "" }
                cleanName(candidate, relaxed = false)?.let { return it }
            }
        }
        // "This is Maria from Acme".
        INTRODUCTION.find(lines.joinToString(" "))?.let { return it.groupValues[1] }
        // A chat whose header is only a number.
        return lines.take(4).firstOrNull { line -> PHONE.containsMatchIn(line) && line.none { it.isLetter() } }
            ?.trim('‹', '<', '>', '›', ' ')
    }

    private fun cleanName(raw: String, relaxed: Boolean): String? {
        val trimmed = raw.trim('‹', '<', '>', '›', '«', '»', '•', '·', '|', '*', '-', ' ', '\t', ',')
        if (trimmed.length !in 2..40 || trimmed.none { it.isLetter() } || trimmed.any { it in "?!:;=@/$" }) return null
        val words = trimmed.split(' ').filter { it.isNotEmpty() }
        if (words.size !in 1..5) return null
        if (relaxed) return trimmed

        // A trailing full stop means a sentence, except in "Acme Inc." or "Priya S."
        if (trimmed.endsWith(".") && !NAME_FULL_STOP.containsMatchIn(trimmed)) return null
        val looksNamed = words.all { it in CONNECTORS || it.first().isUpperCase() || it.first().isDigit() }
        if (!looksNamed || !trimmed.first().isLetter()) return null
        val first = words.first().lowercase().replace('’', '\'').trim(',', '.')
        return trimmed.takeIf { first !in NOT_NAMES }
    }

    private val SENTENCE_END = Regex("""[.!?]+\s+(?=[A-Z"'“])""")
    private val ABBREVIATION = Regex("""\b(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|No|Inc|Co)\.$""")
    private val NAME_FULL_STOP = Regex("""(?:\s[A-Z]|Inc|Co|Ltd|Jr|Sr)\.$""")
    private val COUNTER = Regex("""[‹<>›\s]*[0-9]{1,3}\s*%?[‹<>›\s]*""")
    private val CLOCK = Regex("""[0-9]{1,2}[:.][0-9]{2}\s*(?:am|pm)?(?:\s+(?:5g|4g|lte|[0-9]{1,3}\s*%?|\W+))*""")
    private val STAMP = Regex(
        """(?:today|yesterday|read|delivered|sent|(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*)?,?\s*(?:[a-z]{3,9}\.?\s+[0-9]{1,2}(?:,?\s+[0-9]{4})?|[0-9]{1,2}/[0-9]{1,2}(?:/[0-9]{2,4})?)?,?\s*(?:at\s+)?[0-9]{1,2}:[0-9]{2}\s*(?:am|pm)?"""
    )
    private val FROM_HEADER = Regex("""^from:\s*"?([^"<\[(]+?)"?\s*(?:[<\[(].*)?$""", RegexOption.IGNORE_CASE)
    private val SMS_PREFIX = Regex("""^([A-Z][A-Za-z0-9&'’. ]{1,38}):\s+\S""")
    private val SIGN_OFF = Regex(
        """^(?:thanks|thank you|regards|best|best regards|kind regards|sincerely|cheers)[,!.]*(?:\s+(.+))?$""",
        RegexOption.IGNORE_CASE
    )
    private val INTRODUCTION = Regex(
        """\b[Tt]his is ([A-Z][a-z'’]+(?:\s[A-Z][a-z'’]+)?(?: (?:from|with|at) [A-Z][A-Za-z&'’]+(?:\s[A-Z][A-Za-z&'’]+){0,2})?)"""
    )
    private val PHONE = Regex("""(?:^|[^0-9$./-])(\+?[0-9]{1,3}[\s.-]?)?(\([0-9]{3}\)\s?|[0-9]{3}[\s.-])([0-9]{3}[\s.-][0-9]{4})(?![0-9])""")
    private val NOISE_WORDS = setOf(
        "imessage", "text message", "sms", "rcs", "delivered", "read", "sent", "edit", "back", "cancel", "done",
        "reply", "reply all", "forward", "inbox", "search", "send", "today", "yesterday", "active now", "online",
        "message", "messages", "type a message", "details", "info", "lte", "5g", "4g", "wi-fi", "unknown sender",
        "report junk", "add to contacts"
    )
    private val CONNECTORS = setOf("of", "and", "the", "&", "de", "la", "van", "von", "from", "at", "for")
    private val NOT_NAMES = setOf(
        "hi", "hey", "hello", "ok", "okay", "yes", "no", "sure", "thanks", "thank", "great", "perfect", "sorry",
        "please", "will", "we'll", "i'll", "i", "we", "you", "your", "re", "fwd", "subject", "to", "cc", "date",
        "invoice", "order", "receipt", "confirmation", "settings", "notifications", "home", "menu", "chats",
        "calls", "status", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "total",
        "got", "sounds", "deal", "it's", "that's", "the", "this", "can", "just", "guaranteed", "promise"
    )
}
