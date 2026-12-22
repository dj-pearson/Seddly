package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.CommitmentType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.util.Locale

/** The fixtures are the ones in SeddlyTests/CoreTests/OnDeviceParserTests.swift: both platforms must agree. */
class OnDeviceParserTest {
    private data class Fixture(
        val name: String,
        val text: String,
        val counterparty: String?,
        val deadline: String?,
        val amount: String?
    )

    // Tuesday 10 March 2026.
    private val reference = LocalDateTime.of(2026, 3, 10, 10, 0)

    private fun parse(text: String) = OnDeviceParser.parse(text, reference, dayFirst = false)

    private val fixtures = listOf(
        Fixture(
            "iMessage landlord",
            "9:41\nMike Landlord\niMessage\nToday 9:12 AM\nI'll have the AC fixed by next Friday. The repair should be free.\nDelivered",
            "Mike Landlord", "2026-03-20", null
        ),
        Fixture(
            "Refund with amount and date",
            "Acme Support\nWe will refund \$1,249.99 to your card by 3/18.",
            "Acme Support", "2026-03-18", "1249.99"
        ),
        Fixture(
            "Email with From header",
            "Inbox\nFrom: Dana Whitfield <dana@example.com>\nSubject: Deposit\nWe will return your security deposit of \$1,800 no later than April 5, 2026.\nRegards,\nDana",
            "Dana Whitfield", "2026-04-05", "1800"
        ),
        Fixture(
            "SMS business prefix",
            "Brightway Movers: we'll deliver your sofa tomorrow between 2 and 4. Call (555) 201-7788 with questions.",
            "Brightway Movers", "2026-03-11", null
        ),
        Fixture(
            "Business days",
            "City Dental\nWe'll submit the claim within 5 business days.",
            "City Dental", "2026-03-17", null
        ),
        Fixture(
            "Range of days uses the later one",
            "Parcel Hub\nYour replacement will arrive in 3-5 days.",
            "Parcel Hub", "2026-03-15", null
        ),
        Fixture(
            "End of month",
            "Priya S.\nI will pay the invoice of \$2,000 by end of month",
            "Priya S.", "2026-03-31", "2000"
        ),
        Fixture(
            "End of week",
            "‹ Jorge\nPromise I'll get it done by the end of the week",
            "Jorge", "2026-03-13", null
        ),
        Fixture(
            "Weekday later this week",
            "Tom Reyes\nConfirmed, we will finish the fence by Thursday.",
            "Tom Reyes", "2026-03-12", null
        ),
        Fixture(
            "Same weekday means today",
            "Tom Reyes\nI'll drop off the keys by Tuesday.",
            "Tom Reyes", "2026-03-10", null
        ),
        Fixture(
            "ISO date",
            "Northwind Billing\nAgreed. Payment will be sent by 2026-04-30.",
            "Northwind Billing", "2026-04-30", null
        ),
        Fixture(
            "Year rolls over",
            "Sam Ortiz\nI will send the contract by January 5.",
            "Sam Ortiz", "2027-01-05", null
        ),
        Fixture(
            "Two-digit year",
            "Ridge Roofing\nWe will complete the roof by 4/15/26 for \$7.5k.",
            "Ridge Roofing", "2026-04-15", "7500"
        ),
        Fixture(
            "Day above twelve settles the order",
            "Ridge Roofing\nWe will be there by 25/3.",
            "Ridge Roofing", "2026-03-25", null
        ),
        Fixture(
            "Ordinal day this month",
            "Lena Fox\nI'll transfer the money by the 15th",
            "Lena Fox", "2026-03-15", null
        ),
        Fixture(
            "Ordinal day already passed",
            "Lena Fox\nI'll transfer the money by the 5th",
            "Lena Fox", "2026-04-05", null
        ),
        Fixture(
            "Day before month name",
            "Harbour Lettings\nWe will replace the boiler by 2nd of April.",
            "Harbour Lettings", "2026-04-02", null
        ),
        Fixture(
            "Written amount",
            "Uncle Ray\nI'll pay you back 350 dollars next week",
            "Uncle Ray", "2026-03-20", "350"
        ),
        Fixture(
            "End of day",
            "Kim at Vertex\nYou'll have the report by EOD.",
            "Kim at Vertex", "2026-03-10", null
        ),
        Fixture(
            "End of day on a named day",
            "Kim at Vertex\nWe will have the report done by end of day Friday.",
            "Kim at Vertex", "2026-03-13", null
        ),
        Fixture(
            "Past day is not a deadline",
            "Alex Moore\nAs I said last Friday, I will fix the gate.",
            "Alex Moore", null, null
        ),
        Fixture(
            "Cue beats first mention",
            "Alex Moore\nI looked at it on March 2 and we will repair it by March 21.",
            "Alex Moore", "2026-03-21", null
        ),
        Fixture(
            "Sentence broken by OCR",
            "Greenleaf Storage\nWe guarantee your deposit of\n\$75.50 will be returned within\n2 weeks.",
            "Greenleaf Storage", "2026-03-24", "75.5"
        ),
        Fixture(
            "Number-only chat header",
            "(555) 867-5309\nText Message\nI will bring the parts tomorrow",
            "(555) 867-5309", "2026-03-11", null
        ),
        Fixture(
            "Introduction in the body",
            "hi, this is Maria from Acme Property. we will send someone within 48 hours",
            "Maria from Acme Property", "2026-03-12", null
        ),
        Fixture(
            "No date, no amount, no name",
            "ok, i promise i'll call them",
            null, null, null
        )
    )

