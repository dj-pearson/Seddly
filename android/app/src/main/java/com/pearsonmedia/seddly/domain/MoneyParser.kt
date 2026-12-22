package com.pearsonmedia.seddly.domain

import java.math.BigDecimal
import java.math.RoundingMode

data class MoneyAmount(
    val value: BigDecimal,
    /** ISO 4217. A bare `$` is read as USD, the only currency the ledger stores. */
    val currencyCode: String
)

/** Reads money the way MoneyParser.swift does, so both platforms store the same number. */
object MoneyParser {
    /** Largest value the server's dollar_amount column, numeric(10,2), can hold. */
    val MAXIMUM = BigDecimal("99999999.99")

    private const val DIGITS = """[0-9](?:[0-9.,'’]*[0-9])?"""
    private val symbolFirst = Regex("""(US\$|[$€£])\s?($DIGITS)\s?([kKmM]\b)?""")
    private val codeFirst = Regex("""\b(USD|EUR|GBP)\s?($DIGITS)""")
    private val wordAfter = Regex("""\b($DIGITS)\s?(dollars|bucks|usd|eur|euros?|gbp|pounds|€|£)""", RegexOption.IGNORE_CASE)

    /** Parses what a person typed. Null when it is not a single non-negative amount. */
    fun parse(input: String): BigDecimal? {
        val stripped = input.replace("USD", "", ignoreCase = true)
            .filterNot { it.isWhitespace() || it in "$€£¥" }
        if (stripped.isEmpty() || !stripped.all { it in '0'..'9' || it in ".,'’" }) return null
        return number(stripped)?.takeIf { it <= MAXIMUM }
    }

    /** First amount mentioned in free text. */
    fun firstAmount(text: String): MoneyAmount? {
        val found = mutableListOf<Pair<Int, MoneyAmount>>()
        symbolFirst.find(text)?.let { m ->
            number(m.groupValues[2])?.let { base ->
                val scale = when (m.groupValues[3].lowercase()) {
                    "k" -> BigDecimal(1_000)
                    "m" -> BigDecimal(1_000_000)
                    else -> BigDecimal.ONE
                }
                found += m.range.first to MoneyAmount(cents(base * scale), code(m.groupValues[1]))
            }
        }
        codeFirst.find(text)?.let { m ->
            number(m.groupValues[2])?.let { found += m.range.first to MoneyAmount(it, m.groupValues[1]) }
        }
        wordAfter.find(text)?.let { m ->
            number(m.groupValues[1])?.let { found += m.range.first to MoneyAmount(it, code(m.groupValues[2])) }
        }
        return found.filter { it.second.value.signum() > 0 && it.second.value <= MAXIMUM }
            .minByOrNull { it.first }?.second
    }

    fun cents(value: BigDecimal): BigDecimal = value.setScale(2, RoundingMode.HALF_UP)

    private fun code(token: String): String = when (token.lowercase()) {
        "€", "eur", "euro", "euros" -> "EUR"
        "£", "gbp", "pounds" -> "GBP"
        else -> "USD"
    }

    /**
     * The last separator is the decimal one unless exactly three digits follow
     * it, which in money marks a group ("1,200", "1.200").
     */
    private fun number(token: String): BigDecimal? {
        val cleaned = token.filterNot { it in "'’" }
        val last = cleaned.indexOfLast { it == '.' || it == ',' }
        if (last < 0) return cleaned.toBigDecimalOrNull()?.let(::cents)
        val whole = cleaned.take(last).filter { it.isDigit() }
        val fraction = cleaned.drop(last + 1)
        if (whole.isEmpty() && fraction.isEmpty()) return null
        val separators = cleaned.count { it == '.' || it == ',' }
        val isGroup = fraction.length == 3 && !(separators == 1 && (whole.isEmpty() || whole == "0"))
        if (isGroup) return (whole + fraction).toBigDecimalOrNull()?.let(::cents)
        if (fraction.length > 3) return null
        return "${whole.ifEmpty { "0" }}.${fraction.ifEmpty { "0" }}".toBigDecimalOrNull()?.let(::cents)
    }
}
