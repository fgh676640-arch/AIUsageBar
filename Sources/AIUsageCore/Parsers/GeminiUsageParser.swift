import Foundation

/// Parses Gemini web app (`gemini.google.com/usage`) GraphQL responses and DOM fallback snapshots.
public enum GeminiUsageParser {
    /// Persisted GraphQL query hash and variables used by `gemini.google.com/usage`.
    public static let persistedQuerySignature = "2/5lDNmBrHIZkSoin7wYb4bP/STTnKMgWgTsrorauoKeg="
    public static let persistedQueryVariablesJSON =
        #"{"g1Request":{"entrypoints":["GEMINI_USAGE_SETTINGS_UPGRADE_BANNER"]},"workspaceRequest":{"recommendationsForSurfaceRequests":[]},"includeUsageLimits":true}"#

    public struct DOMFallbackPayload: Decodable, Sendable {
        public let fiveHourUsedPercent: Double?
        public let fiveHourRemainingPercent: Double?
        public let fiveHourResetText: String?
        public let fiveHourResetISO: String?
        public let weeklyUsedPercent: Double?
        public let weeklyRemainingPercent: Double?
        public let weeklyResetText: String?
        public let weeklyResetISO: String?
        public let planName: String?
        public let accountEmail: String?
    }

    /// Parses one or more raw GraphQL JSON payloads (supporting XSSI `)]}'` prefix and deferred multi-line chunks).
    public static func parseGraphQL(
        rawPayloads: [String],
        fallbackEmail: String? = nil,
        now: Date = Date()
    ) throws -> ProviderUsageSnapshot {
        var jsonObjects: [[String: Any]] = []
        for raw in rawPayloads {
            jsonObjects.append(contentsOf: extractJSONObjects(from: raw))
        }

        guard !jsonObjects.isEmpty else {
            throw UsageParseError.invalidJSON("Gemini GraphQL 응답을 해석할 수 없습니다.")
        }

        // First look for a chunk containing `getUsageInfo.pools` under `if_can_see_usage_limits` or directly under `viewer`.
        var selectedPools: [[String: Any]]?
        var detectedPlanName: String?
        var detectedEmail: String? = fallbackEmail
        var sawPermissionDenied = false

        for obj in jsonObjects {
            if let email = extractEmail(from: obj), detectedEmail == nil {
                detectedEmail = email
            }
            if let plan = extractPlanName(from: obj), detectedPlanName == nil {
                detectedPlanName = plan
            }

            if let pools = extractPools(from: obj), !pools.isEmpty {
                selectedPools = pools
                break
            }

            if hasPermissionOrAuthError(in: obj) {
                sawPermissionDenied = true
            }
        }

        guard let pools = selectedPools else {
            if sawPermissionDenied {
                throw UsageParseError.unauthorized
            }
            throw UsageParseError.noUsageData("Gemini 5시간/주간 사용량 풀(pools)을 찾지 못했습니다.")
        }

        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?

        for pool in pools {
            let poolIdentifier = extractPoolType(from: pool).uppercased()
            guard let rawPercent = extractPercentageUsed(from: pool) else { continue }
            let usedPercent = normalizeUsedPercent(rawPercent)
            let resetAt = extractResetDate(from: pool)

            if poolIdentifier.contains("FIVE_HOUR") || poolIdentifier.contains("5_HOUR") || poolIdentifier.contains("HOURLY") {
                fiveHour = QuotaWindow(
                    kind: .fiveHour,
                    usedPercent: usedPercent,
                    resetAt: resetAt,
                    windowSeconds: 18_000
                )
            } else if poolIdentifier.contains("WEEKLY") || poolIdentifier.contains("SEVEN_DAY") || poolIdentifier.contains("7_DAY") {
                weekly = QuotaWindow(
                    kind: .weekly,
                    usedPercent: usedPercent,
                    resetAt: resetAt,
                    windowSeconds: 604_800
                )
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw UsageParseError.noUsageData("Gemini 사용량 응답에서 GXU_FIVE_HOURLY / GXU_WEEKLY 항목을 찾지 못했습니다.")
        }

        let isLimitReached = (fiveHour?.remainingPercent ?? 100) <= 0 || (weekly?.remainingPercent ?? 100) <= 0

        return ProviderUsageSnapshot(
            provider: .gemini,
            planName: detectedPlanName,
            accountEmail: detectedEmail,
            fiveHour: fiveHour,
            weekly: weekly,
            isLimitReached: isLimitReached,
            extraNote: nil,
            fetchedAt: now,
            sourceDescription: "gemini.google.com"
        )
    }

    /// Parses fallback DOM-extracted usage metrics if the persisted GraphQL query signature ever changes.
    public static func parseDOMFallback(
        jsonData: Data,
        now: Date = Date()
    ) throws -> ProviderUsageSnapshot {
        let payload: DOMFallbackPayload
        do {
            payload = try JSONDecoder().decode(DOMFallbackPayload.self, from: jsonData)
        } catch {
            throw UsageParseError.invalidJSON(error.localizedDescription)
        }

        let fiveHourUsed: Double? = payload.fiveHourUsedPercent
            ?? payload.fiveHourRemainingPercent.map { max(0, min(100, 100 - $0)) }
        let weeklyUsed: Double? = payload.weeklyUsedPercent
            ?? payload.weeklyRemainingPercent.map { max(0, min(100, 100 - $0)) }

        let fiveHour: QuotaWindow? = fiveHourUsed.map { used in
            QuotaWindow(
                kind: .fiveHour,
                usedPercent: used,
                resetAt: ResetTimeFormatter.parseFlexibleDate(from: payload.fiveHourResetISO),
                windowSeconds: 18_000
            )
        }

        let weekly: QuotaWindow? = weeklyUsed.map { used in
            QuotaWindow(
                kind: .weekly,
                usedPercent: used,
                resetAt: ResetTimeFormatter.parseFlexibleDate(from: payload.weeklyResetISO),
                windowSeconds: 604_800
            )
        }

        guard fiveHour != nil || weekly != nil else {
            throw UsageParseError.noUsageData("Gemini 사용량 페이지에서 5시간/주간 사용량을 읽지 못했습니다.")
        }

        var noteParts: [String] = []
        if fiveHour?.resetAt == nil, let text = payload.fiveHourResetText, !text.isEmpty {
            noteParts.append("5시간: \(text)")
        }
        if weekly?.resetAt == nil, let text = payload.weeklyResetText, !text.isEmpty {
            noteParts.append("주간: \(text)")
        }

        return ProviderUsageSnapshot(
            provider: .gemini,
            planName: payload.planName,
            accountEmail: payload.accountEmail,
            fiveHour: fiveHour,
            weekly: weekly,
            isLimitReached: (fiveHour?.remainingPercent ?? 100) <= 0 || (weekly?.remainingPercent ?? 100) <= 0,
            extraNote: noteParts.isEmpty ? nil : noteParts.joined(separator: " · "),
            fetchedAt: now,
            sourceDescription: "gemini.google.com/usage"
        )
    }

    // MARK: - Private JSON Navigation Helpers

    private static func extractJSONObjects(from raw: String) -> [[String: Any]] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip Google XSSI prefix `)]}'` if present.
        if cleaned.hasPrefix(")]}'") {
            cleaned = String(cleaned.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let data = cleaned.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) {
            if let dict = parsed as? [String: Any] {
                return [dict]
            }
            if let array = parsed as? [[String: Any]] {
                return array
            }
        }

        // Handle deferred / streaming newline-delimited or length-prefixed JSON chunks.
        var results: [[String: Any]] = []
        for line in cleaned.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { continue }
            guard let data = trimmed.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            if let dict = parsed as? [String: Any] {
                results.append(dict)
            } else if let array = parsed as? [[String: Any]] {
                results.append(contentsOf: array)
            }
        }
        return results
    }

