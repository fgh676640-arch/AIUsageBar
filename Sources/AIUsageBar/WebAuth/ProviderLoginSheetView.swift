import SwiftUI
import WebKit
import AIUsageCore

/// Interactive macOS in-app browser sheet/window for signing into ChatGPT, Claude, or Gemini.
struct ProviderLoginSheetView: View {
    let provider: AIProvider
    let onComplete: () -> Void
    let onCancel: () -> Void

    @State private var currentURLString: String = ""
    @State private var isLoadingPage: Bool = true
    @State private var detectedLoggedIn: Bool = false
    @State private var reloadToken: UUID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 10) {
                ProviderBadgeView(provider: provider, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(provider.displayName) 로그인")
                        .font(.headline)
                    Text(currentHostDisplay)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if isLoadingPage {
                    ProgressView()
                        .controlSize(.small)
                }

                Button {
                    reloadToken = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .help("페이지 새로고침")

                Button("취소") {
                    onCancel()
                }
                .buttonStyle(.bordered)

                Button {
                    onComplete()
                } label: {
                    Label("로그인 완료", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(provider.accentColor)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            if detectedLoggedIn {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Text("로그인이 감지되었습니다. 오른쪽 상단의 '로그인 완료'를 누르면 사용량을 바로 불러옵니다.")
                        .font(.caption)
                    Spacer()
                    Button("지금 불러오기") {
                        onComplete()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.12))
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.secondary)
                    Text("세션 쿠키는 이 Mac 내부의 앱 전용 WebKit 저장소에만 보관되며 외부 서버로 전송되지 않습니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08))
            }

            Divider()

            LoginWebViewRepresentable(
                provider: provider,
                reloadToken: reloadToken,
                currentURLString: $currentURLString,
                isLoadingPage: $isLoadingPage,
                detectedLoggedIn: $detectedLoggedIn
            )
        }
        .frame(minWidth: 760, minHeight: 620)
        .onAppear {
            currentURLString = provider.loginURL.absoluteString
        }
    }

    private var currentHostDisplay: String {
        if let url = URL(string: currentURLString), let host = url.host {
            return host + url.path
        }
        return provider.loginURL.absoluteString
    }
}

/// NSViewRepresentable wrapping a persistent WKWebView with OAuth popup handling.
private struct LoginWebViewRepresentable: NSViewRepresentable {
    let provider: AIProvider
    let reloadToken: UUID
    @Binding var currentURLString: String
    @Binding var isLoadingPage: Bool
    @Binding var detectedLoggedIn: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WebSessionStore.shared.makeConfiguration(for: provider)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = WebSessionStore.safariUserAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: provider.loginURL))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            webView.reload()
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: LoginWebViewRepresentable
        var lastReloadToken: UUID = UUID()

        init(parent: LoginWebViewRepresentable) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoadingPage = true
            if let url = webView.url?.absoluteString {
                parent.currentURLString = url
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoadingPage = false
            if let url = webView.url {
                parent.currentURLString = url.absoluteString
                checkLoginState(url: url, webView: webView)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.isLoadingPage = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.isLoadingPage = false
        }

        /// Redirects OAuth popups (e.g. "Continue with Google") into the same WebView so sign-in completes cleanly.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        private func checkLoginState(url: URL, webView: WKWebView) {
            let host = url.host?.lowercased() ?? ""
            let path = url.path.lowercased()

            switch parent.provider {
            case .chatgpt:
                if host.contains("chatgpt.com") && !path.contains("auth") && !path.contains("login") {
                    Task {
                        let hasCookies = await WebSessionStore.shared.hasSessionCookies(for: .chatgpt)
                        if hasCookies {
                            parent.detectedLoggedIn = true
                        }
                    }
                }
            case .claude:
                if host.contains("claude.ai") && !path.contains("login") && !path.contains("oauth") {
                    Task {
                        let hasCookies = await WebSessionStore.shared.hasSessionCookies(for: .claude)
                        if hasCookies {
                            parent.detectedLoggedIn = true
                        }
                    }
                }
            case .gemini:
                if host.contains("gemini.google.com") && !host.contains("accounts.google.com") {
                    Task {
                        let hasCookies = await WebSessionStore.shared.hasSessionCookies(for: .gemini)
                        if hasCookies {
                            parent.detectedLoggedIn = true
                        }
                    }
                }
            }
        }
    }
}
