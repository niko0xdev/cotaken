import Foundation
import Testing
@testable import CotakenCore

@Suite("TimeFormatting")
struct TimeFormattingTests {

    @Test("parseISO8601 handles Z, offsets, and microsecond precision")
    func parseISO8601Variants() {
        let zDate = TimeFormatting.parseISO8601("2026-12-27T07:00:00Z")
        let microDate = TimeFormatting.parseISO8601("2026-12-27T07:00:00.528743+00:00")
        let offsetDate = TimeFormatting.parseISO8601("2026-12-27T14:00:00+07:00")

        #expect(zDate != nil)
        #expect(microDate != nil)
        #expect(offsetDate != nil)
        #expect(zDate == offsetDate)
        if let zDate, let microDate {
            #expect(abs(microDate.timeIntervalSince(zDate) - 0.528) < 0.01)
        }
    }

    @Test("normalizeEpoch converts milliseconds and preserves seconds")
    func normalizeEpochVariants() {
        let seconds = TimeFormatting.normalizeEpoch(1_800_000_000)
        let millis = TimeFormatting.normalizeEpoch(1_800_000_000_000)
        #expect(seconds == millis)
        #expect(seconds == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test("countdownShort formats all duration ranges")
    func countdownShortFormats() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(TimeFormatting.countdownShort(to: now.addingTimeInterval(-10), from: now) == "Reset")
        #expect(TimeFormatting.countdownShort(to: now.addingTimeInterval(30), from: now) == "<1m")
        #expect(TimeFormatting.countdownShort(to: now.addingTimeInterval(45 * 60), from: now) == "45m")
        #expect(TimeFormatting.countdownShort(to: now.addingTimeInterval((2 * 3600) + (15 * 60)), from: now) == "2h 15m")
        #expect(TimeFormatting.countdownShort(to: now.addingTimeInterval((3 * 86400) + (4 * 3600)), from: now) == "3d 4h")
    }

    @Test("nextBillingDate clamps day 31 across Feb non-leap, leap, and April")
    func nextBillingDateClamping() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        func makeDate(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d))!
        }

        // Feb 2026 (non-leap) -> clamps 31 to 28
        let feb2026 = TimeFormatting.nextBillingDate(billingDay: 31, from: makeDate(2026, 2, 10), calendar: calendar)
        #expect(calendar.dateComponents([.year, .month, .day], from: feb2026) == DateComponents(year: 2026, month: 2, day: 28))

        // Feb 2028 (leap) -> clamps 31 to 29
        let feb2028 = TimeFormatting.nextBillingDate(billingDay: 31, from: makeDate(2028, 2, 10), calendar: calendar)
        #expect(calendar.dateComponents([.year, .month, .day], from: feb2028) == DateComponents(year: 2028, month: 2, day: 29))

        // Apr 2026 -> clamps 31 to 30
        let apr2026 = TimeFormatting.nextBillingDate(billingDay: 31, from: makeDate(2026, 4, 5), calendar: calendar)
        #expect(calendar.dateComponents([.year, .month, .day], from: apr2026) == DateComponents(year: 2026, month: 4, day: 30))

        // Passed billing day rolls into next month
        let rolled = TimeFormatting.nextBillingDate(billingDay: 10, from: makeDate(2026, 12, 15), calendar: calendar)
        #expect(calendar.dateComponents([.year, .month, .day], from: rolled) == DateComponents(year: 2027, month: 1, day: 10))
    }

    @Test("formatCurrency formats USD and VND")
    func currencyFormatting() {
        #expect(TimeFormatting.formatCurrency(20, currency: .usd) == "$20")
        #expect(TimeFormatting.formatCurrency(19.99, currency: .usd) == "$19.99")
        #expect(TimeFormatting.formatCurrency(500000, currency: .vnd) == "500.000₫")
    }
}