    private static func extractPools(from root: [String: Any]) -> [[String: Any]]? {
        // Primary path: data.viewer.if_can_see_usage_limits.rpcs.getUsageInfo.pools
        if let data = root["data"] as? [String: Any] {
            if let viewer = data["viewer"] as? [String: Any] {
                if let container = viewer["if_can_see_usage_limits"] as? [String: Any],
                   let rpcs = container["rpcs"] as? [String: Any],
                   let usageInfo = rpcs["getUsageInfo"] as? [String: Any],
                   let pools = usageInfo["pools"] as? [[String: Any]] {
                    return pools
                }
                // Fallback older shape: data.viewer.rpcs.getUsageInfo.pools
                if let rpcs = viewer["rpcs"] as? [String: Any],
                   let usageInfo = rpcs["getUsageInfo"] as? [String: Any],
                   let pools = usageInfo["pools"] as? [[String: Any]] {
                    return pools
                }
            }
            // Direct deferred chunk shape: data.rpcs.getUsageInfo.pools
            if let rpcs = data["rpcs"] as? [String: Any],
               let usageInfo = rpcs["getUsageInfo"] as? [String: Any],
               let pools = usageInfo["pools"] as? [[String: Any]] {
                return pools
            }
        }

        // Fallback: recursive search for `getUsageInfo.pools` while skipping `if_extra_usage_enabled`.
        return findUsageInfoPools(in: root)
    }

