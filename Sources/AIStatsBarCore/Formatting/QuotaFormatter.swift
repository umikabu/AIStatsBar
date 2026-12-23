import Foundation

/// Pure formatting and date-parsing utilities for quota displays.
public enum QuotaFormatter {
    private static let shortMonthNames = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    private final class FallbackISO8601Parsers: @unchecked Sendable {
        static let shared = FallbackISO8601Parsers()
        private let lock = NSLock()
        private let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        private let standard: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()

        func parse(_ string: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            return fractional.date(from: string) ?? standard.date(from: string)
        }
    }

    private enum FastISO8601Result {
        case date(Date)
        case invalidFields
        case unsupportedSyntax
    }

    /// Formats a remaining percentage cleanly (e.g. `100%`, `86%`, `12.5%`).
    public static func remainingPercentText(_ remainingPercent: Double) -> String {
        percentText(remainingPercent)
    }

    /// Formats a remaining percentage as a compact rounded integer for dense menu bar displays (e.g. `100%`, `72%`, `0%`).
    public static func compactMenuBarPercentText(_ remainingPercent: Double) -> String {
        let clamped = max(0, min(100, remainingPercent))
        return "\(Int(clamped.rounded()))%"
    }

    /// Formats menu bar percentage text in `5h/Weekly` form when enabled (e.g. `0%/86%`, `68%/91%`),
    /// or falls back to a single headline percentage.
    public static func menuBarPercentText(
        shortTermRemaining: Double?,
        longTermRemaining: Double?,
        fallbackLowestRemaining: Double?,
        showDual: Bool
    ) -> String? {
        if showDual {
            switch (shortTermRemaining, longTermRemaining) {
            case (.some(let short), .some(let long)):
                return "\(remainingPercentText(short))/\(remainingPercentText(long))"
            case (.some(let short), .none):
                return remainingPercentText(short)
            case (.none, .some(let long)):
                return remainingPercentText(long)
            case (.none, .none):
                return fallbackLowestRemaining.map(remainingPercentText)
            }
        }
        return (fallbackLowestRemaining ?? shortTermRemaining ?? longTermRemaining)
            .map(remainingPercentText)
    }

    /// Formats a used percentage cleanly.
    public static func usedPercentText(_ usedPercent: Double) -> String {
        percentText(usedPercent)
    }

    /// Formats a token count concisely (e.g. `0`, `850`, `1.5k`, `264k`, `1M`, `1.2M`).
    public static func compactTokenText(_ tokens: Int) -> String {
        guard tokens > 0 else { return "0" }
        if tokens >= 1_000_000 {
            let millions = Double(tokens) / 1_000_000.0
            let rounded = millions.rounded()
            if abs(millions - rounded) < 0.05 {
                return "\(Int(rounded))M"
            }
            return String(format: "%.1fM", millions)
        }
        if tokens >= 10_000 {
            let thousands = Int((Double(tokens) / 1_000.0).rounded())
            if thousands >= 1_000 {
                return "1M"
            }
            return "\(thousands)k"
        }
        if tokens >= 1_000 {
            let thousands = Double(tokens) / 1_000.0
            let rounded = thousands.rounded()
            if abs(thousands - rounded) < 0.05 {
                return "\(Int(rounded))k"
            }
            return String(format: "%.1fk", thousands)
        }
        return "\(tokens)"
    }

    private static func percentText(_ value: Double) -> String {
        let clamped = max(0, min(100, value))
        let rounded = clamped.rounded()
        if abs(clamped - rounded) < 0.05 {
            return "\(Int(rounded))%"
        }
        return String(format: "%.1f%%", clamped)
    }

    /// Maps remaining percentage to severity (`> 30` healthy, `10...30` warning, `< 10` critical).
    public static func severity(remainingPercent: Double) -> QuotaSeverity {
        if remainingPercent > 30 {
            return .healthy
        }
        if remainingPercent >= 10 {
            return .warning
        }
        return .critical
    }

