import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

struct ScreenshotFixture: Sendable, CustomTestStringConvertible {
    var name: String
    var text: String
    var counterparty: String?
    var deadline: String?
    var amount: Decimal?
    var phone: String?

    var testDescription: String { name }
}

@Suite("On-device parser")
struct OnDeviceParserTests {
    @Test("Years are Gregorian whatever calendar the phone shows", arguments: [Calendar.Identifier.buddhist, .japanese])
    func otherCalendars(_ identifier: Calendar.Identifier) {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = Clock.calendar.timeZone
        let parser = DeadlineParser(reference: Clock.reference, calendar: calendar, dayFirst: false)
        #expect(Clock.ymd(parser.deadline(in: "Paid by March 20, 2030")) == "2030-03-20")
        #expect(Clock.ymd(WireDate.day("2030-03-20", calendar: calendar)) == "2030-03-20")
    }

    static let fixtures: [ScreenshotFixture] = [
        .init(
            name: "iMessage landlord",
            text: "9:41\nMike Landlord\niMessage\nToday 9:12 AM\nI'll have the AC fixed by next Friday. The repair should be free.\nDelivered",
            counterparty: "Mike Landlord", deadline: "2026-03-20"
        ),
        .init(
            name: "Refund with amount and date",
            text: "Acme Support\nWe will refund $1,249.99 to your card by 3/18.",
            counterparty: "Acme Support", deadline: "2026-03-18", amount: Decimal(string: "1249.99")
        ),
        .init(
            name: "Email with From header",
            text: "Inbox\nFrom: Dana Whitfield <dana@example.com>\nSubject: Deposit\nWe will return your security deposit of $1,800 no later than April 5, 2026.\nRegards,\nDana",
            counterparty: "Dana Whitfield", deadline: "2026-04-05", amount: 1800
        ),
        .init(
            name: "SMS business prefix",
            text: "Brightway Movers: we'll deliver your sofa tomorrow between 2 and 4. Call (555) 201-7788 with questions.",
            counterparty: "Brightway Movers", deadline: "2026-03-11", phone: "(555) 201-7788"
        ),
        .init(
            name: "Business days",
            text: "City Dental\nWe'll submit the claim within 5 business days.",
            counterparty: "City Dental", deadline: "2026-03-17"
        ),
        .init(
            name: "Range of days uses the later one",
            text: "Parcel Hub\nYour replacement will arrive in 3-5 days.",
            counterparty: "Parcel Hub", deadline: "2026-03-15"
        ),
        .init(
            name: "End of month",
            text: "Priya S.\nI will pay the invoice of $2,000 by end of month",
            counterparty: "Priya S.", deadline: "2026-03-31", amount: 2000
        ),
        .init(
            name: "End of week",
            text: "‹ Jorge\nPromise I'll get it done by the end of the week",
            counterparty: "Jorge", deadline: "2026-03-13"
        ),
        .init(
            name: "Weekday later this week",
            text: "Tom Reyes\nConfirmed, we will finish the fence by Thursday.",
            counterparty: "Tom Reyes", deadline: "2026-03-12"
        ),
        .init(
            name: "Same weekday means today",
            text: "Tom Reyes\nI'll drop off the keys by Tuesday.",
            counterparty: "Tom Reyes", deadline: "2026-03-10"
        ),
        .init(
            name: "ISO date",
            text: "Northwind Billing\nAgreed. Payment will be sent by 2026-04-30.",
            counterparty: "Northwind Billing", deadline: "2026-04-30"
        ),
        .init(
            name: "Year rolls over",
            text: "Sam Ortiz\nI will send the contract by January 5.",
            counterparty: "Sam Ortiz", deadline: "2027-01-05"
        ),
        .init(
            name: "Two-digit year",
            text: "Ridge Roofing\nWe will complete the roof by 4/15/26 for $7.5k.",
            counterparty: "Ridge Roofing", deadline: "2026-04-15", amount: 7500
        ),
        .init(
            name: "Day above twelve settles the order",
            text: "Ridge Roofing\nWe will be there by 25/3.",
            counterparty: "Ridge Roofing", deadline: "2026-03-25"
        ),
        .init(
            name: "Ordinal day this month",
            text: "Lena Fox\nI'll transfer the money by the 15th",
            counterparty: "Lena Fox", deadline: "2026-03-15"
        ),
        .init(
            name: "Ordinal day already passed",
            text: "Lena Fox\nI'll transfer the money by the 5th",
            counterparty: "Lena Fox", deadline: "2026-04-05"
        ),
        .init(
            name: "Day before month name",
            text: "Harbour Lettings\nWe will replace the boiler by 2nd of April.",
            counterparty: "Harbour Lettings", deadline: "2026-04-02"
        ),
        .init(
            name: "Written amount",
            text: "Uncle Ray\nI'll pay you back 350 dollars next week",
            counterparty: "Uncle Ray", deadline: "2026-03-20", amount: 350
        ),
        .init(
            name: "End of day",
            text: "Kim at Vertex\nYou'll have the report by EOD.",
            counterparty: "Kim at Vertex", deadline: "2026-03-10"
        ),
        .init(
            name: "End of day on a named day",
            text: "Kim at Vertex\nWe will have the report done by end of day Friday.",
            counterparty: "Kim at Vertex", deadline: "2026-03-13"
        ),
        .init(
            name: "Past day is not a deadline",
            text: "Alex Moore\nAs I said last Friday, I will fix the gate.",
            counterparty: "Alex Moore"
        ),
        .init(
            name: "Cue beats first mention",
            text: "Alex Moore\nI looked at it on March 2 and we will repair it by March 21.",
            counterparty: "Alex Moore", deadline: "2026-03-21"
        ),
        .init(
            name: "Sentence broken by OCR",
            text: "Greenleaf Storage\nWe guarantee your deposit of\n$75.50 will be returned within\n2 weeks.",
            counterparty: "Greenleaf Storage", deadline: "2026-03-24", amount: Decimal(string: "75.5")
        ),
        .init(
            name: "Number-only chat header",
            text: "(555) 867-5309\nText Message\nI will bring the parts tomorrow",
            counterparty: "(555) 867-5309", deadline: "2026-03-11", phone: "(555) 867-5309"
        ),
        .init(
            name: "Introduction in the body",
            text: "hi, this is Maria from Acme Property. we will send someone within 48 hours",
            counterparty: "Maria from Acme Property", deadline: "2026-03-12"
        ),
        .init(
            name: "No date, no amount, no name",
            text: "ok, i promise i'll call them",
            counterparty: nil
        ),
    ]

