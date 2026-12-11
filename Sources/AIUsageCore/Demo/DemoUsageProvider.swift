import Foundation

/// Generates realistic demo usage data so users can preview the UI before signing in.
public enum DemoUsageProvider {
    public static func snapshots(now: Date = Date()) -> [AIProvider: ProviderUsageSnapshot] {
        [
            .chatgpt: ProviderUsageSnapshot(
                provider: .chatgpt,
                planName: "Plus",
                accountEmail: "demo@example.com",
                fiveHour: QuotaWindow(
                    kind: .fiveHour,
                    usedPercent: 28,
                    resetAt: now.addingTimeInterval(2 * 3600 + 42 * 60),
                    windowSeconds: 18_000
                ),
                weekly: QuotaWindow(
                    kind: .weekly,
                    usedPercent: 44,
                    resetAt: now.addingTimeInterval(3 * 24 * 3600 + 6 * 3600),
                    windowSeconds: 604_800
                ),
                fetchedAt: now,
                sourceDescription: "미리보기 데이터"
            ),
            .claude: ProviderUsageSnapshot(
                provider: .claude,
                planName: "Max",
                accountEmail: "demo@example.com",
                fiveHour: QuotaWindow(
                    kind: .fiveHour,
                    usedPercent: 76,
                    resetAt: now.addingTimeInterval(1 * 3600 + 18 * 60),
                    windowSeconds: 18_000
                ),
                weekly: QuotaWindow(
                    kind: .weekly,
                    usedPercent: 52,
                    resetAt: now.addingTimeInterval(2 * 24 * 3600 + 11 * 3600),
                    windowSeconds: 604_800
                ),
                extraNote: "Sonnet 주간 잔여 68%",
                fetchedAt: now,
                sourceDescription: "미리보기 데이터"
            ),
            .gemini: ProviderUsageSnapshot(
                provider: .gemini,
                planName: "AI Pro",
                accountEmail: "demo@gmail.com",
                fiveHour: QuotaWindow(
                    kind: .fiveHour,
                    usedPercent: 15,
                    resetAt: now.addingTimeInterval(4 * 3600 + 5 * 60),
                    windowSeconds: 18_000
                ),
                weekly: QuotaWindow(
                    kind: .weekly,
                    usedPercent: 31,
                    resetAt: now.addingTimeInterval(5 * 24 * 3600 + 3 * 3600),
                    windowSeconds: 604_800
                ),
                fetchedAt: now,
                sourceDescription: "미리보기 데이터"
            )
        ]
    }
}
