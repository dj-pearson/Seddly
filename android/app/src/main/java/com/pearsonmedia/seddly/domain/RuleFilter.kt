package com.pearsonmedia.seddly.domain

/** Scores how much text reads like a promise. Same tables and weights as RuleFilterService.swift. */
object RuleFilter {
    /** Below this a screenshot is not treated as a commitment. */
    const val THRESHOLD = 40

    private val commitmentSignals = listOf(
        "will", "guarantee", "promise", "by ", "no later than",
        "committed to", "scheduled for", "confirmed", "agreed",
        "i'll", "we'll", "we will", "i will", "expect to",
        "deliver", "complete", "finish", "have it done", "get it done"
    )
    private val hedgingLanguage = listOf(
        "might", "probably", "try to", "hopefully", "if possible",
        "no guarantees", "can't promise", "not sure", "maybe",
        "we'll see", "depends on", "subject to"
    )
    private val datePattern = Regex(
        """\b\d{1,2}[/\-]\d{1,2}[/\-]?\d{0,4}\b|\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|next week|end of (week|month|day))\b"""
    )
    private val dollarPattern = Regex("""\$[\d,]+\.?\d{0,2}""")

    fun isHedged(text: String): Boolean = normalize(text).let { t -> hedgingLanguage.any { it in t } }

    fun score(text: String): Int {
        val lower = normalize(text)
        var score = commitmentSignals.count { it in lower } * 15
        score -= hedgingLanguage.count { it in lower } * 20
        if (datePattern.containsMatchIn(lower)) score += 20
        if (dollarPattern.containsMatchIn(text)) score += 10
        return score.coerceIn(0, 100)
    }

    // OCR and keyboards produce curly apostrophes; "I’ll" must match "i'll".
    private fun normalize(text: String): String = text.lowercase().replace('’', '\'')
}