    @Test("Fills who, when, how much and phone", arguments: fixtures)
    func parsesFixture(_ fixture: ScreenshotFixture) throws {
        let parsed = try #require(OnDeviceParser.parse(
            fixture.text, capturedAt: Clock.reference, calendar: Clock.calendar
        ))
        #expect(Clock.ymd(parsed.deadline) == fixture.deadline)
        #expect(parsed.dollarAmount == fixture.amount)
        #expect(parsed.phone == fixture.phone)
        #expect(parsed.counterparty == fixture.counterparty)
    }

    @Test("Summary is the promise, not the header")
    func summaryIsThePromise() throws {
        let parsed = try #require(OnDeviceParser.parse(
            "Mike Landlord\nHow are you?\nI'll have the AC fixed by next Friday. Talk soon!",
            capturedAt: Clock.reference, calendar: Clock.calendar
        ))
        #expect(parsed.summary == "I'll have the AC fixed by next Friday.")
    }

    @Test("Hedged text is a soft commitment")
    func hedged() throws {
        let parsed = try #require(OnDeviceParser.parse(
            "Sam Ortiz\nI'll try to get it done by Friday", capturedAt: Clock.reference, calendar: Clock.calendar
        ))
        #expect(parsed.type == .softCommitment)
    }

    @Test("Foreign currency is recognised but never stored as dollars")
    func foreignCurrency() throws {
        let parsed = try #require(OnDeviceParser.parse(
            "Harbour Lettings\nWe will refund £450 by Friday.", capturedAt: Clock.reference, calendar: Clock.calendar
        ))
        #expect(parsed.amount == MoneyAmount(value: 450, currencyCode: "GBP"))
        #expect(parsed.dollarAmount == nil)
    }

    @Test("Day-first locales read 4/3 as 4 March")
    func dayFirstLocale() {
        #expect(DeadlineParser.localePrefersDayFirst(Locale(identifier: "en_GB")))
        #expect(!DeadlineParser.localePrefersDayFirst(Locale(identifier: "en_US")))
        let parser = DeadlineParser(reference: Clock.reference, calendar: Clock.calendar, dayFirst: true)
        #expect(Clock.ymd(parser.deadline(in: "by 4/3")) == "2026-03-04")
    }

    @Test("Impossible dates are ignored", arguments: ["by 2/30", "by 13/13", "ratio 1/2/3/4", "at 24/7 support $3/4"])
    func impossibleDates(_ text: String) {
        let parser = DeadlineParser(reference: Clock.reference, calendar: Clock.calendar, dayFirst: false)
        #expect(parser.deadline(in: text) == nil)
    }

    @Test("Empty text and screen furniture give nothing", arguments: ["", "  \n ", "9:41\n5G\n87%\niMessage\nDelivered"])
    func nothingToParse(_ text: String) {
        #expect(OnDeviceParser.parse(text, capturedAt: Clock.reference, calendar: Clock.calendar) == nil)
    }

    @Test("Long promises are cut at a word")
    func longSummary() throws {
        let text = "I will " + String(repeating: "carefully ", count: 60)
        let parsed = try #require(OnDeviceParser.parse(text, capturedAt: Clock.reference, calendar: Clock.calendar))
        #expect(parsed.summary.count <= OnDeviceParser.summaryLimit)
        #expect(parsed.summary.hasSuffix("carefully…"))
    }
}

