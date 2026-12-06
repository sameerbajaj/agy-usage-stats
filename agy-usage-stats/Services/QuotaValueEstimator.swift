//
//  QuotaValueEstimator.swift
//  agy-usage-stats
//
//  Created by Antigravity on 12/06/26.
//

import Foundation

nonisolated public struct QuotaCalibrationSample: Codable, Equatable, Hashable, Sendable {
    public let timestamp: TimeInterval
    public let email: String
    public let planKey: String
    public let groupKey: String
    public let bucketKind: String
    public let deltaDollars: Double
    public let deltaFraction: Double

    public init(
        timestamp: TimeInterval,
        email: String,
        planKey: String,
        groupKey: String,
        bucketKind: String,
        deltaDollars: Double,
        deltaFraction: Double
    ) {
        self.timestamp = timestamp
        self.email = email
        self.planKey = planKey
        self.groupKey = groupKey
        self.bucketKind = bucketKind
        self.deltaDollars = deltaDollars
        self.deltaFraction = deltaFraction
    }

    public var impliedFullValue: Double {
        deltaFraction > 0 ? deltaDollars / deltaFraction : 0.0
    }
}

nonisolated public enum QuotaEstimateSource: Equatable, Sendable {
    case calibratedLocal(sampleCount: Int, observedPercent: Double)
    case currentWindowBootstrap(localWindowSpend: Double)
}

nonisolated public struct QuotaDollarEstimate: Equatable, Sendable {
    public let estimatedFullValue: Double
    public let estimatedRemainingValue: Double
    public let estimatedUsedValue: Double
    public let isWeekly: Bool
    public let remainingFraction: Double
    public let source: QuotaEstimateSource
    public let localWindowSpend: Double?
    public let detectedRemoteShare: Bool

    public init(
        estimatedFullValue: Double,
        estimatedRemainingValue: Double,
        estimatedUsedValue: Double,
        isWeekly: Bool,
        remainingFraction: Double,
        source: QuotaEstimateSource,
        localWindowSpend: Double?,
        detectedRemoteShare: Bool
    ) {
        self.estimatedFullValue = estimatedFullValue
        self.estimatedRemainingValue = estimatedRemainingValue
        self.estimatedUsedValue = estimatedUsedValue
        self.isWeekly = isWeekly
        self.remainingFraction = remainingFraction
        self.source = source
        self.localWindowSpend = localWindowSpend
        self.detectedRemoteShare = detectedRemoteShare
    }

    public var monthlyEquivalentValue: Double? {
        isWeekly ? estimatedFullValue * (365.0 / 12.0 / 7.0) : nil
    }

    private static let integerNumberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.usesGroupingSeparator = true
        return f
    }()

    public static func formatCompactDollars(_ amount: Double) -> String {
        let safe = max(0.0, amount)
        if safe < 0.5 {
            return "$0"
        }
        if safe < 10.0 {
            return String(format: "$%.1f", safe)
        }
        if safe < 1000.0 {
            let rounded = safe.rounded()
            if rounded >= 1000.0 {
                let formatted = integerNumberFormatter.string(from: NSNumber(value: Int(rounded))) ?? String(format: "%.0f", rounded)
                return "$\(formatted)"
            }
            return String(format: "$%.0f", rounded)
        }
        let roundedInt = Int(safe.rounded())
        let formatted = integerNumberFormatter.string(from: NSNumber(value: roundedInt)) ?? "\(roundedInt)"
        return "$\(formatted)"
    }

    public func compactBarLabel(isIdle: Bool) -> String {
        if isIdle || remainingFraction >= 0.995 {
            let suffix = isWeekly ? "/wk" : "/5h"
            return "~\(Self.formatCompactDollars(estimatedFullValue))\(suffix) est."
        }
        return "~\(Self.formatCompactDollars(estimatedRemainingValue)) left / \(Self.formatCompactDollars(estimatedFullValue))"
    }

    public var tooltipText: String {
        let rem = Self.formatCompactDollars(estimatedRemainingValue)
        let full = Self.formatCompactDollars(estimatedFullValue)
        let used = Self.formatCompactDollars(estimatedUsedValue)
        let windowName = isWeekly ? "weekly" : "5-hour"

        var lines: [String] = [
            "Est. API value: ~\(rem) left of ~\(full) \(windowName) quota (~\(used) used)."
        ]

        if let monthly = monthlyEquivalentValue {
            lines.append("Monthly equiv. (~4.3×/mo): ~\(Self.formatCompactDollars(monthly))/mo API value.")
        }

        switch source {
        case .calibratedLocal(let n, let obsPct):
            let sessionWord = n == 1 ? "session" : "sessions"
            lines.append("Calibrated from \(n) local \(sessionWord) (\(String(format: "%.1f", obsPct))% local delta; remote gaps ignored).")
        case .currentWindowBootstrap(let spend):
            lines.append("Initial estimate from \(Self.formatCompactDollars(spend)) local spend this window — auto-refines as you chat locally.")
        }

        if detectedRemoteShare, let localSpend = localWindowSpend {
            let remoteSpend = max(0.0, estimatedUsedValue - localSpend)
            lines.append("Local spend this window: \(Self.formatCompactDollars(localSpend)); remaining ~\(Self.formatCompactDollars(remoteSpend)) used remotely/other devices.")
        }

        return lines.joined(separator: "\n")
    }
}

