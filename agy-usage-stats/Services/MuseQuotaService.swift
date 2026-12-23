//
//  MuseQuotaService.swift
//  agy-usage-stats
//
//  Fetches live weekly usage, exact reset timestamp, and additional token balances
//  from Meta's Muse (https://muse.ai) via its Next.js fetchSubscriptionAction server action.
//
//  Self-healing resilience architecture:
//  - Fast warm path: cached verified Next-Action ID + cached browser session cookie (1 request).
//  - On ANY non-auth error or unparseable response (400/404/405/409/422/500/parse failure),
//    runs multi-stage streaming action discovery without arbitrary chunk or RAM caps:
//      1. Tail-first concurrent scan of ALL HTML chunks on `/` (app feature chunks sit at the tail
//         of Next.js SSR HTML, so rediscovery typically succeeds in <200ms with early cancellation).
//      2. Graph-guided lazy chunk traversal supporting both `.A(id).then(...)` and `await x.A(id)`
//         as well as generic Turbopack/webpack chunk loaders near subscription/settings/usage terms.
//      3. Secondary route HTML fallback (`/subscriptions`, `/settings`) for newly unseen chunks.
//      4. Candidate verification: exact `fetchSubscriptionAction` first, then regex-matched
//         subscription/usage action fallbacks, persisting only a verified working ID.
//  - RFC 6265 scoped cookie extraction via `agentcookie --json` across isolated browser stores
//    with safe same-host redirect handling and multi-store fallback on errors.
//

import Foundation

