import SwiftUI
import AIUsageCore

/// Native macOS Settings window for managing accounts, display preferences, and auto-refresh.
struct SettingsView: View {
    @ObservedObject var store: UsageStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TabView {
            accountsTab
                .tabItem {
                    Label("계정 연결", systemImage: "person.2.fill")
                }

            displayTab
                .tabItem {
                    Label("표시 및 알림", systemImage: "slider.horizontal.3")
                }
        }
        .frame(width: 480, height: 360)
        .onAppear {
            WindowPolicyCoordinator.shared.windowOpened(WindowID.settings)
        }
        .onDisappear {
            WindowPolicyCoordinator.shared.windowClosed(WindowID.settings)
        }
    }

    private var accountsTab: some View {
        Form {
            Section("AI 서비스 로그인") {
                ForEach(AIProvider.allCases) { provider in
                    let status = store.statuses[provider] ?? .signedOut
                    HStack(spacing: 12) {
                        ProviderBadgeView(provider: provider, size: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(provider.displayName)
                                .font(.headline)
                            Text(accountSubtitle(for: status))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if status.snapshot != nil {
                            Button("재로그인") {
                                openLogin(for: provider)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("로그아웃", role: .destructive) {
                                Task { await store.signOut(provider: provider) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button("로그인") {
                                openLogin(for: provider)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(provider.accentColor)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                Text("각 서비스의 로그인 쿠키는 macOS 로컬 WebKit 영구 저장소에 격리 보관되며, 앱 외부 서버로 전송되지 않습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var displayTab: some View {
        Form {
            Section("사용량 표시") {
                Picker("퍼센트 기준", selection: $store.displayMode) {
                    ForEach(UsageDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Picker("상단 메뉴바 스타일", selection: $store.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }

                Picker("자동 새로고침 주기", selection: $store.refreshIntervalMinutes) {
                    Text("1분마다").tag(1)
                    Text("3분마다").tag(3)
                    Text("5분마다 (권장)").tag(5)
                    Text("10분마다").tag(10)
                    Text("15분마다").tag(15)
                }
            }

            Section("시스템 및 알림") {
                Toggle("잔여량 부족(15% 이하) 및 초기화 시 알림 받기", isOn: $store.notificationsEnabled)

                Toggle(
                    "Mac 로그인 시 자동 실행",
                    isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.setLaunchAtLogin($0) }
                    )
                )

                Toggle("미리보기(데모) 모드", isOn: $store.demoModeEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private func accountSubtitle(for status: ProviderStatus) -> String {
        switch status {
        case .signedOut:
            return "로그인되지 않음"
        case .loading:
            return "사용량 확인 중..."
        case .loaded(let snap):
            if let email = snap.accountEmail, let plan = snap.planName {
                return "\(plan) · \(email)"
            }
            return snap.accountEmail ?? snap.planName ?? "연결됨"
        case .error(let msg, _, _):
            return "오류: \(msg)"
        }
    }

    private func openLogin(for provider: AIProvider) {
        store.pendingLoginProvider = provider
        WindowPolicyCoordinator.shared.activateApp()
        openWindow(id: WindowID.login)
    }
}
