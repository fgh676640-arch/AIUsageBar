import SwiftUI
import AppKit
import AIUsageCore

/// Main popover view presented when clicking the macOS menu bar item.
struct MenuBarPopoverView: View {
    @ObservedObject var store: UsageStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            headerSection

            if store.demoModeEnabled {
                demoBanner
            }

            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(AIProvider.allCases) { provider in
                        ProviderPopoverCardView(
                            provider: provider,
                            status: store.statuses[provider] ?? .signedOut,
                            displayMode: store.displayMode,
                            now: store.now,
                            onLogin: { beginLogin(for: provider) },
                            onRefresh: {
                                Task { await store.refresh(provider: provider) }
                            }
                        )
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 500)

            Divider()

            footerSection
        }
        .frame(width: 372)
        .onAppear {
            store.updateClockNow()
            Task { await store.refreshIfStale(minAgeSeconds: 45) }
        }
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI 사용량 모니터")
                    .font(.headline)
                Text("업데이트: \(ResetTimeFormatter.lastUpdatedText(from: store.lastGlobalRefresh, now: store.now))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Task { await store.refreshAll(forceCheckSignedOut: false) }
            } label: {
                if store.isRefreshingAll {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.isRefreshingAll)
            .help("모든 서비스 새로고침")

            Button {
                WindowPolicyCoordinator.shared.activateApp()
                openWindow(id: WindowID.dashboard)
            } label: {
                Image(systemName: "macwindow")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("독립 대시보드 창 열기")

            Button {
                WindowPolicyCoordinator.shared.activateApp()
                openWindow(id: WindowID.settings)
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("설정")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var demoBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles.rectangle.stack")
                .foregroundStyle(.orange)
            Text("미리보기(데모) 모드 표시 중")
                .font(.caption2.weight(.medium))
            Spacer()
            Button("해제") {
                store.demoModeEnabled = false
            }
            .buttonStyle(.link)
            .font(.caption2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.orange.opacity(0.12))
    }

    private var footerSection: some View {
        HStack(spacing: 8) {
            Picker("", selection: $store.displayMode) {
                ForEach(UsageDisplayMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 170)

            Spacer()

            Button {
                store.demoModeEnabled.toggle()
            } label: {
                Text(store.demoModeEnabled ? "데모 끄기" : "데모")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("로그인 전 UI 미리보기 전환")

            Button("종료") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func beginLogin(for provider: AIProvider) {
        store.pendingLoginProvider = provider
        WindowPolicyCoordinator.shared.activateApp()
        openWindow(id: WindowID.login)
    }
}

/// Compact card inside the menu bar popover for a single AI provider.
private struct ProviderPopoverCardView: View {
    let provider: AIProvider
    let status: ProviderStatus
    let displayMode: UsageDisplayMode
    let now: Date
    let onLogin: () -> Void
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Card header
            HStack(spacing: 8) {
                ProviderBadgeView(provider: provider, size: 24)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(provider.displayName)
                            .font(.subheadline.weight(.semibold))
                        if let plan = status.snapshot?.planName {
                            Text(plan)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(provider.accentColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(provider.accentColor)
                        }
                    }
                    if let email = status.snapshot?.accountEmail, !email.isEmpty {
                        Text(email)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if status.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else if status.snapshot != nil {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("\(provider.displayName) 새로고침")
                }
            }

            // Body content based on status
            switch status {
            case .signedOut:
                HStack {
                    Text("계정에 로그인하면 5시간 · 주간 사용량을 표시합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("로그인", action: onLogin)
                        .buttonStyle(.borderedProminent)
                        .tint(provider.accentColor)
                        .controlSize(.small)
                }

            case .loading(let previous):
                if let previous {
                    snapshotContent(previous)
                        .opacity(0.65)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("사용량을 불러오는 중...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }

            case .loaded(let snapshot):
                snapshotContent(snapshot)

            case .error(let message, let needsLogin, let previous):
                if let previous {
                    snapshotContent(previous)
                }
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if needsLogin {
                        Button("로그인", action: onLogin)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    } else {
                        Button("재시도", action: onRefresh)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
                .padding(7)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(11)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func snapshotContent(_ snapshot: ProviderUsageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let fiveHour = snapshot.fiveHour {
                QuotaWindowRowView(
                    window: fiveHour,
                    provider: provider,
                    displayMode: displayMode,
                    now: now,
                    compact: true
                )
            } else {
                missingWindowRow(kind: .fiveHour)
            }

            if let weekly = snapshot.weekly {
                QuotaWindowRowView(
                    window: weekly,
                    provider: provider,
                    displayMode: displayMode,
                    now: now,
                    compact: true
                )
            } else {
                missingWindowRow(kind: .weekly)
            }

            if let note = snapshot.extraNote, !note.isEmpty {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
            }
        }
    }

    private func missingWindowRow(kind: QuotaWindowKind) -> some View {
        HStack {
            Label(kind.title, systemImage: kind == .fiveHour ? "clock" : "calendar")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("플랜 미제공")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