nonisolated public enum MuseQuotaService {
    public struct FetchResult: Equatable, Sendable {
        public let quota: MuseQuotaInfo?
        public let status: MuseFetchStatus

        public init(quota: MuseQuotaInfo?, status: MuseFetchStatus) {
            self.quota = quota
            self.status = status
        }
    }

    public struct ActionCandidate: Equatable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let isExactMatch: Bool

        public init(id: String, name: String, isExactMatch: Bool) {
            self.id = id
            self.name = name
            self.isExactMatch = isExactMatch
        }
    }

    private struct CachedFetch {
        let result: FetchResult
        let timestamp: Date
    }

    private struct CachedCookie {
        let header: String
        let store: String?
        let timestamp: Date
    }

    private final class SafeMuseRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // Allow safe same-host redirects within muse.ai (preserving Cookie header),
            // while blocking cross-host or auth redirects (auth.muse.ai / facebook.com / login).
            if let url = request.url, MuseQuotaService.isSafeSameOriginRedirect(url) {
                var redirected = request
                if redirected.value(forHTTPHeaderField: "Cookie") == nil,
                   let originalCookie = task.originalRequest?.value(forHTTPHeaderField: "Cookie") {
                    redirected.setValue(originalCookie, forHTTPHeaderField: "Cookie")
                }
                completionHandler(redirected)
            } else {
                completionHandler(nil)
            }
        }
    }

    private static let origin = "https://muse.ai"
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"
    private static let defaultSeedActionID = "40c985ea28ddf1a46e03882544f090568fddef8571"

    private static let actionIDDefaultsKey = "agy_museActionId"
    private static let browserStoreDefaultsKey = "agy_museBrowserStore"
    private static let persistedQuotaDefaultsKey = "agy_lastKnownMuseQuota"

    private static let fetchCacheTTL: TimeInterval = 60.0
    private static let negativeFetchCacheTTL: TimeInterval = 15.0
    private static let autoCookieCacheTTL: TimeInterval = 1800.0 // 30 minutes
    private static let chunkFetchBatchSize = 12
    private static let maxLazyChunksToScan = 400

    private static let lock = NSLock()
    private static var cachedFetch: CachedFetch? = nil
    private static var cachedAutoCookie: CachedCookie? = nil
    private static var cachedDefaultPersistedQuota: MuseQuotaInfo? = nil
    private static var hasLoadedDefaultPersistedQuota = false

    private static let redirectDelegate = SafeMuseRedirectDelegate()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12.0
        config.timeoutIntervalForResource = 30.0
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 16
        return URLSession(configuration: config, delegate: redirectDelegate, delegateQueue: nil)
    }()

    private static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }()

    private static let testIsolatedDefaults: UserDefaults = {
        let suite = "com.sameerbajaj.agy-usage-stats.muse-test.\(ProcessInfo.processInfo.processIdentifier)"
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
            if clearCookie {
                cachedAutoCookie = nil
            }
        }
    }

    public static func savePersistedQuota(_ info: MuseQuotaInfo, userDefaults: UserDefaults = defaultStore) {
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

    public static func loadPersistedQuota(userDefaults: UserDefaults = defaultStore, now: Date = Date()) -> MuseQuotaInfo? {
        if userDefaults === defaultStore {
            let cached: (loaded: Bool, quota: MuseQuotaInfo?) = lock.withLock {
                (hasLoadedDefaultPersistedQuota, cachedDefaultPersistedQuota)
            }
            if cached.loaded {
                return cached.quota?.normalizedForCurrentTime(now: now)
            }
            let decoded = userDefaults.data(forKey: persistedQuotaDefaultsKey)
                .flatMap { try? JSONDecoder().decode(MuseQuotaInfo.self, from: $0) }
            lock.withLock {
                cachedDefaultPersistedQuota = decoded
                hasLoadedDefaultPersistedQuota = true
            }
            return decoded?.normalizedForCurrentTime(now: now)
        }
        guard let data = userDefaults.data(forKey: persistedQuotaDefaultsKey),
              let decoded = try? JSONDecoder().decode(MuseQuotaInfo.self, from: data) else {
            return nil
        }
        return decoded.normalizedForCurrentTime(now: now)
    }

    public static func saveActionID(_ id: String?, userDefaults: UserDefaults = defaultStore) {
        if let id, !id.isEmpty {
            userDefaults.set(id, forKey: actionIDDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: actionIDDefaultsKey)
        }
    }

    public static func loadActionID(userDefaults: UserDefaults = defaultStore) -> String? {
        guard let raw = userDefaults.string(forKey: actionIDDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    public static func saveBrowserStore(_ store: String?, userDefaults: UserDefaults = defaultStore) {
        if let store = store?.trimmingCharacters(in: .whitespacesAndNewlines), !store.isEmpty {
            userDefaults.set(store, forKey: browserStoreDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: browserStoreDefaultsKey)
        }
    }

    public static func loadBrowserStore(userDefaults: UserDefaults = defaultStore) -> String? {
        guard let raw = userDefaults.string(forKey: browserStoreDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    /// True when the `Cookie` header contains a non-empty Muse session cookie (`hatch_sess`).
    /// Prevents probing half-signed-in browser profiles that only carry `hatch_native_auth_*` or `datr`.
    public static func hasMuseSessionCookie(_ cookieHeader: String) -> Bool {
        for part in cookieHeader.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if name == "hatch_sess" && !value.isEmpty {
                return true
            }
        }
        return false
    }

    /// Filters `agentcookie --json` records strictly using RFC 6265 domain & path scoping for `muse.ai`.
    /// Rejects subdomain cookies (e.g. `auth.muse.ai`) and lets host-only / longer-path cookies override.
    public static func buildScopedCookieHeader(fromJSON jsonData: Data, requestPath: String = "/") -> String? {
        let records: [GeminiWebQuotaService.AgentCookieRecord]
        if let direct = try? JSONDecoder().decode([GeminiWebQuotaService.AgentCookieRecord].self, from: jsonData) {
            records = direct
        } else if let wrapped = try? JSONDecoder().decode(AgentCookieEnvelope.self, from: jsonData) {
            records = wrapped.cookies
        } else {
            return nil
        }

        let normalizedReqPath = requestPath.isEmpty ? "/" : requestPath

        func domainRank(_ domain: String) -> Int? {
            switch domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case ".muse.ai":
                return 0
            case "muse.ai":
                return 1
            default:
                return nil
            }
        }

        func pathMatches(cookiePath rawPath: String?, reqPath: String) -> (matches: Bool, length: Int) {
            let trimmed = rawPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cp = trimmed.isEmpty ? "/" : trimmed
            if cp == "/" {
                return (true, 1)
            }
            if reqPath == cp {
                return (true, cp.count)
            }
            let prefix = cp.hasSuffix("/") ? cp : cp + "/"
            if reqPath.hasPrefix(prefix) {
                return (true, cp.count)
            }
            return (false, 0)
        }

        var matching: [(rank: Int, pathLen: Int, name: String, value: String)] = []
        for rec in records {
            let cleanName = rec.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty,
                  let rank = domainRank(rec.domain) else {
                continue
            }
            let pm = pathMatches(cookiePath: rec.path, reqPath: normalizedReqPath)
            guard pm.matches else { continue }
            matching.append((rank: rank, pathLen: pm.length, name: cleanName, value: rec.value))
        }

        guard !matching.isEmpty else { return nil }

        let sorted = matching.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.pathLen < rhs.pathLen
        }

        var orderedNames: [String] = []
        var valuesByName: [String: String] = [:]
        for item in sorted {
            if valuesByName[item.name] == nil {
                orderedNames.append(item.name)
            }
            valuesByName[item.name] = item.value
        }

        let pairs = orderedNames.compactMap { name -> String? in
            guard let val = valuesByName[name] else { return nil }
            return "\(name)=\(val)"
        }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    private struct AgentCookieEnvelope: Decodable {
        let cookies: [GeminiWebQuotaService.AgentCookieRecord]
    }

    public static func isSafeSameOriginRedirect(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host?.lowercased(), host == "muse.ai" else {
            return false
        }
        let path = url.path.lowercased()
        let authPrefixes = ["/login", "/signin", "/sign-in", "/auth", "/oauth", "/sso"]
        return !authPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") })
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

    // MARK: - Live Fetch Pipeline

    private static let sessionExpiredMessage = "Muse session expired. Sign in at muse.ai in Brave and refresh."
    private static let missingSessionMessage = "No muse.ai browser session found. Sign in at muse.ai in Brave (or paste a Cookie header in Settings)."

    public static func fetchUsage(
        forceRefresh: Bool = false,
        manualCookieHeader: String? = nil,
        userDefaults: UserDefaults = defaultStore
    ) async -> FetchResult {
        let now = Date()
        if !forceRefresh {
            let cached = lock.withLock { () -> FetchResult? in
                guard let entry = cachedFetch else { return nil }
                let ttl: TimeInterval = (entry.result.status == .connected) ? fetchCacheTTL : negativeFetchCacheTTL
                guard now.timeIntervalSince(entry.timestamp) < ttl else { return nil }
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

        if let manual = normalizeManualCookieHeader(manualCookieHeader) {
            let outcome = await executeSubscriptionFetch(cookie: manual, userDefaults: userDefaults, now: now)
            let res: FetchResult
            switch outcome {
            case .success(let quota):
                savePersistedQuota(quota, userDefaults: userDefaults)
                res = FetchResult(quota: quota, status: .connected)
            case .signedOut:
                res = FetchResult(quota: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
            case .failure(let message):
                res = FetchResult(quota: persistedFallback, status: .error(message))
            }
            cacheResult(res, at: Date())
            return res
        }

        let res = await fetchUsageUsingBrowserSession(
            forceRefresh: forceRefresh,
            persistedFallback: persistedFallback,
            userDefaults: userDefaults,
            now: now
        )
        cacheResult(res, at: Date())
        return res
    }

    /// Automatic browser-session path. Cookies are always resolved from ONE browser profile store at a time
    /// (`agentcookie cookies --domain muse.ai --store <browser/profile> --json`), preventing cross-profile
    /// cookie collisions while falling through to other valid `hatch_sess` stores if one store fails.
    private static func fetchUsageUsingBrowserSession(
        forceRefresh: Bool,
        persistedFallback: MuseQuotaInfo?,
        userDefaults: UserDefaults,
        now: Date
    ) async -> FetchResult {
        var triedHeaders: Set<String> = []
        var sawAnyCookie = false
        var sawSignedOut = false
        var lastErrorMessage: String? = nil

        // Warm path: reuse the last working cookie unless explicitly refreshed.
        if !forceRefresh {
            let cached = lock.withLock { () -> CachedCookie? in
                guard let entry = cachedAutoCookie,
                      now.timeIntervalSince(entry.timestamp) < autoCookieCacheTTL else {
                    return nil
                }
                return entry
            }
            if let cached {
                let outcome = await executeSubscriptionFetch(cookie: cached.header, userDefaults: userDefaults, now: now)
                switch outcome {
                case .success(let quota):
                    savePersistedQuota(quota, userDefaults: userDefaults)
                    return FetchResult(quota: quota, status: .connected)
                case .failure(let message):
                    // Clear stale cached cookie and fall through to verify fresh browser stores.
                    lock.withLock { cachedAutoCookie = nil }
                    triedHeaders.insert(cached.header)
                    sawAnyCookie = true
                    lastErrorMessage = message
                case .signedOut:
                    lock.withLock { cachedAutoCookie = nil }
                    triedHeaders.insert(cached.header)
                    sawAnyCookie = true
                    sawSignedOut = true
                }
            }
        }

        guard let executable = findAgentCookieBinary() else {
            return FetchResult(quota: persistedFallback, status: .missingSession(missingSessionMessage))
        }

        let persistedStore = loadBrowserStore(userDefaults: userDefaults)
        let stores = await listAgentCookieStores(executable: executable)

        var candidates: [String?] = [nil]
        if !stores.isEmpty {
            let preferred = forceRefresh ? nil : persistedStore
            candidates = GeminiWebQuotaService.prioritizeBrowserStores(stores, preferredStore: preferred).map { Optional($0) } + [nil]
        }

        for candidateStore in candidates {
            guard let header = await fetchCookieHeader(executable: executable, store: candidateStore),
                  !header.isEmpty else {
                continue
            }
            if candidateStore != nil && !hasMuseSessionCookie(header) {
                continue
            }
            if !triedHeaders.insert(header).inserted {
                continue
            }
            sawAnyCookie = true

            let outcome = await executeSubscriptionFetch(cookie: header, userDefaults: userDefaults, now: now)
            switch outcome {
            case .success(let quota):
                lock.withLock {
                    cachedAutoCookie = CachedCookie(header: header, store: candidateStore, timestamp: Date())
                }
                if let candidateStore {
                    saveBrowserStore(candidateStore, userDefaults: userDefaults)
                }
                savePersistedQuota(quota, userDefaults: userDefaults)
                return FetchResult(quota: quota, status: .connected)

            case .signedOut:
                sawSignedOut = true
                continue

            case .failure(let message):
                // Record error, but keep probing other stores that carry a valid hatch_sess.
                lastErrorMessage = message
                continue
            }
        }

        if let lastErrorMessage {
            return FetchResult(quota: persistedFallback, status: .error(lastErrorMessage))
        }
        if sawSignedOut || sawAnyCookie {
            return FetchResult(quota: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
        }
        return FetchResult(quota: persistedFallback, status: .missingSession(missingSessionMessage))
    }

    private enum InternalOutcome {
        case success(MuseQuotaInfo)
        case signedOut
        case failure(String)
    }

    private static func executeSubscriptionFetch(
        cookie: String,
        userDefaults: UserDefaults,
        now: Date
    ) async -> InternalOutcome {
        // 1. Fast warm path: try cached Next-Action ID (and seed ID if different).
        var warmIDs: [String] = []
        if let saved = loadActionID(userDefaults: userDefaults) {
            warmIDs.append(saved)
        }
        if !warmIDs.contains(defaultSeedActionID) {
            warmIDs.append(defaultSeedActionID)
        }

        var lastWarmError: String? = nil
        var shouldRediscover = false

        for actionID in warmIDs {
            guard let resp = await postSubscriptionAction(cookie: cookie, actionID: actionID) else {
                lastWarmError = "Network request to muse.ai failed."
                continue
            }
            if isSignedOut(resp) {
                return .signedOut
            }
            if resp.status == 200, let parsed = parseFlightResponse(resp.body, now: now) {
                saveActionID(actionID, userDefaults: userDefaults)
                return .success(parsed)
            }
            if needsActionRediscovery(resp) {
                shouldRediscover = true
            } else {
                lastWarmError = "muse.ai returned HTTP \(resp.status)."
            }
        }

        // If network itself was unreachable on every warm attempt, don't burn time scanning chunks.
        if !shouldRediscover, let lastWarmError, lastWarmError == "Network request to muse.ai failed." {
            return .failure(lastWarmError)
        }

        // 2. Self-healing rediscovery across live muse.ai chunks (handles any Vercel redeploy).
        saveActionID(nil, userDefaults: userDefaults)
        let discovery = await discoverActionCandidates(cookie: cookie)
        switch discovery {
        case .signedOut:
            return .signedOut
        case .error(let msg):
            return .failure(msg)
        case .candidates(let candidates):
            guard !candidates.isEmpty else {
                return .failure(lastWarmError ?? "Could not find muse.ai subscription action. muse.ai may have updated — retry in a moment.")
            }

            var triedIDs = Set(warmIDs)
            var lastStatusError: String? = nil
            for candidate in candidates {
                guard triedIDs.insert(candidate.id).inserted else { continue }
                guard let freshResp = await postSubscriptionAction(cookie: cookie, actionID: candidate.id) else {
                    lastStatusError = "Network request to muse.ai failed."
                    continue
                }
                if isSignedOut(freshResp) {
                    return .signedOut
                }
                if freshResp.status == 200, let parsed = parseFlightResponse(freshResp.body, now: now) {
                    saveActionID(candidate.id, userDefaults: userDefaults)
                    return .success(parsed)
                }
                lastStatusError = freshResp.status == 200
                    ? "Unexpected muse.ai response format."
                    : "muse.ai returned HTTP \(freshResp.status) after action rediscovery."
            }
            return .failure(lastStatusError ?? lastWarmError ?? "Could not verify muse.ai subscription action.")
        }
    }

    private static func cacheResult(_ result: FetchResult, at date: Date) {
        lock.withLock {
            cachedFetch = CachedFetch(result: result, timestamp: date)
        }
    }

    // MARK: - HTTP & Self-Healing Next.js Action Discovery

    private struct HTTPResult {
        let status: Int
        let location: String?
        let body: String
    }

    private static func isSignedOut(_ r: HTTPResult) -> Bool {
        if r.status == 401 || r.status == 403 {
            return true
        }
        if let loc = r.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
            let lower = loc.lowercased()
            if lower.contains("auth.muse.ai")
                || lower.contains("facebook.com")
                || lower.contains("/login")
                || lower.contains("/signin")
                || lower.contains("/oauth") {
                return true
            }
        }
        return false
    }

    /// Any non-signed-out error or unparseable 200 Flight payload warrants checking for a fresh Next-Action ID.
    /// Next.js / Vercel redeploys can return 400, 404, 405, 409, 422, 500 ("Failed to find Server Action"),
    /// or a 200 RSC error frame when an action hash is rotated.
    public static func needsActionRediscovery(status: Int, body: String = "", location: String? = nil) -> Bool {
        let r = HTTPResult(status: status, location: location, body: body)
        return needsActionRediscovery(r)
    }

    private static func needsActionRediscovery(_ r: HTTPResult) -> Bool {
        if isSignedOut(r) {
            return false
        }
        switch r.status {
        case 200, 400, 404, 405, 409, 422, 500:
            return true
        default:
            return r.body.localizedCaseInsensitiveContains("Server Action")
        }
    }

    private static func postSubscriptionAction(cookie: String, actionID: String) async -> HTTPResult? {
        guard let url = URL(string: "\(origin)/") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data("[{\"includeAgreement\":true}]".utf8)
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue("text/x-component", forHTTPHeaderField: "Accept")
        req.setValue(actionID, forHTTPHeaderField: "Next-Action")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        req.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
        req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        req.setValue("text/plain;charset=UTF-8", forHTTPHeaderField: "Content-Type")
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

    private static func getURL(_ urlString: String, cookie: String?, accept: String) async -> HTTPResult? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if let cookie {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        req.setValue(accept, forHTTPHeaderField: "Accept")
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

    private enum DiscoveryResult {
        case candidates([ActionCandidate])
        case signedOut
        case error(String)
    }

    /// Multi-stage streaming discovery with zero arbitrary chunk-count or combined-JS byte caps:
    /// 1. Scans ALL chunks from `GET /` in tail-first order (app feature chunks are emitted after
    ///    framework/vendor chunks in Next.js SSR HTML, finding `fetchSubscriptionAction` in ~1 batch).
    /// 2. While streaming chunks, records compact lazy-loader metadata (never retaining multi-MB JS)
    ///    so if the action moves into a lazy Settings/Subscription chunk, Stage 2 resolves it via
    ///    priority lazy chunks first, then all remaining lazy chunks.
    /// 3. Falls back to secondary routes (`/subscriptions`, `/settings`) if `/` did not yield an exact match.
    private static func discoverActionCandidates(cookie: String) async -> DiscoveryResult {
        var scannedPaths: Set<String> = []
        var fallbackCandidates: [ActionCandidate] = []
        var seenCandidateIDs: Set<String> = []

        func recordCandidates(_ found: [ActionCandidate]) -> ActionCandidate? {
            for candidate in found {
                if candidate.isExactMatch {
                    return candidate
                }
                if seenCandidateIDs.insert(candidate.id).inserted {
                    fallbackCandidates.append(candidate)
                }
            }
            return nil
        }

        let routes = ["/", "/subscriptions", "/settings"]
        var primaryReachError: String? = nil

        for (routeIdx, route) in routes.enumerated() {
            guard let page = await getURL("\(origin)\(route)", cookie: cookie, accept: "text/html") else {
                if routeIdx == 0 {
                    primaryReachError = "Could not reach muse.ai."
                }
                continue
            }
            if isSignedOut(page) {
                if routeIdx == 0 {
                    return .signedOut
                }
                continue
            }
            guard page.status == 200 else {
                if routeIdx == 0 {
                    primaryReachError = "muse.ai returned HTTP \(page.status)."
                }
                continue
            }

            // Check inline HTML/RSC scripts first (costs 0 network requests).
            if let exact = recordCandidates(extractActionCandidates(from: page.body)) {
                return .candidates([exact] + fallbackCandidates)
            }

            // Stage 1: Scan ALL unique chunks on this route, tail-first so app bundles hit immediately.
            let routePaths = prioritizedScanOrder(extractChunkPaths(from: page.body))
                .filter { scannedPaths.insert($0).inserted }

            var priorityModuleIDs: Set<String> = []
            var moduleChunkMap: [String: [String]] = [:]
            var priorityLazyPaths: [String] = []
            var allLazyPaths: [String] = []
            var seenLazyPaths: Set<String> = []

            var idx = 0
            while idx < routePaths.count {
                let end = min(routePaths.count, idx + chunkFetchBatchSize)
                let batch = Array(routePaths[idx..<end])
                idx = end

                let bodies = await fetchChunksConcurrently(paths: batch)
                for body in bodies where !body.isEmpty {
                    if let exact = recordCandidates(extractActionCandidates(from: body)) {
                        return .candidates([exact] + fallbackCandidates)
                    }

                    // Extract compact lazy-chunk graph metadata without accumulating raw JS in memory.
                    for modID in extractRelevantLazyModuleIDs(from: body) {
                        priorityModuleIDs.insert(modID)
                    }
                    let loaders = extractAllModuleChunkMappings(from: body)
                    for (modID, paths) in loaders {
                        var merged = moduleChunkMap[modID] ?? []
                        for p in paths where !merged.contains(p) {
                            merged.append(p)
                        }
                        moduleChunkMap[modID] = merged
                    }

                    let mentionsDomain = body.contains("Subscription")
                        || body.contains("subscription")
                        || body.contains("HatchSettings")
                        || body.contains("preloadHatchSettingsData")
                        || body.contains("percentUsed")
                        || body.contains("quotaStatus")
                    for lazyPath in extractChunkPaths(from: body) {
                        guard !scannedPaths.contains(lazyPath) else { continue }
                        if mentionsDomain && !priorityLazyPaths.contains(lazyPath) {
                            priorityLazyPaths.append(lazyPath)
                        }
                        if seenLazyPaths.insert(lazyPath).inserted {
                            allLazyPaths.append(lazyPath)
                        }
                    }
                }
            }

            // Stage 2: Priority lazy chunks (linked from relevant Settings/Subscription modules first).
            var orderedLazy: [String] = []
            var queuedLazy: Set<String> = []
            for modID in priorityModuleIDs {
                for p in (moduleChunkMap[modID] ?? []) where !scannedPaths.contains(p) && queuedLazy.insert(p).inserted {
                    orderedLazy.append(p)
                }
            }
            for p in priorityLazyPaths where !scannedPaths.contains(p) && queuedLazy.insert(p).inserted {
                orderedLazy.append(p)
            }
            for p in allLazyPaths where !scannedPaths.contains(p) && queuedLazy.insert(p).inserted {
                orderedLazy.append(p)
            }

            let lazyToScan = Array(orderedLazy.prefix(maxLazyChunksToScan))
            var lIdx = 0
            while lIdx < lazyToScan.count {
                let lEnd = min(lazyToScan.count, lIdx + chunkFetchBatchSize)
                let lBatch = Array(lazyToScan[lIdx..<lEnd]).filter { scannedPaths.insert($0).inserted }
                lIdx = lEnd
                guard !lBatch.isEmpty else { continue }

                let lBodies = await fetchChunksConcurrently(paths: lBatch)
                for lBody in lBodies where !lBody.isEmpty {
                    if let exact = recordCandidates(extractActionCandidates(from: lBody)) {
                        return .candidates([exact] + fallbackCandidates)
                    }
                }
            }

            // If primary route already found fallback candidates, return them rather than stalling on extra routes.
            if !fallbackCandidates.isEmpty {
                return .candidates(fallbackCandidates)
            }
        }

        if let primaryReachError {
            return .error(primaryReachError)
        }
        return .candidates(fallbackCandidates)
    }

    private static func fetchChunksConcurrently(paths: [String]) async -> [String] {
        await withTaskGroup(of: (Int, String).self) { group in
            for (index, path) in paths.enumerated() {
                group.addTask {
                    // Static chunks receive no session cookies.
                    let resp = await getURL("\(origin)\(path)", cookie: nil, accept: "*/*")
                    return (index, resp?.status == 200 ? (resp?.body ?? "") : "")
                }
            }
            var ordered = Array(repeating: "", count: paths.count)
            for await (index, body) in group {
                ordered[index] = body
            }
            return ordered
        }
    }

    // MARK: - Pure Regex, Chunk Graph & Flight Parsers (Unit-Tested)

    /// Reverses Next.js HTML chunk order so app feature chunks (emitted at the tail after
    /// framework/runtime/vendor chunks) are scanned in the very first batch.
    public static func prioritizedScanOrder(_ paths: [String]) -> [String] {
        Array(paths.reversed())
    }

    public static func extractChunkPaths(from text: String) -> [String] {
        let pattern = #"static/(?:immutable/)?chunks/[\w~./-]+\.js"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var seen: Set<String> = []
        var result: [String] = []
        for match in matches {
            let sub = nsText.substring(with: match.range)
            let path = "/_next/\(sub)"
            if seen.insert(path).inserted {
                result.append(path)
            }
        }
        return result
    }

    /// Extracts Next.js Server Action candidates from JS text, prioritizing exact `fetchSubscriptionAction`
    /// and falling back to any subscription/usage/quota read action reference.
    public static func extractActionCandidates(from jsText: String) -> [ActionCandidate] {
        // Fast pre-filter before running regexes over large bundles.
        guard jsText.contains("fetchSubscriptionAction")
            || jsText.contains("createServerReference") else {
            return []
        }

        let exactPattern = #"["']([0-9a-f]{40,})["'][^"']{0,320}["'](fetchSubscriptionAction)["']"#
        let broadPattern = #"["']([0-9a-f]{40,})["'][^"']{0,320}["']((?:fetch|get|load)[A-Za-z0-9_]*(?:Subscription|Usage|Quota)[A-Za-z0-9_]*)["']"#

        var exact: [ActionCandidate] = []
        var fallback: [ActionCandidate] = []
        var seenIDs: Set<String> = []
        let nsText = jsText as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        if let exactRegex = try? NSRegularExpression(pattern: exactPattern) {
            for match in exactRegex.matches(in: jsText, range: fullRange) where match.numberOfRanges > 2 {
                let id = nsText.substring(with: match.range(at: 1))
                let name = nsText.substring(with: match.range(at: 2))
                if seenIDs.insert(id).inserted {
                    exact.append(ActionCandidate(id: id, name: name, isExactMatch: true))
                }
            }
        }

        if let broadRegex = try? NSRegularExpression(pattern: broadPattern, options: [.caseInsensitive]) {
            for match in broadRegex.matches(in: jsText, range: fullRange) where match.numberOfRanges > 2 {
                let id = nsText.substring(with: match.range(at: 1))
                let name = nsText.substring(with: match.range(at: 2))
                if seenIDs.insert(id).inserted {
                    fallback.append(ActionCandidate(id: id, name: name, isExactMatch: name == "fetchSubscriptionAction"))
                }
            }
        }

        return exact + fallback
    }

    public static func extractActionID(from jsText: String) -> String? {
        extractActionCandidates(from: jsText).first?.id
    }

    /// Finds lazy-loaded module IDs referenced near Settings/Subscription/Billing/Usage loaders,
    /// handling both `.A(id).then(...)` and `await x.A(id)` patterns.
    public static func extractRelevantLazyModuleIDs(from jsText: String) -> [String] {
        guard jsText.contains(".A(") else { return [] }
        let patterns = [
            #"\.A\((\d+)\)\.then\([^;]{0,160}(?:Settings|Subscription|Billing|Usage|Quota|HatchSettings)"#,
            #"(?:Settings|Subscription|Billing|Usage|Quota|HatchSettings)[^;]{0,120}?await\s+[\w$]+\.A\((\d+)\)"#
        ]
        var seen: Set<String> = []
        var result: [String] = []
        let nsText = jsText as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: jsText, range: fullRange) where match.numberOfRanges > 1 {
                let id = nsText.substring(with: match.range(at: 1))
                if seen.insert(id).inserted {
                    result.append(id)
                }
            }
        }
        return result
    }

    public static func extractSettingsLoaderModuleID(from jsText: String) -> String? {
        extractRelevantLazyModuleIDs(from: jsText).first
    }

    /// Extracts all Turbopack/webpack `moduleId -> [chunkPaths]` lazy loader entries from a bundle.
    public static func extractAllModuleChunkMappings(from jsText: String) -> [String: [String]] {
        guard jsText.contains("Promise.all([") else { return [:] }
        let pattern = #"[,{\[](\d+),[\w$]+=>\{[\w$]+\.v\([\w$]+=>Promise\.all\(\[([^\]]*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let nsText = jsText as NSString
        let matches = regex.matches(in: jsText, range: NSRange(location: 0, length: nsText.length))
        var map: [String: [String]] = [:]
        for match in matches where match.numberOfRanges > 2 {
            let modID = nsText.substring(with: match.range(at: 1))
            let arrayContents = nsText.substring(with: match.range(at: 2))
            let chunks = extractChunkPaths(from: arrayContents)
            if !chunks.isEmpty {
                var existing = map[modID] ?? []
                for c in chunks where !existing.contains(c) {
                    existing.append(c)
                }
                map[modID] = existing
            }
        }
        return map
    }

    public static func extractSettingsLoaderChunkList(moduleId: String, from jsText: String) -> [String] {
        extractAllModuleChunkMappings(from: jsText)[moduleId] ?? []
    }

    public static func parseFlightResponse(_ body: String, now: Date = Date()) -> MuseQuotaInfo? {
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let prefix = line[..<colonIdx]
            guard !prefix.isEmpty, prefix.allSatisfy({ $0.isHexDigit }) else { continue }
            let jsonStart = line.index(after: colonIdx)
            let jsonSlice = line[jsonStart...]
            guard jsonSlice.first == "{",
                  let data = jsonSlice.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let parsed = parseSubscriptionEnvelope(obj, now: now) {
                return parsed
            }
        }
        return nil
    }

    private static func parseSubscriptionEnvelope(_ obj: [String: Any], now: Date) -> MuseQuotaInfo? {
        if let success = obj["success"] as? Bool, !success {
            return nil
        }

        let sub: [String: Any]?
        if let direct = obj["subscription"] as? [String: Any] {
            sub = direct
        } else if let dataObj = obj["data"] as? [String: Any],
                  let nested = dataObj["subscription"] as? [String: Any] {
            sub = nested
        } else if obj["usage"] is [String: Any] && (obj["tier"] is [String: Any] || obj["subscriptionType"] is String) {
            sub = obj
        } else {
            sub = nil
        }

        guard let sub,
              let usage = sub["usage"] as? [String: Any],
              let percentUsed = parseDouble(usage["percentUsed"]) else {
            return nil
        }

        let tier = sub["tier"] as? [String: Any]
        let planName = (tier?["name"] as? String)
            ?? (sub["usageRowLabel"] as? String)
            ?? "Muse"
        let subscriptionType = (sub["subscriptionType"] as? String) ?? "FREE"

        let resetsAt = parseEpochDate(usage["resetsAt"])
        let agreement = sub["agreement"] as? [String: Any]
        let renewsAt = parseEpochDate(agreement?["currentPeriodEndTime"])

        let topupBalance = parseDouble(sub["topupBalance"])
        let topupTotal = parseDouble(sub["topupTotal"])

        return MuseQuotaInfo(
            planName: planName,
            subscriptionType: subscriptionType,
            percentUsed: min(100.0, max(0.0, percentUsed)),
            resetsAt: resetsAt,
            statusSubtitle: sub["statusSubtitle"] as? String,
            usageRowLabel: sub["usageRowLabel"] as? String,
            usageRowValueLabel: sub["usageRowValueLabel"] as? String,
            quotaStatus: usage["quotaStatus"] as? String,
            topupRowLabel: sub["topupRowLabel"] as? String,
            topupRowValueLabel: sub["topupRowValueLabel"] as? String,
            topupBalance: topupBalance,
            topupTotal: topupTotal,
            renewsAt: renewsAt,
            lastUpdated: now
        )
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = value as? String {
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func parseEpochDate(_ value: Any?) -> Date? {
        guard let raw = parseDouble(value), raw > 0 else { return nil }
        // Support both Unix epoch seconds (e.g. 1798650421) and milliseconds (e.g. 1798650421000).
        let seconds = raw > 100_000_000_000 ? (raw / 1000.0) : raw
        return Date(timeIntervalSince1970: seconds)
    }

    // MARK: - Automatic Browser Cookie Resolution (`agentcookie`)

    private static func listAgentCookieStores(executable: String) async -> [String] {
        guard let data = await runAgentCookieProcessData(executablePath: executable, arguments: ["stores"]),
              let raw = String(data: data, encoding: .utf8) else {
            return []
        }
        return GeminiWebQuotaService.parseAgentCookieStores(raw)
    }

    private static func fetchCookieHeader(executable: String, store: String?) async -> String? {
        var args = ["cookies", "--domain", "muse.ai"]
        if let store, !store.isEmpty {
            args.append(contentsOf: ["--store", store])
        }

        // Prefer strict RFC 6265 JSON scoping (rejects auth.muse.ai / subdomain collisions).
        if let jsonData = await runAgentCookieProcessData(executablePath: executable, arguments: args + ["--json"]),
           let scoped = buildScopedCookieHeader(fromJSON: jsonData, requestPath: "/") {
            return scoped
        }

        // Fallback to plain-text output for older `agentcookie` builds without `--json`.
        guard let rawData = await runAgentCookieProcessData(executablePath: executable, arguments: args),
              let raw = String(data: rawData, encoding: .utf8) else {
            return nil
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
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

    private static func runAgentCookieProcessData(executablePath: String, arguments: [String]) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executablePath)
                proc.arguments = arguments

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

                guard proc.terminationStatus == 0, !data.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }
}
