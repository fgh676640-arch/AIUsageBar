import Foundation

/// Formats quota percentages and reset timestamps into concise, readable Korean strings.
public enum ResetTimeFormatter {
    private static let koreanLocale = Locale(identifier: "ko_KR")

    /// Formats a percentage integer string, e.g. "76%".
    public static func percentText(_ value: Double) -> String {
        let clamped = min(100, max(0, value))
        return "\(Int(clamped.rounded()))%"
    }

    /// Formats relative time remaining until reset, e.g. "2시간 14분 후", "3일 5시간 후", "곧 초기화".
    public static func relativeCountdown(to resetAt: Date?, now: Date = Date()) -> String {
        guard let resetAt else { return "초기화 시간 정보 없음" }
        let seconds = Int(resetAt.timeIntervalSince(now))
        if seconds <= 60 {
            return "곧 초기화"
        }

        let totalMinutes = (seconds + 59) / 60
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            if hours > 0 {
                return "\(days)일 \(hours)시간 후"
            }
            return "\(days)일 후"
        }
        if hours > 0 {
            if minutes > 0 {
                return "\(hours)시간 \(minutes)분 후"
            }
            return "\(hours)시간 후"
        }
        return "\(minutes)분 후"
    }

    /// Formats exact local timestamp, e.g. "오늘 오후 5:30", "내일 오전 9:00", "12월 15일 (화) 오후 3:00".
    public static func exactTimeText(
        for resetAt: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        guard let resetAt else { return nil }

        var cal = calendar
        cal.timeZone = timeZone
        cal.locale = koreanLocale

        let timeFormatter = DateFormatter()
        timeFormatter.locale = koreanLocale
        timeFormatter.timeZone = timeZone
        timeFormatter.dateFormat = "a h:mm"
        let timePart = timeFormatter.string(from: resetAt)

        if cal.isDate(resetAt, inSameDayAs: now) {
            return "오늘 \(timePart)"
        }

        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           cal.isDate(resetAt, inSameDayAs: tomorrow) {
            return "내일 \(timePart)"
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = koreanLocale
        dateFormatter.timeZone = timeZone
        dateFormatter.dateFormat = "M월 d일 (E) a h:mm"
        return dateFormatter.string(from: resetAt)
    }

    /// Combined display string: "2시간 14분 후 · 오늘 오후 5:30".
    public static func combinedResetLabel(
        for resetAt: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String {
        guard let resetAt else { return "초기화 시간 미확인" }
        let relative = relativeCountdown(to: resetAt, now: now)
        if let exact = exactTimeText(for: resetAt, now: now, calendar: calendar, timeZone: timeZone) {
            return "\(relative) · \(exact)"
        }
        return relative
    }

    /// Compact last-updated string for headers.
    public static func lastUpdatedText(from date: Date?, now: Date = Date()) -> String {
        guard let date else { return "업데이트 전" }
        let diff = max(0, Int(now.timeIntervalSince(date)))
        if diff < 15 {
            return "방금 전"
        } else if diff < 60 {
            return "\(diff)초 전"
        } else if diff < 3600 {
            return "\(diff / 60)분 전"
        } else {
            let formatter = DateFormatter()
            formatter.locale = koreanLocale
            formatter.dateFormat = "a h:mm"
            return formatter.string(from: date)
        }
    }

    /// Parses ISO-8601 strings (with or without fractional seconds) or Unix timestamps.
    public static func parseFlexibleDate(from value: Any?) -> Date? {
        guard let value else { return nil }

        if let number = value as? Double {
            return dateFromUnixTimestamp(number)
        }
        if let number = value as? Int {
            return dateFromUnixTimestamp(Double(number))
        }
        if let number = value as? Int64 {
            return dateFromUnixTimestamp(Double(number))
        }
        if let dict = value as? [String: Any] {
            // Protobuf Timestamp shape: { "seconds": 1784530149, "nanos": 0 }
            if let secNum = dict["seconds"] as? Double {
                return dateFromUnixTimestamp(secNum)
            }
            if let secInt = dict["seconds"] as? Int64 {
                return dateFromUnixTimestamp(Double(secInt))
            }
            if let secInt = dict["seconds"] as? Int {
                return dateFromUnixTimestamp(Double(secInt))
            }
            if let secStr = dict["seconds"] as? String, let secVal = Double(secStr) {
                return dateFromUnixTimestamp(secVal)
            }
        }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            if let numeric = Double(trimmed) {
                return dateFromUnixTimestamp(numeric)
            }
            let isoFractional = ISO8601DateFormatter()
            isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFractional.date(from: trimmed) {
                return date
            }
            let isoStandard = ISO8601DateFormatter()
            isoStandard.formatOptions = [.withInternetDateTime]
            if let date = isoStandard.date(from: trimmed) {
                return date
            }
        }
        return nil
    }

    private static func dateFromUnixTimestamp(_ raw: Double) -> Date? {
        guard raw > 1_000_000_000 else { return nil }
        // Convert millisecond epoch to seconds when > 1e12.
        let seconds = raw > 1_000_000_000_000 ? raw / 1000.0 : raw
        return Date(timeIntervalSince1970: seconds)
    }
}
