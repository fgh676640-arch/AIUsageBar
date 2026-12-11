import Foundation
import WebKit
import AIUsageCore

/// Fetches live usage quotas for ChatGPT, Claude, and Gemini using hidden WKWebViews
/// backed by each provider's persistent authenticated WKWebsiteDataStore.
@MainActor
final class WebUsageFetcher {
    private var webViews: [AIProvider: WKWebView] = [:]
    private var delegates: [AIProvider: NavigationCoordinator] = [:]

    func fetchUsage(for provider: AIProvider) async throws -> ProviderUsageSnapshot {
        switch provider {
        case .chatgpt:
            return try await fetchChatGPT()
        case .claude:
            return try await fetchClaude()
        case .gemini:
            return try await fetchGemini()
        }
    }

    func resetWebView(for provider: AIProvider) {
        webViews[provider]?.stopLoading()
        webViews.removeValue(forKey: provider)
        delegates.removeValue(forKey: provider)
    }

    // MARK: - Hidden WKWebView Lifecycle

    private func getWebView(for provider: AIProvider) -> (WKWebView, NavigationCoordinator) {
        if let existing = webViews[provider], let delegate = delegates[provider] {
            return (existing, delegate)
        }

        let config = WebSessionStore.shared.makeConfiguration(
            for: provider,
            injectGeminiInterceptor: provider == .gemini
        )
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1120, height: 780), configuration: config)
        webView.customUserAgent = WebSessionStore.safariUserAgent

        let coordinator = NavigationCoordinator()
        webView.navigationDelegate = coordinator

        webViews[provider] = webView
        delegates[provider] = coordinator
        return (webView, coordinator)
    }

    private func navigate(_ webView: WKWebView, coordinator: NavigationCoordinator, to url: URL, timeoutSeconds: TimeInterval = 20) async throws {
        try await coordinator.load(url: url, in: webView, timeoutSeconds: timeoutSeconds)
    }

    // MARK: - ChatGPT Fetcher

    private func fetchChatGPT() async throws -> ProviderUsageSnapshot {
        let (webView, coordinator) = getWebView(for: .chatgpt)

        let currentHost = webView.url?.host?.lowercased() ?? ""
        if !currentHost.contains("chatgpt.com") {
            try await navigate(webView, coordinator: coordinator, to: AIProvider.chatgpt.originURL)
        }

        let script = #"""
        const sessionRes = await fetch('/api/auth/session', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
        });
        if (!sessionRes.ok) {
            return JSON.stringify({ status: 'unauthorized', code: sessionRes.status });
        }
        const session = await sessionRes.json();
        const token = session && session.accessToken;
        if (!token) {
            return JSON.stringify({ status: 'unauthorized', code: 401 });
        }

        let accountId = (session.account && session.account.id) || null;
        if (!accountId && typeof token === 'string' && token.split('.').length >= 2) {
            try {
                const payloadStr = atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'));
                const jwt = JSON.parse(payloadStr);
                const authClaim = jwt['https://api.openai.com/auth'];
                if (authClaim && authClaim.chatgpt_account_id) {
                    accountId = authClaim.chatgpt_account_id;
                }
            } catch (e) {}
        }

        const headers = {
            'Accept': 'application/json',
            'Authorization': 'Bearer ' + token
        };
        if (accountId) {
            headers['ChatGPT-Account-Id'] = accountId;
        }

        const usageRes = await fetch('/backend-api/wham/usage', {
            method: 'GET',
            credentials: 'include',
            headers
        });
        const bodyText = await usageRes.text();
        if (usageRes.status === 401 || usageRes.status === 403) {
            return JSON.stringify({ status: 'unauthorized', code: usageRes.status });
        }
        return JSON.stringify({
            status: usageRes.ok ? 'ok' : 'http_error',
            code: usageRes.status,
            body: bodyText,
            email: (session.user && session.user.email) || null
        });
        """#

        let raw = try await evalJSONString(script, in: webView)
        guard let payload = decodeDictionary(raw) else {
            throw UsageParseError.invalidJSON("ChatGPT 스크립트 응답 형식 오류")
        }

        let status = payload["status"] as? String ?? "error"
        if status == "unauthorized" {
            throw UsageParseError.unauthorized
        }
        if status != "ok" {
            let code = payload["code"] as? Int ?? 0
            throw UsageParseError.noUsageData("ChatGPT 서버 응답 오류 (HTTP \(code))")
        }

        guard let body = payload["body"] as? String, let data = body.data(using: .utf8) else {
            throw UsageParseError.invalidUTF8
        }

        return try ChatGPTUsageParser.parse(
            jsonData: data,
            fallbackEmail: payload["email"] as? String
        )
    }

    // MARK: - Claude Fetcher

    private func fetchClaude() async throws -> ProviderUsageSnapshot {
        let (webView, coordinator) = getWebView(for: .claude)

        let currentHost = webView.url?.host?.lowercased() ?? ""
        if !currentHost.contains("claude.ai") {
            try await navigate(webView, coordinator: coordinator, to: AIProvider.claude.originURL)
        }

        let orgScript = #"""
        const orgRes = await fetch('/api/organizations', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
        });
        if (orgRes.status === 401 || orgRes.status === 403) {
            return JSON.stringify({ status: 'unauthorized', code: orgRes.status });
        }
        const orgText = await orgRes.text();
        let preferredOrgId = null;
        try {
            const match = document.cookie.match(/(?:^|;\s*)lastActiveOrg=([^;]+)/);
            if (match) preferredOrgId = decodeURIComponent(match[1]);
        } catch (e) {}

        let email = null;
        try {
            const accRes = await fetch('/api/account', { credentials: 'include' });
            if (accRes.ok) {
                const acc = await accRes.json();
                email = acc.email_address || acc.email || null;
            }
        } catch (e) {}

        return JSON.stringify({
            status: orgRes.ok ? 'ok' : 'http_error',
            code: orgRes.status,
            body: orgText,
            preferredOrgId,
            email
        });
        """#

        let orgRaw = try await evalJSONString(orgScript, in: webView)
        guard let orgPayload = decodeDictionary(orgRaw) else {
            throw UsageParseError.invalidJSON("Claude 조직 목록 응답 형식 오류")
        }

        let orgStatus = orgPayload["status"] as? String ?? "error"
        if orgStatus == "unauthorized" {
            throw UsageParseError.unauthorized
        }
        if orgStatus != "ok" {
            let code = orgPayload["code"] as? Int ?? 0
            throw UsageParseError.noUsageData("Claude 조직 조회 실패 (HTTP \(code))")
        }

        guard let orgBody = orgPayload["body"] as? String, let orgData = orgBody.data(using: .utf8) else {
            throw UsageParseError.invalidUTF8
        }

        let org = try ClaudeUsageParser.selectOrganization(
            from: orgData,
            preferredOrgId: orgPayload["preferredOrgId"] as? String
        )

        let usageScript = #"""
        let res = await fetch('/api/organizations/' + encodeURIComponent(orgId) + '/usage', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
        });
        if (res.status === 404) {
            res = await fetch('/api/oauth/usage', {
                method: 'GET',
                credentials: 'include',
                headers: { 'Accept': 'application/json' }
            });
        }
        if (res.status === 401 || res.status === 403) {
            return JSON.stringify({ status: 'unauthorized', code: res.status });
        }
        const text = await res.text();
        return JSON.stringify({
            status: res.ok ? 'ok' : 'http_error',
            code: res.status,
            body: text
        });
        """#

        let usageRaw = try await evalJSONString(usageScript, arguments: ["orgId": org.uuid], in: webView)
        guard let usagePayload = decodeDictionary(usageRaw) else {
            throw UsageParseError.invalidJSON("Claude 사용량 응답 형식 오류")
        }

        let usageStatus = usagePayload["status"] as? String ?? "error"
        if usageStatus == "unauthorized" {
            throw UsageParseError.unauthorized
        }
        if usageStatus != "ok" {
            let code = usagePayload["code"] as? Int ?? 0
            throw UsageParseError.noUsageData("Claude 사용량 조회 실패 (HTTP \(code))")
        }

        guard let usageBody = usagePayload["body"] as? String, let usageData = usageBody.data(using: .utf8) else {
            throw UsageParseError.invalidUTF8
        }

        return try ClaudeUsageParser.parse(
            jsonData: usageData,
            organization: org,
            accountEmail: orgPayload["email"] as? String
        )
    }

    // MARK: - Gemini Fetcher

    private func fetchGemini() async throws -> ProviderUsageSnapshot {
        let (webView, coordinator) = getWebView(for: .gemini)

        // Reset captured payloads before reloading usage page.
        _ = try? await webView.evaluateJavaScript("window.__aiUsageCapturedPayloads = []; true;")

        try await navigate(webView, coordinator: coordinator, to: AIProvider.gemini.usagePageURL)

        let landedURL = webView.url?.absoluteString.lowercased() ?? ""
        if landedURL.contains("accounts.google.com") || landedURL.contains("servicelogin") {
            throw UsageParseError.unauthorized
        }
        if landedURL.contains("/sorry/") {
            throw UsageParseError.noUsageData("Google 보안 확인이 필요합니다. 로그인 창에서 Gemini 페이지를 확인해 주세요.")
        }

        // Strategy 1: Wait briefly for the page's own GraphQL request captured by our interceptor.
        var collectedPayloads: [String] = []
        for _ in 0..<12 {
            if let captured = try? await readCapturedGeminiPayloads(in: webView), !captured.isEmpty {
                collectedPayloads = captured
                if let snapshot = try? GeminiUsageParser.parseGraphQL(rawPayloads: collectedPayloads) {
                    return snapshot
                }
            }
            try await Task.sleep(nanoseconds: 350_000_000)
        }

        // Strategy 2: Directly invoke Gemini's persisted GraphQL UsagePageQuery from the authenticated origin.
        if let directPayload = try? await fetchGeminiPersistedGraphQL(in: webView), !directPayload.isEmpty {
            collectedPayloads.insert(directPayload, at: 0)
            do {
                return try GeminiUsageParser.parseGraphQL(rawPayloads: collectedPayloads)
            } catch UsageParseError.unauthorized {
                throw UsageParseError.unauthorized
            } catch {
                // Fall through to DOM fallback.
            }
        }

        // Strategy 3: Parse rendered usage metrics directly from the `gemini.google.com/usage` DOM.
        if let domJSON = try? await extractGeminiDOMFallback(in: webView),
           let data = domJSON.data(using: .utf8) {
            return try GeminiUsageParser.parseDOMFallback(jsonData: data)
        }

        // Check once more if the page redirected to Google Sign-In after SPA hydration.
        let finalURL = webView.url?.absoluteString.lowercased() ?? ""
        if finalURL.contains("accounts.google.com") {
            throw UsageParseError.unauthorized
        }

        throw UsageParseError.noUsageData("Gemini 5시간/주간 사용량을 불러오지 못했습니다. 로그인 창에서 gemini.google.com/usage가 정상 표시되는지 확인해 주세요.")
    }

    private func readCapturedGeminiPayloads(in webView: WKWebView) async throws -> [String] {
        let script = "return JSON.stringify(window.__aiUsageCapturedPayloads || []);"
        let raw = try await evalJSONString(script, in: webView)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return list
    }

    private func fetchGeminiPersistedGraphQL(in webView: WKWebView) async throws -> String {
        let script = #"""
        const params = new URLSearchParams();
        params.set('query', querySig);
        params.set('variables', variablesJson);
        const res = await fetch('/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery?' + params.toString(), {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': '*/*' }
        });
        if (res.status === 401 || res.status === 403) {
            return JSON.stringify({ errors: [{ extensions: { code: 16 } }] });
        }
        return await res.text();
        """#

        let result = try await webView.callAsyncJavaScript(
            script,
            arguments: [
                "querySig": GeminiUsageParser.persistedQuerySignature,
                "variablesJson": GeminiUsageParser.persistedQueryVariablesJSON
            ],
            in: nil,
            contentWorld: .page
        )
        return (result as? String) ?? ""
    }

    private func extractGeminiDOMFallback(in webView: WKWebView) async throws -> String {
        let script = #"""
        const bodyText = document.body ? (document.body.innerText || '') : '';
        const lines = bodyText.split('\n').map(s => s.trim()).filter(Boolean);

        function parsePercent(str) {
            const m = str.match(/(\d+(?:\.\d+)?)\s*%/);
            return m ? parseFloat(m[1]) : null;
        }

        function isRemainingWord(str) {
            const lower = str.toLowerCase();
            return lower.includes('remaining') || lower.includes('left') || str.includes('남음') || str.includes('잔여');
        }

        let fiveHourUsed = null, fiveHourRem = null, fiveHourResetText = null;
        let weeklyUsed = null, weeklyRem = null, weeklyResetText = null;

        const progressEls = Array.from(document.querySelectorAll('[role="progressbar"], progress'));
        for (const el of progressEls) {
            const container = el.closest('section, article, li, div') || el.parentElement;
            const ctx = (container ? container.innerText : '') || '';
            const valNow = parseFloat(el.getAttribute('aria-valuenow') || el.getAttribute('value') || '');
            const pct = !isNaN(valNow) ? (valNow <= 1 && valNow > 0 ? valNow * 100 : valNow) : parsePercent(ctx);
            const lower = ctx.toLowerCase();

            if (pct !== null) {
                if (lower.includes('5-hour') || lower.includes('5 hour') || ctx.includes('5시간')) {
                    if (isRemainingWord(ctx)) fiveHourRem = pct; else fiveHourUsed = pct;
                } else if (lower.includes('week') || ctx.includes('주간') || ctx.includes('일주일')) {
                    if (isRemainingWord(ctx)) weeklyRem = pct; else weeklyUsed = pct;
                }
            }
        }

        // Line-based scan fallback if no progressbar roles were matched.
        for (let i = 0; i < lines.length; i++) {
            const block = lines.slice(i, i + 4).join(' ');
            const lower = block.toLowerCase();
            const pct = parsePercent(block);

            if ((lower.includes('5-hour') || lower.includes('5 hour') || block.includes('5시간')) && fiveHourUsed === null && fiveHourRem === null && pct !== null) {
                if (isRemainingWord(block)) fiveHourRem = pct; else fiveHourUsed = pct;
            }
            if ((lower.includes('week') || block.includes('주간') || block.includes('일주일')) && weeklyUsed === null && weeklyRem === null && pct !== null) {
                if (isRemainingWord(block)) weeklyRem = pct; else weeklyUsed = pct;
            }

            if ((lower.includes('reset') || lower.includes('refresh') || block.includes('초기화') || block.includes('갱신'))) {
                if (fiveHourResetText === null && (lower.includes('5') || i < lines.length / 2)) {
                    fiveHourResetText = lines[i];
                } else if (weeklyResetText === null) {
                    weeklyResetText = lines[i];
                }
            }
        }

        let planName = null;
        if (bodyText.includes('AI Ultra')) planName = 'AI Ultra';
        else if (bodyText.includes('AI Pro')) planName = 'AI Pro';
        else if (bodyText.includes('AI Plus')) planName = 'AI Plus';

        return JSON.stringify({
            fiveHourUsedPercent: fiveHourUsed,
            fiveHourRemainingPercent: fiveHourRem,
            fiveHourResetText: fiveHourResetText,
            fiveHourResetISO: null,
            weeklyUsedPercent: weeklyUsed,
            weeklyRemainingPercent: weeklyRem,
            weeklyResetText: weeklyResetText,
            weeklyResetISO: null,
            planName: planName,
            accountEmail: null
        });
        """#

        return try await evalJSONString(script, in: webView)
    }

    // MARK: - JS Helpers

    private func evalJSONString(
        _ script: String,
        arguments: [String: Any] = [:],
        in webView: WKWebView
    ) async throws -> String {
        let result = try await webView.callAsyncJavaScript(
            script,
            arguments: arguments,
            in: nil,
            contentWorld: .page
        )
        guard let str = result as? String else {
            throw UsageParseError.invalidJSON("JavaScript 반환값이 문자열이 아닙니다.")
        }
        return str
    }

    private func decodeDictionary(_ jsonString: String) -> [String: Any]? {
        guard let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}

/// Bridges WKNavigationDelegate callbacks to async/await with timeout protection.
@MainActor
private final class NavigationCoordinator: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func load(url: URL, in webView: WKWebView, timeoutSeconds: TimeInterval) async throws {
        cancelPending(with: CancellationError())

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.continuation = cont
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.finish(with: .failure(URLError(.timedOut)))
            }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            webView.load(request)
        }
    }

    private func cancelPending(with error: Error) {
        finish(with: .failure(error))
    }

    private func finish(with result: Result<Void, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(with: .failure(error))
    }
}
