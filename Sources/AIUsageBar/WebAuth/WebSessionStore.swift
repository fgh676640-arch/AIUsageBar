import Foundation
import WebKit
import AIUsageCore

/// Manages isolated, persistent WKWebsiteDataStores for each AI provider.
@MainActor
final class WebSessionStore {
    static let shared = WebSessionStore()

    /// Standard macOS Safari User-Agent to ensure compatibility with Google / OpenAI / Anthropic web sign-in.
    static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    private var stores: [AIProvider: WKWebsiteDataStore] = [:]

    private init() {}

    func dataStore(for provider: AIProvider) -> WKWebsiteDataStore {
        if let existing = stores[provider] {
            return existing
        }
        let store = WKWebsiteDataStore(forIdentifier: provider.dataStoreIdentifier)
        stores[provider] = store
        return store
    }

    func makeConfiguration(for provider: AIProvider, injectGeminiInterceptor: Bool = false) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore(for: provider)
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        if injectGeminiInterceptor {
            let script = WKUserScript(
                source: Self.geminiInterceptorScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            config.userContentController.addUserScript(script)
        }

        return config
    }

    func hasSessionCookies(for provider: AIProvider) async -> Bool {
        let store = dataStore(for: provider)
        let cookies = await store.httpCookieStore.allCookies()

        switch provider {
        case .chatgpt:
            return cookies.contains { cookie in
                let domain = cookie.domain.lowercased()
                let name = cookie.name.lowercased()
                return (domain.contains("chatgpt.com") || domain.contains("openai.com"))
                    && (name.contains("next-auth.session-token") || name.contains("oai-did") || name.contains("session"))
            }
        case .claude:
            return cookies.contains { cookie in
                let domain = cookie.domain.lowercased()
                let name = cookie.name.lowercased()
                return domain.contains("claude.ai")
                    && (name == "sessionkey" || name == "lastactiveorg" || name.contains("session"))
            }
        case .gemini:
            return cookies.contains { cookie in
                let domain = cookie.domain.lowercased()
                let name = cookie.name.uppercased()
                return domain.contains("google.com")
                    && (name == "__SECURE-1PSID" || name == "__SECURE-3PSID" || name == "SID" || name == "SAPISID")
            }
        }
    }

    func clearSession(for provider: AIProvider) async {
        let store = dataStore(for: provider)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        await store.removeData(ofTypes: types, for: records)
    }

    /// Lightweight script injected into Gemini's hidden WebView to capture live `getUsageInfo` GraphQL responses.
    private static let geminiInterceptorScript = #"""
    (function() {
        if (window.__aiUsageHookInstalled) return;
        window.__aiUsageHookInstalled = true;
        window.__aiUsageCapturedPayloads = [];

        function recordIfRelevant(url, text) {
            if (!text || typeof text !== 'string') return;
            const looksRelevant =
                text.indexOf('getUsageInfo') !== -1 ||
                text.indexOf('GXU_FIVE_HOURLY') !== -1 ||
                text.indexOf('GXU_WEEKLY') !== -1 ||
                text.indexOf('if_can_see_usage_limits') !== -1 ||
                text.indexOf('windowRefreshesAt') !== -1 ||
                text.indexOf('percentageUsed') !== -1 ||
                (url && url.indexOf('GEMINI_WEB_GRAPHQL') !== -1);
            if (looksRelevant) {
                window.__aiUsageCapturedPayloads.push(text);
                if (window.__aiUsageCapturedPayloads.length > 12) {
                    window.__aiUsageCapturedPayloads.shift();
                }
            }
        }

        const origFetch = window.fetch;
        if (typeof origFetch === 'function') {
            window.fetch = function(...args) {
                const reqUrl = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url ? args[0].url : '');
                return origFetch.apply(this, args).then(function(response) {
                    try {
                        const clone = response.clone();
                        clone.text().then(function(text) {
                            recordIfRelevant(reqUrl, text);
                        }).catch(function() {});
                    } catch (e) {}
                    return response;
                });
            };
        }

        const origOpen = XMLHttpRequest.prototype.open;
        const origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
            this.__aiUsageUrl = typeof url === 'string' ? url : '';
            return origOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function() {
            this.addEventListener('load', function() {
                try {
                    if (typeof this.responseText === 'string') {
                        recordIfRelevant(this.__aiUsageUrl || '', this.responseText);
                    }
                } catch (e) {}
            });
            return origSend.apply(this, arguments);
        };
    })();
    """#
}
