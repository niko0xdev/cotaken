import Foundation

public enum TimeFormatting {
    public static func parseISO8601(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: trimmed) {
            return date
        }

        // Handle strings with >3 fractional digits (e.g. microseconds from Python/Anthropic)
        if let dotIndex = trimmed.firstIndex(of: ".") {
            let suffix = trimmed[trimmed.index(after: dotIndex)...]
            if let tzIndex = suffix.firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
                let prefix = String(trimmed[..<dotIndex])
                let fractionDigits = String(suffix[..<tzIndex])
                let tz = String(suffix[tzIndex...])
                let truncated = String(fractionDigits.prefix(3))
                let normalized = "\(prefix).\(truncated)\(tz)"
                if let date = fractional.date(from: normalized) {
                    return date
                }
            }
        }

        return nil
    }

    public static func normalizeEpoch(_ raw: Double) -> Date {
        if raw > 100_000_000_000 {
            return Date(timeIntervalSince1970: raw / 1000.0)
        }
        return Date(timeIntervalSince1970: raw)
    }

    public static func countdownShort(to target: Date, from now: Date = Date()) -> String {
        let remaining = target.timeIntervalSince(now)
        if remaining <= 0 {
            return "Reset"
        }
        let totalMinutes = Int(remaining / 60)
        if totalMinutes < 1 {
            return "<1m"
        }
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        } else {
            return "\(minutes)m"
        }
    }

    public static func countdownCompact(to target: Date, from now: Date = Date()) -> String {
        let remaining = target.timeIntervalSince(now)
        if remaining <= 0 {
            return "0m"
        }
        let totalMinutes = Int(remaining / 60)
        if totalMinutes < 1 {
            return "<1m"
        }
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return "\(days)d\(hours)h"
        } else if hours > 0 {
            return "\(hours)h\(minutes)m"
        } else {
            return "\(minutes)m"
        }
    }

    public static func resetClockLabel(
        for target: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        let timeString = formatter.string(from: target)

        if calendar.isDate(target, inSameDayAs: now) {
            return "\(timeString) today"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(target, inSameDayAs: tomorrow) {
            return "\(timeString) tomorrow"
        }

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "MMM d HH:mm"
        return dayFormatter.string(from: target)
    }

    public static func nextBillingDate(
        billingDay: Int,
        from now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        let clampedDay = max(1, min(31, billingDay))
        let startOfToday = calendar.startOfDay(for: now)

        func dateInMonth(year: Int, month: Int) -> Date {
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = 1
            let firstOfMonth = calendar.date(from: components) ?? startOfToday
            let range = calendar.range(of: .day, in: .month, for: firstOfMonth) ?? 1..<29
            let validDay = min(clampedDay, range.upperBound - 1)
            components.day = validDay
            return calendar.date(from: components) ?? startOfToday
        }

        let comps = calendar.dateComponents([.year, .month], from: startOfToday)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1

        let thisMonthDate = dateInMonth(year: year, month: month)
        if thisMonthDate >= startOfToday {
            return thisMonthDate
        }

        let nextMonth = month == 12 ? 1 : month + 1
        let nextYear = month == 12 ? year + 1 : year
        return dateInMonth(year: nextYear, month: nextMonth)
    }

    public static func daysUntilBilling(
        billingDay: Int,
        from now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let startOfToday = calendar.startOfDay(for: now)
        let target = nextBillingDate(billingDay: billingDay, from: startOfToday, calendar: calendar)
        let diff = calendar.dateComponents([.day], from: startOfToday, to: target).day ?? 0
        return max(0, diff)
    }

    public static func formatShortDate(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: date)
    }

    public static func formatCurrency(_ amount: Double, currency: CurrencyCode) -> String {
        switch currency {
        case .usd:
            if amount.truncatingRemainder(dividingBy: 1) == 0 {
                return String(format: "$%.0f", amount)
            }
            return String(format: "$%.2f", amount)
        case .vnd:
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.groupingSeparator = "."
            formatter.maximumFractionDigits = 0
            let formatted = formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.0f", amount)
            return "\(formatted)₫"
        }
    }

    public static func formatDurationLabel(seconds: TimeInterval) -> String {
        let hours = Int(round(seconds / 3600))
        if hours >= 24 * 27 {
            return "Monthly"
        } else if hours >= 24 * 6 && hours <= 24 * 8 {
            return "7d Weekly"
        } else if hours >= 24 {
            let days = Int(round(seconds / 86400))
            return "\(days)d Window"
        } else if hours >= 1 {
            return "\(hours)h Session"
        } else {
            let mins = max(1, Int(round(seconds / 60)))
            return "\(mins)m Window"
        }
    }
}