nonisolated public enum QuotaValueEstimator {
    private static let maxSampleAgeSeconds: TimeInterval = 60.0 * 86400.0
    private static let halfLifeDays: Double = 30.0
    private static let validFullValueRange: ClosedRange<Double> = 1.0...10_000.0

    public static func normalizePlanKey(_ plan: String?) -> String {
        guard let trimmed = plan?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else {
            return "default"
        }
        return trimmed
    }

    public static func bucketKind(for bucket: AgyQuotaBucket) -> String {
        if bucket.isWeeklyBucket { return "weekly" }
        if bucket.isFiveHourBucket { return "5h" }
        return bucket.bucketId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func windowDuration(for bucket: AgyQuotaBucket) -> TimeInterval? {
        if bucket.isWeeklyBucket { return 7.0 * 86400.0 }
        if bucket.isFiveHourBucket { return 5.0 * 3600.0 }
        return nil
    }

    public static func groupKey(forGroupDisplayName displayName: String) -> String {
        let lower = displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("claude") || lower.contains("gpt") || lower.contains("openai")
            || lower.contains("anthropic") || lower.contains("sonnet") || lower.contains("opus")
            || lower.contains("3p") {
            return "claude"
        }
        if lower.contains("gemini") {
            return "gemini"
        }
        if lower.contains("neon") { return "neon" }
        if lower.contains("carbon") { return "carbon" }
        if lower.contains("argon") { return "argon" }
        if lower.contains("hydrogen") { return "hydrogen" }
        return lower
    }

    public static func modelMatchesGroup(modelName: String?, group: AgyQuotaGroup) -> Bool {
        guard let trimmed = modelName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return false
        }
        let m = trimmed.lowercased()
        let key = groupKey(forGroupDisplayName: group.displayName)
        switch key {
        case "gemini":
            return m.contains("gemini") || m.contains("neon") || m.contains("hydrogen")
                || m.contains("carbon") || m.contains("argon") || m.contains("flash")
        case "claude":
            return m.contains("claude") || m.contains("sonnet") || m.contains("opus")
                || m.contains("gpt") || m.contains("anthropic") || m.contains("openai")
        case "carbon", "argon", "neon", "hydrogen":
            return m.contains(key)
        default:
            if !key.isEmpty && m.contains(key) {
                return true
            }
            return group.description?.lowercased().contains(m) == true
        }
    }

    public static func localSpendInWindow(
        entries: [AccountSpendEntry],
        email: String,
        group: AgyQuotaGroup,
        windowStart: Date,
        upTo: Date
    ) -> Double {
        let emailKey = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !emailKey.isEmpty else { return 0.0 }
        let startTs = windowStart.timeIntervalSince1970
        let endTs = upTo.timeIntervalSince1970 + 10.0

        var sum = 0.0
        for entry in entries {
            guard entry.cost > 0,
                  entry.timestamp >= startTs,
                  entry.timestamp <= endTs,
                  entry.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == emailKey,
                  modelMatchesGroup(modelName: entry.modelName, group: group) else {
                continue
            }
            sum += entry.cost
        }
        return sum
    }

    private static func weightedPercentile70(valuesAndWeights: [(value: Double, weight: Double)]) -> Double {
        let sorted = valuesAndWeights.sorted { $0.value < $1.value }
        let totalWeight = sorted.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0, let first = sorted.first else { return 0.0 }
        let target = totalWeight * 0.70
        var cumulative = 0.0
        for item in sorted {
            cumulative += item.weight
            if cumulative >= target {
                return item.value
            }
        }
        return sorted.last?.value ?? first.value
    }

    public static func estimate(
        for bucket: AgyQuotaBucket,
        in group: AgyQuotaGroup,
        email: String?,
        plan: String?,
        samples: [QuotaCalibrationSample],
        spendEntries: [AccountSpendEntry],
        now: Date = Date()
    ) -> QuotaDollarEstimate? {
        guard !bucket.disabled,
              let rawRemaining = bucket.remainingFraction,
              let emailKey = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !emailKey.isEmpty else {
            return nil
        }

        let remaining = min(1.0, max(0.0, rawRemaining))
        let isIdle = bucket.isWindowTimerIdle(now: now)
        let localWindowSpend: Double?
        if !isIdle,
           let resetDate = bucket.parsedResetDate,
           let dur = windowDuration(for: bucket) {
            let windowStart = resetDate.addingTimeInterval(-dur)
            localWindowSpend = localSpendInWindow(
                entries: spendEntries,
                email: emailKey,
                group: group,
                windowStart: windowStart,
                upTo: now
            )
        } else {
            localWindowSpend = nil
        }

        let targetPlan = normalizePlanKey(plan)
        let targetGroup = groupKey(forGroupDisplayName: group.displayName)
        let targetKind = bucketKind(for: bucket)
        let nowTs = now.timeIntervalSince1970

        let matching: [(sample: QuotaCalibrationSample, decay: Double, weight: Double)] = samples.compactMap { sample in
            guard sample.email.lowercased() == emailKey,
                  sample.planKey == targetPlan,
                  sample.groupKey == targetGroup,
                  sample.bucketKind == targetKind,
                  sample.deltaFraction > 0,
                  sample.deltaDollars > 0 else {
                return nil
            }
            let ageSeconds = nowTs - sample.timestamp
            guard ageSeconds <= maxSampleAgeSeconds else { return nil }
            let implied = sample.impliedFullValue
            guard validFullValueRange.contains(implied) else { return nil }
            let ageDays = max(0.0, ageSeconds / 86400.0)
            let decay = pow(0.5, ageDays / halfLifeDays)
            let weight = sample.deltaFraction * decay
            return (sample, decay, weight)
        }

        let totalDeltaFraction = matching.reduce(0.0) { $0 + $1.sample.deltaFraction }
        if !matching.isEmpty && totalDeltaFraction >= 0.004 {
            let inliers: [(sample: QuotaCalibrationSample, decay: Double, weight: Double)]
            if matching.count >= 3 {
                let wP70 = weightedPercentile70(
                    valuesAndWeights: matching.map { ($0.sample.impliedFullValue, $0.weight) }
                )
                let filtered = matching.filter { item in
                    let implied = item.sample.impliedFullValue
                    return implied >= 0.55 * wP70 && implied <= 1.85 * wP70
                }
                inliers = filtered.isEmpty ? matching : filtered
            } else {
                inliers = matching
            }

            let inlierDeltaFraction = inliers.reduce(0.0) { $0 + $1.sample.deltaFraction }
            let numerator = inliers.reduce(0.0) { $0 + ($1.decay * $1.sample.deltaDollars) }
            let denominator = inliers.reduce(0.0) { $0 + ($1.decay * $1.sample.deltaFraction) }

            if denominator > 0 && inlierDeltaFraction >= 0.004 {
                let fullVal = numerator / denominator
                if validFullValueRange.contains(fullVal) {
                    let usedVal = fullVal * (1.0 - remaining)
                    let remVal = fullVal * remaining
                    let detectedRemoteShare: Bool
                    if let localSpend = localWindowSpend, usedVal >= 5.0, localSpend < usedVal * 0.65 {
                        detectedRemoteShare = true
                    } else {
                        detectedRemoteShare = false
                    }
                    return QuotaDollarEstimate(
                        estimatedFullValue: fullVal,
                        estimatedRemainingValue: remVal,
                        estimatedUsedValue: usedVal,
                        isWeekly: bucket.isWeeklyBucket,
                        remainingFraction: remaining,
                        source: .calibratedLocal(
                            sampleCount: inliers.count,
                            observedPercent: inlierDeltaFraction * 100.0
                        ),
                        localWindowSpend: localWindowSpend,
                        detectedRemoteShare: detectedRemoteShare
                    )
                }
            }
        }

        // Tier 2: Day-1 Window Bootstrap Fallback
        if !isIdle, let localSpend = localWindowSpend {
            let usedFrac = 1.0 - remaining
            let minSpend = bucket.isWeeklyBucket ? 0.50 : 0.25
            if usedFrac >= 0.015, localSpend >= minSpend {
                let fullVal = localSpend / usedFrac
                if validFullValueRange.contains(fullVal) {
                    let usedVal = fullVal * usedFrac
                    let remVal = fullVal * remaining
                    return QuotaDollarEstimate(
                        estimatedFullValue: fullVal,
                        estimatedRemainingValue: remVal,
                        estimatedUsedValue: usedVal,
                        isWeekly: bucket.isWeeklyBucket,
                        remainingFraction: remaining,
                        source: .currentWindowBootstrap(localWindowSpend: localSpend),
                        localWindowSpend: localSpend,
                        detectedRemoteShare: false
                    )
                }
            }
        }

        return nil
    }
}

