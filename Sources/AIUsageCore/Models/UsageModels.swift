import Foundation

/// Supported AI service providers tracked by AIUsageBar.
public enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case chatgpt
    case claude
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        }
    }

    public var shortCode: String {
        switch self {
        case .chatgpt: return "G"
        case .claude: return "C"
        case .gemini: return "Gm"
        }
    }

    public var loginURL: URL {
        switch self {
        case .chatgpt: return URL(string: "https://chatgpt.com")!
        case .claude: return URL(string: "https://claude.ai/login")!
        case .gemini: return URL(string: "https://gemini.google.com/usage")!
        }
    }

    public var usagePageURL: URL {
        switch self {
        case .chatgpt: return URL(string: "https://chatgpt.com/#settings/Usage")!
        case .claude: return URL(string: "https://claude.ai/settings/usage")!
        case .gemini: return URL(string: "https://gemini.google.com/usage")!
        }
    }

    public var originURL: URL {
        switch self {
        case .chatgpt: return URL(string: "https://chatgpt.com")!
        case .claude: return URL(string: "https://claude.ai")!
        case .gemini: return URL(string: "https://gemini.google.com")!
        }
    }

    /// Stable UUID used to isolate each provider's persistent WKWebsiteDataStore on macOS 14+.
    public var dataStoreIdentifier: UUID {
        switch self {
        case .chatgpt: return UUID(uuidString: "A1B2C3D4-1111-4000-8000-000000000001")!
        case .claude: return UUID(uuidString: "A1B2C3D4-2222-4000-8000-000000000002")!
        case .gemini: return UUID(uuidString: "A1B2C3D4-3333-4000-8000-000000000003")!
        }
    }
}

/// Quota time window type.
public enum QuotaWindowKind: String, Codable, Sendable, Equatable {
    case fiveHour
    case weekly

    public var title: String {
        switch self {
        case .fiveHour: return "5시간 사용량"
        case .weekly: return "일주일 사용량"
        }
    }

    public var shortTitle: String {
        switch self {
        case .fiveHour: return "5시간"
        case .weekly: return "주간"
        }
    }

    public var defaultDurationSeconds: TimeInterval {
        switch self {
        case .fiveHour: return 5 * 3600
        case .weekly: return 7 * 24 * 3600
        }
    }
}

/// Represents a single rate-limit window (e.g., 5-hour rolling or 7-day weekly).
public struct QuotaWindow: Codable, Equatable, Sendable {
    public let kind: QuotaWindowKind
    /// Percentage used in the range 0...100.
    public let usedPercent: Double
    /// Exact timestamp when this window resets, if reported by the provider.
    public let resetAt: Date?
    /// Server-declared duration of the window in seconds, if known.
    public let windowSeconds: Int?

    public init(
        kind: QuotaWindowKind,
        usedPercent: Double,
        resetAt: Date?,
        windowSeconds: Int? = nil
    ) {
        self.kind = kind
        self.usedPercent = min(100, max(0, usedPercent))
        self.resetAt = resetAt
        self.windowSeconds = windowSeconds
    }

    /// Remaining quota percentage in the range 0...100.
    public var remainingPercent: Double {
        min(100, max(0, 100.0 - usedPercent))
    }

    /// Returns either remaining or used percentage based on user display preference.
    public func displayPercent(showRemaining: Bool) -> Double {
        showRemaining ? remainingPercent : usedPercent
    }

    /// Normalized 0...1 progress value for gauges and bars.
    public func progressFraction(showRemaining: Bool) -> Double {
        displayPercent(showRemaining: showRemaining) / 100.0
    }

    /// Remaining time until reset relative to a reference date.
    public func timeRemaining(from now: Date = Date()) -> TimeInterval? {
        guard let resetAt else { return nil }
        return max(0, resetAt.timeIntervalSince(now))
    }

    /// Health level derived from remaining quota.
    public var healthLevel: QuotaHealthLevel {
        if remainingPercent <= 10 {
            return .critical
        } else if remainingPercent <= 30 {
            return .warning
        } else {
            return .healthy
        }
    }
}

