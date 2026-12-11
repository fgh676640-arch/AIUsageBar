import SwiftUI
import AIUsageCore

/// Standalone macOS Dashboard window opened on demand from the menu bar popover.
struct DashboardWindowView: View {
    @ObservedObject var store: UsageStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            if store.demoModeEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .foregroundStyle(.orange)
                    Text("미리보기(데모) 모드가 활성화되어 있습니다. 실제 사용량을 보려면 각 서비스에 로그인하세요.")
                        .font(.caption)
                    Spacer()
                    Button("데모 모드 해제") {
                        store.demoModeEnabled = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summaryBanner

                    LazyVGrid(
                        columns: [
                            GridItem(.adaptive(minimum: 270), spacing: 14)
                        ],
                        spacing: 14
                    ) {
                        ForEach(AIProvider.allCases) { provider in
                            ProviderDashboardCardView(
                                provider: provider,
                                status: store.statuses[provider] ?? .signedOut,
                                displayMode: store.displayMode,
                                now: store.now,
                                onLogin: {
                                    store.pendingLoginProvider = provider
                                    WindowPolicyCoordinator.shared.activateApp()
                                    openWindow(id: WindowID.login)
                                },
                                onRefresh: {
                                    Task { await store.refresh(provider: provider) }
                                },
                                onOpenWeb: {
                                    openURL(provider.usagePageURL)
                                },
                                onSignOut: {
                                    Task { await store.signOut(provider: provider) }
                                }
                            )
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(minWidth: 860, minHeight: 520)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("표시 기준", selection: $store.displayMode) {
                    ForEach(UsageDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)

                Button {
                    Task { await store.refreshAll(forceCheckSignedOut: false) }
                } label: {
                    Label("전체 새로고침", systemImage: "arrow.clockwise")
                }
                .disabled(store.isRefreshingAll)

                Button {
                    openWindow(id: WindowID.settings)
                } label: {
                    Label("설정", systemImage: "gearshape")
                }
            }
        }
        .onAppear {
            WindowPolicyCoordinator.shared.windowOpened(WindowID.dashboard)
            store.updateClockNow()
            Task { await store.refreshIfStale(minAgeSeconds: 45) }
        }
        .onDisappear {
            WindowPolicyCoordinator.shared.windowClosed(WindowID.dashboard)
        }
    }

    private var summaryBanner: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ChatGPT · Claude · Gemini 사용량 대시보드")
                    .font(.title2.weight(.bold))
                Text("5시간 사용량과 일주일 사용량, 그리고 각 구간의 초기화 시간을 한눈에 확인합니다.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text("연결된 서비스 \(store.connectedProviderCount) / \(AIProvider.allCases.count)")
                    .font(.subheadline.weight(.semibold))
                Text("마지막 업데이트: \(ResetTimeFormatter.lastUpdatedText(from: store.lastGlobalRefresh, now: store.now))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct ProviderDashboardCardView: View {
    let provider: AIProvider
    let status: ProviderStatus
    let displayMode: UsageDisplayMode
    let now: Date
    let onLogin: () -> Void
    let onRefresh: () -> Void
    let onOpenWeb: () -> Void
    let onSignOut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                ProviderBadgeView(provider: provider, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(provider.displayName)
                            .font(.headline)
                        if let plan = status.snapshot?.planName {
                            Text(plan)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(provider.accentColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(provider.accentColor)
                        }
                    }
                    Text(status.snapshot?.accountEmail ?? (status.isSignedOut ? "로그인되지 않음" : "연결됨"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Menu {
                    Button("새로고침", action: onRefresh)
                    Button("다시 로그인", action: onLogin)
                    Button("웹 사용량 페이지 열기", action: onOpenWeb)
                    if status.snapshot != nil {
                        Divider()
                        Button("로그아웃", role: .destructive, action: onSignOut)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
            }

            Divider()

            if let snapshot = status.snapshot {
                HStack(spacing: 10) {
                    QuotaRingGaugeView(
                        window: snapshot.fiveHour,
                        kind: .fiveHour,
                        provider: provider,
                        displayMode: displayMode,
                        now: now
                    )
                    QuotaRingGaugeView(
                        window: snapshot.weekly,
                        kind: .weekly,
                        provider: provider,
                        displayMode: displayMode,
                        now: now
                    )
                }

                VStack(alignment: .leading, spacing: 10) {
                    if let fiveHour = snapshot.fiveHour {
                        QuotaWindowRowView(
                            window: fiveHour,
                            provider: provider,
                            displayMode: displayMode,
                            now: now,
                            compact: false
                        )
                    }
                    if let weekly = snapshot.weekly {
                        QuotaWindowRowView(
                            window: weekly,
                            provider: provider,
                            displayMode: displayMode,
                            now: now,
                            compact: false
                        )
                    }
                }

                if let note = snapshot.extraNote, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if case .error(let message, _, _) = status {
                    errorBanner(message: message)
                }
            } else if status.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("\(provider.displayName) 사용량을 불러오는 중...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 190)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 32))
                        .foregroundStyle(provider.accentColor.opacity(0.8))
                    Text("\(provider.displayName) 계정 연결 필요")
                        .font(.subheadline.weight(.semibold))
                    Text("앱 내 브라우저로 로그인하면 5시간 및 주간 남은 사용량과 초기화 시각을 자동으로 가져옵니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if case .error(let message, _, _) = status {
                        errorBanner(message: message)
                    }
                    Button {
                        onLogin()
                    } label: {
                        Label("\(provider.displayName) 로그인", systemImage: "arrow.right.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(provider.accentColor)
                }
                .frame(maxWidth: .infinity, minHeight: 190)
            }

            Spacer(minLength: 0)

            HStack {
                if let fetched = status.snapshot?.fetchedAt {
                    Text("조회: \(ResetTimeFormatter.lastUpdatedText(from: fetched, now: now))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("웹에서 보기", action: onOpenWeb)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.05), radius: 6, y: 2)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(8)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