    private static func findUsageInfoPools(in dict: [String: Any]) -> [[String: Any]]? {
        if let usageInfo = dict["getUsageInfo"] as? [String: Any],
           let pools = usageInfo["pools"] as? [[String: Any]] {
            return pools
        }
        for (key, value) in dict {
            if key == "if_extra_usage_enabled" { continue }
            if let nested = value as? [String: Any], let found = findUsageInfoPools(in: nested) {
                return found
            }
            if let array = value as? [[String: Any]] {
                for item in array {
                    if let found = findUsageInfoPools(in: item) {
                        return found
                    }
                }
            }
        }
        return nil
    }

    private static func extractPoolType(from pool: [String: Any]) -> String {
        for key in ["poolType", "type", "id", "poolId", "windowType", "name"] {
            if let str = pool[key] as? String, !str.isEmpty {
                return str
            }
        }
        if let gxu = pool["gxu"] as? [String: Any] {
            for key in ["poolType", "type", "windowType", "id"] {
                if let str = gxu[key] as? String, !str.isEmpty {
                    return str
                }
            }
        }
        return ""
    }

    private static func extractPercentageUsed(from pool: [String: Any]) -> Double? {
        for key in ["percentageUsed", "percentUsed", "usedPercentage", "utilization"] {
            if let val = numericValue(pool[key]) {
                return val
            }
        }
        if let gxu = pool["gxu"] as? [String: Any] {
            for key in ["percentageUsed", "percentUsed", "usedPercentage", "utilization"] {
                if let val = numericValue(gxu[key]) {
                    return val
                }
            }
        }
        return nil
    }

    private static func normalizeUsedPercent(_ raw: Double) -> Double {
        // Gemini GraphQL reports `percentageUsed` as a 0.0...1.0 fraction (e.g., 0.35 == 35%).
        if raw >= 0 && raw <= 1.0 {
            return min(100, max(0, raw * 100.0))
        }
        return min(100, max(0, raw))
    }

    private static func extractResetDate(from pool: [String: Any]) -> Date? {
        if let gxu = pool["gxu"] as? [String: Any] {
            for key in ["windowRefreshesAt", "refreshesAt", "resetsAt", "resetTime"] {
                if let date = ResetTimeFormatter.parseFlexibleDate(from: gxu[key]) {
                    return date
                }
            }
        }
        for key in ["windowRefreshesAt", "refreshesAt", "resetsAt", "resetTime"] {
            if let date = ResetTimeFormatter.parseFlexibleDate(from: pool[key]) {
                return date
            }
        }
        return nil
    }

    private static func extractPlanName(from root: [String: Any]) -> String? {
        if let data = root["data"] as? [String: Any],
           let viewer = data["viewer"] as? [String: Any] {
            for key in ["subscriptionTier", "tierName", "planName", "tier"] {
                if let str = viewer[key] as? String, !str.isEmpty {
                    return formatTierName(str)
                }
            }
            if let container = viewer["if_can_see_usage_limits"] as? [String: Any],
               let rpcs = container["rpcs"] as? [String: Any],
               let usageInfo = rpcs["getUsageInfo"] as? [String: Any] {
                for key in ["tierName", "planName", "subscriptionTier", "tier"] {
                    if let str = usageInfo[key] as? String, !str.isEmpty {
                        return formatTierName(str)
                    }
                }
            }
        }
        return nil
    }

    private static func formatTierName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("ultra") { return "AI Ultra" }
        if lower.contains("pro") || lower.contains("advanced") { return "AI Pro" }
        if lower.contains("plus") { return "AI Plus" }
        if lower.contains("free") { return "Free" }
        return raw
    }

    private static func extractEmail(from root: [String: Any]) -> String? {
        if let data = root["data"] as? [String: Any],
           let viewer = data["viewer"] as? [String: Any],
           let email = viewer["email"] as? String, !email.isEmpty {
            return email
        }
        return nil
    }

    private static func hasPermissionOrAuthError(in root: [String: Any]) -> Bool {
        if let errors = root["errors"] as? [[String: Any]] {
            for err in errors {
                if let extensions = err["extensions"] as? [String: Any],
                   let code = numericValue(extensions["code"] ?? extensions["grpcStatus"] ?? extensions["status"]) {
                    // gRPC 7 (PERMISSION_DENIED) or 16 (UNAUTHENTICATED)
                    if Int(code) == 7 || Int(code) == 16 || Int(code) == 401 {
                        return true
                    }
                }
                if let message = err["message"] as? String {
                    let lower = message.lowercased()
                    if lower.contains("unauthenticated") || lower.contains("permission") || lower.contains("sign in") {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func numericValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let i64 = value as? Int64 { return Double(i64) }
        if let s = value as? String { return Double(s) }
        return nil
    }
}
