import Foundation
import SwiftUI
import AppKit
import ServiceManagement
import UserNotifications
import AIUsageCore

/// Central observable state store managing usage snapshots, refresh scheduling, settings, and notifications.
@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var statuses: [AIProvider: ProviderStatus] = [
        .chatgpt: .signedOut,
        .claude: .signedOut,
        .gemini: .signedOut
    ]
    @Published private(set) var now: Date = Date()
    @Published private(set) var lastGlobalRefresh: Date?
    @Published var isRefreshingAll: Bool = false

    // User preferences
    @Published var displayMode: UsageDisplayMode {
        didSet { UserDefaults.standard.set(displayMode.rawValue, forKey: Keys.displayMode) }
    }
    @Published var menuBarStyle: MenuBarStyle {
        didSet { UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Keys.menuBarStyle) }
    }
    @Published var refreshIntervalMinutes: Int {
        didSet {
            UserDefaults.standard.set(refreshIntervalMinutes, forKey: Keys.refreshInterval)
            restartAutoRefreshLoop()
        }
    }
    @Published var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: Keys.notificationsEnabled)
            if notificationsEnabled {
                requestNotificationPermission()
            }
        }
    }
    @Published var demoModeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(demoModeEnabled, forKey: Keys.demoModeEnabled)
            if demoModeEnabled {
                applyDemoSnapshots()
            } else {
                restoreCachedSnapshots()
                Task { await refreshAll(forceCheckSignedOut: true) }
            }
        }
    }
    @Published var launchAtLogin: Bool = false

    /// Provider currently opened in the login window/sheet.
    @Published var pendingLoginProvider: AIProvider?

    private let fetcher = WebUsageFetcher()
    private var autoRefreshTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var alertedLowQuotaKeys: Set<String> = []

    private enum Keys {
        static let displayMode = "aiusage.displayMode"
        static let menuBarStyle = "aiusage.menuBarStyle"
        static let refreshInterval = "aiusage.refreshIntervalMinutes"
        static let notificationsEnabled = "aiusage.notificationsEnabled"
        static let demoModeEnabled = "aiusage.demoModeEnabled"
        static let cachedSnapshots = "aiusage.cachedSnapshots.v1"
    }

    init() {
        let defaults = UserDefaults.standard
        self.displayMode = UsageDisplayMode(rawValue: defaults.string(forKey: Keys.displayMode) ?? "") ?? .remaining
        self.menuBarStyle = MenuBarStyle(rawValue: defaults.string(forKey: Keys.menuBarStyle) ?? "") ?? .allProviders
        let savedInterval = defaults.integer(forKey: Keys.refreshInterval)
        self.refreshIntervalMinutes = savedInterval > 0 ? savedInterval : 5
        self.notificationsEnabled = defaults.bool(forKey: Keys.notificationsEnabled)
        self.demoModeEnabled = defaults.bool(forKey: Keys.demoModeEnabled)
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        if demoModeEnabled {
            applyDemoSnapshots()
        } else {
            restoreCachedSnapshots()
        }

        startCountdownTimer()
        restartAutoRefreshLoop()
        observeSystemWake()

        Task {
            if !demoModeEnabled {
                await refreshAll(forceCheckSignedOut: true)
            }
        }
    }

    deinit {
        autoRefreshTask?.cancel()
        countdownTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    // MARK: - Public Actions

    func updateClockNow() {
        now = Date()
    }

    func refreshIfStale(minAgeSeconds: TimeInterval = 45) async {
        if demoModeEnabled || isRefreshingAll { return }
        if let last = lastGlobalRefresh, Date().timeIntervalSince(last) < minAgeSeconds {
            return
        }
        await refreshAll(forceCheckSignedOut: false)
    }

    func refreshAll(forceCheckSignedOut: Bool = false) async {
        if demoModeEnabled {
            applyDemoSnapshots()
            return
        }

        guard !isRefreshingAll else { return }
        isRefreshingAll = true
        defer {
            isRefreshingAll = false
            lastGlobalRefresh = Date()
        }

        for provider in AIProvider.allCases {
            let hasCookies = await WebSessionStore.shared.hasSessionCookies(for: provider)
            if !hasCookies && !forceCheckSignedOut && statuses[provider]?.snapshot == nil {
                statuses[provider] = .signedOut
                continue
            }
            if hasCookies || statuses[provider]?.snapshot != nil {
                await refresh(provider: provider)
            } else {
                statuses[provider] = .signedOut
            }
        }
    }

    func refresh(provider: AIProvider) async {
        if demoModeEnabled {
            applyDemoSnapshots()
            return
        }

        let previous = statuses[provider]?.snapshot
        statuses[provider] = .loading(previous: previous)

        do {
            let snapshot = try await fetcher.fetchUsage(for: provider)
            statuses[provider] = .loaded(snapshot)
            lastGlobalRefresh = Date()
            saveCachedSnapshots()
            evaluateNotifications(previous: previous, current: snapshot)
        } catch UsageParseError.unauthorized {
            statuses[provider] = .signedOut
            saveCachedSnapshots()
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            statuses[provider] = .error(message: msg, needsLogin: false, previous: previous)
        }
    }

    func finishLogin(for provider: AIProvider) {
        pendingLoginProvider = nil
        if demoModeEnabled {
            demoModeEnabled = false
        }
        fetcher.resetWebView(for: provider)
        Task {
            await refresh(provider: provider)
        }
    }

    func signOut(provider: AIProvider) async {
        fetcher.resetWebView(for: provider)
        await WebSessionStore.shared.clearSession(for: provider)
        statuses[provider] = .signedOut
        saveCachedSnapshots()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    // MARK: - Computed Helpers

    func snapshot(for provider: AIProvider) -> ProviderUsageSnapshot? {
        statuses[provider]?.snapshot
    }

    var connectedProviderCount: Int {
        AIProvider.allCases.filter { statuses[$0]?.snapshot != nil }.count
    }

    var lowestRemainingAcrossProviders: (provider: AIProvider, percent: Double)? {
        var best: (AIProvider, Double)?
        for provider in AIProvider.allCases {
            guard let snap = statuses[provider]?.snapshot,
                  let rem = snap.lowestRemainingPercent else { continue }
            if best == nil || rem < best!.1 {
                best = (provider, rem)
            }
        }
        return best
    }

    // MARK: - Demo & Persistence

    private func applyDemoSnapshots() {
        let current = Date()
        let demo = DemoUsageProvider.snapshots(now: current)
        for provider in AIProvider.allCases {
            if let snap = demo[provider] {
                statuses[provider] = .loaded(snap)
            }
        }
        now = current
        lastGlobalRefresh = current
    }

    private func saveCachedSnapshots() {
        var map: [String: ProviderUsageSnapshot] = [:]
        for provider in AIProvider.allCases {
            if let snap = statuses[provider]?.snapshot {
                map[provider.rawValue] = snap
            }
        }
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: Keys.cachedSnapshots)
        }
    }

    private func restoreCachedSnapshots() {
        guard let data = UserDefaults.standard.data(forKey: Keys.cachedSnapshots),
              let map = try? JSONDecoder().decode([String: ProviderUsageSnapshot].self, from: data) else {
            return
        }
        for provider in AIProvider.allCases {
            if let snap = map[provider.rawValue] {
                statuses[provider] = .loaded(snap)
            } else {
                statuses[provider] = .signedOut
            }
        }
    }

    // MARK: - Timers & System Wake

    private func startCountdownTimer() {
        countdownTask?.cancel()
        countdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { break }
                self?.now = Date()
            }
        }
    }

    private func restartAutoRefreshLoop() {
        autoRefreshTask?.cancel()
        let intervalSeconds = max(60, refreshIntervalMinutes * 60)
        autoRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(intervalSeconds) * 1_000_000_000)
                guard !Task.isCancelled else { break }
                await self?.refreshAll(forceCheckSignedOut: false)
            }
        }
    }

    private func observeSystemWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await self?.refreshAll(forceCheckSignedOut: false)
            }
        }
    }

    // MARK: - Local Notifications

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func evaluateNotifications(previous: ProviderUsageSnapshot?, current: ProviderUsageSnapshot) {
        guard notificationsEnabled, Bundle.main.bundleIdentifier != nil else { return }

        let windows: [(QuotaWindow?, QuotaWindow?)] = [
            (previous?.fiveHour, current.fiveHour),
            (previous?.weekly, current.weekly)
        ]

        for (oldWindow, newWindow) in windows {
            guard let newWindow else { continue }
            let alertKey = "\(current.provider.rawValue)-\(newWindow.kind.rawValue)-\(Int(newWindow.resetAt?.timeIntervalSince1970 ?? 0))"

            // Notify when remaining quota drops below 15%.
            if newWindow.remainingPercent <= 15 && !alertedLowQuotaKeys.contains(alertKey) {
                alertedLowQuotaKeys.insert(alertKey)
                let resetSummary = ResetTimeFormatter.combinedResetLabel(for: newWindow.resetAt)
                sendNotification(
                    title: "\(current.provider.displayName) \(newWindow.kind.shortTitle) 잔여량 부족",
                    body: "남은 사용량 \(ResetTimeFormatter.percentText(newWindow.remainingPercent)) · 초기화: \(resetSummary)"
                )
            }

            // Notify when an exhausted/low window resets back to healthy.
            if let oldWindow, oldWindow.remainingPercent <= 20, newWindow.remainingPercent >= 90 {
                sendNotification(
                    title: "\(current.provider.displayName) \(newWindow.kind.shortTitle) 사용량 초기화됨",
                    body: "남은 사용량이 \(ResetTimeFormatter.percentText(newWindow.remainingPercent))로 회복되었습니다."
                )
            }
        }
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
