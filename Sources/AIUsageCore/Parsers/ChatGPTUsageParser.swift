import Foundation

/// Parses OpenAI ChatGPT / Codex `/backend-api/wham/usage` responses.
public enum ChatGPTUsageParser {
    private struct RawResponse: Decodable {
        let email: String?
        let planType: String?
        let rateLimit: RawRateLimit?
        let additionalRateLimits: [RawAdditionalRateLimit]?

        enum CodingKeys: String, CodingKey {
            case email
            case planType = "plan_type"
            case rateLimit = "rate_limit"
            case additionalRateLimits = "additional_rate_limits"
        }
    }

    private struct RawRateLimit: Decodable {
        let allowed: Bool?
        let limitReached: Bool?
        let primaryWindow: RawWindow?
        let secondaryWindow: RawWindow?

        enum CodingKeys: String, CodingKey {
            case allowed
            case limitReached = "limit_reached"
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }
    }

    private struct RawAdditionalRateLimit: Decodable {
        let title: String?
        let primaryWindow: RawWindow?
        let secondaryWindow: RawWindow?

        enum CodingKeys: String, CodingKey {
            case title
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }
    }

    private struct RawWindow: Decodable {
        let usedPercent: Double?
        let limitWindowSeconds: Int?
        let resetAfterSeconds: Int?
        let resetAt: Double?

        enum CodingKeys: String, CodingKey {
            case usedPercent = "used_percent"
            case limitWindowSeconds = "limit_window_seconds"
            case resetAfterSeconds = "reset_after_seconds"
            case resetAt = "reset_at"
        }
    }

    public static func parse(
        jsonData: Data,
        fallbackEmail: String? = nil,
        now: Date = Date()
    ) throws -> ProviderUsageSnapshot {
        let decoded: RawResponse
        do {
            decoded = try JSONDecoder().decode(RawResponse.self, from: jsonData)
        } catch {
            throw UsageParseError.invalidJSON(error.localizedDescription)
        }

        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?

        let candidateWindows: [RawWindow] = [
            decoded.rateLimit?.primaryWindow,
            decoded.rateLimit?.secondaryWindow
        ].compactMap { $0 }

        assignWindows(from: candidateWindows, fiveHour: &fiveHour, weekly: &weekly, now: now)

        // Fallback: if primary rate_limit didn't expose both windows, inspect additional_rate_limits.
        if (fiveHour == nil || weekly == nil), let extras = decoded.additionalRateLimits {
            for extra in extras {
                let extraWindows = [extra.primaryWindow, extra.secondaryWindow].compactMap { $0 }
                assignWindows(from: extraWindows, fiveHour: &fiveHour, weekly: &weekly, now: now)
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw UsageParseError.noUsageData("ChatGPT 사용량 창(5시간/주간) 데이터가 비어 있습니다.")
        }

        let isBlocked = (decoded.rateLimit?.allowed == false) || (decoded.rateLimit?.limitReached == true)
        var note: String?
        if fiveHour == nil && weekly != nil {
            note = "현재 플랜은 주간 사용량 제한만 표시됩니다."
        } else if isBlocked {
            note = "현재 사용 한도에 도달했습니다."
        }

        return ProviderUsageSnapshot(
            provider: .chatgpt,
            planName: formatPlanName(decoded.planType),
            accountEmail: decoded.email ?? fallbackEmail,
            fiveHour: fiveHour,
            weekly: weekly,
            isLimitReached: isBlocked,
            extraNote: note,
            fetchedAt: now,
            sourceDescription: "chatgpt.com"
        )
    }

    private static func assignWindows(
        from windows: [RawWindow],
        fiveHour: inout QuotaWindow?,
        weekly: inout QuotaWindow?,
        now: Date
    ) {
        for (index, raw) in windows.enumerated() {
            guard let used = raw.usedPercent else { continue }
            let resetDate = resolveResetDate(from: raw, now: now)

            if let duration = raw.limitWindowSeconds {
                // 18000s = 5h; 604800s = 7d
                if duration <= 28_800 {
                    if fiveHour == nil {
                        fiveHour = QuotaWindow(
                            kind: .fiveHour,
                            usedPercent: used,
                            resetAt: resetDate,
                            windowSeconds: duration
                        )
                    }
                } else if duration >= 172_800 {
                    if weekly == nil {
                        weekly = QuotaWindow(
                            kind: .weekly,
                            usedPercent: used,
                            resetAt: resetDate,
                            windowSeconds: duration
                        )
                    }
                }
            } else {
                // Fallback when limit_window_seconds is omitted.
                if index == 0, fiveHour == nil {
                    fiveHour = QuotaWindow(kind: .fiveHour, usedPercent: used, resetAt: resetDate)
                } else if index == 1, weekly == nil {
                    weekly = QuotaWindow(kind: .weekly, usedPercent: used, resetAt: resetDate)
                }
            }
        }
    }

    private static func resolveResetDate(from window: RawWindow, now: Date) -> Date? {
        if let resetAt = window.resetAt, let parsed = ResetTimeFormatter.parseFlexibleDate(from: resetAt) {
            return parsed
        }
        if let afterSeconds = window.resetAfterSeconds, afterSeconds >= 0 {
            return now.addingTimeInterval(TimeInterval(afterSeconds))
        }
        return nil
    }

    private static func formatPlanName(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "free": return "Free"
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "team": return "Team"
        case "business": return "Business"
        case "enterprise": return "Enterprise"
        default: return raw.capitalized
        }
    }
}