    /// Formats a positive duration interval into compact units (e.g. `3h 42m`, `6d 23h`, `18m`).
    public static func durationText(seconds interval: TimeInterval) -> String {
        if interval <= 0 {
            return "0m"
        }

        let totalSeconds = Int(interval)
        if totalSeconds < 60 {
            return "< 1m"
        }

        let totalMinutes = totalSeconds / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    /// Formats a compact countdown string until `targetDate` (e.g. `3h 42m`, `6d 23h`, `18m`).
    public static func countdownText(until targetDate: Date, now: Date = Date()) -> String {
        durationText(seconds: targetDate.timeIntervalSince(now))
    }

    /// Formats a compact countdown without spaces for menu bar labels (`3h42m`, `6d8h`, `18m`, `<1m`, `0m`).
    public static func compactMenuBarCountdownText(until targetDate: Date, now: Date = Date()) -> String {
        let interval = targetDate.timeIntervalSince(now)
        if interval <= 0 {
            return "0m"
        }

        let totalSeconds = Int(interval)
        if totalSeconds < 60 {
            return "<1m"
        }

        let totalMinutes = totalSeconds / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)d\(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h\(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    /// Formats combined short-term and long-term reset countdowns for the menu bar (`(3h42m - 6d8h)`).
    public static func menuBarResetText(
        shortTermResetsAt: Date?,
        longTermResetsAt: Date?,
        now: Date = Date()
    ) -> String? {
        let shortText = shortTermResetsAt.map { compactMenuBarCountdownText(until: $0, now: now) }
        let longText = longTermResetsAt.map { compactMenuBarCountdownText(until: $0, now: now) }
        switch (shortText, longText) {
        case (.some(let short), .some(let long)):
            return "(\(short) - \(long))"
        case (.some(let short), .none):
            return "(\(short))"
        case (.none, .some(let long)):
            return "(\(long))"
        case (.none, .none):
            return nil
        }
    }

    /// Formats a short relative timestamp for the header sync indicator.
    public static func relativeUpdatedText(from date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 10 {
            return "Just now"
        }
        if seconds < 60 {
            return "\(seconds)s ago"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = minutes / 60
        return "\(hours)h ago"
    }

    /// Parses an ISO-8601 timestamp string (with or without fractional seconds) without per-call formatter allocations.
    public static func parseISO8601Date(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        var copy = string
        let fastResult: FastISO8601Result = copy.withUTF8 { bytes in
            parseISO8601UTF8(bytes)
        }
        switch fastResult {
        case .date(let parsed):
            return parsed
        case .invalidFields:
            return nil
        case .unsupportedSyntax:
            guard string.utf8.first.map({ $0 >= 0x30 && $0 <= 0x39 }) == true else {
                return nil
            }
            return FallbackISO8601Parsers.shared.parse(string)
        }
    }

    /// Formats a date as local `YYYY-MM-DD` without allocating a `DateFormatter`.
    public static func isoDateString(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return formatYYYYMMDD(
            year: comps.year ?? 1970,
            month: comps.month ?? 1,
            day: comps.day ?? 1
        )
    }

    /// Formats a date as `YYYY-MM` without allocating a `DateFormatter`.
    public static func monthKeyString(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let y = max(0, min(9999, comps.year ?? 1970))
        let m = max(0, min(99, comps.month ?? 1))
        return String(unsafeUninitializedCapacity: 7) { buf in
            buf[0] = UInt8(48 + (y / 1000) % 10)
            buf[1] = UInt8(48 + (y / 100) % 10)
            buf[2] = UInt8(48 + (y / 10) % 10)
            buf[3] = UInt8(48 + y % 10)
            buf[4] = UInt8(ascii: "-")
            buf[5] = UInt8(48 + m / 10)
            buf[6] = UInt8(48 + m % 10)
            return 7
        }
    }

    /// Parses a `YYYY-MM-DD` string in `calendar`'s time zone without allocating a `DateFormatter`.
    public static func parseISODate(_ isoDay: String, calendar: Calendar = .current) -> Date? {
        guard let ymd = parseYYYYMMDD(isoDay) else { return nil }
        return calendar.date(from: DateComponents(year: ymd.year, month: ymd.month, day: ymd.day))
    }

    /// Formats a date as `"MMM d"` (e.g. `Dec 3`) without allocating a `DateFormatter`.
    public static func shortDayLabel(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.month, .day], from: date)
        let monthIndex = max(0, min(11, (comps.month ?? 1) - 1))
        let day = comps.day ?? 1
        return "\(shortMonthNames[monthIndex]) \(day)"
    }

    /// Formats `"MMM"` or `"MMM 'yy"` (e.g. `Dec` or `Dec '26`) without allocating a `DateFormatter`.
    public static func shortMonthLabel(from date: Date, includeYear: Bool, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let monthIndex = max(0, min(11, (comps.month ?? 1) - 1))
        let monthName = shortMonthNames[monthIndex]
        guard includeYear else { return monthName }
        let yy = abs(comps.year ?? 0) % 100
        return yy < 10 ? "\(monthName) '0\(yy)" : "\(monthName) '\(yy)"
    }

    /// Formats `"MMM yyyy"` (e.g. `Dec 2026`) without allocating a `DateFormatter`.
    public static func monthYearLabel(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let monthIndex = max(0, min(11, (comps.month ?? 1) - 1))
        let year = comps.year ?? 1970
        return "\(shortMonthNames[monthIndex]) \(year)"
    }

    /// Formats `"MMM d, HH:mm"` (e.g. `Dec 3, 09:42`) without allocating a `DateFormatter`.
    public static func shortTimestampLabel(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        let monthIndex = max(0, min(11, (comps.month ?? 1) - 1))
        let day = comps.day ?? 1
        let hour = max(0, min(99, comps.hour ?? 0))
        let minute = max(0, min(99, comps.minute ?? 0))
        let hh = hour < 10 ? "0\(hour)" : "\(hour)"
        let mm = minute < 10 ? "0\(minute)" : "\(minute)"
        return "\(shortMonthNames[monthIndex]) \(day), \(hh):\(mm)"
    }

    private static func formatYYYYMMDD(year: Int, month: Int, day: Int) -> String {
        let y = max(0, min(9999, year))
        let m = max(0, min(99, month))
        let d = max(0, min(99, day))
        return String(unsafeUninitializedCapacity: 10) { buf in
            buf[0] = UInt8(48 + (y / 1000) % 10)
            buf[1] = UInt8(48 + (y / 100) % 10)
            buf[2] = UInt8(48 + (y / 10) % 10)
            buf[3] = UInt8(48 + y % 10)
            buf[4] = UInt8(ascii: "-")
            buf[5] = UInt8(48 + m / 10)
            buf[6] = UInt8(48 + m % 10)
            buf[7] = UInt8(ascii: "-")
            buf[8] = UInt8(48 + d / 10)
            buf[9] = UInt8(48 + d % 10)
            return 10
        }
    }

    private static func parseYYYYMMDD(_ raw: String) -> (year: Int, month: Int, day: Int)? {
        guard !raw.isEmpty else { return nil }
        var copy = raw
        return copy.withUTF8 { bytes in
            guard bytes.count == 10,
                  bytes[4] == UInt8(ascii: "-"),
                  bytes[7] == UInt8(ascii: "-"),
                  let year = parse4Digits(bytes, at: 0),
                  let month = parse2Digits(bytes, at: 5),
                  let day = parse2Digits(bytes, at: 8),
                  (1...12).contains(month),
                  (1...daysInMonth(year: year, month: month)).contains(day) else {
                return nil
            }
            return (year, month, day)
        }
    }

    private static func parseISO8601UTF8(_ bytes: UnsafeBufferPointer<UInt8>) -> FastISO8601Result {
        var start = 0
        var end = bytes.count
        while start < end && bytes[start] <= 0x20 { start += 1 }
        while end > start && bytes[end - 1] <= 0x20 { end -= 1 }

        let length = end - start
        guard length >= 20 else { return .unsupportedSyntax }

        guard bytes[start + 4] == UInt8(ascii: "-"),
              bytes[start + 7] == UInt8(ascii: "-"),
              (bytes[start + 10] == UInt8(ascii: "T") || bytes[start + 10] == UInt8(ascii: "t") || bytes[start + 10] == UInt8(ascii: " ")),
              bytes[start + 13] == UInt8(ascii: ":"),
              bytes[start + 16] == UInt8(ascii: ":"),
              let year = parse4Digits(bytes, at: start),
              let month = parse2Digits(bytes, at: start + 5),
              let day = parse2Digits(bytes, at: start + 8),
              let hour = parse2Digits(bytes, at: start + 11),
              let minute = parse2Digits(bytes, at: start + 14),
              let second = parse2Digits(bytes, at: start + 17) else {
            return .unsupportedSyntax
        }

        guard (1...12).contains(month),
              (1...daysInMonth(year: year, month: month)).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return .invalidFields
        }
        guard (0...59).contains(second) else {
            return second == 60 ? .unsupportedSyntax : .invalidFields
        }

        var idx = start + 19
        var fractionalSeconds = 0.0
        if idx < end && (bytes[idx] == UInt8(ascii: ".") || bytes[idx] == UInt8(ascii: ",")) {
            idx += 1
            var fracInt: UInt64 = 0
            var fracScale: Double = 1.0
            var digits = 0
            while idx < end {
                let b = bytes[idx]
                guard b >= 0x30 && b <= 0x39 else { break }
                if digits < 9 {
                    fracInt = fracInt * 10 + UInt64(b - 0x30)
                    fracScale *= 10.0
                }
                digits += 1
                idx += 1
            }
            guard digits > 0 else { return .unsupportedSyntax }
            fractionalSeconds = Double(fracInt) / fracScale
        }

        guard idx < end else { return .unsupportedSyntax }
        let tzOffsetSeconds: Int
        let tzByte = bytes[idx]
        if tzByte == UInt8(ascii: "Z") || tzByte == UInt8(ascii: "z") {
            guard idx + 1 == end else { return .invalidFields }
            tzOffsetSeconds = 0
        } else if tzByte == UInt8(ascii: "+") || tzByte == UInt8(ascii: "-") {
            let sign = (tzByte == UInt8(ascii: "+")) ? 1 : -1
            idx += 1
            guard idx + 2 <= end, let tzHour = parse2Digits(bytes, at: idx) else {
                return .unsupportedSyntax
            }
            guard (0...23).contains(tzHour) else { return .invalidFields }
            idx += 2

            let tzMinute: Int
            if idx == end {
                tzMinute = 0
            } else {
                if bytes[idx] == UInt8(ascii: ":") {
                    idx += 1
                }
                guard idx + 2 == end, let parsedMin = parse2Digits(bytes, at: idx) else {
                    return .unsupportedSyntax
                }
                guard (0...59).contains(parsedMin) else { return .invalidFields }
                tzMinute = parsedMin
            }
            tzOffsetSeconds = sign * (tzHour * 3600 + tzMinute * 60)
        } else {
            return .unsupportedSyntax
        }

        let days = daysFromCivil(year: year, month: month, day: day)
        let secondsOfDay = Int64(hour * 3600 + minute * 60 + second)
        let epochSeconds = Double(days * 86_400 + secondsOfDay - Int64(tzOffsetSeconds)) + fractionalSeconds
        return .date(Date(timeIntervalSince1970: epochSeconds))
    }

    @inline(__always)
    private static func parse2Digits(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> Int? {
        let d0 = bytes[offset]
        let d1 = bytes[offset + 1]
        guard d0 >= 0x30 && d0 <= 0x39 && d1 >= 0x30 && d1 <= 0x39 else { return nil }
        return Int(d0 - 0x30) * 10 + Int(d1 - 0x30)
    }

    @inline(__always)
    private static func parse4Digits(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> Int? {
        guard let hi = parse2Digits(bytes, at: offset),
              let lo = parse2Digits(bytes, at: offset + 2) else {
            return nil
        }
        return hi * 100 + lo
    }

    @inline(__always)
    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            return 31
        case 4, 6, 9, 11:
            return 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return isLeap ? 29 : 28
        default:
            return 0
        }
    }

    @inline(__always)
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int64 {
        let y = Int64(year) - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let m = Int64(month)
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + Int64(day) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// Normalizes raw plan identifiers (e.g. `"plus"` -> `"Plus"`, `"lite"` -> `"Lite"`).
    public static func formatPlanName(_ rawPlan: String?) -> String? {
        guard let trimmed = rawPlan?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        if trimmed.contains(" ") || trimmed.contains(where: \.isUppercase) {
            return trimmed
        }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// Maps ISO-4217 currency codes to compact display symbols.
    public static func currencySymbol(for currencyCode: String) -> String {
        switch currencyCode.uppercased() {
        case "USD": return "$"
        case "EUR": return "€"
        case "GBP": return "£"
        default: return "\(currencyCode.uppercased()) "
        }
    }

    /// Formats a currency amount concisely (e.g. `$7.84`, `$324.37`, `$1,234.56`, `<$0.01`, `—`).
    public static func currencyText(_ amount: Double?, currencyCode: String = "USD") -> String {
        guard let amount, amount.isFinite else { return "—" }
        let symbol = currencySymbol(for: currencyCode)

        if amount == 0 {
            return "\(symbol)0.00"
        }
        if abs(amount) < 0.005 {
            return amount < 0 ? "<-\(symbol)0.01" : "<\(symbol)0.01"
        }
        if abs(amount) >= 1_000 {
            let formatted = formatGroupedDecimal(abs(amount))
            return amount < 0 ? "-\(symbol)\(formatted)" : "\(symbol)\(formatted)"
        }
        let formatted = String(format: "%.2f", abs(amount))
        return amount < 0 ? "-\(symbol)\(formatted)" : "\(symbol)\(formatted)"
    }

    private static func formatGroupedDecimal(_ value: Double) -> String {
        let raw = String(format: "%.2f", value)
        guard let dotIndex = raw.firstIndex(of: ".") else { return raw }
        let integerPart = raw[..<dotIndex]
        guard integerPart.count > 3 else { return raw }

        var grouped = ""
        grouped.reserveCapacity(raw.count + (integerPart.count - 1) / 3)
        var count = 0
        for ch in integerPart.reversed() {
            if count > 0 && count % 3 == 0 {
                grouped.append(",")
            }
            grouped.append(ch)
            count += 1
        }
        let formattedInt = String(grouped.reversed())
        return formattedInt + raw[dotIndex...]
    }

    /// Formats compact Y-axis currency ticks for charts (e.g. `$0`, `$38`, `$76`, `$1.5`, `$0.25`).
    public static func compactCurrencyAxisText(_ amount: Double, currencyCode: String = "USD") -> String {
        guard amount.isFinite else { return "—" }
        let symbol = currencySymbol(for: currencyCode)
        let value = max(0, amount)

        if value == 0 {
            return "\(symbol)0"
        }
        if value >= 10 {
            return "\(symbol)\(Int(value.rounded()))"
        }
        if value >= 1 {
            let rounded = value.rounded()
            if abs(value - rounded) < 0.05 {
                return "\(symbol)\(Int(rounded))"
            }
            return "\(symbol)\(String(format: "%.1f", value))"
        }
        return "\(symbol)\(String(format: "%.2f", value))"
    }

    /// Converts an ISO date (`YYYY-MM-DD`) into a short chart label (`Dec 3`), falling back to the raw string.
    public static func shortDayLabel(from isoDay: String) -> String {
        guard let ymd = parseYYYYMMDD(isoDay) else {
            return isoDay
        }
        return "\(shortMonthNames[ymd.month - 1]) \(ymd.day)"
    }
}