    @Test
    fun `fills who, when and how much`() {
        fixtures.forEach { fixture ->
            val parsed = checkNotNull(parse(fixture.text)) { fixture.name }
            assertEquals(fixture.name, fixture.counterparty, parsed.counterparty)
            assertEquals(fixture.name, fixture.deadline?.let(LocalDate::parse), parsed.deadline)
            assertEquals(fixture.name, fixture.amount?.toDouble(), parsed.dollarAmount)
        }
    }

    @Test
    fun `summary is the promise, not the header`() {
        assertEquals(
            "I'll have the AC fixed by next Friday.",
            parse("Mike Landlord\nHow are you?\nI'll have the AC fixed by next Friday. Talk soon!")?.summary
        )
    }

    @Test
    fun `hedged text is a soft commitment`() {
        assertEquals(CommitmentType.SOFT_COMMITMENT, parse("Sam Ortiz\nI'll try to get it done by Friday")?.type)
    }

    @Test
    fun `foreign currency is recognised but never stored as dollars`() {
        val parsed = checkNotNull(parse("Harbour Lettings\nWe will refund £450 by Friday."))
        assertEquals(MoneyAmount(BigDecimal("450.00"), "GBP"), parsed.amount)
        assertNull(parsed.dollarAmount)
    }

    @Test
    fun `day-first locales read 4-3 as 4 March`() {
        assertTrue(DeadlineParser.localePrefersDayFirst(Locale.UK))
        assertFalse(DeadlineParser.localePrefersDayFirst(Locale.US))
        assertEquals(LocalDate.of(2026, 3, 4), DeadlineParser(reference, dayFirst = true).deadlineIn("by 4/3"))
    }

    @Test
    fun `impossible dates are ignored`() {
        listOf("by 2/30", "by 13/13", "ratio 1/2/3/4", "at 24/7 support \$3/4").forEach {
            assertNull(it, DeadlineParser(reference, dayFirst = false).deadlineIn(it))
        }
    }

    @Test
    fun `empty text and screen furniture give nothing`() {
        listOf("", "  \n ", "9:41\n5G\n87%\niMessage\nDelivered").forEach { assertNull(it, parse(it)) }
    }

    @Test
    fun `long promises are cut at a word`() {
        val summary = checkNotNull(parse("I will " + "carefully ".repeat(60))).summary
        assertTrue(summary.length <= 200)
        assertTrue(summary, summary.endsWith("carefully…"))
    }

    @Test
    fun `confidence is on the 0-10 scale`() {
        val score = checkNotNull(parse("Acme\nWe guarantee we will deliver by Friday for \$500")).confidence
        assertTrue("$score", score in 7..10)
    }
}

class MoneyParserTest {
    @Test
    fun `typed amounts`() {
        mapOf(
            "1,234.56" to "1234.56", "1.234,56" to "1234.56", "\$1,200" to "1200", "1.200" to "1200", "12,5" to "12.5",
            "0.50" to "0.5", ".99" to "0.99", "1 200" to "1200", "1'000.00" to "1000", "USD 40" to "40", "7." to "7",
            "1,234,567.89" to "1234567.89"
        ).forEach { (input, expected) ->
            assertEquals(input, 0, MoneyParser.parse(input)?.compareTo(BigDecimal(expected)))
        }
    }

    @Test
    fun `rejects what is not an amount`() {
        listOf("", "abc", "-5", "12abc", "1.2.3.4567", "999999999999").forEach { assertNull(it, MoneyParser.parse(it)) }
    }

    @Test
    fun `finds the first amount in text`() {
        assertEquals(MoneyAmount(BigDecimal("1200.50"), "EUR"), MoneyParser.firstAmount("pay €1.200,50 or \$5"))
        assertEquals(BigDecimal("300.00"), MoneyParser.firstAmount("costs \$300, due 3/4")?.value)
        assertNull(MoneyParser.firstAmount("room 300 on floor 4"))
    }
}

class RuleFilterTest {
    @Test
    fun `a dated promise passes and small talk does not`() {
        assertTrue(RuleFilter.score("I will guarantee delivery of \$500 worth of materials by 12/15/2025") >= RuleFilter.THRESHOLD)
        assertEquals(0, RuleFilter.score("Nice weather today, had a good lunch"))
    }

    @Test
    fun `hedging lowers the score and curly apostrophes count`() {
        assertTrue(RuleFilter.score("I might probably do something maybe next week") < RuleFilter.THRESHOLD)
        assertEquals(RuleFilter.score("I'll be there"), RuleFilter.score("I’ll be there"))
        assertTrue(RuleFilter.score("I’ll be there") > 0)
    }

    @Test
    fun `score stays within 0 and 100`() {
        assertEquals(0, RuleFilter.score("might probably maybe not sure"))
        val all = "I will guarantee promise by no later than committed to scheduled for confirmed agreed finish 1/2/26 \$5"
        assertEquals(100, RuleFilter.score(all))
    }
}