@Suite("Money")
struct MoneyParserTests {
    @Test("Typed amounts", arguments: [
        ("1,234.56", "1234.56"), ("1.234,56", "1234.56"), ("$1,200.00", "1200"), ("12,5", "12.5"),
        ("0.50", "0.5"), (".99", "0.99"), ("1 200", "1200"), ("1'000.00", "1000"), ("USD 40", "40"), ("7.", "7"),
        ("1,234,567.89", "1234567.89"),
    ])
    func typed(_ input: String, _ expected: String) {
        for locale in ["en_US", "de_DE", "fr_FR"] {
            #expect(MoneyParser.parse(input, locale: Locale(identifier: locale)) == Decimal(string: expected))
        }
    }

    @Test("An ambiguous amount is read the way the region writes it", arguments: [
        ("en_US", "1,250", "1250"), ("en_US", "1.250", "1.25"), ("en_US", "12,50", "12.5"),
        ("de_DE", "1.250", "1250"), ("de_DE", "1,250", "1.25"), ("de_DE", "12,50", "12.5"),
        ("fr_FR", "1 250,00", "1250"), ("ar_EG", "١٬٢٥٠٫٥٠", "1250.5"),
    ])
    func regional(_ locale: String, _ input: String, _ expected: String) {
        #expect(MoneyParser.parse(input, locale: Locale(identifier: locale)) == Decimal(string: expected))
    }

    @Test("Rejects what is not an amount", arguments: ["", "abc", "-5", "12abc", "1.2.3.4567", "999999999999"])
    func rejected(_ input: String) {
        #expect(MoneyParser.parse(input) == nil)
    }

    @Test("Finds the first amount in text")
    func inText() {
        #expect(MoneyParser.firstAmount(in: "pay €1.200,50 or $5") == MoneyAmount(value: 1200.5, currencyCode: "EUR"))
        #expect(MoneyParser.firstAmount(in: "costs $300, due 3/4")?.value == 300)
        #expect(MoneyParser.firstAmount(in: "$2 million kept").map(\.value) == 2)
        #expect(MoneyParser.firstAmount(in: "room 300 on floor 4") == nil)
    }
}
