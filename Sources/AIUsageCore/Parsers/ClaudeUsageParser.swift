import Foundation

/// Parses Anthropic Claude `/api/organizations/{id}/usage` and `/api/oauth/usage` responses.
public enum ClaudeUsageParser {
    public struct OrganizationInfo: Equatable, Sendable {
        public let uuid: String
        public let name: String?
        public let capabilities: [String]

        public init(uuid: String, name: String?, capabilities: [String]) {
            self.uuid = uuid
            self.name = name
            self.capabilities = capabilities
        }
    }

    private struct RawOrganization: Decodable {
        let uuid: String
        let name: String?
        let capabilities: [String]?
    }

    private struct RawUsageResponse: Decodable {
        let fiveHour: RawWindow?
        let sevenDay: RawWindow?
        let sevenDaySonnet: RawWindow?
        let sevenDayOpus: RawWindow?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case sevenDaySonnet = "seven_day_sonnet"
            case sevenDayOpus = "seven_day_opus"
        }
    }

    private struct RawWindow: Decodable {
        let utilization: Double?
        let resetsAt: String?

        enum CodingKeys: String, CodingKey {
            case utilization
            case resetsAt = "resets_at"
        }
    }

    /// Selects the best organization from `/api/organizations` response JSON.
    public static func selectOrganization(
        from jsonData: Data,
        preferredOrgId: String? = nil
    ) throws -> OrganizationInfo {
        let orgs: [RawOrganization]
        do {
            orgs = try JSONDecoder().decode([RawOrganization].self, from: jsonData)
        } catch {
            throw UsageParseError.invalidJSON(error.localizedDescription)
        }

        guard !orgs.isEmpty else {
            throw UsageParseError.unauthorized
        }

        if let preferredOrgId,
           let matched = orgs.first(where: { $0.uuid.caseInsensitiveCompare(preferredOrgId) == .orderedSame }) {
            return OrganizationInfo(
                uuid: matched.uuid,
                name: matched.name,
                capabilities: matched.capabilities ?? []
            )
        }

        // Prefer organizations that have chat / pro / max capabilities.
        if let chatOrg = orgs.first(where: { org in
            let caps = Set((org.capabilities ?? []).map { $0.lowercased() })
            return caps.contains("chat") || caps.contains("claude_pro") || caps.contains("claude_max")
        }) {
            return OrganizationInfo(
                uuid: chatOrg.uuid,
                name: chatOrg.name,
                capabilities: chatOrg.capabilities ?? []
            )
        }

        let first = orgs[0]
        return OrganizationInfo(
            uuid: first.uuid,
            name: first.name,
            capabilities: first.capabilities ?? []
        )
    }

    public static func parse(
        jsonData: Data,
        organization: OrganizationInfo? = nil,
        accountEmail: String? = nil,
        now: Date = Date()
    ) throws -> ProviderUsageSnapshot {
        let decoded: RawUsageResponse
        do {
            decoded = try JSONDecoder().decode(RawUsageResponse.self, from: jsonData)
        } catch {
            throw UsageParseError.invalidJSON(error.localizedDescription)
        }

        let fiveHour: QuotaWindow? = decoded.fiveHour.flatMap { window in
            guard let util = window.utilization else { return nil }
            return QuotaWindow(
                kind: .fiveHour,
                usedPercent: util,
                resetAt: ResetTimeFormatter.parseFlexibleDate(from: window.resetsAt),
                windowSeconds: 18_000
            )
        }

        let weekly: QuotaWindow? = decoded.sevenDay.flatMap { window in
            guard let util = window.utilization else { return nil }
            return QuotaWindow(
                kind: .weekly,
                usedPercent: util,
                resetAt: ResetTimeFormatter.parseFlexibleDate(from: window.resetsAt),
                windowSeconds: 604_800
            )
        }

        guard fiveHour != nil || weekly != nil else {
            throw UsageParseError.noUsageData("Claude 5시간/주간 사용량 응답이 비어 있습니다.")
        }

        var extraParts: [String] = []
        if let sonnet = decoded.sevenDaySonnet?.utilization, sonnet > 0 {
            extraParts.append("Sonnet 주간 잔여 \(Int(max(0, 100 - sonnet).rounded()))%")
        }
        if let opus = decoded.sevenDayOpus?.utilization, opus > 0 {
            extraParts.append("Opus 주간 잔여 \(Int(max(0, 100 - opus).rounded()))%")
        }

        let planName = inferPlanName(from: organization)
        let isLimitReached = (fiveHour?.remainingPercent ?? 100) <= 0 || (weekly?.remainingPercent ?? 100) <= 0

        return ProviderUsageSnapshot(
            provider: .claude,
            planName: planName,
            accountEmail: accountEmail,
            fiveHour: fiveHour,
            weekly: weekly,
            isLimitReached: isLimitReached,
            extraNote: extraParts.isEmpty ? nil : extraParts.joined(separator: " · "),
            fetchedAt: now,
            sourceDescription: "claude.ai"
        )
    }

    private static func inferPlanName(from org: OrganizationInfo?) -> String? {
        guard let org else { return nil }
        let caps = org.capabilities.map { $0.lowercased() }
        if caps.contains(where: { $0.contains("max") }) {
            return "Max"
        }
        if caps.contains(where: { $0.contains("pro") }) {
            return "Pro"
        }
        if caps.contains(where: { $0.contains("team") }) {
            return "Team"
        }
        if caps.contains(where: { $0.contains("enterprise") }) {
            return "Enterprise"
        }
        return nil
    }
}