public enum QuotaHealthLevel: String, Codable, Sendable, Equatable {
    case healthy
    case warning
    case critical
}

/// Complete usage snapshot for a single provider at a point in time.
public struct ProviderUsageSnapshot: Codable, Equatable, Sendable {
    public let provider: AIProvider
    public let planName: String?
    public let accountEmail: String?
    public let fiveHour: QuotaWindow?
    public let weekly: QuotaWindow?
    public let isLimitReached: Bool
    public let extraNote: String?
    public let fetchedAt: Date
    public let sourceDescription: String

    public init(
        provider: AIProvider,
        planName: String? = nil,
        accountEmail: String? = nil,
        fiveHour: QuotaWindow?,
        weekly: QuotaWindow?,
        isLimitReached: Bool = false,
        extraNote: String? = nil,
        fetchedAt: Date = Date(),
        sourceDescription: String = "웹 세션"
    ) {
        self.provider = provider
        self.planName = planName
        self.accountEmail = accountEmail
        self.fiveHour = fiveHour
        self.weekly = weekly
        self.isLimitReached = isLimitReached
        self.extraNote = extraNote
        self.fetchedAt = fetchedAt
        self.sourceDescription = sourceDescription
    }

    /// Most constrained (lowest remaining) quota window for compact menu bar summaries.
    public var primaryBottleneckWindow: QuotaWindow? {
        switch (fiveHour, weekly) {
        case let (f?, w?):
            return f.remainingPercent <= w.remainingPercent ? f : w
        case let (f?, nil):
            return f
        case let (nil, w?):
            return w
        case (nil, nil):
            return nil
        }
    }

    /// Lowest remaining percentage across available windows.
    public var lowestRemainingPercent: Double? {
        primaryBottleneckWindow?.remainingPercent
    }
}

/// Runtime fetch status for each provider.
public enum ProviderStatus: Equatable, Sendable {
    case signedOut
    case loading(previous: ProviderUsageSnapshot?)
    case loaded(ProviderUsageSnapshot)
    case error(message: String, needsLogin: Bool, previous: ProviderUsageSnapshot?)

    public var snapshot: ProviderUsageSnapshot? {
        switch self {
        case .signedOut:
            return nil
        case .loading(let previous):
            return previous
        case .loaded(let snapshot):
            return snapshot
        case .error(_, _, let previous):
            return previous
        }
    }

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    public var isSignedOut: Bool {
        switch self {
        case .signedOut:
            return true
        case .error(_, let needsLogin, _):
            return needsLogin
        default:
            return false
        }
    }
}

/// Display mode for percentages.
public enum UsageDisplayMode: String, CaseIterable, Codable, Sendable {
    case remaining
    case used

    public var title: String {
        switch self {
        case .remaining: return "남은 사용량"
        case .used: return "사용한 양"
        }
    }

    public var suffix: String {
        switch self {
        case .remaining: return "남음"
        case .used: return "사용"
        }
    }

    public var showRemaining: Bool {
        self == .remaining
    }
}

/// Menu bar display style.
public enum MenuBarStyle: String, CaseIterable, Codable, Sendable {
    case allProviders
    case lowestOnly
    case iconOnly

    public var title: String {
        switch self {
        case .allProviders: return "3개 서비스 모두 표시"
        case .lowestOnly: return "가장 적은 잔여량만 표시"
        case .iconOnly: return "아이콘만 표시"
        }
    }
}

/// Errors raised while parsing provider responses.
public enum UsageParseError: LocalizedError, Equatable, Sendable {
    case invalidUTF8
    case invalidJSON(String)
    case unauthorized
    case noUsageData(String)

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            return "응답 데이터를 읽을 수 없습니다."
        case .invalidJSON(let detail):
            return "사용량 JSON 파싱 실패: \(detail)"
        case .unauthorized:
            return "로그인이 필요하거나 세션이 만료되었습니다."
        case .noUsageData(let detail):
            return "사용량 정보를 찾을 수 없습니다: \(detail)"
        }
    }
}
