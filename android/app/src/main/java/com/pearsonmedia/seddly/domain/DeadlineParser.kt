package com.pearsonmedia.seddly.domain

import java.text.SimpleDateFormat
import java.time.DateTimeException
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.temporal.TemporalAdjusters
import java.util.Locale

/**
 * Finds the day a promise is due in English text. Results are calendar days
 * relative to when the screenshot was taken, not when it is processed.
 * Port of DeadlineParser.swift; keep the two in step.
 */
class DeadlineParser(
    private val reference: LocalDateTime,
    /** True where "4/3" means 4 March. */
    private val dayFirst: Boolean = localePrefersDayFirst(Locale.getDefault())
) {
    private val today: LocalDate = reference.toLocalDate()

    private data class Candidate(val date: LocalDate, val position: Int, val hasCue: Boolean)

    /** A date introduced by "by", "before" or "due" wins over one merely mentioned. */
    fun deadlineIn(text: String): LocalDate? =
        candidates(text.lowercase().replace('’', '\'').replace('\n', ' '))
            .minWithOrNull(compareBy({ !it.hasCue }, { it.position }))?.date

    private fun candidates(text: String): List<Candidate> {
        val result = mutableListOf<Candidate>()

        fun add(range: IntRange, date: LocalDate?, ownCue: Boolean = false) {
            if (date == null) return
            val before = text.substring(maxOf(0, range.first - 24), range.first)
            // "last Friday" and "since Monday" describe the past.
            if (PAST_CUE.containsMatchIn(before)) return
            result += Candidate(date, range.first, ownCue || DUE_CUE.containsMatchIn(before))
        }

        ISO.findAll(text).forEach { m ->
            val (y, mo, d) = m.destructured
            add(m.range, day(y.toInt(), mo.toInt(), d.toInt()))
        }
        NUMERIC.findAll(text).forEach { m ->
            val (a, b, y) = m.destructured
            add(m.range, numeric(a.toInt(), b.toInt(), y.toIntOrNull()))
        }
        MONTH_FIRST.findAll(text).forEach { m ->
            val (mo, d, y) = m.destructured
            add(m.range, named(mo, d.toInt(), y.toIntOrNull()))
        }
        DAY_FIRST.findAll(text).forEach { m ->
            val (d, mo, y) = m.destructured
            add(m.range, named(mo, d.toInt(), y.toIntOrNull()))
        }
        ORDINAL.findAll(text).forEach { m -> add(m.range, dayOfMonth(m.groupValues[1].toInt())) }
        RELATIVE.findAll(text).forEach { m ->
            val (first, upper, business, unit) = m.destructured
            // "within 5 days" carries its own cue.
            add(m.range, relative(upper.toIntOrNull() ?: count(first), unit, business.isNotEmpty()), ownCue = true)
        }
        DAY_AFTER_TOMORROW.findAll(text).forEach { add(it.range, today.plusDays(2)) }
        TOMORROW.findAll(text).forEach { add(it.range, today.plusDays(1)) }
        END_OF_DAY.findAll(text).forEach { m ->
            // "end of day Friday" is about Friday, not today.
            if (!DAY_FOLLOWS.containsMatchIn(text.substring(m.range.last + 1).take(16))) add(m.range, today)
        }
        WEEKDAY.findAll(text).forEach { m -> add(m.range, weekday(m.groupValues[2], m.groupValues[1])) }
        END_OF_WEEK.findAll(text).forEach { add(it.range, endOfWeek(0)) }
        NEXT_WEEK.findAll(text).forEach { add(it.range, endOfWeek(1)) }
        END_OF_MONTH.findAll(text).forEach { add(it.range, endOfMonth(0)) }
        NEXT_MONTH.findAll(text).forEach { add(it.range, endOfMonth(1)) }
        return result
    }

    private fun day(year: Int, month: Int, day: Int): LocalDate? =
        try {
            LocalDate.of(year, month, day)
        } catch (_: DateTimeException) {
            null
        }

    /**
     * Without a year, the nearest sensible one: a December promise for
     * "January 5" is next year, but one a few weeks old is late.
     */
    private fun inferYear(month: Int, dayOfMonth: Int): LocalDate? {
        val date = day(today.year, month, dayOfMonth) ?: return null
        return if (date.isBefore(today.minusDays(60))) day(today.year + 1, month, dayOfMonth) else date
    }

    private fun numeric(a: Int, b: Int, year: Int?): LocalDate? {
        // "24/7" is an idiom, not 24 July.
        if (a == 24 && b == 7 && year == null) return null
        // A value above 12 settles the order regardless of locale.
        val monthIsFirst = if (a > 12) false else if (b > 12) true else !dayFirst
        val month = if (monthIsFirst) a else b
        val dayOfMonth = if (monthIsFirst) b else a
        return if (year == null) inferYear(month, dayOfMonth) else day(if (year < 100) 2000 + year else year, month, dayOfMonth)
    }

    private fun named(month: String, dayOfMonth: Int, year: Int?): LocalDate? {
        val index = MONTHS.indexOf(month.take(3)) + 1
        return if (year == null) inferYear(index, dayOfMonth) else day(year, index, dayOfMonth)
    }

    private fun dayOfMonth(number: Int): LocalDate? {
        day(today.year, today.monthValue, number)?.let { if (!it.isBefore(today)) return it }
        val next = today.withDayOfMonth(1).plusMonths(1)
        return day(next.year, next.monthValue, number)
    }

    private fun count(text: String): Int? = text.toIntOrNull() ?: when (text) {
        "a", "an", "one" -> 1
        "two", "couple of", "a couple of" -> 2
        "three", "a few" -> 3
        "four" -> 4
        "five" -> 5
        "six" -> 6
        "seven" -> 7
        "ten" -> 10
        else -> null
    }

    private fun relative(count: Int?, unit: String, business: Boolean): LocalDate? {
        if (count == null || count <= 0) return null
        return when (unit) {
            "hour" -> reference.plusHours(count.toLong()).toLocalDate()
            "week" -> today.plusWeeks(count.toLong())
            "month" -> today.plusMonths(count.toLong())
            else -> if (business) businessDays(count) else today.plusDays(count.toLong())
        }
    }

    private fun businessDays(count: Int): LocalDate {
        var date = today
        var remaining = count
        while (remaining > 0) {
            date = date.plusDays(1)
            if (date.dayOfWeek < DayOfWeek.SATURDAY) remaining--
        }
        return date
    }

    /** "Friday" is the next Friday, today included. "Next Friday" is the one in the following week. */
    private fun weekday(name: String, qualifier: String): LocalDate {
        val target = DayOfWeek.of(WEEKDAYS.indexOf(name.take(3)) + 1)
        return if (qualifier == "next") {
            today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)).plusWeeks(1)
                .with(TemporalAdjusters.nextOrSame(target))
        } else {
            today.with(TemporalAdjusters.nextOrSame(target))
        }
    }

    /** The week ends on Friday. On a weekend it means the week about to start. */
    private fun endOfWeek(weeksAhead: Int): LocalDate {
        val friday = today.with(TemporalAdjusters.nextOrSame(DayOfWeek.FRIDAY))
        val weekend = today.dayOfWeek >= DayOfWeek.SATURDAY
        return friday.plusWeeks((if (weekend) maxOf(0, weeksAhead - 1) else weeksAhead).toLong())
    }

    private fun endOfMonth(monthsAhead: Int): LocalDate =
        today.withDayOfMonth(1).plusMonths(monthsAhead.toLong()).with(TemporalAdjusters.lastDayOfMonth())

    companion object {
        private const val MONTH =
            "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"
        private const val WEEKDAY_NAMES =
            "mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs?(?:day)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?"
        private val MONTHS = listOf("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
        private val WEEKDAYS = listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun")

        private val PAST_CUE = Regex("""\b(last|since|this past|yesterday,?)\s+$""")
        private val DUE_CUE = Regex(
            """\b(by|before|until|till|no later than|due|due on|on or before|deadline(?: is)?:?|within|in|arrives?|arriving|deliver(?:ed|y)?|expected|eta:?)\s+(?:the\s+|end of\s+)?$"""
        )
        private val ISO = Regex("""\b(20[0-9]{2})-([0-9]{1,2})-([0-9]{1,2})\b""")
        private val NUMERIC = Regex("""(?<![0-9/$.])([0-9]{1,2})/([0-9]{1,2})(?:/([0-9]{4}|[0-9]{2}))?(?![0-9/%])""")
        private val MONTH_FIRST = Regex("""\b($MONTH)\.?\s+([0-9]{1,2})(?:st|nd|rd|th)?(?![0-9:])(?:,?\s+(20[0-9]{2}))?""")
        private val DAY_FIRST = Regex("""\b([0-9]{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?($MONTH)\b(?:,?\s+(20[0-9]{2}))?""")
        private val ORDINAL = Regex("""\bthe\s+([0-9]{1,2})(?:st|nd|rd|th)\b(?!\s+(?:of|floor|time|street|st|ave))""")
        private val RELATIVE = Regex(
            """\b(?:in|within)\s+(?:the\s+next\s+)?([0-9]{1,3}|an?|one|two|three|four|five|six|seven|ten|couple of|a couple of|a few)(?:\s*(?:-|to)\s*([0-9]{1,3}))?\s+(business\s+|working\s+)?(hour|day|week|month)s?\b"""
        )
        private val DAY_AFTER_TOMORROW = Regex("""\bday after tomorrow\b""")
        private val TOMORROW = Regex("""(?<!day after )\btomorrow\b""")
        private val END_OF_DAY = Regex("""\b(?:today|tonight|end of (?:the )?day|eod|close of business|cob)\b""")
        private val DAY_FOLLOWS = Regex("""^\s+(?:on\s+)?(?:mon|tue|wed|thu|fri|sat|sun|tomorrow|[0-9])""")
        private val WEEKDAY = Regex("""\b(?:(next|this|coming)\s+)?($WEEKDAY_NAMES)\b(?!\s+[0-9]{1,2}/)""")
        private val END_OF_WEEK = Regex("""\b(?:end of (?:the |this )?week|eow|later this week|this week)\b""")
        private val NEXT_WEEK = Regex("""\b(?:end of )?next week\b""")
        private val END_OF_MONTH = Regex("""\b(?:end of (?:the |this )?month|eom|this month)\b""")
        private val NEXT_MONTH = Regex("""\b(?:end of )?next month\b""")

        fun localePrefersDayFirst(locale: Locale): Boolean {
            val pattern = (SimpleDateFormat.getDateInstance(SimpleDateFormat.SHORT, locale) as? SimpleDateFormat)?.toPattern()
                ?: return false
            val day = pattern.indexOf('d')
            val month = pattern.indexOf('M')
            return day in 0 until month
        }
    }
}
