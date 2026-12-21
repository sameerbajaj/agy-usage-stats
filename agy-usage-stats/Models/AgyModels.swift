//
//  AgyModels.swift
//  agy-usage-stats
//
//  Created by Antigravity on 6/14/26.
//

import Foundation
import SwiftUI

nonisolated public struct ConversationDbMeta: Codable, Hashable, Sendable {
    public let llmCalls: Int
    public let totalOutputBytes: Int
    public var inputTokens: Int? = nil
    public var outputTokens: Int? = nil
    public var cachedInputTokens: Int? = nil
}

nonisolated public struct QueryEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(timestamp.timeIntervalSince1970)-\(display.prefix(30))" }
    public let display: String
    public let timestamp: Date
    public let workspace: String
    public var conversationId: String?
    public let type: String?
    public var conversationMeta: ConversationDbMeta? = nil
    public var modelName: String? = nil
    public var isGcp: Bool = false
    public var gcpProject: String? = nil
    public var accountEmail: String? = nil

    public init(
        display: String,
        timestamp: Date,
        workspace: String,
        conversationId: String? = nil,
        type: String? = nil,
        conversationMeta: ConversationDbMeta? = nil,
        modelName: String? = nil,
        isGcp: Bool = false,
        gcpProject: String? = nil,
        accountEmail: String? = nil
    ) {
        self.display = display
        self.timestamp = timestamp
        self.workspace = workspace
        self.conversationId = conversationId
        self.type = type
        self.conversationMeta = conversationMeta
        self.modelName = modelName
        self.isGcp = isGcp
        self.gcpProject = gcpProject
        self.accountEmail = accountEmail
    }

    public var cleanWorkspaceName: String {
        let url = URL(fileURLWithPath: workspace)
        return url.lastPathComponent.isEmpty ? workspace : url.lastPathComponent
    }
    
    public var billingBadge: String {
        isGcp ? "GCP" : "Quota"
    }
    
    public var accountDisplayName: String {
        if isGcp {
            if let proj = gcpProject, !proj.isEmpty {
                return "GCP (\(proj))"
            }
            return "Google Cloud API"
        }
        if let email = accountEmail, !email.isEmpty {
            return email
        }
        return "Account Quota"
    }
}

nonisolated public struct WorkspaceStats: Identifiable, Codable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public var name: String {
        let url = URL(fileURLWithPath: path)
        return url.lastPathComponent.isEmpty ? path : url.lastPathComponent
    }
    public var queryCount: Int
    public var lastActiveAt: Date
}

