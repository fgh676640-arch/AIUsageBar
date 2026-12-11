import SwiftUI
import AppKit
import AIUsageCore

enum WindowID {
    static let dashboard = "dashboard"
    static let login = "login"
    static let settings = "settings"
}

/// Coordinates NSApp activation policy so AIUsageBar stays quietly in the menu bar
/// when no standalone windows are open, and appears normally in Cmd+Tab when Dashboard or Login is open.
@MainActor
final class WindowPolicyCoordinator {
    static let shared = WindowPolicyCoordinator()
    private var openWindowIDs: Set<String> = []

    private init() {}

    func activateApp() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowOpened(_ id: String) {
        openWindowIDs.insert(id)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowClosed(_ id: String) {
        openWindowIDs.remove(id)
        if openWindowIDs.isEmpty {
            // Defer slightly so SwiftUI finishes closing the window before switching to accessory policy.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.openWindowIDs.isEmpty else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct AIUsageBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            MenuBarLabelView(store: store)
        }
        .menuBarExtraStyle(.window)

        Window("AI 사용량 대시보드", id: WindowID.dashboard) {
            DashboardWindowView(store: store)
        }
        .defaultSize(width: 960, height: 600)

        Window("계정 로그인", id: WindowID.login) {
            LoginWindowContainerView(store: store)
        }
        .defaultSize(width: 820, height: 660)

        Window("설정", id: WindowID.settings) {
            SettingsView(store: store)
        }
        .windowResizability(.contentSize)
    }
}

/// Container window hosting the in-app WKWebView login flow for the selected provider.
private struct LoginWindowContainerView: View {
    @ObservedObject var store: UsageStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let provider = store.pendingLoginProvider {
                ProviderLoginSheetView(
                    provider: provider,
                    onComplete: {
                        store.finishLogin(for: provider)
                        dismiss()
                    },
                    onCancel: {
                        store.pendingLoginProvider = nil
                        dismiss()
                    }
                )
                .id(provider.rawValue)
            } else {
                VStack(spacing: 14) {
                    Text("로그인할 AI 서비스를 선택하세요")
                        .font(.headline)
                    HStack(spacing: 12) {
                        ForEach(AIProvider.allCases) { provider in
                            Button {
                                store.pendingLoginProvider = provider
                            } label: {
                                VStack(spacing: 6) {
                                    ProviderBadgeView(provider: provider, size: 36)
                                    Text(provider.displayName)
                                        .font(.subheadline.weight(.medium))
                                }
                                .padding(12)
                                .frame(width: 110)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .frame(minWidth: 420, minHeight: 240)
            }
        }
        .onAppear {
            WindowPolicyCoordinator.shared.windowOpened(WindowID.login)
        }
        .onDisappear {
            WindowPolicyCoordinator.shared.windowClosed(WindowID.login)
        }
    }
}
