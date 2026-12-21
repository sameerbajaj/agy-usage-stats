//
//  GeminiWebQuotaService.swift
//  agy-usage-stats
//
//  Fetches live 5-hour and weekly compute-based usage limits from Gemini Web
//  (https://gemini.google.com/usage) via Gemini Web's UsagePageQuery GraphQL endpoint
//  (`/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery`), with automatic
//  XSRF token acquisition (`/_/BardChatUi/graphql/xsrfToken` or WIZ_global_data `SNlM0e`),
//  automatic querySignature rediscovery from gstatic JS islands, fixed `qpEbW` fallback,
//  and strict RFC 6265 scoped browser session cookie resolution via `agentcookie`.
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

    public struct MultiFetchResult: Equatable, Sendable {
        public let accounts: [GeminiWebQuotaInfo]
        public let status: GeminiWebFetchStatus

        public init(accounts: [GeminiWebQuotaInfo], status: GeminiWebFetchStatus) {
            self.accounts = accounts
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

    public struct AgentCookieRecord: Decodable, Equatable, Sendable {
        public let name: String
        public let value: String
        public let domain: String
        public let path: String?
        public let secure: Bool?

        public init(
            name: String,
            value: String,
            domain: String,
            path: String? = "/",
            secure: Bool? = true
        ) {
            self.name = name
            self.value = value
            self.domain = domain
            self.path = path
            self.secure = secure
        }
    }

    public enum GraphQLParseOutcome: Equatable, Sendable {
        case quota(GeminiWebQuotaInfo)
        case signedOut
        case needsSignatureRediscovery
        case unavailable(String)
        case invalidFormat
    }

    private struct CachedFetch {
        let result: MultiFetchResult
        let timestamp: Date
    }

    private struct CachedCookie {
        let header: String
        let store: String?
        let timestamp: Date
    }

    private struct CachedTokens {
        let tokens: PageTokens
        let timestamp: Date
    }

    private struct CachedXsrf {
        let token: String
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
            // preserving Cookie header, and block cross-host redirects to accounts.google.com / consent.
            if let host = request.url?.host?.lowercased(), host == "gemini.google.com" {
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

    private static let origin = "https://gemini.google.com"
    private static let rpcId = "qpEbW"
    private static let defaultSeedQuerySignature = "2/5lDNmBrHIZkSoin7wYb4bP/STTnKMgWgTsrorauoKeg="
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"

    private static let persistedQuotaDefaultsKey = "agy_lastKnownGeminiWebQuota"
    private static let persistedAccountsDefaultsKey = "agy_lastKnownGeminiWebAccounts"
    private static let querySignatureDefaultsKey = "agy_geminiWebQuerySignature"
    private static let browserStoreDefaultsKey = "agy_geminiWebBrowserStore"
    private static let persistedCostLedgerDefaultsKey = "agy_geminiWebCostLedger"
    private static let persistedCostLedgersByKeyDefaultsKey = "agy_geminiWebCostLedgersByEmail"

    private static let fetchCacheTTL: TimeInterval = 60.0
    private static let negativeFetchCacheTTL: TimeInterval = 15.0
    private static let autoCookieCacheTTL: TimeInterval = 1800.0 // 30 minutes
    private static let pageTokensCacheTTL: TimeInterval = 900.0  // 15 minutes

    private static let lock = NSLock()
    private static var cachedFetch: CachedFetch? = nil
    private static var cachedAutoCookie: CachedCookie? = nil
    private static var cachedPageTokens: CachedTokens? = nil
    private static var cachedXsrfToken: CachedXsrf? = nil
    private static var cachedAccountEmail: String? = nil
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
            cachedXsrfToken = nil
            if clearCookie {
                cachedAutoCookie = nil
                cachedAccountEmail = nil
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

    public static func saveQuerySignature(_ signature: String?, userDefaults: UserDefaults = defaultStore) {
        if let signature, !signature.isEmpty {
            userDefaults.set(signature, forKey: querySignatureDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: querySignatureDefaultsKey)
        }
    }

    public static func loadQuerySignature(userDefaults: UserDefaults = defaultStore) -> String? {
        guard let raw = userDefaults.string(forKey: querySignatureDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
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
        guard let raw = userDefaults.string(forKey: browserStoreDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    /// Parses `agentcookie stores` stdout: one `browser/profile` per line, trimmed, de-duplicated, order preserved.
    public static func parseAgentCookieStores(_ output: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if seen.insert(line).inserted {
                result.append(line)
            }
        }
        return result
    }

    /// Orders browser profile stores for session probing: preferred (last working) store first, then Brave,
    /// then Chrome, then any other `*/Default`, then the rest. Guest/System profiles are dropped.
    public static func prioritizeBrowserStores(_ stores: [String], preferredStore: String? = nil) -> [String] {
        let preferred = preferredStore?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let preferredKey = (preferred?.isEmpty == false) ? preferred : nil

        var seen: Set<String> = []
        var unique: [String] = []
        for raw in stores {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                unique.append(trimmed)
            }
        }

        let filtered = unique.filter { store in
            let lower = store.lowercased()
            guard let slash = lower.firstIndex(of: "/") else { return true }
            let profile = String(lower[lower.index(after: slash)...])
            return profile != "guest profile" && profile != "system profile"
        }

        func rank(_ store: String) -> Int {
            let lower = store.lowercased()
            if let preferredKey, lower == preferredKey { return 0 }
            if lower == "brave/default" { return 1 }
            if lower.hasPrefix("brave/") { return 2 }
            if lower == "chrome/default" { return 3 }
            if lower.hasPrefix("chrome/") { return 4 }
            if lower.hasSuffix("/default") { return 5 }
            return 6
        }

        return filtered.enumerated().sorted { lhs, rhs in
            let lr = rank(lhs.element)
            let rr = rank(rhs.element)
            if lr != rr { return lr < rr }
            let cmp = lhs.element.localizedStandardCompare(rhs.element)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map { $0.element }
    }

    /// True when the `Cookie` header carries at least one non-empty Google account auth cookie.
    public static func hasGoogleAuthCookie(_ cookieHeader: String) -> Bool {
        let authNames: Set<String> = [
            "SID", "__Secure-1PSID", "__Secure-3PSID", "SSID", "SAPISID",
            "__Secure-1PAPISID", "__Secure-3PAPISID"
        ]
        for part in cookieHeader.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if authNames.contains(name) && !value.isEmpty {
                return true
            }
        }
        return false
    }

    public static func authUserPrefix(_ index: Int?) -> String {
        guard let index, index >= 0 else { return "" }
        return "/u/\(index)"
    }

    public static func savePersistedAccounts(_ accounts: [GeminiWebQuotaInfo], userDefaults: UserDefaults = defaultStore) {
        let sorted = accounts.sorted { ($0.authUserIndex ?? 0) < ($1.authUserIndex ?? 0) }
        if let first = sorted.first {
            savePersistedQuota(first, userDefaults: userDefaults)
        }
        if let data = try? JSONEncoder().encode(sorted) {
            userDefaults.set(data, forKey: persistedAccountsDefaultsKey)
        }
    }

    public static func loadPersistedAccounts(userDefaults: UserDefaults = defaultStore, now: Date = Date()) -> [GeminiWebQuotaInfo] {
        if let data = userDefaults.data(forKey: persistedAccountsDefaultsKey),
           let decoded = try? JSONDecoder().decode([GeminiWebQuotaInfo].self, from: data),
           !decoded.isEmpty {
            return decoded.map { $0.normalizedForCurrentTime(now: now) }
                .sorted { ($0.authUserIndex ?? 0) < ($1.authUserIndex ?? 0) }
        }
        if let single = loadPersistedQuota(userDefaults: userDefaults, now: now) {
            return [single]
        }
        return []
    }

    public static func saveCostLedger(_ ledger: GeminiWebCostLedger, userDefaults: UserDefaults = defaultStore) {
        if let data = try? JSONEncoder().encode(ledger) {
            userDefaults.set(data, forKey: persistedCostLedgerDefaultsKey)
        }
    }

    public static func loadCostLedger(userDefaults: UserDefaults = defaultStore) -> GeminiWebCostLedger {
        guard let data = userDefaults.data(forKey: persistedCostLedgerDefaultsKey),
              let decoded = try? JSONDecoder().decode(GeminiWebCostLedger.self, from: data) else {
            return .empty
        }
        return decoded
    }

    public static func saveCostLedgersByAccount(_ ledgers: [String: GeminiWebCostLedger], userDefaults: UserDefaults = defaultStore) {
        if let data = try? JSONEncoder().encode(ledgers) {
            userDefaults.set(data, forKey: persistedCostLedgersByKeyDefaultsKey)
        }
    }

    public static func loadCostLedgersByAccount(userDefaults: UserDefaults = defaultStore) -> [String: GeminiWebCostLedger] {
        if let data = userDefaults.data(forKey: persistedCostLedgersByKeyDefaultsKey),
           let decoded = try? JSONDecoder().decode([String: GeminiWebCostLedger].self, from: data) {
            return decoded
        }
        // Seamless one-time migration from the legacy single-account ledger key.
        let legacy = loadCostLedger(userDefaults: userDefaults)
        if legacy.sampleCount > 0, let key = legacy.lastAccountKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !key.isEmpty {
            return [key: legacy]
        }
        return [:]
    }

    public static func clearCostLedger(userDefaults: UserDefaults = defaultStore) {
        userDefaults.removeObject(forKey: persistedCostLedgerDefaultsKey)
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

    /// Filters `agentcookie --json` records strictly using RFC 6265 domain & path scoping for `gemini.google.com`.
    public static func buildScopedCookieHeader(fromJSON jsonData: Data, requestPath: String = "/") -> String? {
        guard let records = try? JSONDecoder().decode([AgentCookieRecord].self, from: jsonData) else {
            return nil
        }
        let normalizedReqPath = requestPath.isEmpty ? "/" : requestPath

        func domainRank(_ domain: String) -> Int? {
            switch domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case ".google.com", "google.com":
                return 0
            case ".gemini.google.com":
                return 1
            case "gemini.google.com":
                return 2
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

        // Sort so less-specific cookies come first and more-specific (host/path) cookies override.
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
        let multi = await fetchAllAccounts(
            forceRefresh: forceRefresh,
            manualCookieHeader: manualCookieHeader,
            userDefaults: userDefaults
        )
        return FetchResult(quota: multi.accounts.first, status: multi.status)
    }

    /// Discovers and fetches every signed-in Google multi-login slot (`/u/0`, `/u/1`, ...)
    /// that exposes Gemini Web usage limits (`canSeeUsageLimits == true`).
    public static func fetchAllAccounts(
        forceRefresh: Bool = false,
        manualCookieHeader: String? = nil,
        maxAuthUsers: Int = 5,
        userDefaults: UserDefaults = defaultStore
    ) async -> MultiFetchResult {
        let now = Date()
        if !forceRefresh {
            let cached = lock.withLock { () -> MultiFetchResult? in
                guard let entry = cachedFetch else { return nil }
                let ttl: TimeInterval = (entry.result.status == .connected) ? fetchCacheTTL : negativeFetchCacheTTL
                guard now.timeIntervalSince(entry.timestamp) < ttl else { return nil }
                return entry.result
            }
            if let cached {
                return MultiFetchResult(
                    accounts: cached.accounts.map { $0.normalizedForCurrentTime(now: now) },
                    status: cached.status
                )
            }
        }

        let persistedFallback = loadPersistedAccounts(userDefaults: userDefaults, now: now)

        if let manual = normalizeManualCookieHeader(manualCookieHeader) {
            let res = await fetchAllAuthUsers(
                cookie: manual,
                maxAuthUsers: maxAuthUsers,
                persistedFallback: persistedFallback,
                userDefaults: userDefaults
            )
            if !res.accounts.isEmpty && res.status == .connected {
                savePersistedAccounts(res.accounts, userDefaults: userDefaults)
            }
            cacheResult(res, at: Date())
            return res
        }

        let res = await fetchAllAccountsUsingBrowserSession(
            forceRefresh: forceRefresh,
            maxAuthUsers: maxAuthUsers,
            persistedFallback: persistedFallback,
            userDefaults: userDefaults,
            now: now
        )
        cacheResult(res, at: Date())
        return res
    }

    private static let sessionExpiredMessage = "Gemini Web session expired. Sign in at gemini.google.com in Brave and refresh."
    private static let missingSessionMessage = "No gemini.google.com browser session found. Sign in at gemini.google.com in Brave (or paste a Cookie header in Settings)."

    /// Automatic browser-session path. Cookies are always resolved from ONE browser profile store at a time
    /// (`agentcookie cookies --store <browser/profile>`), because the default union across Brave/Chrome/Ardia
    /// profiles mixes incompatible Google sessions and makes gemini.google.com reject the request.
    private static func fetchAllAccountsUsingBrowserSession(
        forceRefresh: Bool,
        maxAuthUsers: Int,
        persistedFallback: [GeminiWebQuotaInfo],
        userDefaults: UserDefaults,
        now: Date
    ) async -> MultiFetchResult {
        var triedHeaders: Set<String> = []
        var sawAnyCookie = false
        var sawSignedOut = false

        // Warm path: reuse the last working cookie without touching agentcookie.
        if !forceRefresh {
            let cached = lock.withLock { () -> CachedCookie? in
                guard let entry = cachedAutoCookie,
                      now.timeIntervalSince(entry.timestamp) < autoCookieCacheTTL else {
                    return nil
                }
                return entry
            }
            if let cached {
                let res = await fetchAllAuthUsers(
                    cookie: cached.header,
                    maxAuthUsers: maxAuthUsers,
                    persistedFallback: persistedFallback,
                    userDefaults: userDefaults
                )
                switch res.status {
                case .connected:
                    savePersistedAccounts(res.accounts, userDefaults: userDefaults)
                    return res
                case .error:
                    return res
                case .sessionExpired, .missingSession, .idle, .loading:
                    lock.withLock {
                        cachedPageTokens = nil
                        cachedXsrfToken = nil
                        cachedAutoCookie = nil
                        cachedAccountEmail = nil
                    }
                    triedHeaders.insert(cached.header)
                    sawAnyCookie = true
                    sawSignedOut = true
                }
            }
        }

        guard let executable = findAgentCookieBinary() else {
            return MultiFetchResult(accounts: persistedFallback, status: .missingSession(missingSessionMessage))
        }

        let persistedStore = loadBrowserStore(userDefaults: userDefaults)
        let stores = await listAgentCookieStores(executable: executable)

        var candidates: [String?] = [nil]
        if !stores.isEmpty {
            let preferred = forceRefresh ? nil : persistedStore
            candidates = prioritizeBrowserStores(stores, preferredStore: preferred).map { Optional($0) } + [nil]
        }

        for candidateStore in candidates {
            guard let header = await fetchScopedCookieHeader(executable: executable, store: candidateStore),
                  !header.isEmpty else {
                continue
            }
            if candidateStore != nil && !hasGoogleAuthCookie(header) {
                continue
            }
            if !triedHeaders.insert(header).inserted {
                continue
            }
            sawAnyCookie = true

            // Never leak tokens or account metadata from one profile into another.
            lock.withLock {
                cachedPageTokens = nil
                cachedXsrfToken = nil
                cachedAccountEmail = nil
            }

            let storeFallback = (candidateStore == nil || candidateStore == persistedStore)
                ? persistedFallback
                : []
            let res = await fetchAllAuthUsers(
                cookie: header,
                maxAuthUsers: maxAuthUsers,
                persistedFallback: storeFallback,
                userDefaults: userDefaults
            )
            switch res.status {
            case .connected:
                lock.withLock {
                    cachedAutoCookie = CachedCookie(header: header, store: candidateStore, timestamp: Date())
                }
                if let candidateStore {
                    saveBrowserStore(candidateStore, userDefaults: userDefaults)
                }
                savePersistedAccounts(res.accounts, userDefaults: userDefaults)
                return res

            case .sessionExpired, .missingSession:
                sawSignedOut = true
                lock.withLock {
                    cachedPageTokens = nil
                    cachedXsrfToken = nil
                    cachedAccountEmail = nil
                }
                continue

            case .error(let message):
                return MultiFetchResult(accounts: persistedFallback, status: .error(message))

            case .idle, .loading:
                continue
            }
        }

        if sawSignedOut || sawAnyCookie {
            return MultiFetchResult(accounts: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
        }
        return MultiFetchResult(accounts: persistedFallback, status: .missingSession(missingSessionMessage))
    }

    /// Probes `/u/0`, `/u/1`, ... sequentially inside a single browser store's cookie header.
    /// Stops as soon as Google wraps around (duplicate email) or returns signed-out.
    private static func fetchAllAuthUsers(
        cookie: String,
        maxAuthUsers: Int,
        persistedFallback: [GeminiWebQuotaInfo],
        userDefaults: UserDefaults
    ) async -> MultiFetchResult {
        var discovered: [GeminiWebQuotaInfo] = []
        var seenEmails: Set<String> = []
        var sawAnyValidSession = false
        var firstError: String? = nil
        var firstUnavailable: String? = nil

        let limit = max(1, min(maxAuthUsers, 8))
        for idx in 0..<limit {
            let tokenResult = await fetchPageTokens(cookie: cookie, authUserIndex: idx)
            guard case .tokens(let tokens, let html) = tokenResult else {
                switch tokenResult {
                case .signedOut:
                    if idx == 0 && !sawAnyValidSession {
                        return MultiFetchResult(accounts: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
                    }
                case .error(let msg):
                    if firstError == nil { firstError = msg }
                    if idx == 0 && !sawAnyValidSession {
                        return MultiFetchResult(accounts: persistedFallback, status: .error(msg))
                    }
                case .tokens:
                    break
                }
                break
            }

            let emailKey = tokens.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let emailKey, !emailKey.isEmpty {
                // Google redirects out-of-range `/u/N/usage` back to `/u/0/usage`, yielding a duplicate email.
                if !seenEmails.insert(emailKey).inserted {
                    break
                }
            }
            sawAnyValidSession = true

            if idx == 0 {
                let stamp = Date()
                lock.withLock {
                    cachedPageTokens = CachedTokens(tokens: tokens, timestamp: stamp)
                    cachedXsrfToken = CachedXsrf(token: tokens.snlm0e, timestamp: stamp)
                    if let email = tokens.accountEmail {
                        cachedAccountEmail = email
                    }
                }
            }

            let outcome = await executeQuotaFetch(
                cookie: cookie,
                forceTokenRefresh: false,
                persistedEmail: tokens.accountEmail,
                prefetchedTokens: tokens,
                prefetchedHTML: html,
                authUserIndex: idx,
                userDefaults: userDefaults
            )
            switch outcome {
            case .success(let quota):
                discovered.append(quota.withAuthUserIndex(idx))
            case .unavailable(let msg):
                if firstUnavailable == nil { firstUnavailable = msg }
                continue
            case .signedOut:
                if idx == 0 && discovered.isEmpty {
                    return MultiFetchResult(accounts: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
                }
                if !discovered.isEmpty {
                    return MultiFetchResult(accounts: discovered, status: .connected)
                }
                return MultiFetchResult(accounts: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
            case .failure(let msg):
                if firstError == nil { firstError = msg }
                continue
            }
        }

        if !discovered.isEmpty {
            return MultiFetchResult(accounts: discovered, status: .connected)
        }
        if let firstError {
            return MultiFetchResult(accounts: persistedFallback, status: .error(firstError))
        }
        if let firstUnavailable {
            return MultiFetchResult(accounts: persistedFallback, status: .error(firstUnavailable))
        }
        if sawAnyValidSession {
            return MultiFetchResult(accounts: persistedFallback, status: .error("No Gemini Web accounts with usage limits were found."))
        }
        return MultiFetchResult(accounts: persistedFallback, status: .sessionExpired(sessionExpiredMessage))
    }

    private enum InternalOutcome {
        case success(GeminiWebQuotaInfo)
        case unavailable(String)
        case signedOut
        case failure(String)
    }

    private enum XsrfResult {
        case token(String)
        case signedOut
        case error(String)
    }

    private static func executeQuotaFetch(
        cookie: String,
        forceTokenRefresh: Bool,
        persistedEmail: String?,
        prefetchedTokens: PageTokens? = nil,
        prefetchedHTML: String? = nil,
        authUserIndex: Int? = nil,
        userDefaults: UserDefaults
    ) async -> InternalOutcome {
        var xsrfToken: String? = prefetchedTokens?.snlm0e
        var accountEmail: String? = prefetchedTokens?.accountEmail ?? lock.withLock { cachedAccountEmail } ?? persistedEmail
        var pageTokens: PageTokens? = prefetchedTokens
        var pageHTML: String? = prefetchedHTML

        if prefetchedTokens == nil && !forceTokenRefresh {
            let cached = lock.withLock { () -> (xsrf: String?, tokens: PageTokens?) in
                let now = Date()
                let x = cachedXsrfToken.flatMap { now.timeIntervalSince($0.timestamp) < pageTokensCacheTTL ? $0.token : nil }
                let t = cachedPageTokens.flatMap { now.timeIntervalSince($0.timestamp) < pageTokensCacheTTL ? $0.tokens : nil }
                return (x, t)
            }
            xsrfToken = cached.xsrf
            pageTokens = cached.tokens
            if accountEmail == nil {
                accountEmail = pageTokens?.accountEmail
            }
        }

        // If we need email metadata (first sync) or forced token refresh, load /usage once
        // to capture SNlM0e + oPEP7c email + HTML (for potential querySignature rediscovery).
        if xsrfToken == nil && (forceTokenRefresh || accountEmail == nil) {
            switch await fetchPageTokens(cookie: cookie, authUserIndex: authUserIndex) {
            case .tokens(let fresh, let html):
                pageTokens = fresh
                pageHTML = html
                xsrfToken = fresh.snlm0e
                if let email = fresh.accountEmail {
                    accountEmail = email
                }
                if authUserIndex == nil || authUserIndex == 0 {
                    let stamp = Date()
                    lock.withLock {
                        cachedPageTokens = CachedTokens(tokens: fresh, timestamp: stamp)
                        cachedXsrfToken = CachedXsrf(token: fresh.snlm0e, timestamp: stamp)
                        if let email = fresh.accountEmail {
                            cachedAccountEmail = email
                        }
                    }
                }
            case .signedOut:
                return .signedOut
            case .error(let msg):
                return .failure(msg)
            }
        } else if xsrfToken == nil {
            switch await fetchXsrfToken(cookie: cookie, authUserIndex: authUserIndex) {
            case .token(let freshXsrf):
                xsrfToken = freshXsrf
                if authUserIndex == nil || authUserIndex == 0 {
                    lock.withLock {
                        cachedXsrfToken = CachedXsrf(token: freshXsrf, timestamp: Date())
                    }
                }
            case .signedOut:
                return .signedOut
            case .error(let msg):
                return .failure(msg)
            }
        }

        guard var activeXsrf = xsrfToken else {
            return .failure("Could not extract Gemini Web session tokens.")
        }

        // Primary transport: UsagePageQuery GraphQL
        var querySignature = loadQuerySignature(userDefaults: userDefaults) ?? defaultSeedQuerySignature
        var graphQLFailureMessage: String? = nil
        var attemptedXsrfRetry = false
        var attemptedSignatureRediscovery = false

        graphQLLoop: while true {
            guard let resp = await postGraphQLUsageQuery(
                cookie: cookie,
                xsrfToken: activeXsrf,
                querySignature: querySignature,
                authUserIndex: authUserIndex
            ) else {
                graphQLFailureMessage = "Could not reach gemini.google.com."
                break
            }

            if isSignedOut(resp) {
                return .signedOut
            }

            if resp.status == 400 && !attemptedXsrfRetry {
                attemptedXsrfRetry = true
                if authUserIndex == nil || authUserIndex == 0 {
                    lock.withLock {
                        cachedXsrfToken = nil
                        cachedPageTokens = nil
                    }
                }
                switch await fetchXsrfToken(cookie: cookie, authUserIndex: authUserIndex) {
                case .token(let freshXsrf):
                    activeXsrf = freshXsrf
                    if authUserIndex == nil || authUserIndex == 0 {
                        lock.withLock {
                            cachedXsrfToken = CachedXsrf(token: freshXsrf, timestamp: Date())
                        }
                    }
                    continue graphQLLoop
                case .signedOut:
                    return .signedOut
                case .error(let msg):
                    graphQLFailureMessage = msg
                    break graphQLLoop
                }
            }

            if (resp.status == 404 || resp.status == 400) && !attemptedSignatureRediscovery {
                attemptedSignatureRediscovery = true
                switch await discoverUsagePageQuerySignature(cookie: cookie, existingHTML: pageHTML) {
                case .signature(let freshSig):
                    querySignature = freshSig
                    saveQuerySignature(freshSig, userDefaults: userDefaults)
                    continue graphQLLoop
                case .signedOut:
                    return .signedOut
                case .error(let msg):
                    graphQLFailureMessage = msg
                    break graphQLLoop
                }
            }

            guard resp.status == 200 else {
                graphQLFailureMessage = "gemini.google.com returned HTTP \(resp.status)."
                break
            }

            let parseNow = Date()
            switch parseGraphQLUsageResponse(resp.body, accountEmail: accountEmail, now: parseNow) {
            case .quota(let parsed):
                saveQuerySignature(querySignature, userDefaults: userDefaults)
                return .success(parsed.withAuthUserIndex(authUserIndex))

            case .signedOut:
                return .signedOut

            case .needsSignatureRediscovery:
                if !attemptedSignatureRediscovery {
                    attemptedSignatureRediscovery = true
                    switch await discoverUsagePageQuerySignature(cookie: cookie, existingHTML: pageHTML) {
                    case .signature(let freshSig):
                        querySignature = freshSig
                        saveQuerySignature(freshSig, userDefaults: userDefaults)
                        continue graphQLLoop
                    case .signedOut:
                        return .signedOut
                    case .error(let msg):
                        graphQLFailureMessage = msg
                        break graphQLLoop
                    }
                }
                graphQLFailureMessage = "Gemini Web usage query schema changed."
                break graphQLLoop

            case .unavailable(let msg):
                return .unavailable(msg)

            case .invalidFormat:
                graphQLFailureMessage = "Unexpected gemini.google.com usage response format."
                break graphQLLoop
            }
        }

        // Secondary fallback: batchexecute CheckGeminiQuota (`qpEbW`)
        if pageTokens == nil {
            switch await fetchPageTokens(cookie: cookie, authUserIndex: authUserIndex) {
            case .tokens(let fresh, _):
                pageTokens = fresh
                if let email = fresh.accountEmail {
                    accountEmail = email
                }
                if authUserIndex == nil || authUserIndex == 0 {
                    let stamp = Date()
                    lock.withLock {
                        cachedPageTokens = CachedTokens(tokens: fresh, timestamp: stamp)
                        cachedXsrfToken = CachedXsrf(token: fresh.snlm0e, timestamp: stamp)
                        if let email = fresh.accountEmail {
                            cachedAccountEmail = email
                        }
                    }
                }
            case .signedOut:
                return .signedOut
            case .error(let msg):
                return .failure(graphQLFailureMessage ?? msg)
            }
        }

        if let activeTokens = pageTokens {
            let innerPayloads = ["[[[1,2]]]", "[]"]
            for payload in innerPayloads {
                guard let resp = await postBatchExecute(
                    cookie: cookie,
                    tokens: activeTokens,
                    innerPayload: payload,
                    authUserIndex: authUserIndex
                ) else {
                    continue
                }
                if isSignedOut(resp) {
                    return .signedOut
                }
                if resp.status == 200,
                   let parsed = parseBatchExecuteResponse(
                    resp.body,
                    accountEmail: accountEmail ?? activeTokens.accountEmail,
                    planName: activeTokens.planName,
                    now: Date()
                   ) {
                    return .success(parsed.withAuthUserIndex(authUserIndex))
                }
            }
        }

        return .failure(graphQLFailureMessage ?? "Could not read Gemini Web usage limits.")
    }

    private static func cacheResult(_ result: MultiFetchResult, at date: Date) {
        lock.withLock {
            cachedFetch = CachedFetch(result: result, timestamp: date)
        }
    }

    // MARK: - HTTP & Token / Signature Discovery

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
        case tokens(PageTokens, html: String)
        case signedOut
        case error(String)
    }

    private enum SignatureDiscoveryResult {
        case signature(String)
        case signedOut
        case error(String)
    }

    private static func fetchXsrfToken(cookie: String, authUserIndex: Int? = nil) async -> XsrfResult {
        let prefix = authUserPrefix(authUserIndex)
        let urlString = "\(origin)\(prefix)/_/BardChatUi/graphql/xsrfToken"
        guard let url = URL(string: urlString) else {
            return .error("Invalid Gemini Web URL.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue("text/plain", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "X-Same-Domain")
        req.setValue("\(origin)\(prefix)/usage", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        guard let resp = await executeRequest(req) else {
            return .error("Could not reach gemini.google.com.")
        }
        if isSignedOut(resp) {
            return .signedOut
        }
        if resp.status == 200 {
            let trimmed = resp.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return .signedOut
            }
            return .token(trimmed)
        }
        return .error("gemini.google.com returned HTTP \(resp.status).")
    }

    private static func fetchPageTokens(cookie: String, authUserIndex: Int? = nil) async -> TokenDiscoveryResult {
        var sawNetworkError = false
        var lastHttpStatus: Int? = nil
        var sawSignedOutHtml = false

        let prefix = authUserPrefix(authUserIndex)
        let paths = (authUserIndex ?? 0) > 0 ? ["\(prefix)/usage"] : ["\(prefix)/usage", "\(prefix)/app"]

        for path in paths {
            guard let resp = await getURL("\(origin)\(path)", cookie: cookie) else {
                sawNetworkError = true
                continue
            }
            if isSignedOut(resp) {
                return .signedOut
            }
            if resp.status == 200 {
                if let tokens = extractPageTokens(from: resp.body) {
                    return .tokens(tokens, html: resp.body)
                }
                sawSignedOutHtml = true
            } else {
                lastHttpStatus = resp.status
            }
        }

        if sawSignedOutHtml {
            return .signedOut
        }
        if let status = lastHttpStatus {
            return .error("gemini.google.com returned HTTP \(status).")
        }
        if sawNetworkError {
            return .error("Could not reach gemini.google.com.")
        }
        return .error("Could not read Gemini Web session tokens.")
    }

    private static func discoverUsagePageQuerySignature(cookie: String, existingHTML: String?) async -> SignatureDiscoveryResult {
        let html: String
        if let existingHTML, !existingHTML.isEmpty {
            html = existingHTML
        } else {
            guard let page = await getURL("\(origin)/usage", cookie: cookie) else {
                return .error("Could not reach gemini.google.com.")
            }
            if isSignedOut(page) {
                return .signedOut
            }
            guard page.status == 200 else {
                return .error("gemini.google.com returned HTTP \(page.status).")
            }
            html = page.body
        }

        guard let usageBundleURLString = extractUsageBundleURL(from: html),
              let usageBundleURL = URL(string: usageBundleURLString) else {
            return .error("Could not locate Gemini Web usage script.")
        }

        // Never send Google session cookies to gstatic.com.
        guard let usageJS = await getURL(usageBundleURLString, cookie: nil, accept: "*/*"),
              usageJS.status == 200 else {
            return .error("Could not fetch Gemini Web usage script.")
        }

        if let direct = extractUsagePageQuerySignature(from: usageJS.body) {
            return .signature(direct)
        }

        let baseDirURL = usageBundleURL.deletingLastPathComponent()
        let chunkNames = Array(extractSharedChunkNames(from: usageJS.body).prefix(16))
        guard !chunkNames.isEmpty else {
            return .error("Could not find Gemini Web usage query signature.")
        }

        let chunkBodies = await fetchStaticChunksConcurrently(baseURL: baseDirURL, names: chunkNames)
        for body in chunkBodies where !body.isEmpty {
            if let sig = extractUsagePageQuerySignature(from: body) {
                return .signature(sig)
            }
        }

        return .error("Could not find Gemini Web usage query signature.")
    }

    private static func fetchStaticChunksConcurrently(baseURL: URL, names: [String]) async -> [String] {
        await withTaskGroup(of: (Int, String).self) { group in
            for (index, name) in names.enumerated() {
                group.addTask {
                    let urlString = baseURL.appendingPathComponent(name).absoluteString
                    // Static chunks receive no session cookies.
                    let resp = await getURL(urlString, cookie: nil, accept: "*/*")
                    return (index, resp?.status == 200 ? (resp?.body ?? "") : "")
                }
            }
            var ordered = Array(repeating: "", count: names.count)
            for await (index, body) in group {
                ordered[index] = body
            }
            return ordered
        }
    }

    private static func getURL(
        _ urlString: String,
        cookie: String?,
        accept: String = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
    ) async -> HTTPResult? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if let cookie {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return await executeRequest(req)
    }

    private static func postGraphQLUsageQuery(
        cookie: String,
        xsrfToken: String,
        querySignature: String,
        authUserIndex: Int? = nil
    ) async -> HTTPResult? {
        let prefix = authUserPrefix(authUserIndex)
        guard let url = URL(string: "\(origin)\(prefix)/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery") else {
            return nil
        }

        let payload: [String: Any] = [
            "querySignature": querySignature,
            "variables": [
                "includeUsageLimits": true,
                "g1Request": ["entrypoints": []],
                "workspaceRequest": ["recommendationsForSurfaceRequests": []]
            ]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            return nil
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(xsrfToken, forHTTPHeaderField: "X-Framework-XSRF-Token")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue("\(origin)\(prefix)/usage", forHTTPHeaderField: "Referer")
        req.setValue("1", forHTTPHeaderField: "X-Same-Domain")
        req.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
        req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return await executeRequest(req)
    }

    private static func postBatchExecute(
        cookie: String,
        tokens: PageTokens,
        innerPayload: String,
        authUserIndex: Int? = nil
    ) async -> HTTPResult? {
        let prefix = authUserPrefix(authUserIndex)
        var components = URLComponents(string: "\(origin)\(prefix)/_/BardChatUi/data/batchexecute")
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "rpcids", value: rpcId),
            URLQueryItem(name: "source-path", value: "\(prefix)/usage"),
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
        return await executeRequest(req)
    }

    private static func executeRequest(_ req: URLRequest) async -> HTTPResult? {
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
        return PageTokens(
            snlm0e: snlm0e,
            buildLabel: bl,
            sessionId: sid,
            accountEmail: (email?.contains("@") == true) ? email : nil,
            planName: nil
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

    public static func extractUsageBundleURL(from html: String) -> String? {
        let pattern = #"https://www\.gstatic\.com/[^"'<>\\\s]+/usage-[A-Za-z0-9_.-]+\.js"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return ns.substring(with: match.range)
    }

    public static func extractSharedChunkNames(from jsText: String) -> [String] {
        let pattern = #"\./(shared-[A-Za-z0-9_.-]+\.js)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = jsText as NSString
        let matches = regex.matches(in: jsText, range: NSRange(location: 0, length: ns.length))
        var seen: Set<String> = []
        var result: [String] = []
        for match in matches where match.numberOfRanges > 1 {
            let name = ns.substring(with: match.range(at: 1))
            if seen.insert(name).inserted {
                result.append(name)
            }
        }
        return result
    }

    public static func extractUsagePageQuerySignature(from jsText: String) -> String? {
        let patterns = [
            #"id\s*:\s*[`'"]([^`'"]+)[`'"]\s*,[^;]{0,250}?name\s*:\s*[`'"]UsagePageQuery[`'"]"#,
            #"name\s*:\s*[`'"]UsagePageQuery[`'"]\s*,[^;]{0,250}?id\s*:\s*[`'"]([^`'"]+)[`'"]"#
        ]
        let ns = jsText as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            if let match = regex.firstMatch(in: jsText, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1 {
                let sig = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !sig.isEmpty {
                    return sig
                }
            }
        }
        return nil
    }

    public static func parseGraphQLUsageQuota(
        _ body: String,
        accountEmail: String? = nil,
        now: Date = Date()
    ) -> GeminiWebQuotaInfo? {
        if case .quota(let info) = parseGraphQLUsageResponse(body, accountEmail: accountEmail, now: now) {
            return info
        }
        return nil
    }

    public static func parseGraphQLUsageResponse(
        _ body: String,
        accountEmail: String? = nil,
        now: Date = Date()
    ) -> GraphQLParseOutcome {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned: String
        if trimmed.hasPrefix(")]}'") {
            cleaned = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            cleaned = trimmed
        }

        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return .invalidFormat
        }

        let chunks: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            chunks = arr
        } else if let obj = json as? [String: Any] {
            chunks = [obj]
        } else {
            return .invalidFormat
        }

        var sawUnauthenticated = false
        var sawValidationError = false
        var usageLimitsDisabled = false
        var viewerDict: [String: Any]? = nil

        for chunk in chunks {
            if let errors = chunk["errors"] as? [[String: Any]] {
                for err in errors {
                    let errorType = (err["errorType"] as? String)?.uppercased() ?? ""
                    let message = (err["message"] as? String)?.lowercased() ?? ""
                    let ext = err["extensions"] as? [String: Any]
                    let statusObj = ext?["status"] as? [String: Any]
                    let statusStr = (statusObj?["status"] as? String)?.uppercased() ?? ""
                    let statusCode = toInt(statusObj?["code"])

                    if statusStr == "UNAUTHENTICATED" || statusCode == 16 {
                        sawUnauthenticated = true
                    } else if errorType == "VALIDATION_ERROR"
                                || message.contains("unknown query")
                                || message.contains("persisted")
                                || message.contains("query signature")
                                || message.contains("non-null variable") {
                        sawValidationError = true
                    }
                }
            }

            if let dataObj = chunk["data"] as? [String: Any],
               let viewer = dataObj["viewer"] as? [String: Any] {
                viewerDict = viewer
            }
        }

        if sawUnauthenticated {
            return .signedOut
        }

        guard let viewer = viewerDict else {
            return sawValidationError ? .needsSignatureRediscovery : .invalidFormat
        }

        let statusDict = viewer["status"] as? [String: Any]
        let featureGates = statusDict?["featureGates"] as? [String: Any]
        if let canSee = featureGates?["canSeeUsageLimits"] as? Bool, !canSee {
            usageLimitsDisabled = true
        }
        let accountAttributes = statusDict?["accountAttributes"] as? [String: Any]

        let usageLimitsNode = viewer["if_can_see_usage_limits"] as? [String: Any]
        let rpcs = (usageLimitsNode?["rpcs"] as? [String: Any]) ?? (viewer["rpcs"] as? [String: Any])
        let getUsageInfo = rpcs?["getUsageInfo"] as? [String: Any]

        let subscriptionTier = getUsageInfo?["subscriptionTier"] as? String
        let planName = resolveGraphQLPlanName(
            subscriptionTier: subscriptionTier,
            accountAttributes: accountAttributes
        )

        guard let pools = getUsageInfo?["pools"] as? [[String: Any]] else {
            if usageLimitsDisabled {
                return .unavailable("Usage limits are not enabled for this Google account on gemini.google.com.")
            }
            return sawValidationError ? .needsSignatureRediscovery : .invalidFormat
        }

        var fiveHourWindow: GeminiWebWindowQuota? = nil
        var weeklyWindow: GeminiWebWindowQuota? = nil

        for pool in pools {
            guard let poolType = (pool["poolType"] as? String)?.uppercased() else { continue }
            guard let rawPercent = toDouble(pool["percentageUsed"]) else { continue }

            // Live GraphQL emits `percentageUsed` in 0.0...1.0 (e.g. 0.69 -> 69%, 0.0779 -> 7.79%, 1.0 -> 100%).
            let percentUsed: Double
            if rawPercent <= 1.0 {
                percentUsed = rawPercent * 100.0
            } else {
                percentUsed = rawPercent
            }

            let remaining = parseNumericStringOrNumber(pool["remainingCredits"])
            let gxu = pool["gxu"] as? [String: Any]
            let resetsAt = (gxu?["windowRefreshesAt"] as? String).flatMap { parseISO8601Date($0) }

            switch poolType {
            case "GXU_FIVE_HOURLY":
                let window = GeminiWebWindowQuota(
                    percentUsed: percentUsed,
                    resetsAt: resetsAt,
                    remaining: remaining,
                    limit: nil,
                    windowDuration: 5.0 * 3600.0
                )
                if fiveHourWindow == nil || window.percentUsed > fiveHourWindow!.percentUsed {
                    fiveHourWindow = window
                }

            case "GXU_WEEKLY":
                let window = GeminiWebWindowQuota(
                    percentUsed: percentUsed,
                    resetsAt: resetsAt,
                    remaining: remaining,
                    limit: nil,
                    windowDuration: 7.0 * 86400.0
                )
                if weeklyWindow == nil || window.percentUsed > weeklyWindow!.percentUsed {
                    weeklyWindow = window
                }

            default:
                continue
            }
        }

        if fiveHourWindow == nil && weeklyWindow == nil {
            if usageLimitsDisabled {
                return .unavailable("Usage limits are not enabled for this Google account on gemini.google.com.")
            }
            return .invalidFormat
        }

        let info = GeminiWebQuotaInfo(
            accountEmail: accountEmail,
            planName: planName,
            fiveHour: fiveHourWindow?.normalizedForCurrentTime(now: now),
            weekly: weeklyWindow?.normalizedForCurrentTime(now: now),
            lastUpdated: now
        )
        return .quota(info)
    }

    private static func resolveGraphQLPlanName(
        subscriptionTier: String?,
        accountAttributes: [String: Any]?
    ) -> String {
        switch subscriptionTier?.uppercased() {
        case "TIER1":
            return "Gemini Pro"
        case "TIER2", "TIER_NEON":
            return "Gemini Ultra"
        case "TIER_HELIUM":
            return "Gemini Plus"
        default:
            break
        }

        if (accountAttributes?["isTier2ConsumerAccount"] as? Bool) == true
            || (accountAttributes?["isTierNeonConsumerAccount"] as? Bool) == true {
            return "Gemini Ultra"
        }
        if (accountAttributes?["isTier1ConsumerAccount"] as? Bool) == true {
            return "Gemini Pro"
        }
        if (accountAttributes?["isDasherAccount"] as? Bool) == true {
            return "Google Workspace"
        }
        return "Gemini Web"
    }

    private static func parseNumericStringOrNumber(_ value: Any?) -> Double? {
        if let d = toDouble(value) {
            return d
        }
        if let s = value as? String {
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func parseISO8601Date(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let d = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(trimmed) {
            return d
        }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(trimmed)
    }

    private struct ParsedQuotaRow {
        let mode: Int?
        let action: Int?
        let unit: Int?
        let percentUsed: Double
        let resetsAt: Date?
        let remaining: Double?
        let limit: Double?
    }

    /// Parses a Google `batchexecute` response for `BardFrontendService.CheckGeminiQuota` (`qpEbW`).
    /// Live shape: `[ [ [mode|null, action, ...], unit, percentUsed, [resetEpochSec, nanos], limit?, remaining? ], ... ]`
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

        // Prefer compute-based usage rows (`action == 2`) or headerless `[]` rows; fall back to all valid rows.
        let computeRows = allRows.filter { $0.action == 2 || $0.action == nil }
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
        // Live shape: [ [mode|null, action, ...], unit, percentUsed, [resetEpochSec, nanos], limit?, remaining? ]
        // Also supports `[]` payload response where `header` is `[]` and `unit == 2`.
        guard arr.count >= 4,
              let header = arr[0] as? [Any] else {
            return nil
        }

        let mode: Int?
        let action: Int?
        if header.isEmpty {
            mode = nil
            action = nil
        } else if header.count >= 2 {
            mode = toInt(header[0])
            action = toInt(header[1])
            guard action != nil else { return nil }
        } else {
            return nil
        }

        let unit = toInt(arr[1])
        let rawPercent = toDouble(arr[2])
        let resetsAt = parseTimestampArray(arr[3])
        // Live qpEbW ordering: arr[4] = limit (e.g. 2400), arr[5] = remaining (e.g. 739).
        let limit = arr.count > 4 ? toDouble(arr[4]) : nil
        let remaining = arr.count > 5 ? toDouble(arr[5]) : nil

        guard rawPercent != nil || (remaining != nil && limit != nil && (limit ?? 0) > 0) else {
            return nil
        }

        let normalizedPercent: Double
        if let raw = rawPercent {
            if raw > 0.0 && raw < 1.0 {
                normalizedPercent = raw * 100.0
            } else if raw == 1.0, let rem = remaining, let lim = limit, lim > 0, rem <= 0 {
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

    private static func listAgentCookieStores(executable: String) async -> [String] {
        guard let data = await runAgentCookieProcessData(executablePath: executable, arguments: ["stores"]),
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        return parseAgentCookieStores(text)
    }

    /// Resolves a scoped `Cookie` header from exactly one browser profile store (never a cross-profile union).
    /// A `nil` store reads agentcookie's default union (sidecar + all profiles) and is only used as a last resort.
    private static func fetchScopedCookieHeader(executable: String, store: String?) async -> String? {
        let storeArgs: [String] = store.map { ["--store", $0] } ?? []

        if let googleJson = await runAgentCookieProcessData(
            executablePath: executable,
            arguments: ["cookies", "--domain", "google.com"] + storeArgs + ["--json"]
        ), let header = buildScopedCookieHeader(fromJSON: googleJson, requestPath: "/") {
            return header
        }

        if let geminiJson = await runAgentCookieProcessData(
            executablePath: executable,
            arguments: ["cookies", "--domain", "gemini.google.com"] + storeArgs + ["--json"]
        ), let header = buildScopedCookieHeader(fromJSON: geminiJson, requestPath: "/") {
            return header
        }

        // Last-resort fallback only on `gemini.google.com` plain-text (never plain-text `google.com`).
        if store == nil,
           let rawData = await runAgentCookieProcessData(
            executablePath: executable,
            arguments: ["cookies", "--domain", "gemini.google.com"]
           ),
           let rawStr = String(data: rawData, encoding: .utf8) {
            let cleaned = rawStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return mergeCookieHeaders([cleaned])
            }
        }
        return nil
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