nonisolated public struct ToolStat: Identifiable, Codable, Hashable, Sendable {
    public var id: String { toolName }
    public let toolName: String
    public var count: Int
    
    public var displayName: String {
        switch toolName {
        case "run_command": return "Terminal Command"
        case "replace_file_content", "multi_replace_file_content": return "Modify File"
        case "write_to_file": return "Create File"
        case "view_file": return "View File"
        case "list_dir": return "List Directory"
        case "grep_search": return "Text Search (Grep)"
        case "search_web": return "Web Search"
        case "read_url_content", "read_browser_page": return "Fetch URL"
        case "invoke_subagent", "define_subagent": return "Spawn Agent"
        case "send_message": return "Agent Message"
        case "ask_question": return "Ask Question"
        case "ask_permission": return "Ask Permission"
        case "manage_task", "schedule": return "Task / Timer"
        default: return toolName.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    
    public var iconName: String {
        switch toolName {
        case "run_command": return "terminal.fill"
        case "replace_file_content", "multi_replace_file_content", "write_to_file": return "doc.text.fill"
        case "view_file": return "eye.fill"
        case "list_dir": return "folder.fill"
        case "grep_search": return "magnifyingglass"
        case "search_web": return "globe"
        case "read_url_content", "read_browser_page": return "safari.fill"
        case "invoke_subagent", "define_subagent": return "cpu.fill"
        case "send_message": return "bubble.left.and.bubble.right.fill"
        case "ask_question": return "questionmark.bubble.fill"
        case "ask_permission": return "exclamationmark.lock.fill"
        case "manage_task", "schedule": return "clock.fill"
        default: return "wrench.and.screwdriver.fill"
        }
    }
    
    public var categoryColor: Color {
        switch toolName {
        case "run_command": return .blue
        case "replace_file_content", "multi_replace_file_content", "write_to_file": return .green
        case "view_file", "list_dir", "grep_search": return .cyan
        case "search_web", "read_url_content", "read_browser_page": return .orange
        case "invoke_subagent", "define_subagent", "send_message": return .purple
        case "ask_question", "ask_permission": return .yellow
        case "manage_task", "schedule": return .pink
        default: return .gray
        }
    }
}

public typealias ModelQuotaBucket = AgyQuotaBucket
public typealias ModelQuotaGroup = AgyQuotaGroup

nonisolated public struct AgyQuotaBucket: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { bucketId }
    public let bucketId: String
    public let displayName: String
    public let remainingFraction: Double?
    public let resetDescription: String?
    public let disabled: Bool
    public let resetTime: String?
    /// Optional server/drift-verified flag: `false` when consecutive polls show `resetTime` sliding forward with wall-clock time (timer not started), `true` when anchored and counting down.
    public let isTimerStarted: Bool?
    private let _parsedResetDate: Date?

    private enum CodingKeys: String, CodingKey {
        case bucketId
        case displayName
        case remainingFraction
        case resetDescription
        case disabled
        case resetTime
        case isTimerStarted
    }

    public init(
        bucketId: String,
        displayName: String,
        remainingFraction: Double? = nil,
        resetDescription: String? = nil,
        disabled: Bool = false,
        resetTime: String? = nil,
        isTimerStarted: Bool? = nil
    ) {
        self.bucketId = bucketId
        self.displayName = displayName
        self.remainingFraction = remainingFraction
        self.resetDescription = resetDescription
        self.disabled = disabled
        self.resetTime = resetTime
        self.isTimerStarted = isTimerStarted
        self._parsedResetDate = resetTime.flatMap { AgyQuotaInfo.parseResetTime($0) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.bucketId = try container.decode(String.self, forKey: .bucketId)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.remainingFraction = try container.decodeIfPresent(Double.self, forKey: .remainingFraction)
        self.resetDescription = try container.decodeIfPresent(String.self, forKey: .resetDescription)
        self.disabled = try container.decode(Bool.self, forKey: .disabled)
        self.resetTime = try container.decodeIfPresent(String.self, forKey: .resetTime)
        self.isTimerStarted = try container.decodeIfPresent(Bool.self, forKey: .isTimerStarted)
        self._parsedResetDate = self.resetTime.flatMap { AgyQuotaInfo.parseResetTime($0) }
    }

    public var parsedResetDate: Date? {
        _parsedResetDate
    }

    public var isWeeklyBucket: Bool {
        let name = displayName.lowercased()
        let id = bucketId.lowercased()
        return name.contains("week") || id.contains("week")
    }

    public var isFiveHourBucket: Bool {
        let name = displayName.lowercased()
        let id = bucketId.lowercased()
        return name.contains("5h") || id.contains("5h") || name.contains("five") || id.contains("five")
    }

    /// Returns `true` when the bucket's reset countdown clock has not actually started yet
    /// (e.g. AGY CLI returns 100% / ~99% with a floating `now + 5h` / `now + 7d` timestamp and no active refresh description,
    /// or consecutive live polls observed `resetTime` drifting forward with wall-clock time).
    public func isWindowTimerIdle(now: Date = Date()) -> Bool {
        guard !disabled else { return false }
        if let explicit = isTimerStarted {
            return !explicit
        }

        let frac = remainingFraction ?? 1.0
        let hasActiveDescription = !(resetDescription?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        if frac >= 0.999 {
            if resetTime == nil || !hasActiveDescription {
                return true
            }
            if let resetDate = parsedResetDate {
                let diff = resetDate.timeIntervalSince(now)
                if isFiveHourBucket && diff >= (5.0 * 3600.0 - 120.0) {
                    return true
                }
                if isWeeklyBucket && diff >= (7.0 * 86400.0 - 300.0) {
                    return true
                }
            }
        } else if frac >= 0.985 && !hasActiveDescription {
            guard let resetDate = parsedResetDate else { return true }
            let diff = resetDate.timeIntervalSince(now)
            if isFiveHourBucket && diff >= (5.0 * 3600.0 - 120.0) {
                return true
            }
            if isWeeklyBucket && diff >= (7.0 * 86400.0 - 300.0) {
                return true
            }
        }

        return false
    }

    public func normalizedForCurrentTime(now: Date = Date()) -> AgyQuotaBucket {
        guard let resetDate = parsedResetDate, resetDate <= now else {
            return self
        }
        if (remainingFraction ?? 0.0) < 1.0 {
            return AgyQuotaBucket(
                bucketId: bucketId,
                displayName: displayName,
                remainingFraction: 1.0,
                resetDescription: resetDescription,
                disabled: disabled,
                resetTime: nil,
                isTimerStarted: false
            )
        }
        return self
    }

    public func pacing(now: Date = Date()) -> QuotaPacing? {
        guard !disabled,
              !isWindowTimerIdle(now: now),
              let remainingFraction,
              let resetDate = parsedResetDate else {
            return nil
        }
        let duration: TimeInterval
        if isWeeklyBucket {
            duration = 7.0 * 86400.0
        } else if isFiveHourBucket {
            duration = 5.0 * 3600.0
        } else {
            return nil
        }
        return QuotaPacing.compute(
            remainingFraction: remainingFraction,
            resetsAt: resetDate,
            windowDuration: duration,
            now: now
        )
    }
}

nonisolated public struct AgyQuotaGroup: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { displayName }
    public let displayName: String
    public let description: String?
    public let buckets: [AgyQuotaBucket]

    public init(
        displayName: String,
        description: String? = nil,
        buckets: [AgyQuotaBucket]
    ) {
        self.displayName = displayName
        self.description = description
        self.buckets = buckets
    }

    public func normalizedForCurrentTime(now: Date = Date()) -> AgyQuotaGroup {
        let updatedBuckets = buckets.map { $0.normalizedForCurrentTime(now: now) }
        return AgyQuotaGroup(
            displayName: displayName,
            description: description,
            buckets: updatedBuckets
        )
    }
    
    public var sortedBuckets: [AgyQuotaBucket] {
        buckets.sorted { a, b in
            let aName = a.displayName.lowercased()
            let aId = a.bucketId.lowercased()
            let bName = b.displayName.lowercased()
            let bId = b.bucketId.lowercased()
            
            let aIsWeekly = aName.contains("week") || aId.contains("week")
            let bIsWeekly = bName.contains("week") || bId.contains("week")
            let aIsFiveHour = aName.contains("5h") || aId.contains("5h") || aName.contains("five") || aId.contains("five")
            let bIsFiveHour = bName.contains("5h") || bId.contains("5h") || bName.contains("five") || bId.contains("five")
            
            let aWeight: Int
            if aIsFiveHour {
                aWeight = 0
            } else if aIsWeekly {
                aWeight = 2
            } else {
                aWeight = 1
            }
            
            let bWeight: Int
            if bIsFiveHour {
                bWeight = 0
            } else if bIsWeekly {
                bWeight = 2
            } else {
                bWeight = 1
            }
            
            if aWeight != bWeight {
                return aWeight < bWeight
            }
            
            return a.displayName < b.displayName
        }
    }
}

nonisolated public struct AgyQuotaInfo: Codable, Equatable, Hashable, Sendable {
    public let email: String?
    public let plan: String?
    public let groups: [AgyQuotaGroup]
    public let googleOneAiCredits: Int?
    public let minimumCreditAmountForUsage: Int?
    public let lastUpdated: Date?

    public init(
        email: String? = nil,
        plan: String? = nil,
        groups: [AgyQuotaGroup],
        googleOneAiCredits: Int? = nil,
        minimumCreditAmountForUsage: Int? = nil,
        lastUpdated: Date? = nil
    ) {
        self.email = email
        self.plan = plan
        self.groups = groups
        self.googleOneAiCredits = googleOneAiCredits
        self.minimumCreditAmountForUsage = minimumCreditAmountForUsage
        self.lastUpdated = lastUpdated
    }

    private static let iso8601Formatter = ISO8601DateFormatter()
    private static let iso8601FractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func parseResetTime(_ resetTime: String) -> Date? {
        if let fast = parseRFC3339Fast(resetTime) {
            return fast
        }
        if let date = iso8601Formatter.date(from: resetTime) {
            return date
        }
        if let date = iso8601FractionalFormatter.date(from: resetTime) {
            return date
        }
        if let epoch = Double(resetTime) {
            if epoch > 100_000_000_000 {
                return Date(timeIntervalSince1970: epoch / 1000.0)
            }
            return Date(timeIntervalSince1970: epoch)
        }
        return nil
    }

    private static func parseRFC3339Fast(_ raw: String) -> Date? {
        raw.utf8.withContiguousStorageIfAvailable { bytes -> Date? in
            let count = bytes.count
            // Minimum: "YYYY-MM-DDTHH:MM:SSZ" (20 bytes)
            guard count >= 20 else { return nil }
            @inline(__always) func digit(_ i: Int) -> Int? {
                let c = bytes[i]
                guard c >= 0x30 && c <= 0x39 else { return nil }
                return Int(c - 0x30)
            }
            @inline(__always) func digits2(_ i: Int) -> Int? {
                guard let a = digit(i), let b = digit(i + 1) else { return nil }
                return a * 10 + b
            }
            @inline(__always) func digits4(_ i: Int) -> Int? {
                guard let a = digits2(i), let b = digits2(i + 2) else { return nil }
                return a * 100 + b
            }
            guard bytes[4] == 0x2D, bytes[7] == 0x2D,
                  (bytes[10] == 0x54 || bytes[10] == 0x74 || bytes[10] == 0x20),
                  bytes[13] == 0x3A, bytes[16] == 0x3A,
                  let year = digits4(0),
                  let month = digits2(5), (1...12).contains(month),
                  let day = digits2(8), (1...31).contains(day),
                  let hour = digits2(11), (0...23).contains(hour),
                  let minute = digits2(14), (0...59).contains(minute),
                  let second = digits2(17), (0...60).contains(second) else {
                return nil
            }
            var idx = 19
            var frac = 0.0
            if idx < count && bytes[idx] == 0x2E {
                idx += 1
                var scale = 0.1
                var sawDigit = false
                while idx < count, let d = digit(idx) {
                    sawDigit = true
                    frac += Double(d) * scale
                    scale *= 0.1
                    idx += 1
                }
                guard sawDigit else { return nil }
            }
            guard idx < count else { return nil }
            let tzOffsetSeconds: Int
            let tzByte = bytes[idx]
            if tzByte == 0x5A || tzByte == 0x7A {
                guard idx + 1 == count else { return nil }
                tzOffsetSeconds = 0
            } else if tzByte == 0x2B || tzByte == 0x2D {
                let sign = tzByte == 0x2B ? 1 : -1
                guard idx + 6 == count,
                      bytes[idx + 3] == 0x3A,
                      let tzH = digits2(idx + 1), (0...23).contains(tzH),
                      let tzM = digits2(idx + 4), (0...59).contains(tzM) else {
                    return nil
                }
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            } else {
                return nil
            }
            var t = tm()
            t.tm_year = Int32(year - 1900)
            t.tm_mon = Int32(month - 1)
            t.tm_mday = Int32(day)
            t.tm_hour = Int32(hour)
            t.tm_min = Int32(minute)
            t.tm_sec = Int32(second)
            let epoch = timegm(&t) - tzOffsetSeconds
            return Date(timeIntervalSince1970: TimeInterval(epoch) + frac)
        } ?? nil
    }

    public func normalizedForCurrentTime(now: Date = Date()) -> AgyQuotaInfo {
        let hasAnyResetTime = groups.contains { group in
            group.buckets.contains { $0.resetTime != nil }
        }
        guard hasAnyResetTime else { return self }
        let updatedGroups = groups.map { $0.normalizedForCurrentTime(now: now) }
        return AgyQuotaInfo(
            email: email,
            plan: plan,
            groups: updatedGroups,
            googleOneAiCredits: googleOneAiCredits,
            minimumCreditAmountForUsage: minimumCreditAmountForUsage,
            lastUpdated: lastUpdated
        )
    }

    public var hasUsedAnyQuota: Bool {
        groups.flatMap(\.buckets).contains { !$0.disabled && ($0.remainingFraction ?? 1.0) < 0.999 }
    }

    public var compactQuotaSummary: String {
        let nonDisabledBuckets = groups.flatMap(\.buckets).filter { !$0.disabled }
        guard !nonDisabledBuckets.isEmpty else { return "100% untouched" }
        if !hasUsedAnyQuota {
            return "100% untouched"
        }
        let parts: [String] = groups.compactMap { group in
            let fractions = group.buckets.filter { !$0.disabled }.compactMap(\.remainingFraction)
            guard let minFraction = fractions.min() else { return nil }
            let pct = Int((minFraction * 100.0).rounded())
            let lower = group.displayName.lowercased()
            let shortName: String
            if lower.contains("neon") {
                shortName = "Neon"
            } else if lower.contains("carbon") {
                shortName = "Carbon"
            } else if lower.contains("argon") {
                shortName = "Argon"
            } else if lower.contains("helium") {
                shortName = "Helium"
            } else if lower.contains("hydrogen") {
                shortName = "Hydrogen"
            } else if lower.contains("gemini") {
                shortName = "Gemini"
            } else if lower.contains("claude") || lower.contains("gpt") {
                shortName = "Claude"
            } else {
                shortName = group.displayName
                    .replacingOccurrences(of: " Models", with: "")
                    .replacingOccurrences(of: " MODELS", with: "")
            }
            return "\(shortName) \(pct)%"
        }
        return parts.isEmpty ? "100% untouched" : parts.joined(separator: " · ")
    }
}

nonisolated public struct UsageTimeBucket: Identifiable, Codable, Hashable, Sendable {
    public var id: String { periodKey }
    public let periodKey: String
    public let label: String
    public let shortLabel: String
    public let date: Date
    public var queryCount: Int
    public var totalCost: Double
    public var inputTokens: Int
    public var outputTokens: Int
    public var modelBreakdown: [String: Double]
    public var modelQueryBreakdown: [String: Int]
    public var gcpCost: Double
    public var quotaCost: Double
    public var accountCostBreakdown: [String: Double]
    public var accountQueryBreakdown: [String: Int]
    public var accountModelBreakdown: [String: [String: Double]] = [:]
    public var accountTokenBreakdown: [String: Int] = [:]
    public var gcpModelBreakdown: [String: Double]
    public var quotaModelBreakdown: [String: Double]
    public var gcpInputTokens: Int
    public var gcpOutputTokens: Int
    public var quotaInputTokens: Int
    public var quotaOutputTokens: Int
    public var gcpQueryCount: Int
    public var quotaQueryCount: Int
    
    public init(
        periodKey: String,
        label: String,
        shortLabel: String,
        date: Date,
        queryCount: Int = 0,
        totalCost: Double = 0.0,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        modelBreakdown: [String: Double] = [:],
        modelQueryBreakdown: [String: Int] = [:],
        gcpCost: Double = 0.0,
        quotaCost: Double = 0.0,
        accountCostBreakdown: [String: Double] = [:],
        accountQueryBreakdown: [String: Int] = [:],
        accountModelBreakdown: [String: [String: Double]] = [:],
        accountTokenBreakdown: [String: Int] = [:],
        gcpModelBreakdown: [String: Double] = [:],
        quotaModelBreakdown: [String: Double] = [:],
        gcpInputTokens: Int = 0,
        gcpOutputTokens: Int = 0,
        quotaInputTokens: Int = 0,
        quotaOutputTokens: Int = 0,
        gcpQueryCount: Int = 0,
        quotaQueryCount: Int = 0
    ) {
        self.periodKey = periodKey
        self.label = label
        self.shortLabel = shortLabel
        self.date = date
        self.queryCount = queryCount
        self.totalCost = totalCost
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.modelBreakdown = modelBreakdown
        self.modelQueryBreakdown = modelQueryBreakdown
        self.gcpCost = gcpCost
        self.quotaCost = quotaCost
        self.accountCostBreakdown = accountCostBreakdown
        self.accountQueryBreakdown = accountQueryBreakdown
        self.accountModelBreakdown = accountModelBreakdown
        self.accountTokenBreakdown = accountTokenBreakdown
        self.gcpModelBreakdown = gcpModelBreakdown
        self.quotaModelBreakdown = quotaModelBreakdown
        self.gcpInputTokens = gcpInputTokens
        self.gcpOutputTokens = gcpOutputTokens
        self.quotaInputTokens = quotaInputTokens
        self.quotaOutputTokens = quotaOutputTokens
        self.gcpQueryCount = gcpQueryCount
        self.quotaQueryCount = quotaQueryCount
    }
}

nonisolated public struct GcpSpendEntry: Codable, Equatable, Hashable, Sendable {
    public let timestamp: Double
    public let cost: Double
    
    public init(timestamp: Double, cost: Double) {
        self.timestamp = timestamp
        self.cost = cost
    }
}

nonisolated public struct AccountSpendEntry: Codable, Equatable, Hashable, Sendable {
    public let email: String
    public let timestamp: TimeInterval
    public let cost: Double
    public let modelName: String?

    public init(email: String, timestamp: TimeInterval, cost: Double, modelName: String? = nil) {
        self.email = email
        self.timestamp = timestamp
        self.cost = cost
        self.modelName = modelName
    }
}

nonisolated public struct AgyUsageStats: Codable, Equatable, Sendable {
    public var totalQueries: Int
    public var queriesToday: Int
    public var queriesThisWeek: Int
    public var lastQueryAt: Date?
    public var workspaces: [WorkspaceStats]
    public var modelDistribution: [String: Int]
    public var recentQueries: [QueryEntry]
    public var toolStats: [ToolStat]
    public var totalToolCalls: Int
    public var quotaInfo: AgyQuotaInfo?
    public var totalCostEstimate: Double
    public var weeklyCostEstimate: Double
    public var todayCostEstimate: Double
    public var dailyUsage: [UsageTimeBucket]
    public var monthlyUsage: [UsageTimeBucket]
    
    // Auth & GCP tracking
    public var gcpProject: String?
    public var gcpLocation: String?
    public var isGcpActive: Bool { gcpProject != nil && !(gcpProject?.isEmpty ?? true) }
    
    public var gcpTotalCost: Double
    public var gcpTodayCost: Double
    public var gcpWeeklyCost: Double
    public var gcpSpendEntries: [GcpSpendEntry] = []
    
    public var quotaTotalCost: Double
    public var quotaTodayCost: Double
    public var quotaWeeklyCost: Double
    
    // Multi-account tracking
    public var availableAccounts: [String]
    public var accountCostTotals: [String: Double]
    public var accountTodayTotals: [String: Double]
    public var accountWeeklyTotals: [String: Double]
    public var accountQueryTodayTotals: [String: Int] = [:]
    public var accountQueryWeeklyTotals: [String: Int] = [:]
    public var accountQueryTotals: [String: Int] = [:]
    public var consumerSpendEntries: [AccountSpendEntry] = []
    public var discoveredConsumerEmails: [String] = []
    
    public static let empty = AgyUsageStats(
        totalQueries: 0,
        queriesToday: 0,
        queriesThisWeek: 0,
        lastQueryAt: nil,
        workspaces: [],
        modelDistribution: [:],
        recentQueries: [],
        toolStats: [],
        totalToolCalls: 0,
        quotaInfo: nil,
        totalCostEstimate: 0.0,
        weeklyCostEstimate: 0.0,
        todayCostEstimate: 0.0,
        dailyUsage: [],
        monthlyUsage: [],
        gcpProject: nil,
        gcpLocation: nil,
        gcpTotalCost: 0.0,
        gcpTodayCost: 0.0,
        gcpWeeklyCost: 0.0,
        quotaTotalCost: 0.0,
        quotaTodayCost: 0.0,
        quotaWeeklyCost: 0.0,
        availableAccounts: [],
        accountCostTotals: [:],
        accountTodayTotals: [:],
        accountWeeklyTotals: [:],
        accountQueryTodayTotals: [:],
        accountQueryWeeklyTotals: [:],
        accountQueryTotals: [:],
        consumerSpendEntries: [],
        discoveredConsumerEmails: []
    )
}

nonisolated public struct GcpConfig: Codable, Equatable, Hashable, Sendable {
    public var project: String?
    public var location: String?
    
    public init(project: String? = nil, location: String? = nil) {
        self.project = project
        self.location = location
    }
}

nonisolated public struct AgySettings: Codable, Equatable, Sendable {
    public var colorScheme: String?
    public var enableTelemetry: Bool?
    public var model: String?
    public var trustedWorkspaces: [String]?
    public var gcp: GcpConfig?
    
    public static let `default` = AgySettings(
        colorScheme: "dark",
        enableTelemetry: false,
        model: "Unknown",
        trustedWorkspaces: [],
        gcp: nil
    )
}

nonisolated public struct ModelCostInfo: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let inputPricePerMillion: Double
    public let outputPricePerMillion: Double
    public let cachedInputPricePerMillion: Double
    public let tier: ModelTier
    
    public init(
        name: String,
        inputPricePerMillion: Double,
        outputPricePerMillion: Double,
        cachedInputPricePerMillion: Double? = nil,
        tier: ModelTier
    ) {
        self.name = name
        self.inputPricePerMillion = inputPricePerMillion
        self.outputPricePerMillion = outputPricePerMillion
        self.cachedInputPricePerMillion = cachedInputPricePerMillion ?? (inputPricePerMillion * 0.25)
        self.tier = tier
    }
    
    public enum ModelTier: String, Codable, Sendable {
        case low, medium, high, thinking
        
        public var name: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            case .thinking: return "Thinking"
            }
        }
        
        public var inputTokens: Double {
            switch self {
            case .low: return 15_000
            case .medium: return 45_000
            case .high: return 120_000
            case .thinking: return 80_000
            }
        }
        
        public var outputTokens: Double {
            switch self {
            case .low: return 1_500
            case .medium: return 3_000
            case .high: return 6_000
            case .thinking: return 12_000
            }
        }
    }
    
    public static let gcpRegionalMultiplier: Double = 1.10

    public var costPerQuery: Double {
        let inputCost = (tier.inputTokens / 1_000_000.0) * inputPricePerMillion
        let outputCost = (tier.outputTokens / 1_000_000.0) * outputPricePerMillion
        return inputCost + outputCost
    }

    public func estimateTokensAndCost(for query: QueryEntry, regionalMultiplier: Double? = nil) -> (inputTokens: Int, outputTokens: Int, cost: Double) {
        let multiplier = regionalMultiplier ?? (query.isGcp ? Self.gcpRegionalMultiplier : 1.0)
        let trimmed = query.display.trimmingCharacters(in: .whitespacesAndNewlines)
        let offlineCommands: Set<String> = ["/help", "/clear", "/exit", "/theme", "/status", "/resume", "/settings", "/version", "/usage", "/model", "/context", "/rewind", "/auth", "/login", "/logout"]
        let commandName = trimmed.components(separatedBy: .whitespaces).first?.lowercased() ?? ""
        let isOfflineCommand = offlineCommands.contains(commandName)
        
        let hasNoMeta = (query.conversationMeta?.totalOutputBytes ?? 0) == 0 &&
            (query.conversationMeta?.inputTokens ?? 0) == 0 &&
            (query.conversationMeta?.cachedInputTokens ?? 0) == 0
        
        if isOfflineCommand && (query.conversationMeta?.llmCalls ?? 0) == 0 && hasNoMeta {
            return (0, 0, 0.0)
        }
        
        if let meta = query.conversationMeta {
            let promptTokens = meta.inputTokens ?? 0
            let cachedTokens = meta.cachedInputTokens ?? 0
            let outTokens = meta.outputTokens ?? 0
            
            if promptTokens > 0 || cachedTokens > 0 || outTokens > 0 {
                let promptCost = (Double(promptTokens) / 1_000_000.0) * inputPricePerMillion
                let cachedCost = (Double(cachedTokens) / 1_000_000.0) * cachedInputPricePerMillion
                let outputCost = (Double(outTokens) / 1_000_000.0) * outputPricePerMillion
                let totalInput = promptTokens + cachedTokens
                return (totalInput, outTokens, (promptCost + cachedCost + outputCost) * multiplier)
            }
        }
        
        let calls = max(1, query.conversationMeta?.llmCalls ?? 1)
        let outBytes = query.conversationMeta?.totalOutputBytes ?? 0
        
        let promptLen = max(10, trimmed.count / 4)
        let contextPerCall = min(15000.0, tier.inputTokens)
        let inputTokens = promptLen + (calls - 1) * Int(contextPerCall) + Int(tier.inputTokens * 0.35)
        
        let outputTokens: Int
        if outBytes > 0 {
            outputTokens = max(80, outBytes / 4)
        } else {
            outputTokens = Int(tier.outputTokens) * calls
        }
        
        let inputCost = (Double(inputTokens) / 1_000_000.0) * inputPricePerMillion
        let outputCost = (Double(outputTokens) / 1_000_000.0) * outputPricePerMillion
        
        return (inputTokens, outputTokens, (inputCost + outputCost) * multiplier)
    }
    public static let carbonStandardPriceCutoffTimestamp: TimeInterval = 1796083200 // 2026-12-01 00:00:00 UTC

    /// Base SKU pricing helper for Gemini 4 Carbon.
    /// Standard tier base rates: $4.00 input, $20.00 output, $0.20 cached input per MTok
    /// (Vertex AI 'us' GCP billing applies the 1.10x regional multiplier -> $4.40 / $22.00 / $0.22).
    public static func gemini4CarbonPricing(at date: Date = Date()) -> (input: Double, output: Double, cached: Double) {
        return (input: 4.00, output: 20.00, cached: 0.20)
    }
    public static func knownModels(at date: Date = Date()) -> [ModelCostInfo] {
        let carbonPricing = gemini4CarbonPricing(at: date)
        return [
            // Gemini 4 Neon: Google Gemini API / Vertex AI Standard tier pricing.
            // Base rates: $3.00/M input, $15.00/M output (incl. thinking), $0.15/M cached input (GCP 1.10x: $3.30 / $16.50 / $0.165).
            ModelCostInfo(name: "Gemini 4 Neon (Low)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.15, tier: .low),
            ModelCostInfo(name: "Gemini 4 Neon (Medium)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.15, tier: .medium),
            ModelCostInfo(name: "Gemini 4 Neon (High)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.15, tier: .high),
            ModelCostInfo(name: "Gemini 4 Neon (XHigh)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.15, tier: .high),
            ModelCostInfo(name: "Orchestrator (Neon)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.15, tier: .high),
            ModelCostInfo(name: "Gemini Web Neon (Low)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.15, tier: .low),

            // Gemini 4 Helium: Google Gemini API / Vertex AI Standard tier pricing.
            // Base rates: $1.50/M input, $7.50/M output (incl. thinking), $0.075/M cached input (GCP 1.10x: $1.65 / $8.25 / $0.0825).
            ModelCostInfo(name: "Gemini 4 Helium (Minimal)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .low),
            ModelCostInfo(name: "Gemini 4 Helium (Low)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .low),
            ModelCostInfo(name: "Gemini 4 Helium (Medium)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .medium),
            ModelCostInfo(name: "Gemini 4 Helium (High)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .high),
            ModelCostInfo(name: "Gemini 4 Helium (XHigh)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .high),

            // Gemini 4 Hydrogen: Google Gemini API Standard tier pricing.
            // Rates are per 1M tokens; cached input is implicit caching.
            ModelCostInfo(name: "Gemini 4 Hydrogen (Low)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .low),
            ModelCostInfo(name: "Gemini 4 Hydrogen (Medium)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .medium),
            ModelCostInfo(name: "Gemini 4 Hydrogen (High)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .high),
            ModelCostInfo(name: "Gemini 4 Hydrogen (XHigh)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.075, tier: .high),

            // Frontier / Gemini 4 Reasoning (Carbon)
            ModelCostInfo(name: "Gemini 4 Carbon (Low)", inputPricePerMillion: carbonPricing.input, outputPricePerMillion: carbonPricing.output, cachedInputPricePerMillion: carbonPricing.cached, tier: .low),
            ModelCostInfo(name: "Gemini 4 Carbon (Medium)", inputPricePerMillion: carbonPricing.input, outputPricePerMillion: carbonPricing.output, cachedInputPricePerMillion: carbonPricing.cached, tier: .medium),
            ModelCostInfo(name: "Gemini 4 Carbon (High)", inputPricePerMillion: carbonPricing.input, outputPricePerMillion: carbonPricing.output, cachedInputPricePerMillion: carbonPricing.cached, tier: .high),
            ModelCostInfo(name: "Orchestrator (Carbon)", inputPricePerMillion: carbonPricing.input, outputPricePerMillion: carbonPricing.output, cachedInputPricePerMillion: carbonPricing.cached, tier: .high),

            // Frontier / Gemini 4 (Argon)
            ModelCostInfo(name: "Gemini 4 Argon (Low)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .low),
            ModelCostInfo(name: "Gemini 4 Argon (Medium)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .medium),
            ModelCostInfo(name: "Gemini 4 Argon (High)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .high),
            ModelCostInfo(name: "Orchestrator (Argon)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .high),

            // Claude 5.5 Series
            ModelCostInfo(name: "Claude Sonnet 5.5 (Low)", inputPricePerMillion: 2.00, outputPricePerMillion: 10.00, cachedInputPricePerMillion: 0.10, tier: .low),
            ModelCostInfo(name: "Claude Sonnet 5.5 (Medium)", inputPricePerMillion: 2.00, outputPricePerMillion: 10.00, cachedInputPricePerMillion: 0.10, tier: .medium),
            ModelCostInfo(name: "Claude Sonnet 5.5 (High)", inputPricePerMillion: 2.00, outputPricePerMillion: 10.00, cachedInputPricePerMillion: 0.10, tier: .high),
            ModelCostInfo(name: "Claude Opus 5.5 (Low)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .low),
            ModelCostInfo(name: "Claude Opus 5.5 (Medium)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .medium),
            ModelCostInfo(name: "Claude Opus 5.5 (High)", inputPricePerMillion: 4.00, outputPricePerMillion: 20.00, cachedInputPricePerMillion: 0.20, tier: .high),

            // Gemini 3.8 Series
            ModelCostInfo(name: "Gemini 3.8 Flash (Low)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .low),
            ModelCostInfo(name: "Gemini 3.8 Flash (Medium)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .medium),
            ModelCostInfo(name: "Gemini 3.8 Flash (High)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .high),
            ModelCostInfo(name: "Gemini 3.8 Flash Cyber", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .high),

            // Gemini 3.7 Series
            ModelCostInfo(name: "Gemini 3.7 Flash (Low)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .low),
            ModelCostInfo(name: "Gemini 3.7 Flash (Medium)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .medium),
            ModelCostInfo(name: "Gemini 3.7 Flash (High)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .high),

            // Gemini 3.6 Series
            ModelCostInfo(name: "Gemini 3.6 Flash (Low)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .low),
            ModelCostInfo(name: "Gemini 3.6 Flash (Medium)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .medium),
            ModelCostInfo(name: "Gemini 3.6 Flash (High)", inputPricePerMillion: 1.50, outputPricePerMillion: 7.50, cachedInputPricePerMillion: 0.15, tier: .high),

            // Gemini 3.5 & 3.1 Series
            ModelCostInfo(name: "Gemini 3.5 Flash Lite", inputPricePerMillion: 0.30, outputPricePerMillion: 2.50, cachedInputPricePerMillion: 0.03, tier: .low),
            ModelCostInfo(name: "Gemini 3.5 Flash (Low)", inputPricePerMillion: 1.50, outputPricePerMillion: 9.00, cachedInputPricePerMillion: 0.15, tier: .low),
            ModelCostInfo(name: "Gemini 3.5 Flash (Medium)", inputPricePerMillion: 1.50, outputPricePerMillion: 9.00, cachedInputPricePerMillion: 0.15, tier: .medium),
            ModelCostInfo(name: "Gemini 3.5 Flash (High)", inputPricePerMillion: 1.50, outputPricePerMillion: 9.00, cachedInputPricePerMillion: 0.15, tier: .high),
            ModelCostInfo(name: "Gemini 3.1 Pro (Low)", inputPricePerMillion: 2.00, outputPricePerMillion: 12.00, cachedInputPricePerMillion: 0.20, tier: .low),
            ModelCostInfo(name: "Gemini 3.1 Pro (High)", inputPricePerMillion: 2.00, outputPricePerMillion: 12.00, cachedInputPricePerMillion: 0.20, tier: .high),

            // Legacy Claude 4.6 (Historical)
            ModelCostInfo(name: "Claude Sonnet 4.6 (Thinking)", inputPricePerMillion: 3.00, outputPricePerMillion: 15.00, cachedInputPricePerMillion: 0.30, tier: .thinking),
            ModelCostInfo(name: "Claude Opus 4.6 (Thinking)", inputPricePerMillion: 5.00, outputPricePerMillion: 25.00, cachedInputPricePerMillion: 0.50, tier: .thinking),

            // Open Source
            ModelCostInfo(name: "GPT-OSS 120B (Medium)", inputPricePerMillion: 0.15, outputPricePerMillion: 0.60, cachedInputPricePerMillion: 0.015, tier: .medium),
            ModelCostInfo(name: "GPT-OSS-120B", inputPricePerMillion: 0.15, outputPricePerMillion: 0.60, cachedInputPricePerMillion: 0.015, tier: .medium)
        ]
    }
}

/// Global convenience accessor for date-aware Gemini 4 Carbon pricing
nonisolated public func gemini4CarbonPricing(at date: Date = Date()) -> (input: Double, output: Double, cached: Double) {
    ModelCostInfo.gemini4CarbonPricing(at: date)
}

nonisolated public var knownModels: [ModelCostInfo] {
    ModelCostInfo.knownModels(at: Date())
}

nonisolated public func knownModels(at date: Date) -> [ModelCostInfo] {
    ModelCostInfo.knownModels(at: date)
}

nonisolated public var defaultGeminiModel: ModelCostInfo {
    knownModels.first(where: { $0.name == "Gemini 3.8 Flash (High)" }) ??
    knownModels.first(where: { $0.name == "Gemini 3.7 Flash (High)" }) ??
    knownModels[0]
}

// MARK: - Canonical Model Consolidation & Aggregation

nonisolated public func canonicalModelDisplayName(from rawName: String) -> String {
    var name = rawName
    for suffix in [" (XHigh)", " (Minimal)", " (Low)", " (Medium)", " (High)", " (Thinking)", " (current)"] {
        name = name.replacingOccurrences(of: suffix, with: "")
    }
    let lower = name.lowercased()
    if lower.contains("neon") {
        if lower.contains("web") {
            return "Gemini Web Neon"
        }
        return "Gemini 4 Neon"
    } else if lower.contains("helium") {
        return "Gemini 4 Helium"
    } else if lower.contains("hydrogen") {
        return "Gemini 4 Hydrogen"
    } else if lower.contains("carbon") {
        return "Gemini 4 Carbon"
    } else if lower.contains("argon") {
        return "Gemini 4 Argon"
    } else if lower.contains("sonnet 5.5") {
        return "Claude Sonnet 5.5"
    } else if lower.contains("opus 5.5") {
        return "Claude Opus 5.5"
    } else if lower.contains("3.8 flash") || lower.contains("flash 3.8") {
        return "Gemini 3.8 Flash"
    } else if lower.contains("3.7 flash") || lower.contains("flash 3.7") {
        return "Gemini 3.7 Flash"
    } else if lower.contains("3.6 flash") || lower.contains("flash 3.6") {
        return "Gemini 3.6 Flash"
    } else if lower.contains("3.5 flash lite") || lower.contains("flash-lite") || lower.contains("flash lite") {
        return "Gemini 3.5 Flash Lite"
    } else if lower.contains("3.5 flash") || lower.contains("flash 3.5") {
        return "Gemini 3.5 Flash"
    }
    return name
}

nonisolated public extension UsageTimeBucket {
    /// Returns model breakdown grouped and summed by canonical model name
    var consolidatedModelBreakdown: [String: Double] {
        var result: [String: Double] = [:]
        for (rawModel, cost) in modelBreakdown where cost > 0 {
            let canonical = canonicalModelDisplayName(from: rawModel)
            result[canonical, default: 0.0] += cost
        }
        return result
    }
    
    var consolidatedGcpModelBreakdown: [String: Double] {
        var result: [String: Double] = [:]
        for (rawModel, cost) in gcpModelBreakdown where cost > 0 {
            let canonical = canonicalModelDisplayName(from: rawModel)
            result[canonical, default: 0.0] += cost
        }
        return result
    }
    
    var consolidatedQuotaModelBreakdown: [String: Double] {
        var result: [String: Double] = [:]
        for (rawModel, cost) in quotaModelBreakdown where cost > 0 {
            let canonical = canonicalModelDisplayName(from: rawModel)
            result[canonical, default: 0.0] += cost
        }
        return result
    }
}

nonisolated public extension Sequence where Element == UsageTimeBucket {
    var aggregatedModelBreakdown: [String: Double] {
        var result: [String: Double] = [:]
        for bucket in self {
            for (model, cost) in bucket.consolidatedModelBreakdown {
                result[model, default: 0.0] += cost
            }
        }
        return result
    }
    
    var aggregatedGcpModelBreakdown: [String: Double] {
        var result: [String: Double] = [:]
        for bucket in self {
            for (model, cost) in bucket.consolidatedGcpModelBreakdown {
                result[model, default: 0.0] += cost
            }
        }
        return result
    }
    
    var aggregatedQuotaModelBreakdown: [String: Double] {
        var result: [String: Double] = [:]
        for bucket in self {
            for (model, cost) in bucket.consolidatedQuotaModelBreakdown {
                result[model, default: 0.0] += cost
            }
        }
        return result
    }
    
    var aggregatedTotalCost: Double {
        reduce(0.0) { $0 + $1.totalCost }
    }
    
    var aggregatedGcpCost: Double {
        reduce(0.0) { $0 + $1.gcpCost }
    }
    
    var aggregatedQuotaCost: Double {
        reduce(0.0) { $0 + $1.quotaCost }
    }
    
    var aggregatedInputTokens: Int {
        reduce(0) { $0 + $1.inputTokens }
    }
    
    var aggregatedOutputTokens: Int {
        reduce(0) { $0 + $1.outputTokens }
    }
    
    var aggregatedGcpTokens: Int {
        reduce(0) { $0 + ($1.gcpInputTokens + $1.gcpOutputTokens) }
    }
    
    var aggregatedQuotaTokens: Int {
        reduce(0) { $0 + ($1.quotaInputTokens + $1.quotaOutputTokens) }
    }
    
    var aggregatedQueryCount: Int {
        reduce(0) { $0 + $1.queryCount }
    }
    
    var aggregatedGcpQueryCount: Int {
        reduce(0) { $0 + $1.gcpQueryCount }
    }
    
    var aggregatedQuotaQueryCount: Int {
        reduce(0) { $0 + $1.quotaQueryCount }
    }
}

public enum AccountFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case subscription = "Sub"
    case gcp = "GCP"
    
    public var id: String { rawValue }
}

public enum MenuBarAccountTarget: String, Codable, CaseIterable, Identifiable {
    case subscription = "Subscription Quota"
    case gcp = "GCP Cloud Credit"
    case auto = "Dynamic (Active Session)"
    
    public var id: String { rawValue }
}

// MARK: - Muse (muse.ai) Quota Models

nonisolated public enum MuseFetchStatus: Equatable, Sendable {
    case idle
    case loading
    case connected
    case missingSession(String)
    case sessionExpired(String)
    case error(String)
}

nonisolated public struct MuseQuotaInfo: Codable, Equatable, Hashable, Sendable {
    public let planName: String
    public let subscriptionType: String
    public let percentUsed: Double
    public let resetsAt: Date?
    public let statusSubtitle: String?
    public let usageRowLabel: String?
    public let usageRowValueLabel: String?
    public let quotaStatus: String?
    public let topupRowLabel: String?
    public let topupRowValueLabel: String?
    public let topupBalance: Double?
    public let topupTotal: Double?
    public let renewsAt: Date?
    public let lastUpdated: Date

    public init(
        planName: String,
        subscriptionType: String,
        percentUsed: Double,
        resetsAt: Date? = nil,
        statusSubtitle: String? = nil,
        usageRowLabel: String? = nil,
        usageRowValueLabel: String? = nil,
        quotaStatus: String? = nil,
        topupRowLabel: String? = nil,
        topupRowValueLabel: String? = nil,
        topupBalance: Double? = nil,
        topupTotal: Double? = nil,
        renewsAt: Date? = nil,
        lastUpdated: Date = Date()
    ) {
        self.planName = planName
        self.subscriptionType = subscriptionType
        self.percentUsed = min(100.0, max(0.0, percentUsed))
        self.resetsAt = resetsAt
        self.statusSubtitle = statusSubtitle
        self.usageRowLabel = usageRowLabel
        self.usageRowValueLabel = usageRowValueLabel
        self.quotaStatus = quotaStatus
        self.topupRowLabel = topupRowLabel
        self.topupRowValueLabel = topupRowValueLabel
        self.topupBalance = topupBalance
        self.topupTotal = topupTotal
        self.renewsAt = renewsAt
        self.lastUpdated = lastUpdated
    }

    public var remainingFraction: Double {
        max(0.0, min(1.0, (100.0 - percentUsed) / 100.0))
    }

    public var remainingPercent: Double {
        remainingFraction * 100.0
    }

    public var shortPlanBadge: String {
        let lower = "\(subscriptionType) \(planName)".lowercased()
        if lower.contains("maximum") || lower.contains("max") { return "MAX" }
        if lower.contains("power") { return "POWER" }
        if lower.contains("free") { return "FREE" }
        return subscriptionType.uppercased()
    }

    public var topupRemainingFraction: Double? {
        guard let balance = topupBalance, let total = topupTotal, total > 0 else { return nil }
        return max(0.0, min(1.0, balance / total))
    }

    public var topupTokensLeftText: String? {
        if let extracted = Self.extractTokensLeft(from: topupRowValueLabel) {
            return extracted
        }
        if let label = topupRowValueLabel, !label.isEmpty {
            return label
        }
        if let balance = topupBalance, balance > 0 {
            return String(format: "$%.2f left", balance / 1_000_000.0)
        }
        return nil
    }

    public var weeklyTokensLeftText: String? {
        Self.extractTokensLeft(from: usageRowValueLabel)
    }

    public func compactCountdown(now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let diff = resetsAt.timeIntervalSince(now)
        guard diff > 0 else { return "Resetting…" }
        let totalMinutes = Int(diff) / 60
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(max(1, minutes))m"
        }
    }

    public func ultraCompactCountdown(now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let diff = resetsAt.timeIntervalSince(now)
        guard diff > 0 else { return "now" }
        let totalMinutes = Int(diff) / 60
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        if days > 0 {
            return "\(days)d"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(max(1, totalMinutes))m"
        }
    }

    public func normalizedForCurrentTime(now: Date = Date()) -> MuseQuotaInfo {
        guard let resetsAt, resetsAt <= now, percentUsed > 0 else {
            return self
        }
        return MuseQuotaInfo(
            planName: planName,
            subscriptionType: subscriptionType,
            percentUsed: 0.0,
            resetsAt: nil,
            statusSubtitle: "Weekly limit reset",
            usageRowLabel: usageRowLabel,
            usageRowValueLabel: "0% used",
            quotaStatus: quotaStatus,
            topupRowLabel: topupRowLabel,
            topupRowValueLabel: topupRowValueLabel,
            topupBalance: topupBalance,
            topupTotal: topupTotal,
            renewsAt: renewsAt,
            lastUpdated: lastUpdated
        )
    }

    public func pacing(now: Date = Date()) -> QuotaPacing? {
        guard let resetsAt else { return nil }
        return QuotaPacing.compute(
            remainingFraction: remainingFraction,
            resetsAt: resetsAt,
            windowDuration: 7.0 * 86400.0,
            now: now
        )
    }

    private static func extractTokensLeft(from label: String?) -> String? {
        guard let label,
              let regex = try? NSRegularExpression(pattern: #"\(([^()]+ tokens left)\)"#) else {
            return nil
        }
        let ns = label as NSString
        guard let match = regex.firstMatch(in: label, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }
}

// MARK: - Gemini Web (gemini.google.com) Quota Models

nonisolated public enum GeminiWebFetchStatus: Equatable, Sendable {
    case idle
    case loading
    case connected
    case missingSession(String)
    case sessionExpired(String)
    case error(String)
}

nonisolated public struct GeminiWebWindowQuota: Codable, Equatable, Hashable, Sendable {
    public let percentUsed: Double
    public let resetsAt: Date?
    public let remaining: Double?
    public let limit: Double?
    public let windowDuration: TimeInterval

    public init(
        percentUsed: Double,
        resetsAt: Date? = nil,
        remaining: Double? = nil,
        limit: Double? = nil,
        windowDuration: TimeInterval
    ) {
        self.percentUsed = min(100.0, max(0.0, percentUsed))
        self.resetsAt = resetsAt
        self.remaining = remaining
        self.limit = limit
        self.windowDuration = windowDuration
    }

    public var remainingFraction: Double {
        max(0.0, min(1.0, (100.0 - percentUsed) / 100.0))
    }

    public var remainingPercent: Double {
        remainingFraction * 100.0
    }

    /// Total GXU credit pool size, using the explicit server limit when available or inferring it from `remaining` and `percentUsed`.
    public var effectiveLimit: Double? {
        effectiveLimit(fallbackLimit: nil)
    }

    /// Total GXU credit pool size, snapping within 2 GXU to a previously observed limit and falling back
    /// to `fallbackLimit` when `percentUsed >= 99.9%` makes `remaining / remainingFraction` undefined.
    public func effectiveLimit(fallbackLimit: Double?) -> Double? {
        if let limit, limit > 0 {
            return limit
        }
        if let remaining, remaining >= 0 {
            let remFrac = remainingFraction
            if remFrac > 0.001 {
                let inferred = (remaining / remFrac).rounded()
                if let fallbackLimit, fallbackLimit > 0, abs(inferred - fallbackLimit) <= 2.0 {
                    return fallbackLimit
                }
                return inferred
            }
        }
        if let fallbackLimit, fallbackLimit > 0 {
            return fallbackLimit
        }
        return nil
    }

    /// Estimated GXU credits consumed in this window (`effectiveLimit - remaining`).
    public var usedCredits: Double? {
        usedCredits(fallbackLimit: nil)
    }

    /// Estimated GXU credits consumed in this window (`effectiveLimit - remaining`), surviving 100% exhaustion via `fallbackLimit`.
    public func usedCredits(fallbackLimit: Double?) -> Double? {
        guard let total = effectiveLimit(fallbackLimit: fallbackLimit), total >= 0 else { return nil }
        if let remaining {
            return max(0.0, total - remaining)
        }
        if percentUsed >= 99.9 {
            return total
        }
        return nil
    }

    /// Returns true if this window's start time (`resetsAt - windowDuration`) falls on the same calendar day as `now`.
    public func startedToday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let resetsAt, windowDuration > 0 else { return false }
        let startedAt = resetsAt.addingTimeInterval(-windowDuration)
        return calendar.isDate(startedAt, inSameDayAs: now)
    }

    public func compactCountdown(now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let diff = resetsAt.timeIntervalSince(now)
        guard diff > 0 else { return "Resetting…" }
        let totalMinutes = Int(diff) / 60
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(max(1, minutes))m"
        }
    }

    public func ultraCompactCountdown(now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let diff = resetsAt.timeIntervalSince(now)
        guard diff > 0 else { return "now" }
        let totalMinutes = Int(diff) / 60
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        if days > 0 {
            return "\(days)d"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(max(1, totalMinutes))m"
        }
    }

    public func pacing(now: Date = Date()) -> QuotaPacing? {
        guard let resetsAt else { return nil }
        return QuotaPacing.compute(
            remainingFraction: remainingFraction,
            resetsAt: resetsAt,
            windowDuration: windowDuration,
            now: now
        )
    }

    public func normalizedForCurrentTime(now: Date = Date()) -> GeminiWebWindowQuota {
        guard let resetsAt, resetsAt <= now else {
            return self
        }
        return GeminiWebWindowQuota(
            percentUsed: 0.0,
            resetsAt: nil,
            remaining: limit,
            limit: limit,
            windowDuration: windowDuration
        )
    }
}

nonisolated public struct GeminiWebQuotaInfo: Codable, Equatable, Hashable, Sendable {
    public let accountEmail: String?
    public let planName: String
    public let fiveHour: GeminiWebWindowQuota?
    public let weekly: GeminiWebWindowQuota?
    public let lastUpdated: Date
    public let authUserIndex: Int?

    public init(
        accountEmail: String? = nil,
        planName: String = "Gemini Web",
        fiveHour: GeminiWebWindowQuota? = nil,
        weekly: GeminiWebWindowQuota? = nil,
        lastUpdated: Date = Date(),
        authUserIndex: Int? = nil
    ) {
        self.accountEmail = accountEmail
        self.planName = planName
        self.fiveHour = fiveHour
        self.weekly = weekly
        self.lastUpdated = lastUpdated
        self.authUserIndex = authUserIndex
    }

    public var accountKey: String {
        if let clean = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !clean.isEmpty {
            return clean
        }
        return "u/\(authUserIndex ?? 0)"
    }

    public var shortAccountLabel: String {
        if let clean = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty {
            let local = clean.split(separator: "@", maxSplits: 1).first.map(String.init) ?? clean
            if local.count <= 14 {
                return local
            }
            return String(local.prefix(13)) + "…"
        }
        if let idx = authUserIndex {
            return "u/\(idx)"
        }
        return "Web"
    }

    public var usageURL: String {
        if let idx = authUserIndex, idx >= 0 {
            return "https://gemini.google.com/u/\(idx)/usage"
        }
        return "https://gemini.google.com/usage"
    }

    /// Returns the tighter (higher percentUsed) of the 5-hour and weekly windows, matching Gemini's own badge.
    public var primaryWindow: GeminiWebWindowQuota? {
        switch (fiveHour, weekly) {
        case (let f?, let w?):
            return f.percentUsed >= w.percentUsed ? f : w
        case (let f?, nil):
            return f
        case (nil, let w?):
            return w
        case (nil, nil):
            return nil
        }
    }

    public var shortPlanBadge: String {
        let lower = planName.lowercased()
        if lower.contains("ultra") { return "ULTRA" }
        if lower.contains("pro") || lower.contains("advanced") { return "PRO" }
        if lower.contains("plus") { return "PLUS" }
        if lower.contains("workspace") { return "WORK" }
        if lower.contains("free") { return "FREE" }
        return "WEB"
    }

    public func normalizedForCurrentTime(now: Date = Date()) -> GeminiWebQuotaInfo {
        GeminiWebQuotaInfo(
            accountEmail: accountEmail,
            planName: planName,
            fiveHour: fiveHour?.normalizedForCurrentTime(now: now),
            weekly: weekly?.normalizedForCurrentTime(now: now),
            lastUpdated: lastUpdated,
            authUserIndex: authUserIndex
        )
    }

    public func withAuthUserIndex(_ index: Int?) -> GeminiWebQuotaInfo {
        GeminiWebQuotaInfo(
            accountEmail: accountEmail,
            planName: planName,
            fiveHour: fiveHour,
            weekly: weekly,
            lastUpdated: lastUpdated,
            authUserIndex: index
        )
    }
}

// MARK: - Gemini Web Neon GXU-Delta Cost Estimator

nonisolated public enum GeminiWebCostProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case neonTask = "Gemini Web Neon (Task)"
    case neonLow = "Gemini Web Neon (Low)"
    case custom = "Custom"

    public var id: String { rawValue }

    public var modelDisplayName: String {
        "Gemini Web Neon"
    }

    public var shortLabel: String {
        switch self {
        case .neonTask: return "Task"
        case .neonLow: return "Low"
        case .custom: return "Custom"
        }
    }

    /// Calibrated API-equivalent USD per 1,000 GXU credits based on Gemini 4 Neon pricing ($3/M input, $0.15/M cached, $15/M output incl. thinking)
    /// and observed Gemini Web GXU pool capacities (~2,400 GXU / 5h, ~48,384 GXU / 7d on Pro).
    public var defaultDollarsPer1000Gxu: Double {
        switch self {
        case .neonTask: return 2.50
        case .neonLow: return 1.50
        case .custom: return 2.50
        }
    }

    public var caption: String {
        switch self {
        case .neonTask: return "Default · $2.50 / 1k GXU"
        case .neonLow: return "Light chat · $1.50 / 1k GXU"
        case .custom: return "Custom $/1k GXU calibration"
        }
    }
}

nonisolated public struct GeminiWebDailyBucket: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { periodKey }
    public let periodKey: String
    public let date: Date
    public let credits: Double
    public let estimatedCost: Double

    public init(periodKey: String, date: Date, credits: Double, estimatedCost: Double) {
        self.periodKey = periodKey
        self.date = date
        self.credits = credits
        self.estimatedCost = estimatedCost
    }
}

nonisolated public struct GeminiWebCostLedger: Codable, Equatable, Sendable {
    public var lastAccountKey: String?
    public var lastPoolKey: String?
    public var lastRemainingCredits: Double?
    public var lastUsedCredits: Double?
    public var lastResetsAt: Date?
    public var lastSampledAt: Date?
    public var dailyCreditsByDayKey: [String: Double]
    public var totalTrackedCredits: Double
    public var sampleCount: Int
    public var lastKnownWeeklyLimit: Double?
    public var lastKnownFiveHourLimit: Double?
    public var sameDayFloorByDayKey: [String: Double]

    private enum CodingKeys: String, CodingKey {
        case lastAccountKey
        case lastPoolKey
        case lastRemainingCredits
        case lastUsedCredits
        case lastResetsAt
        case lastSampledAt
        case dailyCreditsByDayKey
        case totalTrackedCredits
        case sampleCount
        case lastKnownWeeklyLimit
        case lastKnownFiveHourLimit
        case sameDayFloorByDayKey
    }

    public init(
        lastAccountKey: String? = nil,
        lastPoolKey: String? = nil,
        lastRemainingCredits: Double? = nil,
        lastUsedCredits: Double? = nil,
        lastResetsAt: Date? = nil,
        lastSampledAt: Date? = nil,
        dailyCreditsByDayKey: [String: Double] = [:],
        totalTrackedCredits: Double = 0.0,
        sampleCount: Int = 0,
        lastKnownWeeklyLimit: Double? = nil,
        lastKnownFiveHourLimit: Double? = nil,
        sameDayFloorByDayKey: [String: Double] = [:]
    ) {
        self.lastAccountKey = lastAccountKey
        self.lastPoolKey = lastPoolKey
        self.lastRemainingCredits = lastRemainingCredits
        self.lastUsedCredits = lastUsedCredits
        self.lastResetsAt = lastResetsAt
        self.lastSampledAt = lastSampledAt
        self.dailyCreditsByDayKey = dailyCreditsByDayKey
        self.totalTrackedCredits = totalTrackedCredits
        self.sampleCount = sampleCount
        self.lastKnownWeeklyLimit = lastKnownWeeklyLimit
        self.lastKnownFiveHourLimit = lastKnownFiveHourLimit
        self.sameDayFloorByDayKey = sameDayFloorByDayKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.lastAccountKey = try c.decodeIfPresent(String.self, forKey: .lastAccountKey)
        self.lastPoolKey = try c.decodeIfPresent(String.self, forKey: .lastPoolKey)
        self.lastRemainingCredits = try c.decodeIfPresent(Double.self, forKey: .lastRemainingCredits)
        self.lastUsedCredits = try c.decodeIfPresent(Double.self, forKey: .lastUsedCredits)
        self.lastResetsAt = try c.decodeIfPresent(Date.self, forKey: .lastResetsAt)
        self.lastSampledAt = try c.decodeIfPresent(Date.self, forKey: .lastSampledAt)
        self.dailyCreditsByDayKey = try c.decodeIfPresent([String: Double].self, forKey: .dailyCreditsByDayKey) ?? [:]
        self.totalTrackedCredits = try c.decodeIfPresent(Double.self, forKey: .totalTrackedCredits) ?? 0.0
        self.sampleCount = try c.decodeIfPresent(Int.self, forKey: .sampleCount) ?? 0
        self.lastKnownWeeklyLimit = try c.decodeIfPresent(Double.self, forKey: .lastKnownWeeklyLimit)
        self.lastKnownFiveHourLimit = try c.decodeIfPresent(Double.self, forKey: .lastKnownFiveHourLimit)
        self.sameDayFloorByDayKey = try c.decodeIfPresent([String: Double].self, forKey: .sameDayFloorByDayKey) ?? [:]
    }

    public static let empty = GeminiWebCostLedger()

    /// Records a live `GeminiWebQuotaInfo` snapshot, computing the positive GXU credit burn since the previous observation.
    /// Prefers the 7-day (`GXU_WEEKLY`) pool for unbroken high-resolution accumulation and falls back to the 5-hour pool.
    /// Guards against 100% exhaustion (via cached pool limits), pool capacity resizes, and mid-day 5h resets (via persisted same-day floor).
    /// Returns the newly recorded positive GXU credit delta (0 on initial anchor or account switch).
    @discardableResult
    public mutating func recordSnapshot(
        _ quota: GeminiWebQuotaInfo,
        at now: Date = Date(),
        calendar: Calendar = .current,
        recordSameDayFloor: Bool = true
    ) -> Double {
        let normalized = quota.normalizedForCurrentTime(now: now)
        let prevWeeklyLimit = lastKnownWeeklyLimit
        let prevFiveHourLimit = lastKnownFiveHourLimit
        let prevAccountKey = lastAccountKey

        let accountKey = normalized.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedAccount = (accountKey?.isEmpty == false) ? accountKey! : "default"

        let sameAccountAsPrev = (prevAccountKey == nil || prevAccountKey == normalizedAccount)
        let usablePrevWeeklyLimit = sameAccountAsPrev ? prevWeeklyLimit : nil
        let usablePrevFiveHourLimit = sameAccountAsPrev ? prevFiveHourLimit : nil

        // Refresh observed pool limits (preferring non-exhausted snapshots so inferred totals stay crisp)
        if let weekly = normalized.weekly {
            if let explicit = weekly.limit, explicit > 0 {
                lastKnownWeeklyLimit = explicit
            } else if weekly.percentUsed < 99.5, let inferred = weekly.effectiveLimit(fallbackLimit: usablePrevWeeklyLimit), inferred > 0 {
                lastKnownWeeklyLimit = inferred
            } else if lastKnownWeeklyLimit == nil, let fallback = usablePrevWeeklyLimit, fallback > 0 {
                lastKnownWeeklyLimit = fallback
            }
        }
        if let fiveHour = normalized.fiveHour {
            if let explicit = fiveHour.limit, explicit > 0 {
                lastKnownFiveHourLimit = explicit
            } else if fiveHour.percentUsed < 99.5, let inferred = fiveHour.effectiveLimit(fallbackLimit: usablePrevFiveHourLimit), inferred > 0 {
                lastKnownFiveHourLimit = inferred
            } else if lastKnownFiveHourLimit == nil, let fallback = usablePrevFiveHourLimit, fallback > 0 {
                lastKnownFiveHourLimit = fallback
            }
        }

        let todayKey = Self.dayKey(for: now, calendar: calendar)
        if recordSameDayFloor && sameAccountAsPrev {
            if let fiveHour = normalized.fiveHour,
               fiveHour.startedToday(now: now, calendar: calendar),
               let fhUsed = fiveHour.usedCredits(fallbackLimit: lastKnownFiveHourLimit),
               fhUsed >= 0.5 {
                sameDayFloorByDayKey[todayKey] = max(sameDayFloorByDayKey[todayKey] ?? 0.0, fhUsed)
            }
            if let weekly = normalized.weekly,
               weekly.startedToday(now: now, calendar: calendar),
               let wkUsed = weekly.usedCredits(fallbackLimit: lastKnownWeeklyLimit),
               wkUsed >= 0.5 {
                sameDayFloorByDayKey[todayKey] = max(sameDayFloorByDayKey[todayKey] ?? 0.0, wkUsed)
            }
            pruneOldDays(relativeTo: now, keepDays: 90, calendar: calendar)
        }

        let selected: (poolKey: String, window: GeminiWebWindowQuota, prevLimit: Double?, activeLimit: Double?)? = {
            if let weekly = normalized.weekly,
               (weekly.remaining != nil || (lastKnownWeeklyLimit ?? 0) > 0) {
                return ("weekly", weekly, usablePrevWeeklyLimit, lastKnownWeeklyLimit)
            }
            if let fiveHour = normalized.fiveHour,
               (fiveHour.remaining != nil || (lastKnownFiveHourLimit ?? 0) > 0) {
                return ("fiveHour", fiveHour, usablePrevFiveHourLimit, lastKnownFiveHourLimit)
            }
            return nil
        }()

        guard let selected else {
            return 0.0
        }

        let resolvedRemaining: Double? = {
            if let rem = selected.window.remaining {
                return rem
            }
            if let limit = selected.activeLimit, limit > 0 {
                return max(0.0, limit * selected.window.remainingFraction)
            }
            return nil
        }()

        guard let currentRemaining = resolvedRemaining else {
            return 0.0
        }

        let currentUsed = selected.window.usedCredits(fallbackLimit: selected.activeLimit) ?? 0.0

        defer {
            self.lastAccountKey = normalizedAccount
            self.lastPoolKey = selected.poolKey
            self.lastRemainingCredits = currentRemaining
            self.lastUsedCredits = currentUsed
            self.lastResetsAt = selected.window.resetsAt
            self.lastSampledAt = now
            self.sampleCount += 1
        }

        // Initial anchor, account switch, or pool switch: seed baseline without attributing prior multi-day carry-over to Today.
        guard let prevRemaining = lastRemainingCredits,
              prevAccountKey == normalizedAccount,
              lastPoolKey == selected.poolKey else {
            return 0.0
        }

        let resetAdvanced: Bool = {
            guard let prevReset = lastResetsAt, let newReset = selected.window.resetsAt else {
                return false
            }
            return newReset.timeIntervalSince(prevReset) > 600.0
        }()

        let limitResized: Bool = {
            guard let prevLim = selected.prevLimit, let newLim = selected.activeLimit, prevLim > 0, newLim > 0 else {
                return false
            }
            return abs(newLim - prevLim) > max(100.0, prevLim * 0.05)
        }()

        let remainingJumpedUp = currentRemaining > prevRemaining + 1.0
        let rawDelta: Double
        if resetAdvanced || remainingJumpedUp {
            // Window rolled over: any burn already present in the new window is fresh spend.
            rawDelta = max(0.0, currentUsed)
        } else if limitResized {
            // Pool capacity changed (e.g. Google resized tier limit): compare used credits instead of remaining
            // so a capacity drop never creates a phantom burn spike.
            rawDelta = max(0.0, currentUsed - (lastUsedCredits ?? 0.0))
        } else {
            // Same window: exact remainingCredits delta avoids percentageUsed rounding jitter.
            rawDelta = max(0.0, prevRemaining - currentRemaining)
        }

        guard rawDelta >= 0.5 else {
            return 0.0
        }

        dailyCreditsByDayKey[todayKey, default: 0.0] += rawDelta
        totalTrackedCredits += rawDelta
        pruneOldDays(relativeTo: now, keepDays: 90, calendar: calendar)
        return rawDelta
    }

    public func effectiveCredits(forDayKey key: String) -> Double {
        max(dailyCreditsByDayKey[key] ?? 0.0, sameDayFloorByDayKey[key] ?? 0.0)
    }

    public func effectiveTodayCredits(now: Date = Date(), calendar: Calendar = .current) -> Double {
        let key = Self.dayKey(for: now, calendar: calendar)
        return effectiveCredits(forDayKey: key)
    }

    public func effectiveCredits(forLastDays days: Int, now: Date = Date(), calendar: Calendar = .current) -> Double {
        guard days > 0 else { return 0.0 }
        var total = 0.0
        for offset in 0..<days {
            if let dayDate = calendar.date(byAdding: .day, value: -offset, to: now) {
                let key = Self.dayKey(for: dayDate, calendar: calendar)
                total += effectiveCredits(forDayKey: key)
            }
        }
        return total
    }

    public func todayCredits(now: Date = Date(), calendar: Calendar = .current) -> Double {
        let key = Self.dayKey(for: now, calendar: calendar)
        return dailyCreditsByDayKey[key] ?? 0.0
    }

    public func credits(forLastDays days: Int, now: Date = Date(), calendar: Calendar = .current) -> Double {
        guard days > 0 else { return 0.0 }
        var total = 0.0
        for offset in 0..<days {
            if let dayDate = calendar.date(byAdding: .day, value: -offset, to: now) {
                let key = Self.dayKey(for: dayDate, calendar: calendar)
                total += dailyCreditsByDayKey[key] ?? 0.0
            }
        }
        return total
    }

    public func last7DaysCredits(now: Date = Date(), calendar: Calendar = .current) -> Double {
        credits(forLastDays: 7, now: now, calendar: calendar)
    }

    public func dailyBuckets(
        days: Int?,
        sinceDate: Date? = nil,
        dollarsPer1000Gxu: Double,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [GeminiWebDailyBucket] {
        let todayStart = calendar.startOfDay(for: now)
        let startDay: Date
        if let days, days > 0 {
            startDay = calendar.date(byAdding: .day, value: -(days - 1), to: todayStart) ?? todayStart
        } else if let sinceDate {
            let candidate = calendar.startOfDay(for: sinceDate)
            startDay = min(candidate, todayStart)
        } else {
            let defaultStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            var allKeys = Set(dailyCreditsByDayKey.keys)
            allKeys.formUnion(sameDayFloorByDayKey.keys)
            if let minKey = allKeys.min(), let parsed = Self.date(fromDayKey: minKey, calendar: calendar) {
                startDay = min(calendar.startOfDay(for: parsed), defaultStart)
            } else {
                startDay = defaultStart
            }
        }

        var buckets: [GeminiWebDailyBucket] = []
        var cursor = startDay
        while cursor <= todayStart {
            let key = Self.dayKey(for: cursor, calendar: calendar)
            let credits = effectiveCredits(forDayKey: key)
            let cost = Self.estimatedUSD(forCredits: credits, dollarsPer1000Gxu: dollarsPer1000Gxu)
            buckets.append(GeminiWebDailyBucket(periodKey: key, date: cursor, credits: credits, estimatedCost: cost))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return buckets
    }

    public static func estimatedUSD(forCredits credits: Double, dollarsPer1000Gxu: Double) -> Double {
        guard credits > 0, dollarsPer1000Gxu > 0 else { return 0.0 }
        return (credits / 1000.0) * dollarsPer1000Gxu
    }

    public static func formatGxu(_ credits: Double) -> String {
        let rounded = max(0.0, credits).rounded()
        if rounded >= 10_000 {
            return String(format: "%.1fk GXU", rounded / 1000.0)
        }
        let intVal = Int(rounded)
        if intVal >= 1_000 {
            let thousands = intVal / 1_000
            let remainder = intVal % 1_000
            return String(format: "%d,%03d GXU", thousands, remainder)
        }
        return "\(intVal) GXU"
    }

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 1, comps.day ?? 1)
    }

    public static func date(fromDayKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private mutating func pruneOldDays(relativeTo now: Date, keepDays: Int, calendar: Calendar) {
        guard let cutoffDate = calendar.date(byAdding: .day, value: -keepDays, to: now) else { return }
        let cutoffKey = Self.dayKey(for: cutoffDate, calendar: calendar)
        dailyCreditsByDayKey = dailyCreditsByDayKey.filter { $0.key >= cutoffKey }
        sameDayFloorByDayKey = sameDayFloorByDayKey.filter { $0.key >= cutoffKey }
    }
}

// MARK: - Quota Allowance Pacing Engine

nonisolated public struct QuotaPacing: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case surplus
        case onTrack
        case behind
    }

    public let expectedRemainingFraction: Double
    public let actualRemainingFraction: Double
    public let deltaFraction: Double
    public let timeRemaining: TimeInterval
    public let windowDuration: TimeInterval
    public let status: Status

    public var deltaPercentPoints: Double {
        deltaFraction * 100.0
    }

    public var deltaLabel: String {
        let rounded = Int(deltaPercentPoints.rounded())
        if status == .onTrack || rounded == 0 {
            return "On pace"
        } else if rounded > 0 {
            return "+\(rounded)% ahead"
        } else {
            return "\(rounded)% pace"
        }
    }

    public var budgetLabel: String {
        let remPct = actualRemainingFraction * 100.0
        if remPct <= 0.05 {
            return "Exhausted"
        }
        let isWeekly = windowDuration >= 2.0 * 86400.0
        if isWeekly {
            let daysLeft = timeRemaining / 86400.0
            if daysLeft > 1.05 {
                let perDay = remPct / daysLeft
                return "~\(Self.formatRatePercent(perDay))%/day"
            } else {
                let hoursLeft = max(1, Int((timeRemaining / 3600.0).rounded()))
                return "\(Self.formatSmartPercent(remPct)) for \(hoursLeft)h"
            }
        } else {
            let hoursLeft = timeRemaining / 3600.0
            if hoursLeft >= 1.0 {
                let perHour = remPct / hoursLeft
                return "~\(Self.formatRatePercent(perHour))%/hr"
            } else {
                let minsLeft = max(1, Int((timeRemaining / 60.0).rounded()))
                return "\(Self.formatSmartPercent(remPct)) for \(minsLeft)m"
            }
        }
    }

    public var tooltipText: String {
        let expectedStr = Self.formatSmartPercent(expectedRemainingFraction * 100.0)
        let actualStr = Self.formatSmartPercent(actualRemainingFraction * 100.0)
        let windowName = windowDuration >= 2.0 * 86400.0 ? "7-day" : "5-hour"
        return "Steady-pace marker: \(expectedStr) expected left at this point in the \(windowName) window (\(actualStr) actual · \(deltaLabel) · safe budget: \(budgetLabel))."
    }

    /// Formats a percentage with 1 decimal ONLY when the source value actually has a fractional component
    /// (e.g. AGY 42.36 -> "42.4%", Muse topup 99.86 -> "99.9%", Muse integer 3.0 -> "3%").
    public static func formatSmartPercent(_ percent: Double) -> String {
        let clamped = max(0.0, min(100.0, percent))
        if clamped <= 0.05 { return "0%" }
        if clamped >= 99.95 { return "100%" }
        if abs(clamped - clamped.rounded()) < 0.05 {
            return String(format: "%.0f%%", clamped.rounded())
        }
        return String(format: "%.1f%%", clamped)
    }

    private static func formatRatePercent(_ rate: Double) -> String {
        if rate >= 10.0 {
            return String(format: "%.0f", rate.rounded())
        } else {
            return String(format: "%.1f", max(0.1, rate))
        }
    }

    public static func compute(
        remainingFraction: Double,
        resetsAt: Date,
        windowDuration: TimeInterval,
        now: Date = Date()
    ) -> QuotaPacing? {
        guard windowDuration > 0 else { return nil }
        let rawRemaining = resetsAt.timeIntervalSince(now)
        guard rawRemaining > 60.0, rawRemaining <= windowDuration + 300.0 else {
            return nil
        }
        let clampedTime = min(windowDuration, rawRemaining)
        let expected = max(0.0, min(1.0, clampedTime / windowDuration))
        let actual = max(0.0, min(1.0, remainingFraction))
        let delta = actual - expected
        let status: Status
        if delta >= 0.05 {
            status = .surplus
        } else if delta <= -0.05 {
            status = .behind
        } else {
            status = .onTrack
        }
        return QuotaPacing(
            expectedRemainingFraction: expected,
            actualRemainingFraction: actual,
            deltaFraction: delta,
            timeRemaining: clampedTime,
            windowDuration: windowDuration,
            status: status
        )
    }
}