nonisolated public final class QuotaValueCalibrationTracker {
    private static let storageKey = "agy_quotaCalibrationSamples_v1"
    private static let maxSamples = 250
    private static let maxAgeSeconds: TimeInterval = 60.0 * 86400.0
    private static let validFullValueRange: ClosedRange<Double> = 1.0...10_000.0

    private struct LastObservation {
        let observedAt: Date
        let resetDate: Date?
        let remainingFraction: Double
        let windowLocalSpend: Double
    }

    private struct PendingBurst {
        var startAt: Date
        var lastActivityAt: Date
        var resetDate: Date?
        var accumulatedDollars: Double
        var accumulatedFraction: Double
    }

    private struct UnmatchedDrop {
        var firstSeenAt: Date
        var deltaFraction: Double
    }

    private let userDefaults: UserDefaults
    private var samples: [QuotaCalibrationSample]
    private var lastObservations: [String: LastObservation] = [:]
    private var pendingBursts: [String: PendingBurst] = [:]
    private var unmatchedDrops: [String: UnmatchedDrop] = [:]

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.samples = Self.loadSamples(from: userDefaults)
    }

    public var allSamples: [QuotaCalibrationSample] {
        samples
    }

    public var sampleCount: Int {
        samples.count
    }

    private static func loadSamples(from userDefaults: UserDefaults) -> [QuotaCalibrationSample] {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([QuotaCalibrationSample].self, from: data) else {
            return []
        }
        let cutoff = Date().timeIntervalSince1970 - maxAgeSeconds
        return decoded.filter {
            !AgyQuotaService.isSyntheticTestEmail($0.email) && $0.timestamp >= cutoff
        }
    }

    private func persistSamples(now: Date) {
        let cutoff = now.timeIntervalSince1970 - Self.maxAgeSeconds
        samples = samples.filter {
            !AgyQuotaService.isSyntheticTestEmail($0.email) && $0.timestamp >= cutoff
        }
        if samples.count > Self.maxSamples {
            samples = Array(samples.suffix(Self.maxSamples))
        }
        if let encoded = try? JSONEncoder().encode(samples) {
            userDefaults.set(encoded, forKey: Self.storageKey)
        }
    }

    private func tryCommitBurst(
        _ burst: PendingBurst,
        emailKey: String,
        planKey: String,
        groupKey: String,
        bucketKind: String,
        now: Date,
        forceFlush: Bool
    ) -> (cleared: Bool, added: Bool) {
        guard burst.accumulatedFraction >= 0.004,
              burst.accumulatedDollars >= 0.10 else {
            return (false, false)
        }
        let readyToCommit = forceFlush
            || now.timeIntervalSince(burst.lastActivityAt) >= 20.0
            || burst.accumulatedFraction >= 0.02
            || now.timeIntervalSince(burst.startAt) >= 180.0
        guard readyToCommit else {
            return (false, false)
        }
        let implied = burst.accumulatedDollars / burst.accumulatedFraction
        guard Self.validFullValueRange.contains(implied) else {
            return (true, false) // Clear invalid burst without saving
        }
        let sample = QuotaCalibrationSample(
            timestamp: now.timeIntervalSince1970,
            email: emailKey,
            planKey: planKey,
            groupKey: groupKey,
            bucketKind: bucketKind,
            deltaDollars: burst.accumulatedDollars,
            deltaFraction: burst.accumulatedFraction
        )
        samples.append(sample)
        return (true, true)
    }

    @discardableResult
    public func ingestLiveQuota(
        _ quota: AgyQuotaInfo,
        spendEntries: [AccountSpendEntry],
        now: Date = Date()
    ) -> Bool {
        guard let rawEmail = quota.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawEmail.isEmpty else {
            return false
        }
        let emailKey = rawEmail.lowercased()
        guard !AgyQuotaService.isSyntheticTestEmail(emailKey) else {
            return false
        }

        let planKey = QuotaValueEstimator.normalizePlanKey(quota.plan)
        var addedAnySample = false

        for group in quota.groups {
            let groupKey = QuotaValueEstimator.groupKey(forGroupDisplayName: group.displayName)
            for bucket in group.buckets {
                guard !bucket.disabled,
                      let rawFrac = bucket.remainingFraction,
                      let resetDate = bucket.parsedResetDate,
                      let dur = QuotaValueEstimator.windowDuration(for: bucket),
                      !bucket.isWindowTimerIdle(now: now) else {
                    continue
                }

                let curFrac = min(1.0, max(0.0, rawFrac))
                let kind = QuotaValueEstimator.bucketKind(for: bucket)
                let obsKey = "\(emailKey)::\(groupKey)::\(bucket.bucketId)"
                let windowStart = resetDate.addingTimeInterval(-dur)
                let curWindowSpend = QuotaValueEstimator.localSpendInWindow(
                    entries: spendEntries,
                    email: emailKey,
                    group: group,
                    windowStart: windowStart,
                    upTo: now
                )

                guard let prev = lastObservations[obsKey] else {
                    lastObservations[obsKey] = LastObservation(
                        observedAt: now,
                        resetDate: resetDate,
                        remainingFraction: curFrac,
                        windowLocalSpend: curWindowSpend
                    )
                    continue
                }

                let interval = now.timeIntervalSince(prev.observedAt)
                if interval < 0 {
                    continue
                }

                let resetShifted: Bool
                if let prevReset = prev.resetDate {
                    resetShifted = abs(resetDate.timeIntervalSince(prevReset)) > 120.0
                } else {
                    resetShifted = false
                }
                let deltaFrac = prev.remainingFraction - curFrac
                let deltaDollars = resetShifted ? 0.0 : max(0.0, curWindowSpend - prev.windowLocalSpend)

                // Reset / upward jump
                if resetShifted || curFrac > prev.remainingFraction + 0.005 {
                    if let burst = pendingBursts[obsKey] {
                        let res = tryCommitBurst(
                            burst,
                            emailKey: emailKey,
                            planKey: planKey,
                            groupKey: groupKey,
                            bucketKind: kind,
                            now: now,
                            forceFlush: true
                        )
                        if res.added { addedAnySample = true }
                    }
                    pendingBursts.removeValue(forKey: obsKey)
                    unmatchedDrops.removeValue(forKey: obsKey)
                    lastObservations[obsKey] = LastObservation(
                        observedAt: now,
                        resetDate: resetDate,
                        remainingFraction: curFrac,
                        windowLocalSpend: curWindowSpend
                    )
                    continue
                }

                // Long offline/sleep gap (>10 minutes) — never bridge gap as local usage
                if interval > 600.0 {
                    if let burst = pendingBursts[obsKey] {
                        let res = tryCommitBurst(
                            burst,
                            emailKey: emailKey,
                            planKey: planKey,
                            groupKey: groupKey,
                            bucketKind: kind,
                            now: now,
                            forceFlush: true
                        )
                        if res.added { addedAnySample = true }
                    }
                    pendingBursts.removeValue(forKey: obsKey)
                    unmatchedDrops.removeValue(forKey: obsKey)
                    lastObservations[obsKey] = LastObservation(
                        observedAt: now,
                        resetDate: resetDate,
                        remainingFraction: curFrac,
                        windowLocalSpend: curWindowSpend
                    )
                    continue
                }

                // Expire stale unmatchedDrop (>45s without matching local spend -> remote usage)
                if let existingUnmatched = unmatchedDrops[obsKey],
                   now.timeIntervalSince(existingUnmatched.firstSeenAt) > 45.0,
                   deltaDollars < 0.005 {
                    unmatchedDrops.removeValue(forKey: obsKey)
                }

                if deltaDollars >= 0.005 {
                    var extraUnmatchedFrac = 0.0
                    if let existingUnmatched = unmatchedDrops[obsKey],
                       now.timeIntervalSince(existingUnmatched.firstSeenAt) <= 45.0 {
                        extraUnmatchedFrac = existingUnmatched.deltaFraction
                    }
                    unmatchedDrops.removeValue(forKey: obsKey)

                    let combinedFrac = max(0.0, deltaFrac) + extraUnmatchedFrac
                    if var burst = pendingBursts[obsKey] {
                        burst.lastActivityAt = now
                        burst.accumulatedDollars += deltaDollars
                        burst.accumulatedFraction += combinedFrac
                        pendingBursts[obsKey] = burst
                    } else {
                        pendingBursts[obsKey] = PendingBurst(
                            startAt: now,
                            lastActivityAt: now,
                            resetDate: resetDate,
                            accumulatedDollars: deltaDollars,
                            accumulatedFraction: combinedFrac
                        )
                    }
                } else if deltaFrac >= 0.0005 {
                    if var burst = pendingBursts[obsKey],
                       now.timeIntervalSince(burst.lastActivityAt) <= 90.0 {
                        burst.accumulatedFraction += deltaFrac
                        pendingBursts[obsKey] = burst
                    } else {
                        if let existingUnmatched = unmatchedDrops[obsKey] {
                            if now.timeIntervalSince(existingUnmatched.firstSeenAt) > 45.0 {
                                unmatchedDrops.removeValue(forKey: obsKey)
                            } else {
                                unmatchedDrops[obsKey] = UnmatchedDrop(
                                    firstSeenAt: existingUnmatched.firstSeenAt,
                                    deltaFraction: existingUnmatched.deltaFraction + deltaFrac
                                )
                            }
                        } else {
                            unmatchedDrops[obsKey] = UnmatchedDrop(
                                firstSeenAt: now,
                                deltaFraction: deltaFrac
                            )
                        }
                    }
                }

                if let burst = pendingBursts[obsKey] {
                    let res = tryCommitBurst(
                        burst,
                        emailKey: emailKey,
                        planKey: planKey,
                        groupKey: groupKey,
                        bucketKind: kind,
                        now: now,
                        forceFlush: false
                    )
                    if res.added {
                        addedAnySample = true
                    }
                    if res.cleared {
                        pendingBursts.removeValue(forKey: obsKey)
                    }
                }

                lastObservations[obsKey] = LastObservation(
                    observedAt: now,
                    resetDate: resetDate,
                    remainingFraction: curFrac,
                    windowLocalSpend: curWindowSpend
                )
            }
        }

        if addedAnySample {
            persistSamples(now: now)
        }
        return addedAnySample
    }

    public func reset() {
        samples.removeAll()
        lastObservations.removeAll()
        pendingBursts.removeAll()
        unmatchedDrops.removeAll()
        userDefaults.removeObject(forKey: Self.storageKey)
    }
}
