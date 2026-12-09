//
//  GeminiWebQuotaService.swift
//  agy-usage-stats
//
//  Fetches live 5-hour and weekly compute-based usage limits from Gemini Web
//  (https://gemini.google.com/usage) via Google's internal BardFrontendService.CheckGeminiQuota
//  batchexecute RPC (`qpEbW`), with automatic WIZ_global_data token extraction (`SNlM0e`, `cfb2h`,
//  `FdrFJe`) and automatic browser session cookie resolution via `agentcookie` (plus optional
//  manual Cookie header override).
//

import Foundation

nonisolated public enum GeminiWebQuotaService {
    public struct FetchResult: Equatable, Sendable {
        public let quota: GeminiWebQuotaInfo?
        public let status: GeminiWebFetchStatus

        public init(quota: GeminiWebQuotaInfo?, status: GeminiWebFetchStatus) {
            self.quota = quota
            self.status = status
        }
    }

    public struct PageTokens: Equatable, Sendable {
        public let snlm0e: String
        public let buildLabel: String?
        public let sessionId: String?
        public let accountEmail: String?
        public let planName: String?

        public init(
            snlm0e: String,
            buildLabel: String? = nil,
            sessionId: String? = nil,
            accountEmail: String? = nil,
            planName: String? = nil
        ) {
            self.snlm0e = snlm0e
            self.buildLabel = buildLabel
            self.sessionId = sessionId
            self.accountEmail = accountEmail
            self.planName = planName
        }
    }

    private struct CachedFetch {
        let result: FetchResult
        let timestamp: Date
    }

    private struct CachedCookie {
        let header: String
        let timestamp: Date
    }

    private struct CachedTokens {
        let tokens: PageTokens
        let timestamp: Date
    }

    private final class NoAuthRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // Allow same-origin redirects within gemini.google.com (e.g. / -> /app),
            // but block redirects to accounts.google.com / consent so expired sessions are detected cleanly.
            if let host = request.url?.host?.lowercased(), host == "gemini.google.com" {
                completionHandler(request)
            } else {
                completionHandler(nil)
            }
        }
    }

    private static let origin = "https://gemini.google.com"
    private static let rpcId = "qpEbW"
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"

    private static let persistedQuotaDefaultsKey = "agy_lastKnownGeminiWebQuota"

    private static let fetchCacheTTL: TimeInterval = 60.0
    private static let autoCookieCacheTTL: TimeInterval = 1800.0 // 30 minutes
    private static let pageTokensCacheTTL: TimeInterval = 900.0  // 15 minutes

    private static let lock = NSLock()
    private static var cachedFetch: CachedFetch? = nil
    private static var cachedAutoCookie: CachedCookie? = nil
    private static var cachedPageTokens: CachedTokens? = nil
    private static var cachedDefaultPersistedQuota: GeminiWebQuotaInfo? = nil
    private static var hasLoadedDefaultPersistedQuota = false

    private static let redirectDelegate = NoAuthRedirectDelegate()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12.0
        config.timeoutIntervalForResource = 25.0
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        return URLSession(configuration: config, delegate: redirectDelegate, delegateQueue: nil)
    }()

    private static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }()

    private static let testIsolatedDefaults: UserDefaults = {
        let suite = "com.sameerbajaj.agy-usage-stats.gemini-web-test.\(ProcessInfo.processInfo.processIdentifier)"
        let ud = UserDefaults(suiteName: suite) ?? .standard
        ud.removePersistentDomain(forName: suite)
        return ud
    }()

    public static var defaultStore: UserDefaults {
        isRunningTests ? testIsolatedDefaults : .standard
    }

    // MARK: - Persistence & Cache Helpers

    public static func clearCache(clearCookie: Bool = false) {
        lock.withLock {
            cachedFetch = nil
            cachedPageTokens = nil
            if clearCookie {
                cachedAutoCookie = nil
            }
        }
    }

    public static func savePersistedQuota(_ info: GeminiWebQuotaInfo, userDefaults: UserDefaults = defaultStore) {
        if userDefaults === defaultStore {
            lock.withLock {
                cachedDefaultPersistedQuota = info
                hasLoadedDefaultPersistedQuota = true
            }
        }
        if let data = try? JSONEncoder().encode(info) {
            userDefaults.set(data, forKey: persistedQuotaDefaultsKey)
        }
    }

    public static func loadPersistedQuota(userDefaults: UserDefaults = defaultStore, now: Date = Date()) -> GeminiWebQuotaInfo? {
        if userDefaults === defaultStore {
            let cached: (loaded: Bool, quota: GeminiWebQuotaInfo?) = lock.withLock {
                (hasLoadedDefaultPersistedQuota, cachedDefaultPersistedQuota)
            }
            if cached.loaded {
                return cached.quota?.normalizedForCurrentTime(now: now)
            }
            let decoded = userDefaults.data(forKey: persistedQuotaDefaultsKey)
                .flatMap { try? JSONDecoder().decode(GeminiWebQuotaInfo.self, from: $0) }
            lock.withLock {
                cachedDefaultPersistedQuota = decoded
                hasLoadedDefaultPersistedQuota = true
            }
            return decoded?.normalizedForCurrentTime(now: now)
        }
        guard let data = userDefaults.data(forKey: persistedQuotaDefaultsKey),
              let decoded = try? JSONDecoder().decode(GeminiWebQuotaInfo.self, from: data) else {
            return nil
        }
        return decoded.normalizedForCurrentTime(now: now)
    }

    public static func normalizeManualCookieHeader(_ raw: String?) -> String? {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.lowercased().hasPrefix("cookie:") {
            trimmed = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Merges multiple `Cookie` header strings (e.g. `google.com` + `gemini.google.com`),
    /// deduplicating by cookie name with later headers taking precedence.
    public static func mergeCookieHeaders(_ headers: [String]) -> String? {
        var orderedNames: [String] = []
        var valuesByName: [String: String] = [:]

        for header in headers {
            for part in header.split(separator: ";") {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
                let name = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                let value = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                if valuesByName[name] == nil {
                    orderedNames.append(name)
                }
                valuesByName[name] = value
            }
        }

        let joined = orderedNames.compactMap { name -> String? in
            guard let val = valuesByName[name] else { return nil }
            return "\(name)=\(val)"
        }.joined(separator: "; ")

        return joined.isEmpty ? nil : joined
    }

    // MARK: - Live Fetch Pipeline

    public static func fetchUsage(
        forceRefresh: Bool = false,
        manualCookieHeader: String? = nil,
        userDefaults: UserDefaults = defaultStore
    ) async -> FetchResult {
        let now = Date()
        if !forceRefresh {
            let cached = lock.withLock { () -> FetchResult? in
                guard let entry = cachedFetch, now.timeIntervalSince(entry.timestamp) < fetchCacheTTL else {
                    return nil
                }
                return entry.result
            }
            if let cached {
                if let q = cached.quota {
                    return FetchResult(quota: q.normalizedForCurrentTime(now: now), status: cached.status)
                }
                return cached
            }
        }

        let persistedFallback = loadPersistedQuota(userDefaults: userDefaults, now: now)
        let normalizedManual = normalizeManualCookieHeader(manualCookieHeader)
        let usingManualCookie = normalizedManual != nil

        guard var cookieHeader = await resolveCookieHeader(
            manualHeader: normalizedManual,
            forceRefresh: forceRefresh && !usingManualCookie
        ) else {
            let res = FetchResult(
                quota: persistedFallback,
                status: .missingSession("No gemini.google.com browser session found. Sign in at gemini.google.com in Brave (or paste a Cookie header in Settings).")
            )
            cacheResult(res, at: now)
            return res
        }

        var attempt = 0
        while attempt < 2 {
            attempt += 1
            let outcome = await executeQuotaFetch(cookie: cookieHeader, forceTokenRefresh: forceRefresh || attempt > 1, now: now)
            switch outcome {
            case .success(let quota):
                savePersistedQuota(quota, userDefaults: userDefaults)
                let res = FetchResult(quota: quota, status: .connected)
                cacheResult(res, at: Date())
                return res

            case .signedOut:
                lock.withLock { cachedPageTokens = nil }
                if !usingManualCookie && attempt == 1 {
                    lock.withLock { cachedAutoCookie = nil }
                    if let refreshed = await resolveCookieHeader(manualHeader: nil, forceRefresh: true),
                       refreshed != cookieHeader {
                        cookieHeader = refreshed
                        continue
                    }
                }
                let res = FetchResult(
                    quota: persistedFallback,
                    status: .sessionExpired("Gemini Web session expired. Sign in at gemini.google.com in Brave and refresh.")
                )
                cacheResult(res, at: Date())
                return res

            case .failure(let message):
                let res = FetchResult(quota: persistedFallback, status: .error(message))
                cacheResult(res, at: Date())
                return res
            }
        }

        let res = FetchResult(
            quota: persistedFallback,
            status: .sessionExpired("Gemini Web session expired. Sign in at gemini.google.com in Brave and refresh.")
        )
        cacheResult(res, at: Date())
        return res
    }

    private enum InternalOutcome {
        case success(GeminiWebQuotaInfo)
        case signedOut
        case failure(String)
    }

    private static func executeQuotaFetch(
        cookie: String,
        forceTokenRefresh: Bool,
        now: Date
    ) async -> InternalOutcome {
        var tokens: PageTokens? = nil
        if !forceTokenRefresh {
            tokens = lock.withLock { () -> PageTokens? in
                guard let entry = cachedPageTokens,
                      now.timeIntervalSince(entry.timestamp) < pageTokensCacheTTL else {
                    return nil
                }
                return entry.tokens
            }
        }

        if tokens == nil {
            switch await fetchPageTokens(cookie: cookie) {
            case .tokens(let fresh):
                tokens = fresh
                lock.withLock {
                    cachedPageTokens = CachedTokens(tokens: fresh, timestamp: Date())
                }
            case .signedOut:
                return .signedOut
            case .error(let msg):
                return .failure(msg)
            }
        }

        guard let activeTokens = tokens else {
            return .failure("Could not extract Gemini Web session tokens.")
        }

        // Try standard CheckGeminiQuota (`qpEbW`) payloads.
        let innerPayloads = ["[[1,2]]", "[[[1,2]]]"]
        var lastError: String? = nil

        for payload in innerPayloads {
            guard let resp = await postBatchExecute(cookie: cookie, tokens: activeTokens, innerPayload: payload) else {
                lastError = "Network request to gemini.google.com failed."
                continue
            }
            if isSignedOut(resp) {
                return .signedOut
            }
            if resp.status == 400 && !forceTokenRefresh {
                // XSRF token (`SNlM0e`) may have rotated; invalidate and retry once with fresh page tokens.
                lock.withLock { cachedPageTokens = nil }
                return await executeQuotaFetch(cookie: cookie, forceTokenRefresh: true, now: now)
            }
            guard resp.status == 200 else {
                lastError = "gemini.google.com returned HTTP \(resp.status)."
                continue
            }
            if let parsed = parseBatchExecuteResponse(
                resp.body,
                accountEmail: activeTokens.accountEmail,
                planName: activeTokens.planName,
                now: now
            ) {
                return .success(parsed)
            }
            lastError = "Unexpected gemini.google.com quota response format."
        }

        return .failure(lastError ?? "Could not read Gemini Web usage limits.")
    }

    private static func cacheResult(_ result: FetchResult, at date: Date) {
        lock.withLock {
            cachedFetch = CachedFetch(result: result, timestamp: date)
        }
    }

    // MARK: - HTTP & WIZ Token Discovery

    private struct HTTPResult {
        let status: Int
        let location: String?
        let body: String
    }

    private static func isSignedOut(_ r: HTTPResult) -> Bool {
        if r.status == 401 || r.status == 403 {
            return true
        }
        if r.status >= 300 && r.status < 400 {
            if let loc = r.location?.lowercased(),
               loc.contains("accounts.google.com") || loc.contains("servicelogin") || loc.contains("consent.google.com") {
                return true
            }
            return true
        }
        return false
    }

    private enum TokenDiscoveryResult {
        case tokens(PageTokens)
        case signedOut
        case error(String)
    }

    private static func fetchPageTokens(cookie: String) async -> TokenDiscoveryResult {
        for path in ["/usage", "/app"] {
            guard let resp = await getURL("\(origin)\(path)", cookie: cookie) else {
                continue
            }
            if isSignedOut(resp) {
                return .signedOut
            }
            if resp.status == 200, let tokens = extractPageTokens(from: resp.body) {
                return .tokens(tokens)
            }
        }
        return .signedOut
    }

    private static func getURL(_ urlString: String, cookie: String) async -> HTTPResult? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            let location = http.value(forHTTPHeaderField: "Location")
            let body = String(data: data, encoding: .utf8) ?? ""
            return HTTPResult(status: http.statusCode, location: location, body: body)
        } catch {
            return nil
        }
    }

    private static func postBatchExecute(
        cookie: String,
        tokens: PageTokens,
        innerPayload: String
    ) async -> HTTPResult? {
        var components = URLComponents(string: "\(origin)/_/BardChatUi/data/batchexecute")
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "rpcids", value: rpcId),
            URLQueryItem(name: "source-path", value: "/usage"),
            URLQueryItem(name: "hl", value: "en"),
            URLQueryItem(name: "rt", value: "c")
        ]
        if let bl = tokens.buildLabel, !bl.isEmpty {
            queryItems.append(URLQueryItem(name: "bl", value: bl))
        }
        if let sid = tokens.sessionId, !sid.isEmpty {
            queryItems.append(URLQueryItem(name: "f.sid", value: sid))
        }
        components?.queryItems = queryItems

        guard let url = components?.url else { return nil }

        let outerEnvelope: [[[Any?]]] = [[[rpcId, innerPayload, nil, "generic"]]]
        guard let envelopeData = try? JSONSerialization.data(withJSONObject: outerEnvelope, options: []),
              let envelopeString = String(data: envelopeData, encoding: .utf8) else {
            return nil
        }

        let bodyString = "f.req=\(formURLEncode(envelopeString))&at=\(formURLEncode(tokens.snlm0e))&"

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(bodyString.utf8)
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue("\(origin)/usage", forHTTPHeaderField: "Referer")
        req.setValue("1", forHTTPHeaderField: "X-Same-Domain")
        req.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
        req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            let location = http.value(forHTTPHeaderField: "Location")
            let body = String(data: data, encoding: .utf8) ?? ""
            return HTTPResult(status: http.statusCode, location: location, body: body)
        } catch {
            return nil
        }
    }

    private static func formURLEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
            .replacingOccurrences(of: " ", with: "+")
    }

    // MARK: - Pure Parsers (Unit-Tested)

    public static func extractPageTokens(from html: String) -> PageTokens? {
        guard let snlm0e = extractWizString(key: "SNlM0e", from: html), !snlm0e.isEmpty else {
            return nil
        }
        let bl = extractWizString(key: "cfb2h", from: html)
        let sid = extractWizString(key: "FdrFJe", from: html)
        let email = extractWizString(key: "oPEP7c", from: html)
        let planName = detectPlanName(from: html)
        return PageTokens(
            snlm0e: snlm0e,
            buildLabel: bl,
            sessionId: sid,
            accountEmail: (email?.contains("@") == true) ? email : nil,
            planName: planName
        )
    }

    private static func extractWizString(key: String, from html: String) -> String? {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let pattern = #""\#(escapedKey)"\s*:\s*"([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    private static func detectPlanName(from html: String) -> String? {
        let lower = html.lowercased()
        if lower.contains("google ai ultra") || lower.contains("gemini ultra") {
            return "Gemini Ultra"
        }
        if lower.contains("google ai pro") || lower.contains("gemini advanced") {
            return "Gemini Pro"
        }
        if lower.contains("google ai plus") {
            return "Gemini Plus"
        }
        return nil
    }

    private struct ParsedQuotaRow {
        let mode: Int
        let action: Int
        let unit: Int?
        let percentUsed: Double
        let resetsAt: Date?
        let remaining: Double?
        let limit: Double?
    }

    /// Parses a Google `batchexecute` response for `BardFrontendService.CheckGeminiQuota` (`qpEbW`).
    /// Expected row shape: `[ [mode, action, ?], unit, percentUsed, [resetEpochSec, nanos], remaining?, limit? ]`
    /// where `action == 2` identifies the compute-based 5-hour and weekly usage meters.
    public static func parseBatchExecuteResponse(
        _ body: String,
        accountEmail: String? = nil,
        planName: String? = nil,
        now: Date = Date()
    ) -> GeminiWebQuotaInfo? {
        let cleaned: String
        if body.hasPrefix(")]}'") {
            cleaned = String(body.dropFirst(4))
        } else {
            cleaned = body
        }

        var innerPayloads: [String] = []
        for rawLine in cleaned.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.first == "[",
                  let data = line.data(using: .utf8),
                  let outer = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
                continue
            }
            for item in outer {
                guard let entry = item as? [Any],
                      entry.count >= 3,
                      let tag = entry[0] as? String, tag == "wrb.fr",
                      let rpc = entry[1] as? String, rpc == rpcId,
                      let innerStr = entry[2] as? String, !innerStr.isEmpty else {
                    continue
                }
                innerPayloads.append(innerStr)
            }
        }

        var allRows: [ParsedQuotaRow] = []
        for inner in innerPayloads {
            guard let data = inner.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            collectQuotaRows(from: json, into: &allRows)
        }

        guard !allRows.isEmpty else { return nil }

        // Prefer compute-based usage rows (`action == 2`); fall back to all valid rows if none are tagged action 2.
        let computeRows = allRows.filter { $0.action == 2 }
        let candidates = computeRows.isEmpty ? allRows : computeRows

        var fiveHourWindow: GeminiWebWindowQuota? = nil
        var weeklyWindow: GeminiWebWindowQuota? = nil

        // Cross-check window type against reset distance so a Google `unit` renumbering can never swap 5h & weekly.
        let fiveHourThreshold: TimeInterval = 8.0 * 3600.0
        var unclassified: [ParsedQuotaRow] = []

        for row in candidates {
            if let reset = row.resetsAt {
                let dist = reset.timeIntervalSince(now)
                if dist > 0 && dist <= fiveHourThreshold {
                    let window = GeminiWebWindowQuota(
                        percentUsed: row.percentUsed,
                        resetsAt: reset,
                        remaining: row.remaining,
                        limit: row.limit,
                        windowDuration: 5.0 * 3600.0
                    )
                    if fiveHourWindow == nil || window.percentUsed > fiveHourWindow!.percentUsed {
                        fiveHourWindow = window
                    }
                } else if dist > fiveHourThreshold {
                    let window = GeminiWebWindowQuota(
                        percentUsed: row.percentUsed,
                        resetsAt: reset,
                        remaining: row.remaining,
                        limit: row.limit,
                        windowDuration: 7.0 * 86400.0
                    )
                    if weeklyWindow == nil || window.percentUsed > weeklyWindow!.percentUsed {
                        weeklyWindow = window
                    }
                } else {
                    unclassified.append(row)
                }
            } else {
                unclassified.append(row)
            }
        }

        // Handle rows without a future reset timestamp (e.g. 0% untouched window)
        for row in unclassified {
            if fiveHourWindow == nil && (row.unit == 1 || row.unit == 2 || weeklyWindow != nil) {
                fiveHourWindow = GeminiWebWindowQuota(
                    percentUsed: row.percentUsed,
                    resetsAt: row.resetsAt,
                    remaining: row.remaining,
                    limit: row.limit,
                    windowDuration: 5.0 * 3600.0
                )
            } else if weeklyWindow == nil {
                weeklyWindow = GeminiWebWindowQuota(
                    percentUsed: row.percentUsed,
                    resetsAt: row.resetsAt,
                    remaining: row.remaining,
                    limit: row.limit,
                    windowDuration: 7.0 * 86400.0
                )
            }
        }

        guard fiveHourWindow != nil || weeklyWindow != nil else { return nil }

        return GeminiWebQuotaInfo(
            accountEmail: accountEmail,
            planName: planName ?? "Gemini Web",
            fiveHour: fiveHourWindow?.normalizedForCurrentTime(now: now),
            weekly: weeklyWindow?.normalizedForCurrentTime(now: now),
            lastUpdated: now
        )
    }

    private static func collectQuotaRows(from value: Any, into rows: inout [ParsedQuotaRow]) {
        guard let arr = value as? [Any] else { return }

        if let parsed = tryParseQuotaRow(arr) {
            rows.append(parsed)
            return
        }

        for child in arr {
            collectQuotaRows(from: child, into: &rows)
        }
    }

    private static func tryParseQuotaRow(_ arr: [Any]) -> ParsedQuotaRow? {
        // Expected shape: [ [mode, action, ...], unit, percentUsed, [resetEpochSec, nanos], remaining?, limit? ]
        guard arr.count >= 4,
              let header = arr[0] as? [Any],
              header.count >= 2,
              let mode = toInt(header[0]),
              let action = toInt(header[1]) else {
            return nil
        }

        let unit = toInt(arr[1])
        let rawPercent = toDouble(arr[2])
        let resetsAt = parseTimestampArray(arr[3])
        let remaining = arr.count > 4 ? toDouble(arr[4]) : nil
        let limit = arr.count > 5 ? toDouble(arr[5]) : nil

        guard rawPercent != nil || (remaining != nil && limit != nil && (limit ?? 0) > 0) else {
            return nil
        }

        let normalizedPercent: Double
        if let raw = rawPercent {
            if raw > 0.0 && raw < 1.0 {
                // Fractional 0.0...1.0 representation (e.g. 0.32 -> 32%)
                normalizedPercent = raw * 100.0
            } else if raw == 1.0, let rem = remaining, let lim = limit, lim > 0, rem <= 0 {
                // Fractional 1.0 representing 100% used when remaining == 0
                normalizedPercent = 100.0
            } else {
                normalizedPercent = raw
            }
        } else if let rem = remaining, let lim = limit, lim > 0 {
            normalizedPercent = ((lim - rem) / lim) * 100.0
        } else {
            return nil
        }

        return ParsedQuotaRow(
            mode: mode,
            action: action,
            unit: unit,
            percentUsed: min(100.0, max(0.0, normalizedPercent)),
            resetsAt: resetsAt,
            remaining: remaining,
            limit: limit
        )
    }

    private static func parseTimestampArray(_ value: Any) -> Date? {
        if let pair = value as? [Any], let secs = toDouble(pair.first), secs > 1_000_000_000 {
            let nanos = pair.count > 1 ? (toDouble(pair[1]) ?? 0.0) : 0.0
            return Date(timeIntervalSince1970: secs + (nanos / 1_000_000_000.0))
        }
        if let secs = toDouble(value), secs > 1_000_000_000 {
            if secs > 100_000_000_000 {
                return Date(timeIntervalSince1970: secs / 1000.0)
            }
            return Date(timeIntervalSince1970: secs)
        }
        return nil
    }

    private static func toInt(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.intValue
        }
        return nil
    }

    private static func toDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        return nil
    }

    // MARK: - Automatic Browser Cookie Resolution (`agentcookie`)

    private static func resolveCookieHeader(manualHeader: String?, forceRefresh: Bool) async -> String? {
        if let manualHeader, !manualHeader.isEmpty {
            return manualHeader
        }
        let now = Date()
        if !forceRefresh {
            let cached = lock.withLock { () -> String? in
                guard let entry = cachedAutoCookie, now.timeIntervalSince(entry.timestamp) < autoCookieCacheTTL else {
                    return nil
                }
                return entry.header
            }
            if let cached {
                return cached
            }
        }

        guard let executable = findAgentCookieBinary() else {
            return nil
        }

        // Fetch both root google.com auth cookies (__Secure-1PSID, SID, etc.) and gemini.google.com cookies.
        async let googleCookies = runAgentCookieProcess(executablePath: executable, domain: "google.com")
        async let geminiCookies = runAgentCookieProcess(executablePath: executable, domain: "gemini.google.com")
        let parts = await [googleCookies, geminiCookies].compactMap { $0 }
        guard let merged = mergeCookieHeaders(parts) else {
            return nil
        }

        lock.withLock {
            cachedAutoCookie = CachedCookie(header: merged, timestamp: Date())
        }
        return merged
    }

    private static func findAgentCookieBinary() -> String? {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/go/bin/agentcookie",
            "/opt/homebrew/bin/agentcookie",
            "/usr/local/bin/agentcookie",
            "\(home)/.local/bin/agentcookie",
            "/usr/bin/agentcookie"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func runAgentCookieProcess(executablePath: String, domain: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executablePath)
                proc.arguments = ["cookies", "--domain", domain]

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                let watchdog = DispatchWorkItem {
                    if proc.isRunning {
                        proc.terminate()
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15.0, execute: watchdog)

                let data = (try? outPipe.fileHandleForReading.readToEnd()) ?? Data()
                proc.waitUntilExit()
                watchdog.cancel()

                guard proc.terminationStatus == 0,
                      let raw = String(data: data, encoding: .utf8) else {
                    continuation.resume(returning: nil)
                    return
                }
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: cleaned.isEmpty ? nil : cleaned)
            }
        }
    }
}
