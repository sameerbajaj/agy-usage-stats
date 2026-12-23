//
//  agy_usage_statsTests.swift
//  agy-usage-statsTests
//
//  Created by Sameer Bajaj on 6/14/26.
//

import Testing
import AppKit
@testable import agy_usage_stats

@Suite(.serialized)
struct agy_usage_statsTests {
    private static func makeIsolatedViewModel() -> AgyStatsViewModel {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return AgyStatsViewModel(userDefaults: defaults)
    }

    // MARK: - Quota Probing Tests

    @Test func testNonemptySubscriptionBeatsEarlierEmptyGcp() async throws {
        let emptyGcpInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Pay-as-you-go",
            groups: []
        )
        let bucket = AgyQuotaBucket(
            bucketId: "gemini-weekly",
            displayName: "Weekly Limit Remaining",
            remainingFraction: 0.85,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let subscriptionInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [bucket])
            ]
        )

        let result = await AgyQuotaService.probePorts([1001, 1002]) { port in
            if port == 1001 {
                return emptyGcpInfo
            } else {
                return subscriptionInfo
            }
        }

        #expect(result != nil)
        #expect(result?.0 == 1002)
        #expect(result?.1.groups.count == 1)
        #expect(result?.1.plan == "Google AI Pro")
    }

    @Test func testOnlyEmptyOrUnavailableCandidatesYieldNil() async throws {
        let emptyInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Free",
            groups: []
        )

        let result = await AgyQuotaService.probePorts([2001, 2002]) { port in
            if port == 2001 {
                return emptyInfo
            } else {
                return nil
            }
        }

        #expect(result == nil)
    }

    // MARK: - Quota Text Resolution Tests

    @Test func testQuotaTextResolution() {
        // Both models available
        let bothText = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: 0.75,
            claudeFraction: 0.50
        )
        #expect(bothText == "G:75% C:50%")

        // Gemini only
        let geminiOnlyText = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: 0.80,
            claudeFraction: nil
        )
        #expect(geminiOnlyText == "G:80%")

        // Claude only
        let claudeOnlyText = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: nil,
            claudeFraction: 0.90
        )
        #expect(claudeOnlyText == "C:90%")

        // All three models available, including equal fractions (e.g. both 100%)
        let allThreeEqual = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: 1.00,
            argonFraction: 1.00,
            claudeFraction: 0.50
        )
        #expect(allThreeEqual == "G:100% A:100% C:50%")

        // Both missing: never "gcp direct" or false "100%"
        let missingText = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: nil,
            claudeFraction: nil
        )
        #expect(missingText == "no subscription session")
    }

    // MARK: - Icon Presentation Tests

    @Test func testIconPresentationActiveModel() {
        let litNS = NSColor.systemGreen

        // Active model with valid fraction (> 50% -> healthy green)
        let activeWithQuota = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 10,
            litColor: litNS,
            activeUsageFraction: 0.65,
            activeFillFraction: 0.65,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(activeWithQuota.text == "65%")
        #expect(activeWithQuota.textColor == MenuBarPresentationResolver.healthyGreenColor)
        #expect(activeWithQuota.gaugeStyle == .single(fraction: 0.65, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Active model with decoupled colors: 5-Hour low (15% -> red) vs Weekly healthy (85% -> green)
        let decoupledActive = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 10,
            litColor: litNS,
            activeUsageFraction: 0.15,
            activeFillFraction: 0.85,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(decoupledActive.text == "15%")
        #expect(decoupledActive.textColor == MenuBarPresentationResolver.lowRedColor)
        #expect(decoupledActive.gaugeStyle == .single(fraction: 0.85, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Active model with warning tier (35% -> amber)
        let amberActive = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 10,
            litColor: litNS,
            activeUsageFraction: 0.35,
            activeFillFraction: 0.35,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(amberActive.text == "35%")
        #expect(amberActive.textColor == MenuBarPresentationResolver.warningAmberColor)
        #expect(amberActive.gaugeStyle == .single(fraction: 0.35, strokeColor: MenuBarPresentationResolver.warningAmberColor))

        // Active model with NO quota fraction, but queriesToday > 0: activity fallback (Nq)
        let activeActivityFallback = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 7,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(activeActivityFallback.text == "7q")
        #expect(activeActivityFallback.gaugeStyle == .single(fraction: 1.0, strokeColor: litNS))

        // Active model with NO quota and queriesToday == 0: neutral chevron (no text, no gauge)
        let activeChevronFallback = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 0,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(activeChevronFallback.text == "")
        #expect(activeChevronFallback.gaugeStyle == .none)
    }

    @Test func testIconPresentationSingleModelsMissingQuota() {
        let litNS = NSColor.systemGreen

        // Gemini with quota (> 50% -> healthy green)
        let geminiPresent = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gemini,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.82,
            geminiFillFraction: 0.82,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(geminiPresent.text == "82%")
        #expect(geminiPresent.textColor == MenuBarPresentationResolver.healthyGreenColor)
        #expect(geminiPresent.gaugeStyle == .single(fraction: 0.82, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Gemini missing quota: neutral chevron, never "GCP" or "100%"
        let geminiMissing = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gemini,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(geminiMissing.text == "")
        #expect(geminiMissing.gaugeStyle == .none)

        // Claude with warning quota (45% -> warning amber)
        let claudePresent = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .claude,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: 0.45,
            claudeFillFraction: 0.45
        )
        #expect(claudePresent.text == "45%")
        #expect(claudePresent.textColor == MenuBarPresentationResolver.warningAmberColor)
        #expect(claudePresent.gaugeStyle == .single(fraction: 0.45, strokeColor: MenuBarPresentationResolver.warningAmberColor))

        // Claude with low quota (12% -> low red)
        let claudeLow = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .claude,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: 0.12,
            claudeFillFraction: 0.12
        )
        #expect(claudeLow.text == "12%")
        #expect(claudeLow.textColor == MenuBarPresentationResolver.lowRedColor)
        #expect(claudeLow.gaugeStyle == .single(fraction: 0.12, strokeColor: MenuBarPresentationResolver.lowRedColor))

        // Claude missing quota: neutral chevron, never "GCP" or "100%"
        let claudeMissing = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .claude,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(claudeMissing.text == "")
        #expect(claudeMissing.gaugeStyle == .none)
    }

    @Test func testBothSelectionHandlesMissingModelSafely() {
        let litNS = NSColor.systemGreen

        // Both present
        let bothPresent = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .both,
            queriesToday: 3,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.85,
            geminiFillFraction: 0.85,
            claudeUsageFraction: 0.40,
            claudeFillFraction: 0.40
        )
        #expect(bothPresent.text == "G:85% C:40%")
        #expect(bothPresent.gaugeStyle == .both(geminiFraction: 0.85, claudeFraction: 0.40))

        // Only Gemini present in Both mode: safe single gauge & text, no fabricated Claude 100%
        let geminiOnlyInBoth = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .both,
            queriesToday: 3,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.85,
            geminiFillFraction: 0.85,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(geminiOnlyInBoth.text == "85%")
        #expect(geminiOnlyInBoth.textColor == MenuBarPresentationResolver.healthyGreenColor)
        #expect(geminiOnlyInBoth.gaugeStyle == .single(fraction: 0.85, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Only Claude present in Both mode: safe single gauge & text, no fabricated Gemini 100%
        let claudeOnlyInBoth = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .both,
            queriesToday: 3,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: 0.40,
            claudeFillFraction: 0.40
        )
        #expect(claudeOnlyInBoth.text == "40%")
        #expect(claudeOnlyInBoth.textColor == MenuBarPresentationResolver.warningAmberColor)
        #expect(claudeOnlyInBoth.gaugeStyle == .single(fraction: 0.40, strokeColor: MenuBarPresentationResolver.warningAmberColor))

        // Both missing: neutral chevron, never "GCP" or "100%"
        let bothMissing = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .both,
            queriesToday: 3,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(bothMissing.text == "")
        #expect(bothMissing.gaugeStyle == .none)
    }

    // MARK: - GCP Decoupling Tests

    @Test func testGcpActiveWithSubscriptionQuotasRendersSubscriptionValues() {
        var stats = AgyUsageStats.empty
        stats.gcpProject = "clawdbot-485304"
        #expect(stats.isGcpActive == true)

        // With valid quota fractions, quotaText must render subscription percentages, NOT "gcp direct"
        let text = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: 0.70,
            claudeFraction: 0.90
        )
        #expect(text == "G:70% C:90%")
        #expect(!text.contains("gcp"))

        // With valid quota fractions, icon presentation must render subscription percentages, NOT "GCP"
        let iconState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .both,
            queriesToday: 5,
            litColor: NSColor.systemGreen,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.70,
            geminiFillFraction: 0.70,
            claudeUsageFraction: 0.90,
            claudeFillFraction: 0.90
        )
        #expect(iconState.text == "G:70% C:90%")
        #expect(!iconState.text.contains("GCP"))
        #expect(iconState.gaugeStyle == .both(geminiFraction: 0.70, claudeFraction: 0.90))
    }

    // MARK: - Multi-Session Dynamic Model Tracking Tests

    @Test func testDynamicModelSwitchingToDepletedModel() {
        let vm = Self.makeIsolatedViewModel()
        vm.selectedModelForIcon = .active
        vm.iconQuotaLimitTarget = .fiveHour
        vm.settings.model = "Claude Sonnet 4.6 (Thinking)"

        let geminiBucket = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.17,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let claudeBucket = AgyQuotaBucket(
            bucketId: "3p-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.97,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )

        let geminiGroup = AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [geminiBucket])
        let claudeGroup = AgyQuotaGroup(displayName: "Claude and GPT models", description: nil, buckets: [claudeBucket])

        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [geminiGroup, claudeGroup]
        )

        // Simulate active terminal querying Gemini
        let recentQ = QueryEntry(
            display: "Fix AGY usage stats menu bar app",
            timestamp: Date(),
            workspace: "/Users/sameerbajaj/PARA/Projects/dev/cli-chores/dev_bot",
            conversationId: "test-conv-1",
            type: nil,
            conversationMeta: nil,
            modelName: "Gemini 3.8 Flash (High)",
            isGcp: false,
            gcpProject: nil,
            accountEmail: nil
        )
        vm.stats.recentQueries = [recentQ]

        // Despite settings.model being Sonnet, active model must dynamically switch to Gemini!
        let activeGroup = vm.getActiveGroup()
        #expect(activeGroup != nil)
        #expect(activeGroup?.displayName == "Gemini Models")
        #expect(vm.selectedModelUsageFraction == 0.17)
        #expect(vm.activeModelDisplayName == "Gemini 3.8 Flash (High)")
    }

    @Test func testMultiTerminalActiveDepletionPriority() {
        let vm = Self.makeIsolatedViewModel()
        vm.selectedModelForIcon = .active
        vm.iconQuotaLimitTarget = .fiveHour
        vm.settings.model = "Claude Sonnet 4.6 (Thinking)"

        let geminiBucket = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.15,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let claudeBucket = AgyQuotaBucket(
            bucketId: "3p-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.85,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )

        let geminiGroup = AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [geminiBucket])
        let claudeGroup = AgyQuotaGroup(displayName: "Claude and GPT models", description: nil, buckets: [claudeBucket])

        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [geminiGroup, claudeGroup]
        )

        // Both terminals active recently (one Sonnet, one Gemini)
        let q1 = QueryEntry(
            display: "Query 1",
            timestamp: Date().addingTimeInterval(-100),
            workspace: "/ws1",
            conversationId: "c1",
            type: nil,
            conversationMeta: nil,
            modelName: "Claude Sonnet 4.6",
            isGcp: false,
            gcpProject: nil,
            accountEmail: nil
        )
        let q2 = QueryEntry(
            display: "Query 2",
            timestamp: Date().addingTimeInterval(-200),
            workspace: "/ws2",
            conversationId: "c2",
            type: nil,
            conversationMeta: nil,
            modelName: "Gemini 3.8 Flash",
            isGcp: false,
            gcpProject: nil,
            accountEmail: nil
        )
        vm.stats.recentQueries = [q1, q2]

        // When both models are active, it must prioritize the one actively getting depleted (Gemini at 0.15)!
        let activeGroup = vm.getActiveGroup()
        #expect(activeGroup?.displayName == "Gemini Models")
        #expect(vm.selectedModelUsageFraction == 0.15)
    }

    @Test func testMostDepletedSelection() {
        let vm = Self.makeIsolatedViewModel()
        vm.selectedModelForIcon = .mostDepleted

        let geminiBucket = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.40,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let claudeBucket = AgyQuotaBucket(
            bucketId: "3p-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.10, // Claude is more depleted here
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )

        let geminiGroup = AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [geminiBucket])
        let claudeGroup = AgyQuotaGroup(displayName: "Claude and GPT models", description: nil, buckets: [claudeBucket])

        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [geminiGroup, claudeGroup]
        )

        let group = vm.getActiveGroup()
        #expect(group?.displayName == "Claude and GPT models")
        #expect(vm.selectedModelUsageFraction == 0.10)
    }

    @Test func testResolveIconPresentationMostDepleted() {
        let litNS = NSColor.systemGreen

        let presentation = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .mostDepleted,
            queriesToday: 12,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.75,
            geminiFillFraction: 0.75,
            claudeUsageFraction: 0.22,
            claudeFillFraction: 0.22
        )

        // Claude is at 22% vs Gemini at 75%, so most depleted is Claude at 22% (warning amber)
        #expect(presentation.text == "22%")
        #expect(presentation.textColor == MenuBarPresentationResolver.warningAmberColor)
        #expect(presentation.gaugeStyle == .single(fraction: 0.22, strokeColor: MenuBarPresentationResolver.warningAmberColor))

        // Claude is at 10% (low red)
        let redPresentation = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .mostDepleted,
            queriesToday: 12,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.75,
            geminiFillFraction: 0.75,
            claudeUsageFraction: 0.10,
            claudeFillFraction: 0.10
        )
        #expect(redPresentation.text == "10%")
        #expect(redPresentation.textColor == MenuBarPresentationResolver.lowRedColor)
        #expect(redPresentation.gaugeStyle == .single(fraction: 0.10, strokeColor: MenuBarPresentationResolver.lowRedColor))
    }

    // MARK: - Gemini 4 Argon & Claude 5.5 Tests

    @Test func testGemini4HydrogenStandardPricingAndCostMapping() {
        let hydrogenLow = knownModels.first { $0.name == "Gemini 4 Hydrogen (Low)" }
        let hydrogenMedium = knownModels.first { $0.name == "Gemini 4 Hydrogen (Medium)" }
        let hydrogenHigh = knownModels.first { $0.name == "Gemini 4 Hydrogen (High)" }
        #expect(hydrogenLow?.inputPricePerMillion == 1.50)
        #expect(hydrogenLow?.outputPricePerMillion == 7.50)
        #expect(hydrogenLow?.cachedInputPricePerMillion == 0.075)
        #expect(hydrogenMedium?.inputPricePerMillion == 1.50)
        #expect(hydrogenHigh?.outputPricePerMillion == 7.50)

        let meta = ConversationDbMeta(
            llmCalls: 1,
            totalOutputBytes: 0,
            inputTokens: 100_000,
            outputTokens: 10_000,
            cachedInputTokens: 50_000
        )
        let query = QueryEntry(
            display: "Hydrogen pricing test",
            timestamp: Date(),
            workspace: "/Users/test/workspace",
            conversationMeta: meta,
            modelName: "gemini-4-hydrogen"
        )
        let result = hydrogenHigh!.estimateTokensAndCost(for: query)
        // 100k × $1.50/M + 50k × $0.075/M + 10k × $7.50/M = $0.22875
        #expect(abs(result.cost - 0.22875) < 0.000001)

        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-hydrogen") == "Gemini 4 Hydrogen (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-hydrogen-low") == "Gemini 4 Hydrogen (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("hydrogen-medium") == "Gemini 4 Hydrogen (Medium)")
        #expect(canonicalModelDisplayName(from: "Gemini 4 Hydrogen (High)") == "Gemini 4 Hydrogen")
    }

    @Test func testArgonAndClaude55CatalogAndPricing() {
        // Gemini 4 Carbon (Frontier Reasoning)
        let carbonHigh = knownModels.first { $0.name == "Gemini 4 Carbon (High)" }
        #expect(carbonHigh != nil)
        #expect(carbonHigh?.inputPricePerMillion == 4.00)
        #expect(carbonHigh?.outputPricePerMillion == 20.00)
        #expect(carbonHigh?.cachedInputPricePerMillion == 0.20)

        let carbonMedium = knownModels.first { $0.name == "Gemini 4 Carbon (Medium)" }
        #expect(carbonMedium != nil)
        #expect(carbonMedium?.inputPricePerMillion == 4.00)
        #expect(carbonMedium?.outputPricePerMillion == 20.00)
        #expect(carbonMedium?.cachedInputPricePerMillion == 0.20)

        let carbonLow = knownModels.first { $0.name == "Gemini 4 Carbon (Low)" }
        #expect(carbonLow != nil)
        #expect(carbonLow?.inputPricePerMillion == 4.00)
        #expect(carbonLow?.outputPricePerMillion == 20.00)
        #expect(carbonLow?.cachedInputPricePerMillion == 0.20)

        // Gemini 4 Argon
        let argonHigh = knownModels.first { $0.name == "Gemini 4 Argon (High)" }
        #expect(argonHigh != nil)
        #expect(argonHigh?.inputPricePerMillion == 4.00)
        #expect(argonHigh?.outputPricePerMillion == 20.00)
        #expect(argonHigh?.cachedInputPricePerMillion == 0.20)

        let argonLow = knownModels.first { $0.name == "Gemini 4 Argon (Low)" }
        #expect(argonLow != nil)
        #expect(argonLow?.inputPricePerMillion == 4.00)
        #expect(argonLow?.outputPricePerMillion == 20.00)
        #expect(argonLow?.cachedInputPricePerMillion == 0.20)

        // Gemini 3.8 Flash, 3.7 Flash & 3.5 Flash Lite
        let flash38 = knownModels.first { $0.name == "Gemini 3.8 Flash (High)" }
        #expect(flash38 != nil)
        #expect(flash38?.inputPricePerMillion == 1.50)
        #expect(flash38?.outputPricePerMillion == 7.50)
        #expect(flash38?.cachedInputPricePerMillion == 0.15)

        let flash38Cyber = knownModels.first { $0.name == "Gemini 3.8 Flash Cyber" }
        #expect(flash38Cyber != nil)
        #expect(flash38Cyber?.inputPricePerMillion == 1.50)
        #expect(flash38Cyber?.outputPricePerMillion == 7.50)
        #expect(flash38Cyber?.cachedInputPricePerMillion == 0.15)

        let flash37 = knownModels.first { $0.name == "Gemini 3.7 Flash (High)" }
        #expect(flash37 != nil)
        #expect(flash37?.inputPricePerMillion == 1.50)
        #expect(flash37?.outputPricePerMillion == 7.50)
        #expect(flash37?.cachedInputPricePerMillion == 0.15)

        let flashLite = knownModels.first { $0.name == "Gemini 3.5 Flash Lite" }
        #expect(flashLite != nil)
        #expect(flashLite?.inputPricePerMillion == 0.30)
        #expect(flashLite?.outputPricePerMillion == 2.50)
        #expect(flashLite?.cachedInputPricePerMillion == 0.03)

        // Claude Sonnet 5.5
        let sonnet55High = knownModels.first { $0.name == "Claude Sonnet 5.5 (High)" }
        #expect(sonnet55High != nil)
        #expect(sonnet55High?.inputPricePerMillion == 2.00)
        #expect(sonnet55High?.outputPricePerMillion == 10.00)
        #expect(sonnet55High?.cachedInputPricePerMillion == 0.10)

        // Claude Opus 5.5
        let opus55High = knownModels.first { $0.name == "Claude Opus 5.5 (High)" }
        #expect(opus55High != nil)
        #expect(opus55High?.inputPricePerMillion == 4.00)
        #expect(opus55High?.outputPricePerMillion == 20.00)
        #expect(opus55High?.cachedInputPricePerMillion == 0.20)
    }

    @Test func testArgonAndClaudeCostCalculation() {
        let meta = ConversationDbMeta(
            llmCalls: 1,
            totalOutputBytes: 40000,
            inputTokens: 100_000,
            outputTokens: 10_000,
            cachedInputTokens: 50_000
        )
        let query = QueryEntry(
            display: "Build complex feature",
            timestamp: Date(),
            workspace: "/Users/test/workspace",
            conversationId: "test-conv",
            type: nil,
            conversationMeta: meta,
            modelName: nil
        )

        // Argon (1.0x Consumer): 100k * $4/M ($0.40) + 50k * $0.20/M ($0.010) + 10k * $20/M ($0.20) = $0.610
        let argon = knownModels.first { $0.name == "Gemini 4 Argon (High)" }!
        let argonResult = argon.estimateTokensAndCost(for: query)
        #expect(argonResult.inputTokens == 150_000)
        #expect(argonResult.outputTokens == 10_000)
        #expect(abs(argonResult.cost - 0.610) < 0.0001)

        // Argon (1.10x GCP): $0.610 * 1.10 = $0.671
        var gcpQuery = query
        gcpQuery.isGcp = true
        let argonGcpResult = argon.estimateTokensAndCost(for: gcpQuery)
        #expect(abs(argonGcpResult.cost - 0.671) < 0.0001)

        // Sonnet 5.5: 100k * $2/M ($0.20) + 50k * $0.10/M ($0.005) + 10k * $10/M ($0.10) = $0.305
        let sonnet55 = knownModels.first { $0.name == "Claude Sonnet 5.5 (High)" }!
        let sonnetResult = sonnet55.estimateTokensAndCost(for: query)
        #expect(abs(sonnetResult.cost - 0.305) < 0.0001)

        // Opus 5.5: 100k * $4/M ($0.40) + 50k * $0.20/M ($0.010) + 10k * $20/M ($0.20) = $0.610
        let opus55 = knownModels.first { $0.name == "Claude Opus 5.5 (High)" }!
        let opusResult = opus55.estimateTokensAndCost(for: query)
        #expect(abs(opusResult.cost - 0.610) < 0.0001)
    }

    @Test func testGemini4CarbonDateAwarePricing() {
        let cutoffTimestamp: TimeInterval = 1796083200 // 2026-12-01 00:00:00 UTC

        // 1. Oct-Nov 2026 (before Dec 1 cutoff): Standard base pricing ($4.00 / $20.00 / $0.20)
        let octDate = Date(timeIntervalSince1970: 1792108800) // 2026-10-16
        let novDate = Date(timeIntervalSince1970: cutoffTimestamp - 3600) // 2026-11-30
        for checkDate in [octDate, novDate] {
            let pricing = ModelCostInfo.gemini4CarbonPricing(at: checkDate)
            #expect(pricing.input == 4.00)
            #expect(pricing.output == 20.00)
            #expect(pricing.cached == 0.20)

            let models = knownModels(at: checkDate)
            let carbonHigh = models.first { $0.name == "Gemini 4 Carbon (High)" }!
            #expect(carbonHigh.inputPricePerMillion == 4.00)
            #expect(carbonHigh.outputPricePerMillion == 20.00)
            #expect(carbonHigh.cachedInputPricePerMillion == 0.20)
        }

        // Base cost calculation (1.0x Consumer):
        // 100k prompt * $4.00/M ($0.40) + 50k cached * $0.20/M ($0.010) + 10k output * $20.00/M ($0.20) = $0.610
        let meta = ConversationDbMeta(
            llmCalls: 1,
            totalOutputBytes: 40000,
            inputTokens: 100_000,
            outputTokens: 10_000,
            cachedInputTokens: 50_000
        )
        let query = QueryEntry(
            display: "Carbon prompt test",
            timestamp: novDate,
            workspace: "/Users/test/workspace",
            conversationId: "carbon-conv",
            type: nil,
            conversationMeta: meta,
            modelName: nil
        )
        let novModels = knownModels(at: novDate)
        let novCarbonHigh = novModels.first { $0.name == "Gemini 4 Carbon (High)" }!
        let novResult = novCarbonHigh.estimateTokensAndCost(for: query)
        #expect(novResult.inputTokens == 150_000)
        #expect(novResult.outputTokens == 10_000)
        #expect(abs(novResult.cost - 0.610) < 0.0001)

        // GCP Vertex 'us' (1.10x): $0.610 * 1.10 = $0.671
        var gcpCarbonQuery = query
        gcpCarbonQuery.isGcp = true
        let gcpNovResult = novCarbonHigh.estimateTokensAndCost(for: gcpCarbonQuery)
        #expect(abs(gcpNovResult.cost - 0.671) < 0.0001)

        // 2. On or after Dec 1 cutoff: Standard tier pricing ($4.00 / $20.00 / $0.20)
        let postDate = Date(timeIntervalSince1970: cutoffTimestamp)
        let postPricing = ModelCostInfo.gemini4CarbonPricing(at: postDate)
        #expect(postPricing.input == 4.00)
        #expect(postPricing.output == 20.00)
        #expect(postPricing.cached == 0.20)

        let postModels = knownModels(at: postDate)
        let postCarbonHigh = postModels.first { $0.name == "Gemini 4 Carbon (High)" }!
        #expect(postCarbonHigh.inputPricePerMillion == 4.00)
        #expect(postCarbonHigh.outputPricePerMillion == 20.00)
        #expect(postCarbonHigh.cachedInputPricePerMillion == 0.20)

        let postResult = postCarbonHigh.estimateTokensAndCost(for: query)
        #expect(postResult.inputTokens == 150_000)
        #expect(postResult.outputTokens == 10_000)
        #expect(abs(postResult.cost - 0.610) < 0.0001)
    }

    @Test func testAllSkuRatesAndGcpRegionalMultiplier() {
        #expect(ModelCostInfo.gcpRegionalMultiplier == 1.10)
        #expect(AgyStatsService.gcpRegionalMultiplier == 1.10)

        let meta = ConversationDbMeta(
            llmCalls: 1,
            totalOutputBytes: 0,
            inputTokens: 1_000_000,
            outputTokens: 1_000_000,
            cachedInputTokens: 1_000_000
        )
        let cases: [(modelName: String, expectedBase: Double, expectedGcp: Double)] = [
            // $4.00 + $20.00 + $0.20 = $24.20 base; * 1.10 = $26.62 ($4.40 + $22.00 + $0.22)
            ("Gemini 4 Carbon (High)", 24.20, 26.62),
            ("Gemini 4 Argon (High)", 24.20, 26.62),
            ("Orchestrator (Argon)", 24.20, 26.62),
            // $3.00 + $15.00 + $0.15 = $18.15 base; * 1.10 = $19.965 ($3.30 + $16.50 + $0.165)
            ("Gemini 4 Neon (High)", 18.15, 19.965),
            ("Gemini 4 Neon (XHigh)", 18.15, 19.965),
            ("Orchestrator (Neon)", 18.15, 19.965),
            // $1.50 + $7.50 + $0.075 = $9.075 base; * 1.10 = $9.9825 ($1.65 + $8.25 + $0.0825)
            ("Gemini 4 Hydrogen (High)", 9.075, 9.9825),
            ("Gemini 4 Hydrogen (XHigh)", 9.075, 9.9825),
            // $1.50 + $7.50 + $0.15 = $9.15 base; * 1.10 = $10.065 ($1.65 + $8.25 + $0.165)
            ("Gemini 3.8 Flash (High)", 9.15, 10.065),
            ("Gemini 3.8 Flash Cyber", 9.15, 10.065),
            ("Gemini 3.7 Flash (High)", 9.15, 10.065),
            // $0.30 + $2.50 + $0.03 = $2.83 base; * 1.10 = $3.113 ($0.33 + $2.75 + $0.033)
            ("Gemini 3.5 Flash Lite", 2.83, 3.113)
        ]

        for (modelName, expectedBase, expectedGcp) in cases {
            let model = knownModels.first { $0.name == modelName }
            #expect(model != nil)
            let consumerQ = QueryEntry(display: "test", timestamp: Date(), workspace: "/tmp", conversationMeta: meta, isGcp: false)
            let gcpQ = QueryEntry(display: "test", timestamp: Date(), workspace: "/tmp", conversationMeta: meta, isGcp: true)

            let baseRes = model!.estimateTokensAndCost(for: consumerQ)
            let gcpRes = model!.estimateTokensAndCost(for: gcpQ)
            #expect(abs(baseRes.cost - expectedBase) < 0.0001)
            #expect(abs(gcpRes.cost - expectedGcp) < 0.0001)
        }
    }

    @Test func testModelNamePatternMappings() {
        // Carbon mappings
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-carbon") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-carbon-low") == "Gemini 4 Carbon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-carbon-medium") == "Gemini 4 Carbon (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-carbon-high") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-carbon-low") == "Gemini 4 Carbon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-carbon") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("carbon-low") == "Gemini 4 Carbon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("carbon-high") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("carbon") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini 4 carbon") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini 4 carbon (low)") == "Gemini 4 Carbon (Low)")

        // Canonical display name consolidation
        #expect(canonicalModelDisplayName(from: "gemini-4-carbon") == "Gemini 4 Carbon")
        #expect(canonicalModelDisplayName(from: "Gemini 4 Carbon (High)") == "Gemini 4 Carbon")
        #expect(canonicalModelDisplayName(from: "Gemini 4 Carbon (Medium)") == "Gemini 4 Carbon")
        #expect(canonicalModelDisplayName(from: "carbon") == "Gemini 4 Carbon")

        // Neon & Orchestrator mappings (must NOT fall through to gemini-4 -> Argon!)
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-neon") == "Gemini 4 Neon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-neon-low") == "Gemini 4 Neon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-neon-medium") == "Gemini 4 Neon (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-neon-xhigh") == "Gemini 4 Neon (XHigh)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M532") == "Gemini 4 Neon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M533") == "Gemini 4 Neon (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M534") == "Gemini 4 Neon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M535") == "Gemini 4 Neon (XHigh)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M537") == "Orchestrator (Neon)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M668") == "Orchestrator (Argon)")
        #expect(canonicalModelDisplayName(from: "Gemini 4 Neon (XHigh)") == "Gemini 4 Neon")
        #expect(canonicalModelDisplayName(from: "Orchestrator (Neon)") == "Gemini 4 Neon")
        #expect(canonicalModelDisplayName(from: "Orchestrator (Argon)") == "Gemini 4 Argon")

        // Hydrogen placeholder mappings
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M525") == "Gemini 4 Hydrogen (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M526") == "Gemini 4 Hydrogen (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M527") == "Gemini 4 Hydrogen (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M528") == "Gemini 4 Hydrogen (XHigh)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M461") == "Gemini 4 Hydrogen (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M462") == "Gemini 4 Hydrogen (High)")
        #expect(canonicalModelDisplayName(from: "Gemini 4 Hydrogen (XHigh)") == "Gemini 4 Hydrogen")

        // Carbon & Argon placeholder mappings
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M437") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M670") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-argon") == "Gemini 4 Argon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-argon-low") == "Gemini 4 Argon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("argon-high") == "Gemini 4 Argon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("argon") == "Gemini 4 Argon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M417") == "Gemini 4 Argon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M418") == "Gemini 4 Argon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M419") == "Gemini 4 Argon (Low)")

        // Claude 5.5 placeholder mappings (M400-M405 verified against live GetUserStatus & SQLite DBs)
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M400") == "Claude Opus 5.5 (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M401") == "Claude Opus 5.5 (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M402") == "Claude Opus 5.5 (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M403") == "Claude Sonnet 5.5 (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M404") == "Claude Sonnet 5.5 (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M405") == "Claude Sonnet 5.5 (High)")

        // Flash placeholder mappings
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M318") == "Gemini 3.8 Flash (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M319") == "Gemini 3.8 Flash (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M320") == "Gemini 3.8 Flash (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M299") == "Gemini 3.7 Flash (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-3.5-flash-lite") == "Gemini 3.5 Flash Lite")

        #expect(AgyStatsService.cleanAndMapModelName("claude-sonnet-5-5-high") == "Claude Sonnet 5.5 (High)")
        #expect(AgyStatsService.cleanAndMapModelName("claude-sonnet-5.5-medium") == "Claude Sonnet 5.5 (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("sonnet-5.5-low") == "Claude Sonnet 5.5 (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("sonnet") == "Claude Sonnet 5.5 (High)")

        #expect(AgyStatsService.cleanAndMapModelName("claude-opus-5-5-high") == "Claude Opus 5.5 (High)")
        #expect(AgyStatsService.cleanAndMapModelName("opus-5-5-low") == "Claude Opus 5.5 (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("opus") == "Claude Opus 5.5 (High)")

        #expect(AgyStatsService.cleanAndMapModelName("claude-sonnet-4-6") == "Claude Sonnet 4.6 (Thinking)")
        #expect(AgyStatsService.cleanAndMapModelName("claude-opus-4-6") == "Claude Opus 4.6 (Thinking)")
    }

    @Test func testArgonAndClaude55QuotaGroupMatching() {
        let vm = Self.makeIsolatedViewModel()
        let geminiBucket = AgyQuotaBucket(
            bucketId: "gemini-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 0.80,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let claudeBucket = AgyQuotaBucket(
            bucketId: "claude-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 0.60,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )

        let geminiGroup = AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [geminiBucket])
        let claudeGroup = AgyQuotaGroup(displayName: "Claude and GPT models", description: nil, buckets: [claudeBucket])

        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [geminiGroup, claudeGroup]
        )

        // Carbon matches Gemini quota group when dedicated group absent
        let carbonGroup = vm.getGroup(matchingModelName: "Gemini 4 Carbon (High)")
        #expect(carbonGroup?.displayName == "Gemini Models")

        let carbonShortGroup = vm.getGroup(matchingModelName: "carbon-high")
        #expect(carbonShortGroup?.displayName == "Gemini Models")

        // Argon matches Gemini quota group
        let argonGroup = vm.getGroup(matchingModelName: "Gemini 4 Argon (High)")
        #expect(argonGroup?.displayName == "Gemini Models")

        let argonShortGroup = vm.getGroup(matchingModelName: "argon-high")
        #expect(argonShortGroup?.displayName == "Gemini Models")

        // Claude 5.5 matches Claude quota group
        let sonnet55Group = vm.getGroup(matchingModelName: "Claude Sonnet 5.5 (High)")
        #expect(sonnet55Group?.displayName == "Claude and GPT models")

        let opus55Group = vm.getGroup(matchingModelName: "Claude Opus 5.5 (High)")
        #expect(opus55Group?.displayName == "Claude and GPT models")

        // When dedicated Argon quota group is present (e.g. Pro plan with separate Argon quota)
        let argonBucket = AgyQuotaBucket(
            bucketId: "gemini-argon-wtu-weekly",
            displayName: "Gemini 4 Argon Weekly Limit",
            remainingFraction: 1.0,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let dedicatedArgonGroup = AgyQuotaGroup(
            displayName: "Gemini 4 Argon",
            description: "For paid Pro plans, Argon quota is separate.",
            buckets: [argonBucket]
        )
        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [geminiGroup, claudeGroup, dedicatedArgonGroup]
        )

        let dedicatedMatch = vm.getGroup(matchingModelName: "Gemini 4 Argon (High)")
        #expect(dedicatedMatch?.displayName == "Gemini 4 Argon")

        let dedicatedShortMatch = vm.getGroup(matchingModelName: "argon-high")
        #expect(dedicatedShortMatch?.displayName == "Gemini 4 Argon")

        // Dedicated Carbon group matching
        let carbonBucket = AgyQuotaBucket(
            bucketId: "gemini-carbon-wtu-weekly",
            displayName: "Gemini 4 Carbon Weekly Limit",
            remainingFraction: 0.90,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let dedicatedCarbonGroup = AgyQuotaGroup(
            displayName: "Gemini 4 Carbon",
            description: "Dedicated quota for Gemini 4 Carbon.",
            buckets: [carbonBucket]
        )
        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "test@example.com",
            plan: "Google AI Pro",
            groups: [geminiGroup, claudeGroup, dedicatedCarbonGroup]
        )
        let dedicatedCarbonMatch = vm.getGroup(matchingModelName: "Gemini 4 Carbon (High)")
        #expect(dedicatedCarbonMatch?.displayName == "Gemini 4 Carbon")

        let dedicatedCarbonShortMatch = vm.getGroup(matchingModelName: "carbon-high")
        #expect(dedicatedCarbonShortMatch?.displayName == "Gemini 4 Carbon")
    }

    // MARK: - Tab Consolidation & Canonical Model Tests

    @Test func testCanonicalModelConsolidation() {
        let bucket = UsageTimeBucket(
            periodKey: "2026-10-17",
            label: "Today",
            shortLabel: "17",
            date: Date(),
            queryCount: 15,
            totalCost: 1.50,
            inputTokens: 20_000,
            outputTokens: 1_000,
            modelBreakdown: [
                "Gemini 4 Argon (High)": 1.40,
                "Gemini 4 Argon (Medium)": 0.10
            ]
        )

        let consolidated = bucket.consolidatedModelBreakdown
        #expect(consolidated.count == 1)
        #expect(consolidated["Gemini 4 Argon"] != nil)
        #expect(abs((consolidated["Gemini 4 Argon"] ?? 0.0) - 1.50) < 0.001)

        // Test multi-day aggregation
        let bucket2 = UsageTimeBucket(
            periodKey: "2026-10-16",
            label: "Oct 16",
            shortLabel: "16",
            date: Date().addingTimeInterval(-86400),
            queryCount: 10,
            totalCost: 2.20,
            inputTokens: 30_000,
            outputTokens: 2_000,
            modelBreakdown: [
                "Gemini 4 Argon (High)": 0.80,
                "Claude Opus 5.5 (High)": 1.40
            ]
        )

        let multiDay = [bucket, bucket2]
        let multiBreakdown = multiDay.aggregatedModelBreakdown

        #expect(multiBreakdown.count == 2)
        #expect(abs((multiBreakdown["Gemini 4 Argon"] ?? 0.0) - 2.30) < 0.001)
        #expect(abs((multiBreakdown["Claude Opus 5.5"] ?? 0.0) - 1.40) < 0.001)
        #expect(abs(multiDay.aggregatedTotalCost - 3.70) < 0.001)
        #expect(multiDay.aggregatedQueryCount == 25)
    }

    @Test func testPopoverTabConsolidation() {
        let tabs = PopoverTab.allCases
        #expect(tabs.count == 2)
        #expect(tabs == [.usage, .settings])
    }

    @Test func testExhaustedWeeklyQuotaOverridesDisabledFiveHourBucket() {
        let vm = Self.makeIsolatedViewModel()
        vm.selectedModelForIcon = .claude
        vm.iconQuotaLimitTarget = .fiveHour

        // Simulates real Anthropic quota returned by Antigravity:
        // Weekly is 0% (hit weekly limit), and 5-hour is 5.8% with disabled: true
        let disabledFiveHourBucket = AgyQuotaBucket(
            bucketId: "3p-5h",
            displayName: "5-Hour Limit",
            remainingFraction: 0.0584544,
            resetDescription: "You have hit your weekly limit, the 5-hour limit does not currently apply",
            disabled: true,
            resetTime: nil
        )
        let exhaustedWeeklyBucket = AgyQuotaBucket(
            bucketId: "3p-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 0.0,
            resetDescription: "Resets Saturday at 12:43 PM",
            disabled: false,
            resetTime: nil
        )

        let claudeGroup = AgyQuotaGroup(
            displayName: "Claude and GPT models",
            description: nil,
            buckets: [disabledFiveHourBucket, exhaustedWeeklyBucket]
        )

        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "sameerbajaj24@gmail.com",
            plan: "Google AI Ultra",
            groups: [claudeGroup]
        )

        // Menu bar utilization must be 0% (exhausted), NOT 6% from the disabled bucket!
        #expect(vm.selectedModelUsageFraction == 0.0)
        #expect(vm.claudeUsageFraction == 0.0)
    }

    @Test func testOfflineCommandsNeverAccrueCost() {
        let model = knownModels.first { $0.name == "Claude Opus 5.5 (Medium)" }!
        let rewindQuery = QueryEntry(
            display: "/rewind",
            timestamp: Date(),
            workspace: "/test"
        )
        let (inTokens, outTokens, cost) = model.estimateTokensAndCost(for: rewindQuery)
        #expect(inTokens == 0)
        #expect(outTokens == 0)
        #expect(cost == 0.0)

        let modelQuery = QueryEntry(
            display: "/model",
            timestamp: Date(),
            workspace: "/test"
        )
        let (_, _, modelCost) = model.estimateTokensAndCost(for: modelQuery)
        #expect(modelCost == 0.0)
    }

    @Test func testHistoricalGcpAttributionAndCostAggregation() async throws {
        AgyStatsService.clearCaches()
        let cliDir = AgyStatsService.getDefaultCliDir()
        if FileManager.default.fileExists(atPath: (cliDir as NSString).appendingPathComponent("history.jsonl")) {
            let (stats, _) = await AgyStatsService.loadStats(cliDir: cliDir)
            let totalGcpQueries = stats.dailyUsage.reduce(0) { $0 + $1.gcpQueryCount }
            let gcpDays = stats.dailyUsage.filter { $0.gcpCost > 0 }.map { $0.periodKey }
            #expect(!gcpDays.isEmpty)
            #expect(gcpDays.contains { $0.hasPrefix("2026-") })
            #expect(stats.gcpTodayCost >= 0.0)
            #expect(totalGcpQueries > 0)
            
            let hasGcpAccount = stats.accountCostTotals.keys.contains { $0.contains("GCP") || $0.contains("clawdbot") }
            #expect(hasGcpAccount)
        }
    }

    @Test func testArgonGroupNilWhenNotPresent() {
        let vm = Self.makeIsolatedViewModel()
        let geminiBucket = AgyQuotaBucket(bucketId: "g-w", displayName: "Weekly Limit", remainingFraction: 0.8, resetDescription: nil, disabled: false, resetTime: nil)
        let claudeBucket = AgyQuotaBucket(bucketId: "c-w", displayName: "Weekly Limit", remainingFraction: 0.5, resetDescription: nil, disabled: false, resetTime: nil)
        let geminiGroup = AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [geminiBucket])
        let claudeGroup = AgyQuotaGroup(displayName: "Claude and GPT models", description: nil, buckets: [claudeBucket])
        
        vm.stats.quotaInfo = AgyQuotaInfo(email: "test@example.com", plan: "Pro", groups: [geminiGroup, claudeGroup])
        // Must return nil and not fall back to Gemini
        #expect(vm.argonUsageFraction == nil)
        #expect(vm.argonCircleFillFraction == nil)
        #expect(vm.carbonUsageFraction == nil)
        #expect(vm.carbonCircleFillFraction == nil)
        
        // When Argon group is added, it resolves cleanly
        let argonBucket = AgyQuotaBucket(bucketId: "a-w", displayName: "Weekly Limit", remainingFraction: 0.95, resetDescription: nil, disabled: false, resetTime: nil)
        let argonGroup = AgyQuotaGroup(displayName: "Gemini 4 Argon", description: nil, buckets: [argonBucket])
        vm.stats.quotaInfo = AgyQuotaInfo(email: "test@example.com", plan: "Pro", groups: [geminiGroup, claudeGroup, argonGroup])
        #expect(vm.argonUsageFraction == 0.95)

        // When Carbon group is added, it resolves cleanly
        let carbonBucket = AgyQuotaBucket(bucketId: "cb-w", displayName: "Weekly Limit", remainingFraction: 0.90, resetDescription: nil, disabled: false, resetTime: nil)
        let carbonGroup = AgyQuotaGroup(displayName: "Gemini 4 Carbon", description: nil, buckets: [carbonBucket])
        vm.stats.quotaInfo = AgyQuotaInfo(email: "test@example.com", plan: "Pro", groups: [geminiGroup, claudeGroup, argonGroup, carbonGroup])
        #expect(vm.carbonUsageFraction == 0.90)
    }

    @Test func testAllThreeAndArgonIconPresentation() {
        let litNS = NSColor.systemGreen

        // Argon single presentation
        let argonPresent = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .argon,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            argonUsageFraction: 0.75,
            argonFillFraction: 0.75,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(argonPresent.text == "75%")
        #expect(argonPresent.textColor == MenuBarPresentationResolver.healthyGreenColor)
        #expect(argonPresent.gaugeStyle == .single(fraction: 0.75, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Argon missing presentation -> neutral chevron
        let argonMissing = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .argon,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(argonMissing.text == "")
        #expect(argonMissing.gaugeStyle == .none)

        // All three present
        let allThreePresent = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .allThree,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.80,
            geminiFillFraction: 0.80,
            argonUsageFraction: 0.90,
            argonFillFraction: 0.90,
            claudeUsageFraction: 0.50,
            claudeFillFraction: 0.50
        )
        #expect(allThreePresent.text == "G:80% A:90% C:50%")
        #expect(allThreePresent.gaugeStyle == .three(geminiFraction: 0.80, argonFraction: 0.90, claudeFraction: 0.50))

        // All three mode when Argon is nil: graceful fallback to .both
        let allThreeArgonNil = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .allThree,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.80,
            geminiFillFraction: 0.80,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: 0.50,
            claudeFillFraction: 0.50
        )
        #expect(allThreeArgonNil.text == "G:80% C:50%")
        #expect(allThreeArgonNil.gaugeStyle == .both(geminiFraction: 0.80, claudeFraction: 0.50))
    }

    @Test func testCarbonIconPresentation() {
        let litNS = NSColor.systemGreen

        // Carbon single presentation (healthy, zero prefix)
        let carbonPresent = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .carbon,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            carbonUsageFraction: 0.85,
            carbonFillFraction: 0.85,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(carbonPresent.text == "85%")
        #expect(carbonPresent.textColor == MenuBarPresentationResolver.healthyGreenColor)
        #expect(carbonPresent.gaugeStyle == .single(fraction: 0.85, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Carbon missing presentation -> empty text, gauge none
        let carbonMissing = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .carbon,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            carbonUsageFraction: nil,
            carbonFillFraction: nil,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(carbonMissing.text == "")
        #expect(carbonMissing.gaugeStyle == .none)

        // Most depleted when Carbon is the most depleted model
        let mostDepletedCarbon = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .mostDepleted,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.80,
            geminiFillFraction: 0.80,
            carbonUsageFraction: 0.15,
            carbonFillFraction: 0.15,
            argonUsageFraction: 0.90,
            argonFillFraction: 0.90,
            claudeUsageFraction: 0.50,
            claudeFillFraction: 0.50
        )
        #expect(mostDepletedCarbon.text == "15%")
        #expect(mostDepletedCarbon.textColor == MenuBarPresentationResolver.lowRedColor)
        #expect(mostDepletedCarbon.gaugeStyle == .single(fraction: 0.15, strokeColor: MenuBarPresentationResolver.lowRedColor))

        // IconModelSelection enum checks
        #expect(IconModelSelection(rawValue: "Gemini 4 Carbon") == .carbon)
        #expect(IconModelSelection(rawValue: "carbon") == .carbon)
        #expect(IconModelSelection.primaryCases.contains(.carbon))
    }

    @Test func testGcpCreditPoolConfiguration() {
        let vm = Self.makeIsolatedViewModel()
        // Default pool for promo credit
        #expect(vm.gcpCreditPool >= 0.0)

        // Configure custom pool
        vm.gcpCreditPool = 150.0
        #expect(vm.gcpCreditPool == 150.0)

        // Set to 0.0 for unlimited spend tracking
        vm.gcpCreditPool = 0.0
        #expect(vm.gcpCreditPool == 0.0)
    }

    @Test func testGcpCreditPoolStringAndTypeDeserialization() {
        let suiteName = "test-deserialization-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        
        // String formatted value (e.g. from defaults write without -float)
        defaults.set("200.55", forKey: "agy_gcpCreditPool")
        let vmString = AgyStatsViewModel(userDefaults: defaults)
        #expect(vmString.gcpCreditPool == 200.55)

        // Explicit 0.0 for unlimited tracking
        defaults.set(0.0, forKey: "agy_gcpCreditPool")
        let vmZero = AgyStatsViewModel(userDefaults: defaults)
        #expect(vmZero.gcpCreditPool == 0.0)

        // Missing key defaults to 300.0 promo budget
        defaults.removeObject(forKey: "agy_gcpCreditPool")
        let vmDefault = AgyStatsViewModel(userDefaults: defaults)
        #expect(vmDefault.gcpCreditPool == 300.0)
    }

    @Test func testGcpCreditPoolRemainingCalculationWithBaseline() {
        let vm = Self.makeIsolatedViewModel()
        // Simulate existing historical GCP spend prior to setting credit pool
        vm.stats.gcpTotalCost = 5.78
        vm.stats.gcpTodayCost = 0.0

        // User sets remaining credit to 199.86
        vm.gcpCreditPool = 199.86

        #expect(vm.gcpCreditBaselineCost == 5.78)
        #expect(vm.gcpCreditBaselineTimestamp > 0.0)
        #expect(vm.gcpCostSinceBaseline == 0.0)
        #expect(vm.gcpCreditRemaining == 199.86)
        #expect(vm.gcpCreditConsumedFraction == 0.0)

        // Menu bar icon fraction matches 100% remaining of the set credit pool
        vm.selectedModelForIcon = .gcp
        #expect(vm.selectedModelUsageFraction == 1.0)
        #expect(vm.selectedModelCircleFillFraction == 1.0)
    }

    @Test func testGcpCreditPoolDeductsOnlySubsequentCost() {
        let vm = Self.makeIsolatedViewModel()
        vm.stats.gcpTotalCost = 5.78
        vm.gcpCreditPool = 199.86

        // Now new GCP queries run, adding $1.00 of spend
        vm.stats.gcpTotalCost = 6.78
        vm.stats.gcpTodayCost = 1.00

        #expect(abs(vm.gcpCostSinceBaseline - 1.00) < 0.001)
        #expect(abs(vm.gcpCreditRemaining - 198.86) < 0.001)
        #expect(abs(vm.gcpCreditConsumedFraction - (1.00 / 199.86)) < 0.001)

        vm.selectedModelForIcon = .gcp
        #expect(abs((vm.selectedModelUsageFraction ?? 0.0) - (198.86 / 199.86)) < 0.001)
    }

    @Test func testGcpCreditPoolUnaffectedBySubscriptionCost() {
        let vm = Self.makeIsolatedViewModel()
        vm.stats.gcpTotalCost = 5.78
        vm.gcpCreditPool = 199.86

        // Subscription queries incur cost, but GCP cost is unchanged
        vm.stats.quotaTotalCost = 25.50
        vm.stats.quotaTodayCost = 5.00
        #expect(vm.stats.gcpTotalCost == 5.78)

        #expect(vm.gcpCostSinceBaseline == 0.0)
        #expect(vm.gcpCreditRemaining == 199.86)
    }

    @Test func testGcpCreditPoolBaselinePersistenceAndReinstantiation() {
        let suiteName = "test-baseline-persistence-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // First session: sets credit pool
        let vm1 = AgyStatsViewModel(userDefaults: defaults)
        vm1.stats.gcpTotalCost = 5.78
        vm1.gcpCreditPool = 199.86

        #expect(defaults.double(forKey: "agy_gcpCreditBaselineCost") == 5.78)
        #expect(defaults.double(forKey: "agy_gcpCreditBaselineTimestamp") > 0.0)

        // Second session: app re-opened with loaded history
        let vm2 = AgyStatsViewModel(userDefaults: defaults)
        vm2.stats.gcpTotalCost = 5.78

        #expect(vm2.gcpCreditPool == 199.86)
        #expect(vm2.gcpCreditBaselineCost == 5.78)
        #expect(vm2.gcpCreditRemaining == 199.86)

        // Subsequent session spend deducts correctly
        vm2.stats.gcpTotalCost = 7.78
        #expect(abs(vm2.gcpCreditRemaining - 197.86) < 0.001)
    }

    @Test func testGcpCreditPoolPreExistingMigration() async {
        let suiteName = "test-pre-existing-migration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // Simulate pre-existing state on Sam's machine where agy_gcpCreditPool = "199.86" but baseline is nil
        defaults.set("199.86", forKey: "agy_gcpCreditPool")
        defaults.removeObject(forKey: "agy_gcpCreditBaselineCost")

        let vm = AgyStatsViewModel(userDefaults: defaults)
        #expect(vm.gcpCreditPool == 199.86)
        #expect(vm.gcpCreditBaselineCost == 0.0)

        // When stats refresh, it automatically migrates the baseline
        await MainActor.run {
            var stats = AgyUsageStats.empty
            stats.gcpTotalCost = 5.78
            vm.stats = stats
            vm.resetGcpCreditBaseline()
        }

        #expect(vm.gcpCreditBaselineCost == 5.78)
        #expect(vm.gcpCreditRemaining == 199.86)
    }

    @Test func testGcpCreditPoolTimestampAnchoredDeductionImmuneToHistoricalBaselineShift() {
        let suiteName = "test-timestamp-baseline-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // Simulate stale inflated baseline cost ($17.40) recorded before historical attribution bugfix
        let baselineTs: Double = 1792954228.0
        defaults.set(179.56, forKey: "agy_gcpCreditPool")
        defaults.set(17.40, forKey: "agy_gcpCreditBaselineCost")
        defaults.set(baselineTs, forKey: "agy_gcpCreditBaselineTimestamp")

        let vm = AgyStatsViewModel(userDefaults: defaults)
        #expect(vm.gcpCreditPool == 179.56)
        #expect(vm.gcpCreditBaselineCost == 17.40)
        #expect(vm.gcpCreditBaselineTimestamp == baselineTs)

        // True pre-baseline GCP cost is $13.11, plus $0.09 spent after baselineTs ($13.20 total)
        var loadedStats = AgyUsageStats.empty
        loadedStats.gcpTotalCost = 13.20
        loadedStats.gcpTodayCost = 0.09
        loadedStats.gcpSpendEntries = [
            GcpSpendEntry(timestamp: baselineTs - 86400.0, cost: 13.11),
            GcpSpendEntry(timestamp: baselineTs + 3600.0, cost: 0.09)
        ]

        vm.stats = loadedStats
        vm.reconcileGcpBaseline(with: loadedStats)

        // Baseline self-heals to $13.11 and $0.09 post-baseline spend is accurately deducted from $179.56
        #expect(abs(vm.gcpCreditBaselineCost - 13.11) < 0.001)
        #expect(abs(vm.gcpCostSinceBaseline - 0.09) < 0.001)
        #expect(abs(vm.gcpCreditRemaining - 179.47) < 0.001)
    }

    @Test func testGcpCreditPoolNoOpReassignmentDoesNotWipeBaseline() {
        let suiteName = "test-noop-pool-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // Simulate 32-bit float precision stored in plist ("179.559998")
        let baselineTs: Double = 1792954228.0
        defaults.set("179.559998", forKey: "agy_gcpCreditPool")
        defaults.set(13.11, forKey: "agy_gcpCreditBaselineCost")
        defaults.set(baselineTs, forKey: "agy_gcpCreditBaselineTimestamp")

        let vm = AgyStatsViewModel(userDefaults: defaults)
        #expect(vm.gcpCreditPool == 179.56)

        vm.stats.gcpTotalCost = 13.20
        vm.stats.gcpSpendEntries = [
            GcpSpendEntry(timestamp: baselineTs - 86400.0, cost: 13.11),
            GcpSpendEntry(timestamp: baselineTs + 3600.0, cost: 0.09)
        ]

        // Re-assigning the same value (e.g. when Settings TextField loses focus) must NOT reset baseline
        vm.gcpCreditPool = 179.56
        #expect(vm.gcpCreditBaselineTimestamp == baselineTs)
        #expect(abs(vm.gcpCostSinceBaseline - 0.09) < 0.001)
        #expect(abs(vm.gcpCreditRemaining - 179.47) < 0.001)
    }

    @Test func testReconcileGcpBaselineRateUpgradeStability() {
        let suiteName = "test-rate-upgrade-baseline-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // Simulate persisted defaults prior to rate correction:
        // pool = 51.78, baselineCost = 137.6756 (old rates), baselineTs = 1794499467.046857
        let baselineTs: Double = 1794499467.046857
        defaults.set(51.78, forKey: "agy_gcpCreditPool")
        defaults.set(137.6755997, forKey: "agy_gcpCreditBaselineCost")
        defaults.set(baselineTs, forKey: "agy_gcpCreditBaselineTimestamp")

        let vm = AgyStatsViewModel(userDefaults: defaults)
        #expect(vm.gcpCreditPool == 51.78)
        #expect(vm.gcpCreditBaselineTimestamp == baselineTs)

        // After upgrading rates, pre-baseline spend increases from $137.68 to $260.40,
        // while post-baseline spend is $25.60 (total $286.00).
        var loadedStats = AgyUsageStats.empty
        loadedStats.gcpTotalCost = 286.00
        loadedStats.gcpTodayCost = 3.20
        loadedStats.gcpSpendEntries = [
            GcpSpendEntry(timestamp: baselineTs - 86400.0, cost: 260.40),
            GcpSpendEntry(timestamp: baselineTs + 3600.0, cost: 25.60)
        ]

        vm.stats = loadedStats
        vm.reconcileGcpBaseline(with: loadedStats)

        // Upgrading rates must NEVER reset baselineTs or pool, and must deduct only post-baseline spend
        #expect(vm.gcpCreditBaselineTimestamp == baselineTs)
        #expect(vm.gcpCreditPool == 51.78)
        #expect(abs(vm.gcpCreditBaselineCost - 260.40) < 0.001)
        #expect(abs(vm.gcpCostSinceBaseline - 25.60) < 0.001)
        #expect(abs(vm.gcpCreditRemaining - 26.18) < 0.001)
    }

    @Test func testGcpIconPresentation() {
        let litNS = NSColor.systemBlue
        let gcpBlue = NSColor(red: 0.26, green: 0.52, blue: 0.96, alpha: 1.0)

        // GCP model with spend today
        let gcpWithCost = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gcp,
            queriesToday: 6,
            litColor: litNS,
            activeUsageFraction: 0.95,
            activeFillFraction: 0.95,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            gcpTodayCost: 0.24
        )
        #expect(gcpWithCost.text == "$0.24")
        #expect(gcpWithCost.gaugeStyle == .single(fraction: 0.95, strokeColor: gcpBlue))

        // GCP model with 0 spend today, fallback to queries
        let gcpZeroCostQueries = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gcp,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: 1.0,
            activeFillFraction: 1.0,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            gcpTodayCost: 0.0
        )
        #expect(gcpZeroCostQueries.text == "100%")
        #expect(gcpZeroCostQueries.gaugeStyle == .single(fraction: 1.0, strokeColor: gcpBlue))

        // GCP model with showUsage = false -> empty text and no gauge
        let gcpHidden = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: false,
            selectedModel: .gcp,
            queriesToday: 6,
            litColor: litNS,
            activeUsageFraction: 0.95,
            activeFillFraction: 0.95,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            gcpTodayCost: 0.24
        )
        #expect(gcpHidden.text == "")
        #expect(gcpHidden.gaugeStyle == .none)
    }

    @Test func testGcpQuotaTextResolution() {
        // Quota text with subscription fractions and GCP spend
        let textWithGcp = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: 0.80,
            claudeFraction: 0.50,
            gcpTodayCost: 0.24
        )
        #expect(textWithGcp == "G:80% C:50% ☁️$0.24")

        // Quota text with no subscription session but GCP spend
        let gcpOnlyText = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: nil,
            claudeFraction: nil,
            gcpTodayCost: 0.24
        )
        #expect(gcpOnlyText == "☁️$0.24")

        // Quota text with no session and 0 GCP spend
        let noSessionText = MenuBarPresentationResolver.resolveQuotaText(
            geminiFraction: nil,
            claudeFraction: nil,
            gcpTodayCost: 0.0
        )
        #expect(noSessionText == "no subscription session")
    }

    @Test func testViewModelGcpActiveModelTracking() {
        let vm = Self.makeIsolatedViewModel()
        vm.selectedModelForIcon = .active
        
        let claudeBucket = AgyQuotaBucket(bucketId: "c-w", displayName: "Weekly Limit", remainingFraction: 0.5, resetDescription: nil, disabled: false, resetTime: nil)
        let claudeGroup = AgyQuotaGroup(displayName: "Claude and GPT models", description: nil, buckets: [claudeBucket])
        vm.stats.quotaInfo = AgyQuotaInfo(email: "test@example.com", plan: "Pro", groups: [claudeGroup])
        
        // Add a GCP query
        let gcpQuery = QueryEntry(
            display: "Investigate GCP",
            timestamp: Date(),
            workspace: "/Users/sameerbajaj/PARA/Projects/dev/agy-usage-stats",
            modelName: "claude-3-5-sonnet",
            isGcp: true,
            gcpProject: "clawdbot-485304"
        )
        vm.stats.recentQueries = [gcpQuery]
        
        #expect(vm.activeModelDisplayName == "claude-3-5-sonnet (GCP)")
    }

    @Test func testNoPrefixesForTrackedModels() {
        let litNS = NSColor.systemGreen

        // Gemini: no "G:" prefix
        let geminiState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gemini,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.82,
            geminiFillFraction: 0.82,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(geminiState.text == "82%")
        #expect(!geminiState.text.contains("G:"))

        // Carbon: no "Cb:" or "C:" prefix
        let carbonState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .carbon,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            carbonUsageFraction: 0.70,
            carbonFillFraction: 0.70,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(carbonState.text == "70%")
        #expect(!carbonState.text.contains("Cb:"))
        #expect(!carbonState.text.contains("C:"))

        // Argon: no "A:" prefix
        let argonState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .argon,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            argonUsageFraction: 0.40,
            argonFillFraction: 0.40,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(argonState.text == "40%")
        #expect(!argonState.text.contains("A:"))

        // Claude: no "C:" prefix
        let claudeState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .claude,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: nil,
            geminiFillFraction: nil,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: 0.50,
            claudeFillFraction: 0.50
        )
        #expect(claudeState.text == "50%")
        #expect(!claudeState.text.contains("C:"))

        // Active: clean percentage
        let activeState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: 0.34,
            activeFillFraction: 0.34,
            geminiUsageFraction: 0.82,
            geminiFillFraction: 0.82,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(activeState.text == "34%")
        #expect(!activeState.text.contains(":"))

        // Most Depleted: clean percentage
        let depletedState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .mostDepleted,
            queriesToday: 5,
            litColor: litNS,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.82,
            geminiFillFraction: 0.82,
            argonUsageFraction: 0.40,
            argonFillFraction: 0.40,
            claudeUsageFraction: 0.50,
            claudeFillFraction: 0.50
        )
        #expect(depletedState.text == "40%")
        #expect(!depletedState.text.contains(":"))
    }

    @Test func testDecoupledCircleRingAndNumberLimits() {
        let vm = Self.makeIsolatedViewModel()
        vm.selectedModelForIcon = .gemini
        vm.iconQuotaLimitTarget = .fiveHour
        vm.iconCircleFillMetric = .weekly

        // Setup mock quota with 5h limit = 34% and weekly limit = 82%
        let gemini5h = AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour Limit", remainingFraction: 0.34, resetDescription: nil, disabled: false, resetTime: nil)
        let geminiWeekly = AgyQuotaBucket(bucketId: "g-w", displayName: "Weekly Limit", remainingFraction: 0.82, resetDescription: nil, disabled: false, resetTime: nil)
        let geminiGroup = AgyQuotaGroup(displayName: "Gemini Models", description: nil, buckets: [gemini5h, geminiWeekly])

        // Argon group has only Weekly Limit = 40%
        let argonWeekly = AgyQuotaBucket(bucketId: "a-w", displayName: "Weekly Limit", remainingFraction: 0.40, resetDescription: nil, disabled: false, resetTime: nil)
        let argonGroup = AgyQuotaGroup(displayName: "Gemini 4 Argon", description: nil, buckets: [argonWeekly])

        vm.stats.quotaInfo = AgyQuotaInfo(email: "test@example.com", plan: "Pro", groups: [geminiGroup, argonGroup])

        // Gemini: Number (%) should be 5-Hour (0.34) and Circle Ring should be Weekly (0.82)
        #expect(vm.selectedModelUsageFraction == 0.34)
        #expect(vm.selectedModelCircleFillFraction == 0.82)
        #expect(vm.geminiUsageFraction == 0.34)
        #expect(vm.geminiCircleFillFraction == 0.82)

        // Argon: 5-Hour target falls back to Weekly Limit (0.40)
        vm.selectedModelForIcon = .argon
        #expect(vm.selectedModelUsageFraction == 0.40)
        #expect(vm.selectedModelCircleFillFraction == 0.40)

        // Match Percentage: Circle Ring matches Number (%)
        vm.selectedModelForIcon = .gemini
        vm.iconCircleFillMetric = .matchNumber
        vm.iconQuotaLimitTarget = .fiveHour
        #expect(vm.selectedModelUsageFraction == 0.34)
        #expect(vm.selectedModelCircleFillFraction == 0.34)

        vm.iconQuotaLimitTarget = .weekly
        #expect(vm.selectedModelUsageFraction == 0.82)
        #expect(vm.selectedModelCircleFillFraction == 0.82)

        // Decoupled colors: percentage number and ring gauge independently color-coded
        vm.iconQuotaLimitTarget = .fiveHour
        vm.iconCircleFillMetric = .weekly
        let decoupledPresentation = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gemini,
            queriesToday: 4,
            litColor: .systemGreen,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: vm.geminiUsageFraction,
            geminiFillFraction: vm.geminiCircleFillFraction,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        // 5-Hour is 34% (warning amber), Weekly is 82% (healthy green)
        #expect(decoupledPresentation.textColor == MenuBarPresentationResolver.warningAmberColor)
        #expect(decoupledPresentation.gaugeStyle == .single(fraction: 0.82, strokeColor: MenuBarPresentationResolver.healthyGreenColor))

        // Red (15%) + Green (82%) decoupled presentation
        let redGreenPresentation = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .gemini,
            queriesToday: 4,
            litColor: .systemGreen,
            activeUsageFraction: nil,
            activeFillFraction: nil,
            geminiUsageFraction: 0.15,
            geminiFillFraction: 0.82,
            argonUsageFraction: nil,
            argonFillFraction: nil,
            claudeUsageFraction: nil,
            claudeFillFraction: nil
        )
        #expect(redGreenPresentation.textColor == MenuBarPresentationResolver.lowRedColor)
        #expect(redGreenPresentation.gaugeStyle == .single(fraction: 0.82, strokeColor: MenuBarPresentationResolver.healthyGreenColor))
    }

    @Test func testSpendBadgePresentationAndMenuBarSpendSource() {
        let litNS = NSColor.systemGreen

        // GCP Spend Today
        let gcpToday = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: 0.34,
            activeFillFraction: 0.82,
            geminiUsageFraction: 0.34,
            geminiFillFraction: 0.82,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            gcpTodayCost: 0.49,
            showSpend: true,
            spendSource: .gcpToday,
            spendAmount: 0.49
        )
        #expect(gcpToday.text == "34%")
        #expect(gcpToday.spendBadge != nil)
        #expect(gcpToday.spendBadge?.icon == .cloud)
        #expect(gcpToday.spendBadge?.text == "$0.49")

        // GCP Spend Total
        let gcpTotal = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: 0.34,
            activeFillFraction: 0.82,
            geminiUsageFraction: 0.34,
            geminiFillFraction: 0.82,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showSpend: true,
            spendSource: .gcpTotal,
            spendAmount: 9.67,
            gcpTotalCost: 9.67
        )
        #expect(gcpTotal.spendBadge != nil)
        #expect(gcpTotal.spendBadge?.icon == .cloud)
        #expect(gcpTotal.spendBadge?.text == "$9.67")

        // Today's API Spend (All)
        let apiToday = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: 0.34,
            activeFillFraction: 0.82,
            geminiUsageFraction: 0.34,
            geminiFillFraction: 0.82,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showSpend: true,
            spendSource: .apiToday,
            spendAmount: 51.94,
            todayCost: 51.94
        )
        #expect(apiToday.spendBadge != nil)
        #expect(apiToday.spendBadge?.icon == .dollar)
        #expect(apiToday.spendBadge?.text == "$51.94")

        // Zero cost when explicitly enabled
        let zeroSpend = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: 0.34,
            activeFillFraction: 0.82,
            geminiUsageFraction: 0.34,
            geminiFillFraction: 0.82,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            gcpTodayCost: 0.0,
            showSpend: true,
            spendSource: .gcpToday,
            spendAmount: 0.0
        )
        #expect(zeroSpend.spendBadge != nil)
        #expect(zeroSpend.spendBadge?.text == "$0.00")

        // Spend disabled
        let spendDisabled = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: litNS,
            activeUsageFraction: 0.34,
            activeFillFraction: 0.82,
            geminiUsageFraction: 0.34,
            geminiFillFraction: 0.82,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            gcpTodayCost: 0.49,
            showSpend: false
        )
        #expect(spendDisabled.spendBadge == nil)
    }

    // MARK: - Fast Quota & Adaptive Polling Tests

    @Test func testAdaptiveQuotaSessionDetectionAndCacheClearing() {
        // Clear active port and cache
        AgyQuotaService.clearCache(clearActivePort: true)
        #expect(AgyQuotaService.hasActiveSession == false)
        #expect(AgyQuotaService.activePort == nil)
    }

    @Test func testViewModelRefreshQuotaOnlyMainActorExecution() async {
        let viewModel = Self.makeIsolatedViewModel()
        #expect(viewModel.stats.quotaInfo == nil)
        
        // Calling refreshQuotaOnly runs safely without crash or race
        await viewModel.refreshQuotaOnly(forceRefresh: false)
    }

    // MARK: - Quota Service & Persistence Tests

    private static let persistedKey = "agy.lastKnownSubscriptionQuota"

    @Test
    func testNormalizedForCurrentTimePromotesExpiredResetTimeAndPreservesFuture() {
        let now = Date(timeIntervalSince1970: 1_700_000_000) // Fixed reference date
        let pastDate = now.addingTimeInterval(-3600) // 1 hour in the past
        let futureDate = now.addingTimeInterval(7200) // 2 hours in the future

        let isoFormatter = ISO8601DateFormatter()
        let pastIsoString = isoFormatter.string(from: pastDate)
        let futureIsoString = isoFormatter.string(from: futureDate)

        let expiredBucket = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "5-Hour Limit",
            remainingFraction: 0.15,
            resetDescription: "Resets in 1 hour",
            disabled: false,
            resetTime: pastIsoString
        )

        let futureBucket = AgyQuotaBucket(
            bucketId: "gemini-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 0.72,
            resetDescription: "Resets in 2 days",
            disabled: false,
            resetTime: futureIsoString
        )

        let intactBucket = AgyQuotaBucket(
            bucketId: "claude-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 1.0,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )

        let group = AgyQuotaGroup(
            displayName: "Gemini",
            description: "Gemini Quota Group",
            buckets: [expiredBucket, futureBucket, intactBucket]
        )

        let quotaInfo = AgyQuotaInfo(
            email: "engineer@company.internal",
            plan: "Antigravity Pro",
            groups: [group]
        )

        let normalized = quotaInfo.normalizedForCurrentTime(now: now)
        #expect(normalized.groups.count == 1)

        let normBuckets = normalized.groups[0].buckets
        #expect(normBuckets.count == 3)

        // 1. Expired bucket must be promoted to 1.0 and have resetTime cleared to nil
        let normExpired = normBuckets.first(where: { $0.bucketId == "gemini-5h" })
        #expect(normExpired != nil)
        #expect(normExpired?.remainingFraction == 1.0)
        #expect(normExpired?.resetTime == nil)

        // 2. Future bucket must preserve its remainingFraction and resetTime
        let normFuture = normBuckets.first(where: { $0.bucketId == "gemini-weekly" })
        #expect(normFuture != nil)
        #expect(normFuture?.remainingFraction == 0.72)
        #expect(normFuture?.resetTime == futureIsoString)

        // 3. Intact bucket remains 1.0 and nil
        let normIntact = normBuckets.first(where: { $0.bucketId == "claude-weekly" })
        #expect(normIntact != nil)
        #expect(normIntact?.remainingFraction == 1.0)
        #expect(normIntact?.resetTime == nil)
    }

    @Test
    func testNormalizedForCurrentTimeWithFractionalSecondsAndEpoch() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let pastDate = now.addingTimeInterval(-120)

        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let pastFractionalString = fractionalFormatter.string(from: pastDate)

        let bucketWithFractional = AgyQuotaBucket(
            bucketId: "b-frac",
            displayName: "Fractional",
            remainingFraction: 0.45,
            resetDescription: nil,
            disabled: false,
            resetTime: pastFractionalString
        )

        let normFractional = bucketWithFractional.normalizedForCurrentTime(now: now)
        #expect(normFractional.remainingFraction == 1.0)
        #expect(normFractional.resetTime == nil)

        let pastEpochString = String(format: "%.3f", pastDate.timeIntervalSince1970)
        let bucketWithEpoch = AgyQuotaBucket(
            bucketId: "b-epoch",
            displayName: "Epoch",
            remainingFraction: 0.30,
            resetDescription: nil,
            disabled: false,
            resetTime: pastEpochString
        )

        let normEpoch = bucketWithEpoch.normalizedForCurrentTime(now: now)
        #expect(normEpoch.remainingFraction == 1.0)
        #expect(normEpoch.resetTime == nil)
    }

    @Test
    func testSavePersistedQuotaAndLoadPersistedQuotaRoundTrip() {
        let existingBackup = UserDefaults.standard.data(forKey: Self.persistedKey)
        defer {
            if let backup = existingBackup {
                UserDefaults.standard.set(backup, forKey: Self.persistedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.persistedKey)
            }
        }

        let bucket = AgyQuotaBucket(
            bucketId: "roundtrip-bucket",
            displayName: "Roundtrip Bucket",
            remainingFraction: 0.88,
            resetDescription: "No reset pending",
            disabled: false,
            resetTime: nil
        )
        let group = AgyQuotaGroup(
            displayName: "Roundtrip Group",
            description: nil,
            buckets: [bucket]
        )
        let originalInfo = AgyQuotaInfo(
            email: "roundtrip@acme.org",
            plan: "Team Quota",
            groups: [group]
        )

        // Save through AgyQuotaService
        AgyQuotaService.savePersistedQuota(originalInfo)

        // In-memory property should immediately reflect saved value
        #expect(AgyQuotaService.lastKnownSubscriptionQuota == originalInfo)

        // Load persisted quota (with no expired reset time, should equal original exactly)
        let loaded = AgyQuotaService.loadPersistedQuota()
        #expect(loaded == originalInfo)
    }

    @Test
    func testClearCachePreservesPersistedFallback() {
        let existingBackup = UserDefaults.standard.data(forKey: Self.persistedKey)
        defer {
            if let backup = existingBackup {
                UserDefaults.standard.set(backup, forKey: Self.persistedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.persistedKey)
            }
        }

        let bucket = AgyQuotaBucket(
            bucketId: "sticky-bucket",
            displayName: "Sticky Limit",
            remainingFraction: 0.65,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let group = AgyQuotaGroup(displayName: "Sticky Group", buckets: [bucket])
        let originalInfo = AgyQuotaInfo(email: "sticky@acme.org", plan: "Pro", groups: [group])

        AgyQuotaService.savePersistedQuota(originalInfo)

        // Clear cache with clearActivePort: true
        AgyQuotaService.clearCache(clearActivePort: true)

        // active session should be cleared
        #expect(!AgyQuotaService.hasActiveSession)
        #expect(AgyQuotaService.activePort == nil)

        // In-memory lastKnownSubscriptionQuota must NOT be erased by clearCache
        #expect(AgyQuotaService.lastKnownSubscriptionQuota == originalInfo)

        // UserDefaults persisted quota must NOT be erased by clearCache
        let loaded = AgyQuotaService.loadPersistedQuota()
        #expect(loaded == originalInfo)
    }

    @Test
    func testLoadPersistedQuotaNormalizesExpiredWindowsAutomatically() {
        let existingBackup = UserDefaults.standard.data(forKey: Self.persistedKey)
        defer {
            if let backup = existingBackup {
                UserDefaults.standard.set(backup, forKey: Self.persistedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.persistedKey)
            }
        }

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let pastDate = now.addingTimeInterval(-1800) // 30 minutes in the past
        let pastIsoString = ISO8601DateFormatter().string(from: pastDate)

        let bucket = AgyQuotaBucket(
            bucketId: "expired-on-disk",
            displayName: "5-Hour Limit",
            remainingFraction: 0.05,
            resetDescription: "Expired window",
            disabled: false,
            resetTime: pastIsoString
        )
        let group = AgyQuotaGroup(displayName: "Gemini", buckets: [bucket])
        let unnormalizedInfo = AgyQuotaInfo(email: "expired@corp-workspace.io", plan: "Pro", groups: [group])

        AgyQuotaService.savePersistedQuota(unnormalizedInfo)

        // When loaded with now, it must automatically promote to 1.0 and clear resetTime
        let loaded = AgyQuotaService.loadPersistedQuota(now: now)
        #expect(loaded != nil)
        let loadedBucket = loaded?.groups.first?.buckets.first
        #expect(loadedBucket?.remainingFraction == 1.0)
        #expect(loadedBucket?.resetTime == nil)
    }

    @Test
    func testModelQuotaTypealiasesConformToCodableAndEquatable() throws {
        let bucket = ModelQuotaBucket(
            bucketId: "alias-b",
            displayName: "Alias Bucket",
            remainingFraction: 0.5,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let group = ModelQuotaGroup(displayName: "Alias Group", buckets: [bucket])
        let info = AgyQuotaInfo(email: nil, plan: nil, groups: [group])

        let encoder = JSONEncoder()
        let data = try encoder.encode(info)
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(AgyQuotaInfo.self, from: data)

        #expect(decoded == info)
        #expect(decoded.groups[0] == group)
        #expect(decoded.groups[0].buckets[0] == bucket)
    }

    @Test
    func testQuotaServiceFetchAndPersistedQuotaNeverDeadlocks() async {
        let existingBackup = UserDefaults.standard.data(forKey: Self.persistedKey)
        defer {
            if let backup = existingBackup {
                UserDefaults.standard.set(backup, forKey: Self.persistedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.persistedKey)
            }
        }

        AgyQuotaService.clearCache(clearActivePort: true)
        _ = AgyQuotaService.loadPersistedQuota()

        // Calling fetchQuota with forceRefresh: true will discover ports or fallback to loadPersistedQuotaUnlocked,
        // which must NEVER deadlock on quotaLock.
        let quota = await AgyQuotaService.fetchQuota(forceRefresh: true)
        _ = quota

        AgyQuotaService.clearCache(clearActivePort: true)
        let loaded = AgyQuotaService.loadPersistedQuota()
        _ = loaded
    }

    // MARK: - Update Checker Anti-Loop Tests

    @Test func testUpdateCheckerIsNewerSemanticComparison() {
        // Standard semantic version comparisons
        #expect(UpdateChecker.isNewer("1.1.85", than: "1.1.84") == true)
        #expect(UpdateChecker.isNewer("1.2.0", than: "1.1.84") == true)
        #expect(UpdateChecker.isNewer("2.0.0", than: "1.9.99") == true)
        #expect(UpdateChecker.isNewer("1.1.84", than: "1.1.84") == false)
        #expect(UpdateChecker.isNewer("1.1.83", than: "1.1.84") == false)
        #expect(UpdateChecker.isNewer("1.1.0", than: "1.1.84") == false)

        // Non-numeric versions must NEVER be treated as older (prevents infinite update loop)
        #expect(UpdateChecker.isNewer("1.1.84", than: "latest") == false)
        #expect(UpdateChecker.isNewer("latest", than: "1.1.84") == false)
        #expect(UpdateChecker.isNewer("latest", than: "latest") == false)
        #expect(UpdateChecker.isNewer("1.1.84", than: "") == false)
        #expect(UpdateChecker.isNewer("", than: "1.1.84") == false)
        #expect(UpdateChecker.isNewer("unknown", than: "unknown") == false)
    }

    @Test func testUpdateCheckerVersionExtractionAndNormalisation() {
        #expect(UpdateChecker.version(from: "agy-usage-stats 1.1.84") == "1.1.84")
        #expect(UpdateChecker.version(from: "Release v1.2.34 notes") == "1.2.34")
        #expect(UpdateChecker.version(from: "v1.0.0") == "1.0.0")
        #expect(UpdateChecker.version(from: "latest build") == nil)

        #expect(UpdateChecker.normalise("v1.1.84") == "1.1.84")
        #expect(UpdateChecker.normalise("V2.0.1") == "2.0.1")
        #expect(UpdateChecker.normalise("1.1.84") == "1.1.84")
        #expect(UpdateChecker.normalise("latest") == "latest")
    }

    @Test func testUpdateCheckerRollingTimestampRecording() {
        let testTs: TimeInterval = 1793156761
        let testVer = "1.1.84"
        UpdateChecker.recordInstalledRollingTimestamp(testTs, version: testVer)

        #expect(UpdateChecker.lastInstalledRollingTimestamp == testTs)
        #expect(UserDefaults.standard.string(forKey: UpdateChecker.lastInstalledVersionKey) == testVer)
    }

    // MARK: - Multi-Subscription Account Detection Tests

    @Test func testParsePsElapsedSecondsSorting() {
        let short = AgyQuotaService.parsePsElapsedSeconds("00:12")
        let medium = AgyQuotaService.parsePsElapsedSeconds("05:30")
        let hours = AgyQuotaService.parsePsElapsedSeconds("01:02:03")
        let days = AgyQuotaService.parsePsElapsedSeconds("1-02:03:04")

        #expect(short == 12)
        #expect(medium == 330)
        #expect(hours == 3_723)
        #expect(days == 93_784)
        #expect(short < medium)
        #expect(medium < hours)
        #expect(hours < days)
        #expect(AgyQuotaService.parsePsElapsedSeconds("   00:12  ") == 12)
        #expect(AgyQuotaService.parsePsElapsedSeconds("invalid") == Int.max)
    }

    @Test func testProbePortsSelectsExpectedEmailEvenWhenStalePortRespondsFaster() async {
        let bucketA = AgyQuotaBucket(
            bucketId: "gemini-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 0.25,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let bucketB = AgyQuotaBucket(
            bucketId: "gemini-weekly",
            displayName: "Weekly Limit",
            remainingFraction: 0.95,
            resetDescription: nil,
            disabled: false,
            resetTime: nil
        )
        let infoA = AgyQuotaInfo(
            email: "accountA@gmail.com",
            plan: "Google AI Pro",
            groups: [AgyQuotaGroup(displayName: "Gemini", buckets: [bucketA])]
        )
        let infoB = AgyQuotaInfo(
            email: "accountB@custom.io",
            plan: "Google AI Ultra",
            groups: [AgyQuotaGroup(displayName: "Gemini", buckets: [bucketB])]
        )

        // Port 3001 (stale account A) responds immediately; port 3002 (target account B) responds slower
        let result = await AgyQuotaService.probePorts([3001, 3002], expectedEmail: "AccountB@custom.io") { port in
            if port == 3001 {
                return infoA
            } else {
                try? await Task.sleep(nanoseconds: 40_000_000)
                return infoB
            }
        }

        #expect(result != nil)
        #expect(result?.0 == 3002)
        #expect(result?.1.email == "accountB@custom.io")
        #expect(result?.1.plan == "Google AI Ultra")
    }

    @Test func testProbePortsFallsBackToNewestProcessWhenNoPortMatchesExpectedEmail() async {
        let bucket1 = AgyQuotaBucket(bucketId: "b1", displayName: "Weekly", remainingFraction: 0.8, disabled: false)
        let bucket2 = AgyQuotaBucket(bucketId: "b2", displayName: "Weekly", remainingFraction: 0.4, disabled: false)
        let newestInfo = AgyQuotaInfo(email: "newest@example.com", plan: "Pro", groups: [AgyQuotaGroup(displayName: "Gemini", buckets: [bucket1])])
        let olderInfo = AgyQuotaInfo(email: "older@example.com", plan: "Pro", groups: [AgyQuotaGroup(displayName: "Gemini", buckets: [bucket2])])

        // Ports array is sorted newest-first: [4001 (newest), 4002 (older)]
        // Even if 4002 responds faster, fallback picks lowest index (4001)
        let result = await AgyQuotaService.probePorts([4001, 4002], expectedEmail: "missing@example.com") { port in
            if port == 4001 {
                try? await Task.sleep(nanoseconds: 30_000_000)
                return newestInfo
            } else {
                return olderInfo
            }
        }

        #expect(result?.0 == 4001)
        #expect(result?.1.email == "newest@example.com")
    }

    @Test func testPerEmailPersistedQuotaIsolation() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let bucketA = AgyQuotaBucket(bucketId: "a-5h", displayName: "5-Hour Limit", remainingFraction: 0.12, disabled: false)
        let infoA = AgyQuotaInfo(
            email: "AccountA@gmail.com",
            plan: "Google AI Pro",
            groups: [AgyQuotaGroup(displayName: "Gemini", buckets: [bucketA])]
        )
        AgyQuotaService.savePersistedQuota(infoA, userDefaults: isolatedDefaults)

        // Loading Account A returns Account A's quota (case-insensitive)
        let loadedA = AgyQuotaService.loadPersistedQuota(expectedEmail: "accounta@gmail.com", userDefaults: isolatedDefaults)
        #expect(loadedA == infoA)

        // Loading unseen Account B must NEVER leak Account A's persisted quota
        let loadedB = AgyQuotaService.loadPersistedQuota(expectedEmail: "accountB@gmail.com", userDefaults: isolatedDefaults)
        #expect(loadedB == nil)

        // Save Account B and verify both coexist independently
        let bucketB = AgyQuotaBucket(bucketId: "b-5h", displayName: "5-Hour Limit", remainingFraction: 0.99, disabled: false)
        let infoB = AgyQuotaInfo(
            email: "accountB@gmail.com",
            plan: "Google AI Ultra",
            groups: [AgyQuotaGroup(displayName: "Gemini", buckets: [bucketB])]
        )
        AgyQuotaService.savePersistedQuota(infoB, userDefaults: isolatedDefaults)

        #expect(AgyQuotaService.loadPersistedQuota(expectedEmail: "accounta@gmail.com", userDefaults: isolatedDefaults) == infoA)
        #expect(AgyQuotaService.loadPersistedQuota(expectedEmail: "accountb@gmail.com", userDefaults: isolatedDefaults) == infoB)
    }

    // MARK: - Multi-Account Credits & Summary UX Tests

    @Test func testGetUserStatusAvailableCreditsDecodingAndPeakDelta() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // 1. String creditAmount ("25000") + string minimumCreditAmountForUsage ("100")
        let stringJson = """
        {
          "userStatus": {
            "email": "CreditsUser@gmail.com",
            "userTier": {
              "name": "Google AI Ultra",
              "availableCredits": [
                {
                  "creditType": "GOOGLE_ONE_AI",
                  "creditAmount": "25000",
                  "minimumCreditAmountForUsage": "100"
                }
              ]
            }
          }
        }
        """
        let decodedString = AgyQuotaService.decodeUserStatus(from: Data(stringJson.utf8))
        #expect(decodedString?.email == "CreditsUser@gmail.com")
        #expect(decodedString?.plan == "Google AI Ultra")
        #expect(decodedString?.googleOneAiCredits == 25000)
        #expect(decodedString?.minimumCreditAmountForUsage == 100)

        // 2. Integer creditAmount (500)
        let intJson = """
        {
          "userStatus": {
            "email": "int@gmail.com",
            "userTier": {
              "name": "Google AI Pro",
              "availableCredits": [
                {
                  "creditType": "GOOGLE_ONE_AI",
                  "creditAmount": 500
                }
              ]
            }
          }
        }
        """
        let decodedInt = AgyQuotaService.decodeUserStatus(from: Data(intJson.utf8))
        #expect(decodedInt?.googleOneAiCredits == 500)

        // 3. Omitted creditAmount with GOOGLE_ONE_AI entry -> 0
        let omittedAmountJson = """
        {
          "userStatus": {
            "email": "zero@gmail.com",
            "userTier": {
              "name": "Google AI Pro",
              "availableCredits": [
                {
                  "creditType": "GOOGLE_ONE_AI"
                }
              ]
            }
          }
        }
        """
        let decodedOmitted = AgyQuotaService.decodeUserStatus(from: Data(omittedAmountJson.utf8))
        #expect(decodedOmitted?.googleOneAiCredits == 0)

        // 4. Absent availableCredits -> nil
        let absentJson = """
        {
          "userStatus": {
            "email": "none@gmail.com",
            "userTier": { "name": "Free" }
          }
        }
        """
        let decodedAbsent = AgyQuotaService.decodeUserStatus(from: Data(absentJson.utf8))
        #expect(decodedAbsent?.googleOneAiCredits == nil)

        // 5. Peak tracking & delta calculation
        let group = AgyQuotaGroup(displayName: "Gemini Models", buckets: [
            AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 1.0, disabled: false)
        ])
        let initialSnapshot = AgyQuotaInfo(
            email: "CreditsUser@gmail.com",
            plan: "Google AI Ultra",
            groups: [group],
            googleOneAiCredits: 25000,
            minimumCreditAmountForUsage: 100,
            lastUpdated: Date()
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(initialSnapshot, userDefaults: isolatedDefaults)
        #expect(AgyQuotaService.peakGoogleOneAiCredits(forEmail: "creditsuser@gmail.com", userDefaults: isolatedDefaults) == 25000)

        let spentSnapshot = AgyQuotaInfo(
            email: "creditsuser@gmail.com",
            plan: "Google AI Ultra",
            groups: [group],
            googleOneAiCredits: 24650,
            minimumCreditAmountForUsage: 100,
            lastUpdated: Date()
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(spentSnapshot, userDefaults: isolatedDefaults)
        #expect(AgyQuotaService.peakGoogleOneAiCredits(forEmail: "creditsuser@gmail.com", userDefaults: isolatedDefaults) == 25000)

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.activeConsumerEmail = "creditsuser@gmail.com"
        vm.stats.quotaInfo = spentSnapshot
        let summary = vm.subscriptionAccountSummaries.first(where: { $0.id == "creditsuser@gmail.com" })
        #expect(summary?.googleOneAiCredits == 24650)
        #expect(summary?.googleOneAiCreditsUsed == 350)
    }

    @Test func testQuotaInfoLegacyDecodingCompactSummaryAndSnapshotIsolation() throws {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // Legacy JSON without googleOneAiCredits, minimumCreditAmountForUsage, or lastUpdated
        let legacyJson = """
        {
          "email": "legacy@gmail.com",
          "plan": "Google AI Pro",
          "groups": [
            {
              "displayName": "Gemini Models",
              "buckets": [
                {
                  "bucketId": "g-5h",
                  "displayName": "5-Hour",
                  "remainingFraction": 0.91,
                  "disabled": false
                },
                {
                  "bucketId": "g-week",
                  "displayName": "Weekly",
                  "remainingFraction": 0.95,
                  "disabled": false
                }
              ]
            },
            {
              "displayName": "Claude and GPT Models",
              "buckets": [
                {
                  "bucketId": "c-5h",
                  "displayName": "5-Hour",
                  "remainingFraction": 1.0,
                  "disabled": false
                }
              ]
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(AgyQuotaInfo.self, from: Data(legacyJson.utf8))
        #expect(decoded.googleOneAiCredits == nil)
        #expect(decoded.minimumCreditAmountForUsage == nil)
        #expect(decoded.lastUpdated == nil)
        #expect(decoded.hasUsedAnyQuota == true)
        #expect(decoded.compactQuotaSummary == "Gemini 91% · Claude 100%")

        let untouchedInfo = AgyQuotaInfo(
            email: "untouched@gmail.com",
            plan: "Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 1.0, disabled: false),
                    AgyQuotaBucket(bucketId: "disabled-b", displayName: "Disabled", remainingFraction: 0.0, disabled: true)
                ])
            ],
            googleOneAiCredits: 1000,
            lastUpdated: Date()
        )
        #expect(untouchedInfo.hasUsedAnyQuota == false)
        #expect(untouchedInfo.compactQuotaSummary == "100% untouched")

        // saveQuotaSnapshotForAccount must NOT overwrite default lastKnownSubscriptionQuota
        AgyQuotaService.savePersistedQuota(decoded, userDefaults: isolatedDefaults)
        AgyQuotaService.saveQuotaSnapshotForAccount(untouchedInfo, userDefaults: isolatedDefaults)

        #expect(AgyQuotaService.loadPersistedQuota(userDefaults: isolatedDefaults)?.email == "legacy@gmail.com")
        let all = AgyQuotaService.allPersistedQuotas(userDefaults: isolatedDefaults)
        #expect(all.count == 2)
        #expect(all["untouched@gmail.com"]?.googleOneAiCredits == 1000)
    }

    @Test func testSubscriptionAccountSummariesAndIsolatedCreditPoolMath() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.activeConsumerEmail = "active@gmail.com"

        let activeQuota = AgyQuotaInfo(
            email: "active@gmail.com",
            plan: "Google AI Ultra",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 1.0, disabled: false)
                ])
            ],
            googleOneAiCredits: 1500,
            lastUpdated: Date()
        )
        let secondaryQuota = AgyQuotaInfo(
            email: "secondary@custom.io",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 0.72, disabled: false)
                ])
            ],
            googleOneAiCredits: 500,
            lastUpdated: Date()
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "secondary@custom.io", plan: "Google AI Pro", groups: secondaryQuota.groups, googleOneAiCredits: 600),
            userDefaults: isolatedDefaults
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(secondaryQuota, userDefaults: isolatedDefaults)

        let nowTs = Date().timeIntervalSince1970
        var stats = AgyUsageStats.empty
        stats.quotaInfo = activeQuota
        stats.discoveredConsumerEmails = ["active@gmail.com", "unused@gmail.com", "secondary@custom.io"]
        stats.availableAccounts = ["GCP (clawdbot-485304)", "Google Cloud API", "Account Quota", "active@gmail.com", "secondary@custom.io"]
        stats.accountCostTotals = ["active@gmail.com": 1.25, "secondary@custom.io": 9.50, "GCP (clawdbot-485304)": 42.00]
        stats.accountTodayTotals = ["active@gmail.com": 0.50, "secondary@custom.io": 4.20]
        stats.accountWeeklyTotals = ["active@gmail.com": 1.25, "secondary@custom.io": 9.50]
        stats.accountQueryTotals = ["active@gmail.com": 5, "secondary@custom.io": 18]
        stats.accountQueryTodayTotals = ["active@gmail.com": 2, "secondary@custom.io": 7]
        stats.accountQueryWeeklyTotals = ["active@gmail.com": 5, "secondary@custom.io": 18]
        stats.consumerSpendEntries = [
            AccountSpendEntry(email: "secondary@custom.io", timestamp: nowTs - 120, cost: 4.20),
            AccountSpendEntry(email: "active@gmail.com", timestamp: nowTs - 60, cost: 0.50)
        ]
        vm.stats = stats

        let summaries = vm.subscriptionAccountSummaries
        #expect(summaries.count == 3)
        // GCP & placeholder names must never appear
        #expect(!summaries.contains(where: { $0.email.contains("GCP") || $0.email == "Google Cloud API" || $0.email == "Account Quota" }))

        // Sorting: active first, then todayCost desc (secondary), then unused
        #expect(summaries[0].email == "active@gmail.com")
        #expect(summaries[0].isActive == true)
        #expect(summaries[0].hasAnyUsageToday == true)

        #expect(summaries[1].email == "secondary@custom.io")
        #expect(summaries[1].isActive == false)
        #expect(summaries[1].todayCost == 4.20)
        #expect(summaries[1].googleOneAiCredits == 500)
        #expect(summaries[1].googleOneAiCreditsUsed == 100)

        #expect(summaries[2].email == "unused@gmail.com")
        #expect(summaries[2].isActive == false)
        #expect(summaries[2].todayCost == 0.0)
        #expect(summaries[2].totalQueries == 0)
        #expect(summaries[2].hasAnyUsageToday == false)
        #expect(summaries[2].hasAnyHistoricalUsage == false)

        // Per-account credit pool baseline math: setting $100 pool snapshots now, so past entries are excluded
        vm.setAccountCreditPool(100.0, for: "secondary@custom.io")
        #expect(vm.accountCreditPool(for: "secondary@custom.io") == 100.0)
        #expect(vm.accountCreditPool(for: "active@gmail.com") == 0.0)
        #expect(vm.accountCostSinceBaseline(for: "secondary@custom.io") == 0.0)

        // Spend occurring after baseline timestamp is subtracted cleanly
        vm.stats.consumerSpendEntries.append(
            AccountSpendEntry(email: "secondary@custom.io", timestamp: Date().timeIntervalSince1970 + 10, cost: 3.75)
        )
        #expect(abs(vm.accountCostSinceBaseline(for: "secondary@custom.io") - 3.75) < 0.0001)
        let updatedSecondary = vm.subscriptionAccountSummaries.first(where: { $0.id == "secondary@custom.io" })
        #expect(abs((updatedSecondary?.creditRemaining ?? 0) - 96.25) < 0.0001)

        // Re-setting the exact same pool value does NOT wipe accumulated post-baseline spend
        vm.setAccountCreditPool(100.0, for: "secondary@custom.io")
        #expect(abs(vm.accountCostSinceBaseline(for: "secondary@custom.io") - 3.75) < 0.0001)

        // Resetting baseline to now clears prior spend relative to new baseline
        vm.stats.consumerSpendEntries[vm.stats.consumerSpendEntries.count - 1] =
            AccountSpendEntry(email: "secondary@custom.io", timestamp: Date().timeIntervalSince1970 - 1, cost: 3.75)
        vm.resetAccountCreditBaseline(for: "secondary@custom.io")
        #expect(vm.accountCostSinceBaseline(for: "secondary@custom.io") == 0.0)
    }

    @Test func testSyntheticTestEmailsAreStrippedFromPersistedQuotasAndIsolatedFromStandardDefaults() throws {
        #expect(AgyQuotaService.isSyntheticTestEmail("expired@test.com") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("roundtrip@company.internal") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("user@example.com") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("user@example.org") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("user@bad.invalid") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("user@dev.localhost") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("user@local.test") == true)
        #expect(AgyQuotaService.isSyntheticTestEmail("real@acme.org") == false)
        #expect(AgyQuotaService.isSyntheticTestEmail("bajajsameer24@gmail.com") == false)

        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let group = AgyQuotaGroup(displayName: "Gemini Models", buckets: [
            AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 0.9, disabled: false)
        ])
        let pollutedDict: [String: AgyQuotaInfo] = [
            "expired@test.com": AgyQuotaInfo(email: "expired@test.com", plan: "Pro", groups: [group]),
            "roundtrip@company.internal": AgyQuotaInfo(email: "roundtrip@company.internal", plan: "Pro", groups: [group]),
            "real@acme.org": AgyQuotaInfo(email: "real@acme.org", plan: "Pro", groups: [group])
        ]
        isolatedDefaults.set(try JSONEncoder().encode(pollutedDict), forKey: "agy.persistedQuotasByEmail")
        isolatedDefaults.set(
            try JSONEncoder().encode(AgyQuotaInfo(email: "expired@test.com", plan: "Pro", groups: [group])),
            forKey: "agy.lastKnownSubscriptionQuota"
        )
        isolatedDefaults.set([
            "expired@test.com": 100,
            "sticky@company.internal": 200,
            "real@acme.org": 500
        ], forKey: "agy.peakGoogleOneAiCreditsByEmail")

        let all = AgyQuotaService.allPersistedQuotas(userDefaults: isolatedDefaults)
        #expect(all.keys.sorted() == ["real@acme.org"])
        #expect(AgyQuotaService.loadPersistedQuota(expectedEmail: "expired@test.com", userDefaults: isolatedDefaults) == nil)
        #expect(AgyQuotaService.loadPersistedQuota(expectedEmail: "roundtrip@company.internal", userDefaults: isolatedDefaults) == nil)
        #expect(AgyQuotaService.loadPersistedQuota(expectedEmail: "real@acme.org", userDefaults: isolatedDefaults)?.email == "real@acme.org")
        #expect(AgyQuotaService.peakGoogleOneAiCredits(forEmail: "expired@test.com", userDefaults: isolatedDefaults) == nil)
        #expect(AgyQuotaService.peakGoogleOneAiCredits(forEmail: "sticky@company.internal", userDefaults: isolatedDefaults) == nil)
        #expect(AgyQuotaService.peakGoogleOneAiCredits(forEmail: "real@acme.org", userDefaults: isolatedDefaults) == 500)

        // Verify raw persisted store was healed on disk
        let cleanedData = isolatedDefaults.data(forKey: "agy.persistedQuotasByEmail")
        let cleanedDecoded = cleanedData.flatMap { try? JSONDecoder().decode([String: AgyQuotaInfo].self, from: $0) }
        #expect(cleanedDecoded?.keys.sorted() == ["real@acme.org"])

        // Verify calling savePersistedQuota with default store during tests never writes to UserDefaults.standard
        let probeEmail = "isolation-\(UUID().uuidString)@acme.org"
        let beforeStandard = UserDefaults.standard.data(forKey: "agy.persistedQuotasByEmail")
        AgyQuotaService.savePersistedQuota(AgyQuotaInfo(email: probeEmail, plan: "Pro", groups: [group]))
        let afterStandard = UserDefaults.standard.data(forKey: "agy.persistedQuotasByEmail")
        #expect(beforeStandard == afterStandard)
        AgyQuotaService.removePersistedAccount(probeEmail)
    }

    @Test func testDismissAccountHidesInactiveUnusedAndAutoRestoresWhenActiveOrSpent() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let group = AgyQuotaGroup(displayName: "Gemini Models", buckets: [
            AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 1.0, disabled: false)
        ])
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "old.unused@gmail.com", plan: "Pro", groups: [group], googleOneAiCredits: 100),
            userDefaults: isolatedDefaults
        )

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.activeConsumerEmail = "primary@gmail.com"
        var stats = AgyUsageStats.empty
        stats.discoveredConsumerEmails = ["primary@gmail.com", "old.unused@gmail.com", "active.spend@gmail.com"]
        stats.accountTodayTotals = ["primary@gmail.com": 15.67, "active.spend@gmail.com": 1.44]
        stats.accountCostTotals = ["primary@gmail.com": 15.67, "active.spend@gmail.com": 1.44]
        vm.stats = stats

        // Before dismissal: all 3 non-synthetic accounts appear; subline excludes $0.00 unused account
        #expect(vm.subscriptionAccountSummaries.map(\.id).sorted() == ["active.spend@gmail.com", "old.unused@gmail.com", "primary@gmail.com"])
        let sublineParts = OverviewTabView.formattedActiveAccountSpendParts(
            summaries: vm.subscriptionAccountSummaries,
            spendForSummary: { $0.todayCost }
        )
        #expect(sublineParts == ["primary@gmail.com: $15.67", "active.spend@gmail.com: $1.44"])
        #expect(!sublineParts.joined(separator: " · ").contains("unused"))

        // Dismiss inactive unused account
        vm.dismissAccount("old.unused@gmail.com")
        #expect(vm.dismissedConsumerEmails.contains("old.unused@gmail.com"))
        #expect(!vm.subscriptionAccountSummaries.contains(where: { $0.id == "old.unused@gmail.com" }))
        #expect(AgyQuotaService.allPersistedQuotas(userDefaults: isolatedDefaults)["old.unused@gmail.com"] == nil)

        // Auto-restore when dismissed account becomes activeConsumerEmail
        vm.activeConsumerEmail = "old.unused@gmail.com"
        #expect(!vm.dismissedConsumerEmails.contains("old.unused@gmail.com"))
        #expect(vm.subscriptionAccountSummaries.contains(where: { $0.id == "old.unused@gmail.com" }))

        // Re-dismiss once no longer active, then auto-restore when todayCost > 0.005
        vm.activeConsumerEmail = "primary@gmail.com"
        vm.dismissAccount("old.unused@gmail.com")
        #expect(!vm.subscriptionAccountSummaries.contains(where: { $0.id == "old.unused@gmail.com" }))

        var updatedStats = stats
        updatedStats.accountTodayTotals["old.unused@gmail.com"] = 0.02
        vm.stats = updatedStats
        #expect(!vm.dismissedConsumerEmails.contains("old.unused@gmail.com"))
        #expect(vm.subscriptionAccountSummaries.contains(where: { $0.id == "old.unused@gmail.com" }))
    }

    @Test func testOptionBAccountTabsPartitioningAndTierDisambiguation() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let group = AgyQuotaGroup(displayName: "Gemini Models", buckets: [
            AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 0.77, disabled: false)
        ])

        // 1. Unique tiers (Ultra + Pro) + 1 unused overflow + GCP -> [● Ultra, Pro, GCP, All], overflow = [unuseddev@acme.io]
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "ultradevuser@acme.io", plan: "Google AI Ultra", groups: [group]),
            userDefaults: isolatedDefaults
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "prodevuser@acme.io", plan: "Google AI Pro", groups: [group]),
            userDefaults: isolatedDefaults
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "unuseddev@acme.io", plan: "Google AI Pro", groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 1.0, disabled: false)
                ])
            ]),
            userDefaults: isolatedDefaults
        )

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.showMuseTracking = false
        vm.showGeminiWebTracking = false
        vm.activeConsumerEmail = "ultradevuser@acme.io"
        vm.gcpCreditPool = 12.06

        var stats = AgyUsageStats.empty
        stats.discoveredConsumerEmails = ["ultradevuser@acme.io", "prodevuser@acme.io", "unuseddev@acme.io"]
        stats.accountTodayTotals = ["ultradevuser@acme.io": 15.67, "prodevuser@acme.io": 1.44]
        stats.accountCostTotals = ["ultradevuser@acme.io": 15.67, "prodevuser@acme.io": 1.44]
        stats.accountQueryTotals = ["ultradevuser@acme.io": 28, "prodevuser@acme.io": 4]
        stats.gcpProject = "cloud-proj-01"
        stats.gcpTodayCost = 10.28
        vm.stats = stats

        let tabs = vm.primaryAccountTabs
        #expect(tabs == [
            .subscription(email: "ultradevuser@acme.io", label: "Ultra", tierBadge: "ULTRA", isActive: true),
            .subscription(email: "prodevuser@acme.io", label: "Pro", tierBadge: "PRO", isActive: false),
            .gcp(project: "cloud-proj-01"),
            .all
        ])
        #expect(vm.overflowUnusedSubscriptions.map(\.id) == ["unuseddev@acme.io"])

        // 2. Colliding tiers (two Pro accounts) -> disambiguated short handles <= 9 chars
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "ultradevuser@acme.io", plan: "Google AI Pro", groups: [group]),
            userDefaults: isolatedDefaults
        )
        let collidingTabs = vm.primaryAccountTabs
        #expect(collidingTabs == [
            .subscription(email: "ultradevuser@acme.io", label: "ultradev…", tierBadge: "PRO", isActive: true),
            .subscription(email: "prodevuser@acme.io", label: "prodevus…", tierBadge: "PRO", isActive: false),
            .gcp(project: "cloud-proj-01"),
            .all
        ])

        // 3. Top-3 cap on primary subscription accounts + omitting GCP when inactive/zero
        vm.gcpCreditPool = 0.0
        stats.gcpTodayCost = 0.0
        stats.gcpTotalCost = 0.0
        stats.gcpProject = nil
        stats.discoveredConsumerEmails = [
            "ultradevuser@acme.io",
            "prodevuser@acme.io",
            "third@acme.io",
            "fourth@acme.io",
            "unuseddev@acme.io"
        ]
        stats.accountCostTotals = [
            "ultradevuser@acme.io": 20.0,
            "prodevuser@acme.io": 10.0,
            "third@acme.io": 5.0,
            "fourth@acme.io": 1.0
        ]
        vm.stats = stats

        let cappedTabs = vm.primaryAccountTabs
        let subTabsCount = cappedTabs.filter {
            if case .subscription = $0 { return true }
            return false
        }.count
        #expect(subTabsCount == 3)
        #expect(cappedTabs.last == .all)
        #expect(!cappedTabs.contains(where: { $0.id == "gcp" }))
        #expect(vm.overflowUnusedSubscriptions.map(\.id).sorted() == ["fourth@acme.io", "unuseddev@acme.io"])
    }

    @Test func testFetchQuotaCacheHitFromMainActorNeverDeadlocksQuotaLock() async {
        // Regression test for Swift 6 async executor hop inside NSLock (quotaLock.lock/unlock around normalizedForCurrentTime).
        // Calling fetchQuota(forceRefresh: false) on @MainActor when cachedQuota is warm must NEVER leave quotaLock wedged.
        let bucket = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.75,
            resetDescription: nil,
            disabled: false,
            resetTime: "2099-01-01T00:00:00Z"
        )
        let info = AgyQuotaInfo(
            email: "lockcheck@acme.org",
            plan: "Google AI Pro",
            groups: [AgyQuotaGroup(displayName: "Gemini Models", buckets: [bucket])]
        )
        AgyQuotaService.savePersistedQuota(info)
        defer { AgyQuotaService.removePersistedAccount("lockcheck@acme.org") }

        let first = await AgyQuotaService.fetchQuota(forceRefresh: false, expectedEmail: "lockcheck@acme.org")
        #expect(first != nil)

        // Call fetchQuota(forceRefresh: false) repeatedly from a @MainActor task (matches MenuBarPopover.onAppear)
        // and immediately read allPersistedQuotas() + loadPersistedQuota() on MainActor.
        let mainActorTask = Task { @MainActor in
            for _ in 0..<5 {
                _ = await AgyQuotaService.fetchQuota(forceRefresh: false, expectedEmail: "lockcheck@acme.org")
                let quotas = AgyQuotaService.allPersistedQuotas()
                #expect(quotas["lockcheck@acme.org"] != nil)
                _ = AgyQuotaService.loadPersistedQuota(expectedEmail: "lockcheck@acme.org")
            }
        }
        await mainActorTask.value
    }

    @Test func testQuotaBucketUnstartedTimerHeuristicAndDriftDetection() {
        AgyQuotaService.resetTimerObservations()
        defer { AgyQuotaService.resetTimerObservations() }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let t0 = Date(timeIntervalSince1970: 1_795_000_000)

        // 1. Heuristic detection: 100% with nil description and floating now+5h / now+7d -> idle
        let idle5h = AgyQuotaBucket(
            bucketId: "3p-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 1.0,
            resetDescription: nil,
            disabled: false,
            resetTime: iso.string(from: t0.addingTimeInterval(5 * 3600))
        )
        let idleWeekly = AgyQuotaBucket(
            bucketId: "gemini-weekly",
            displayName: "Weekly Limit Remaining",
            remainingFraction: 0.99,
            resetDescription: nil,
            disabled: false,
            resetTime: iso.string(from: t0.addingTimeInterval(7 * 86400))
        )
        let active5h = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.42,
            resetDescription: "You have used some of your 5-hour limit, it will fully refresh in 1 hour, 39 minutes.",
            disabled: false,
            resetTime: iso.string(from: t0.addingTimeInterval(99 * 60))
        )
        let disabledBucket = AgyQuotaBucket(
            bucketId: "disabled-wk",
            displayName: "Weekly Limit Remaining",
            remainingFraction: 0.0,
            resetDescription: "Disabled",
            disabled: true,
            resetTime: nil
        )

        #expect(idle5h.isWindowTimerIdle(now: t0) == true)
        #expect(idleWeekly.isWindowTimerIdle(now: t0) == true)
        #expect(active5h.isWindowTimerIdle(now: t0) == false)
        #expect(disabledBucket.isWindowTimerIdle(now: t0) == false)

        // 2. Live drift detection: even when upstream adds a non-empty description and reports 99%,
        // if resetTime slides forward with wall-clock time across consecutive polls, flag isTimerStarted = false.
        let driftingPoll1 = AgyQuotaInfo(
            email: "drift@acme.org",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(
                        bucketId: "gemini-weekly",
                        displayName: "Weekly Limit Remaining",
                        remainingFraction: 0.99,
                        resetDescription: "Resets in 6 days, 13 hours",
                        disabled: false,
                        resetTime: iso.string(from: t0.addingTimeInterval(6 * 86400 + 13 * 3600))
                    ),
                    AgyQuotaBucket(
                        bucketId: "gemini-5h",
                        displayName: "Five Hour Limit Remaining",
                        remainingFraction: 0.85,
                        resetDescription: "Resets in 4 hours",
                        disabled: false,
                        resetTime: iso.string(from: t0.addingTimeInterval(4 * 3600))
                    )
                ])
            ]
        )
        _ = AgyQuotaService.annotateTimerStates(driftingPoll1, now: t0)

        let t1 = t0.addingTimeInterval(15)
        let driftingPoll2 = AgyQuotaInfo(
            email: "drift@acme.org",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    // resetTime advanced by +15s alongside wall clock -> unstarted!
                    AgyQuotaBucket(
                        bucketId: "gemini-weekly",
                        displayName: "Weekly Limit Remaining",
                        remainingFraction: 0.99,
                        resetDescription: "Resets in 6 days, 13 hours",
                        disabled: false,
                        resetTime: iso.string(from: t0.addingTimeInterval(6 * 86400 + 13 * 3600 + 15))
                    ),
                    // resetTime stayed anchored at t0 + 4h -> started!
                    AgyQuotaBucket(
                        bucketId: "gemini-5h",
                        displayName: "Five Hour Limit Remaining",
                        remainingFraction: 0.85,
                        resetDescription: "Resets in 4 hours",
                        disabled: false,
                        resetTime: iso.string(from: t0.addingTimeInterval(4 * 3600))
                    )
                ])
            ]
        )
        let annotated = AgyQuotaService.annotateTimerStates(driftingPoll2, now: t1)
        let weeklyBucket = annotated.groups.first?.buckets.first(where: { $0.bucketId == "gemini-weekly" })
        let fiveHourBucket = annotated.groups.first?.buckets.first(where: { $0.bucketId == "gemini-5h" })

        #expect(weeklyBucket?.isTimerStarted == false)
        #expect(weeklyBucket?.isWindowTimerIdle(now: t1) == true)
        #expect(fiveHourBucket?.isTimerStarted == true)
        #expect(fiveHourBucket?.isWindowTimerIdle(now: t1) == false)
    }

    @Test func testSetAccountHiddenTogglesTopBarVisibilityAndPreservesSettingsList() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let group = AgyQuotaGroup(displayName: "Gemini Models", buckets: [
            AgyQuotaBucket(bucketId: "g-5h", displayName: "5-Hour", remainingFraction: 0.80, disabled: false)
        ])
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "primary@acme.io", plan: "Google AI Pro", groups: [group]),
            userDefaults: isolatedDefaults
        )
        AgyQuotaService.saveQuotaSnapshotForAccount(
            AgyQuotaInfo(email: "oldaccount@acme.io", plan: "Google AI Pro", groups: [group]),
            userDefaults: isolatedDefaults
        )

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.showMuseTracking = false
        vm.showGeminiWebTracking = false
        vm.activeConsumerEmail = "primary@acme.io"
        var stats = AgyUsageStats.empty
        stats.discoveredConsumerEmails = ["primary@acme.io", "oldaccount@acme.io"]
        stats.accountTodayTotals = ["primary@acme.io": 5.0, "oldaccount@acme.io": 2.50]
        stats.accountCostTotals = ["primary@acme.io": 40.0, "oldaccount@acme.io": 18.0]
        stats.accountQueryTotals = ["primary@acme.io": 20, "oldaccount@acme.io": 9]
        stats.gcpProject = "gcp-proj-1"
        stats.gcpTotalCost = 12.0
        vm.stats = stats

        #expect(vm.subscriptionAccountSummaries.count == 2)
        #expect(vm.allKnownSubscriptionAccountSummaries.count == 2)

        // Hiding an inactive account with today & historical spend removes it from top bar & summaries
        // while keeping it toggleable in Settings (allKnownSubscriptionAccountSummaries)
        vm.setAccountHidden(true, for: "oldaccount@acme.io")
        #expect(vm.isAccountHidden("oldaccount@acme.io") == true)
        #expect(vm.subscriptionAccountSummaries.map(\.id) == ["primary@acme.io"])
        #expect(vm.allKnownSubscriptionAccountSummaries.map(\.id).sorted() == ["oldaccount@acme.io", "primary@acme.io"])

        // Must stay hidden even when stats refresh with todayCost > 0.005
        vm.stats = stats
        #expect(vm.subscriptionAccountSummaries.map(\.id) == ["primary@acme.io"])

        // Sole visible Pro subscription tab cleanly labels as "Pro" alongside GCP & All
        #expect(vm.primaryAccountTabs == [
            .subscription(email: "primary@acme.io", label: "Pro", tierBadge: "PRO", isActive: true),
            .gcp(project: "gcp-proj-1"),
            .all
        ])

        // Active account cannot be hidden
        vm.setAccountHidden(true, for: "primary@acme.io")
        #expect(vm.isAccountHidden("primary@acme.io") == false)

        // Toggling showAllAccountTab hides/restores .all tab
        vm.showAllAccountTab = false
        #expect(vm.primaryAccountTabs == [
            .subscription(email: "primary@acme.io", label: "Pro", tierBadge: "PRO", isActive: true),
            .gcp(project: "gcp-proj-1")
        ])
        vm.showAllAccountTab = true
        #expect(vm.primaryAccountTabs.last == .all)

        // Re-enabling hidden account restores it immediately
        vm.setAccountHidden(false, for: "oldaccount@acme.io")
        #expect(vm.isAccountHidden("oldaccount@acme.io") == false)
        #expect(vm.subscriptionAccountSummaries.count == 2)
    }

    @Test func testMuseFlightResponseParsingNormalizationAndActionDiscovery() {
        let flightBody = """
        0:{"a":"$@1","q":"","i":false}
        1:{"success":true,"subscription":{"subscriptionType":"FREE","tier":{"tierId":"hatch_free","name":"Muse Free","tierCode":"HATCH_FREE","isPaid":false,"rank":0},"usage":{"state":"METERED","percentUsed":96,"resetsAt":1795622695,"quotaStatus":"SUFFICIENT"},"statusSubtitle":"Weekly limit resets on Nov 25","usageRowLabel":"Free plan","usageRowValueLabel":"96% used","topupBalance":159769891,"topupTotal":160000000,"topupRowLabel":"Additional tokens","topupRowValueLabel":"0% used (3.9B tokens left)","agreement":null}}
        """
        let now = Date(timeIntervalSince1970: 1795557695) // 18h 3m 20s before reset
        let parsed = MuseQuotaService.parseFlightResponse(flightBody, now: now)
        #expect(parsed != nil)
        #expect(parsed?.planName == "Muse Free")
        #expect(parsed?.shortPlanBadge == "FREE")
        #expect(parsed?.percentUsed == 96.0)
        #expect(abs((parsed?.remainingFraction ?? 0) - 0.04) < 0.0001)
        #expect(parsed?.compactCountdown(now: now) == "18h 3m")
        #expect(parsed?.ultraCompactCountdown(now: now) == "18h")
        #expect(parsed?.topupTokensLeftText == "3.9B tokens left")
        #expect((parsed?.topupRemainingFraction ?? 0) > 0.99)

        // Expired reset timestamp automatically promotes to 0% used / 100% remaining
        let afterReset = Date(timeIntervalSince1970: 1795622695 + 60)
        let normalized = parsed!.normalizedForCurrentTime(now: afterReset)
        #expect(normalized.percentUsed == 0.0)
        #expect(normalized.remainingFraction == 1.0)
        #expect(normalized.resetsAt == nil)

        // Next.js chunk path & fetchSubscriptionAction discovery
        let sampleHtml = """
        <script src="/_next/static/immutable/chunks/abc123.js"></script>
        <script src="/_next/static/chunks/def456.js"></script>
        """
        #expect(MuseQuotaService.extractChunkPaths(from: sampleHtml) == [
            "/_next/static/immutable/chunks/abc123.js",
            "/_next/static/chunks/def456.js"
        ])

        let sampleLoader = """
        foo.A(434304).then(({preloadHatchSettingsData:e})=>e());
        [434304,e=>{e.v(t=>Promise.all(["static/immutable/chunks/3w_mabjdbiapo.js"]))}]
        """
        let modId = MuseQuotaService.extractSettingsLoaderModuleID(from: sampleLoader)
        #expect(modId == "434304")
        #expect(MuseQuotaService.extractSettingsLoaderChunkList(moduleId: "434304", from: sampleLoader) == [
            "/_next/static/immutable/chunks/3w_mabjdbiapo.js"
        ])

        let sampleActionChunk = #"createServerReference("406cd44441421b58cea8309747129141947de9f499",t.callServer,void 0,t.findSourceMapURL,"fetchSubscriptionAction")"#
        #expect(MuseQuotaService.extractActionID(from: sampleActionChunk) == "406cd44441421b58cea8309747129141947de9f499")

        // Manual cookie normalization strips optional "Cookie:" prefix
        #expect(MuseQuotaService.normalizeManualCookieHeader("  Cookie: hatch_sess=abc; datr=xyz  ") == "hatch_sess=abc; datr=xyz")
        #expect(MuseQuotaService.normalizeManualCookieHeader("   ") == nil)
    }

    @Test func testMuseTabAndMenuBarBadgePresentationAndGcpToggle() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.activeConsumerEmail = "primary@acme.io"
        var stats = AgyUsageStats.empty
        stats.discoveredConsumerEmails = ["primary@acme.io"]
        stats.gcpProject = "gcp-proj-1"
        stats.gcpTotalCost = 12.0
        vm.stats = stats

        // By default both Muse and GCP tabs are enabled
        #expect(vm.primaryAccountTabs.contains(.muse))
        #expect(vm.primaryAccountTabs.contains(where: { $0.id == "gcp" }))

        // Toggling showGcpTab off removes GCP cleanly while keeping Muse
        vm.showGcpTab = false
        #expect(!vm.primaryAccountTabs.contains(where: { $0.id == "gcp" }))
        #expect(vm.primaryAccountTabs.contains(.muse))

        // Toggling showMuseTracking off removes Muse tab
        vm.showMuseTracking = false
        #expect(!vm.primaryAccountTabs.contains(.muse))

        // Menu bar Muse badge presentation across all 3 display styles & health coloring
        let remState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 5,
            litColor: .white,
            activeUsageFraction: 0.72,
            activeFillFraction: 0.90,
            geminiUsageFraction: 0.72,
            geminiFillFraction: 0.90,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showSpend: false,
            showMuseBadge: true,
            museRemainingFraction: 0.04,
            musePercentUsed: 96.0,
            museResetShortText: "18h",
            museDisplayStyle: .remainingPercent
        )
        #expect(remState.spendBadge == nil)
        #expect(remState.museBadge?.text == "4%")
        #expect(remState.museBadge?.textColor == MenuBarPresentationResolver.lowRedColor)

        let usedState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 5,
            litColor: .white,
            activeUsageFraction: 0.72,
            activeFillFraction: 0.90,
            geminiUsageFraction: 0.72,
            geminiFillFraction: 0.90,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showSpend: false,
            showMuseBadge: true,
            museRemainingFraction: 0.65,
            musePercentUsed: 35.0,
            museResetShortText: "4d",
            museDisplayStyle: .usedPercent
        )
        #expect(usedState.museBadge?.text == "35%")
        #expect(usedState.museBadge?.textColor == MenuBarPresentationResolver.healthyGreenColor)

        let comboState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 5,
            litColor: .white,
            activeUsageFraction: 0.72,
            activeFillFraction: 0.90,
            geminiUsageFraction: 0.72,
            geminiFillFraction: 0.90,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showSpend: false,
            showMuseBadge: true,
            museRemainingFraction: 0.35,
            musePercentUsed: 65.0,
            museResetShortText: "2d",
            museDisplayStyle: .remainingAndReset
        )
        #expect(comboState.museBadge?.text == "35% 2d")
        #expect(comboState.museBadge?.textColor == MenuBarPresentationResolver.warningAmberColor)
    }

    @Test func testQuotaPacingCalculationAndSmartPercentFormatting() {
        // 1. Smart decimal formatting: preserves genuine decimals without faking ".0" on integers
        #expect(QuotaPacing.formatSmartPercent(42.36) == "42.4%")
        #expect(QuotaPacing.formatSmartPercent(99.856) == "99.9%")
        #expect(QuotaPacing.formatSmartPercent(2.7) == "2.7%")
        #expect(QuotaPacing.formatSmartPercent(3.0) == "3%")
        #expect(QuotaPacing.formatSmartPercent(100.0) == "100%")
        #expect(QuotaPacing.formatSmartPercent(0.0) == "0%")

        let now = Date(timeIntervalSince1970: 1_795_560_000)

        // 2. Weekly surplus: halfway through 7-day window (3.5d left), 70% remaining -> +20% ahead, ~20%/day
        let weeklySurplus = QuotaPacing.compute(
            remainingFraction: 0.70,
            resetsAt: now.addingTimeInterval(3.5 * 86400),
            windowDuration: 7.0 * 86400,
            now: now
        )
        #expect(weeklySurplus?.status == .surplus)
        #expect(abs((weeklySurplus?.expectedRemainingFraction ?? 0) - 0.50) < 0.001)
        #expect(weeklySurplus?.deltaLabel == "+20% ahead")
        #expect(weeklySurplus?.budgetLabel == "~20%/day")

        // 3. Weekly behind (< 24h left, matching live Muse 97% used / 3% left with 15h remaining)
        let museQuota = MuseQuotaInfo(
            planName: "Muse Free",
            subscriptionType: "FREE",
            percentUsed: 97.0,
            resetsAt: now.addingTimeInterval(15.0 * 3600)
        )
        let musePacing = museQuota.pacing(now: now)
        #expect(musePacing?.status == .behind)
        #expect(musePacing?.deltaLabel == "-6% pace")
        #expect(musePacing?.budgetLabel == "3% for 15h")

        // 4. 5-Hour window: 2h left (40% expected), 50% remaining -> +10% ahead, ~25%/hr
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let active5hBucket = AgyQuotaBucket(
            bucketId: "gemini-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 0.50,
            resetDescription: "Refreshes in 2 hours",
            disabled: false,
            resetTime: iso.string(from: now.addingTimeInterval(2.0 * 3600)),
            isTimerStarted: true
        )
        let fiveHourPacing = active5hBucket.pacing(now: now)
        #expect(fiveHourPacing?.status == .surplus)
        #expect(fiveHourPacing?.deltaLabel == "+10% ahead")
        #expect(fiveHourPacing?.budgetLabel == "~25%/hr")

        // 5. Unstarted/idle bucket must NEVER render a misleading pace marker
        let idleBucket = AgyQuotaBucket(
            bucketId: "3p-5h",
            displayName: "Five Hour Limit Remaining",
            remainingFraction: 1.0,
            resetDescription: nil,
            disabled: false,
            resetTime: iso.string(from: now.addingTimeInterval(5.0 * 3600)),
            isTimerStarted: false
        )
        #expect(idleBucket.pacing(now: now) == nil)

        // 6. Menu bar ring pace ticks & optional pace-driven coloring for BOTH AGY & Muse
        let agyAheadState = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: .white,
            activeUsageFraction: 0.15,
            activeFillFraction: 0.15,
            geminiUsageFraction: 0.15,
            geminiFillFraction: 0.15,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showMuseBadge: true,
            museRemainingFraction: 0.03,
            musePercentUsed: 97.0,
            museDisplayStyle: .remainingPercent,
            showPaceIndicator: true,
            colorByPacing: true,
            activePaceMarkerFraction: 0.05,
            activeNumberPacing: QuotaPacing.compute(remainingFraction: 0.15, resetsAt: now.addingTimeInterval(2 * 3600), windowDuration: 7 * 86400, now: now),
            activeRingPacing: QuotaPacing.compute(remainingFraction: 0.15, resetsAt: now.addingTimeInterval(2 * 3600), windowDuration: 7 * 86400, now: now),
            musePacing: musePacing
        )
        // AGY has 15% left with 2h left -> surplus -> green under colorByPacing + pace tick at 0.05
        #expect(agyAheadState.paceMarkerFraction == 0.05)
        #expect(agyAheadState.textColor == MenuBarPresentationResolver.healthyGreenColor)
        #expect(agyAheadState.museBadge?.ringFraction == 0.03)
        #expect(agyAheadState.museBadge?.paceMarkerFraction != nil)
        #expect(agyAheadState.museBadge?.ringColor == MenuBarPresentationResolver.warningAmberColor)

        // Turning showPaceIndicator off hides ticks on BOTH AGY & Muse rings
        let ticksOff = MenuBarPresentationResolver.resolveIconPresentation(
            showUsage: true,
            selectedModel: .active,
            queriesToday: 4,
            litColor: .white,
            activeUsageFraction: 0.70,
            activeFillFraction: 0.70,
            geminiUsageFraction: 0.70,
            geminiFillFraction: 0.70,
            claudeUsageFraction: nil,
            claudeFillFraction: nil,
            showMuseBadge: true,
            museRemainingFraction: 0.70,
            musePercentUsed: 30.0,
            showPaceIndicator: false,
            activePaceMarkerFraction: 0.50,
            musePacing: weeklySurplus
        )
        #expect(ticksOff.paceMarkerFraction == nil)
        #expect(ticksOff.museBadge?.paceMarkerFraction == nil)
    }

    @Test func testCompactStackedMenuBarLayoutsSlotsAndWidths() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.showMenuBarSpend = false
        vm.showModelUsageInIcon = true
        vm.showMuseTracking = true
        vm.showMuseInMenuBar = true
        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "primary@acme.io",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(
                        bucketId: "gemini-5h",
                        displayName: "Five Hour Limit Remaining",
                        remainingFraction: 0.64,
                        resetDescription: "Refreshes in 2 hours",
                        disabled: false,
                        resetTime: iso.string(from: now.addingTimeInterval(2 * 3600)),
                        isTimerStarted: true
                    ),
                    AgyQuotaBucket(
                        bucketId: "gemini-weekly",
                        displayName: "Weekly Limit Remaining",
                        remainingFraction: 0.80,
                        resetDescription: "Refreshes in 5 days",
                        disabled: false,
                        resetTime: iso.string(from: now.addingTimeInterval(5 * 86400)),
                        isTimerStarted: true
                    )
                ])
            ]
        )
        vm.museQuota = MuseQuotaInfo(
            planName: "Muse Free",
            subscriptionType: "FREE",
            percentUsed: 1.0,
            resetsAt: now.addingTimeInterval(6 * 86400)
        )

        // Verify slot resolution & kind tagging
        let topSlot = vm.resolveCompactSlot(.agyActiveFiveHour, now: now)
        let bottomSlot = vm.resolveCompactSlot(.museWeekly, now: now)
        #expect(topSlot != nil)
        #expect(topSlot?.kind == .antigravity)
        #expect(abs((topSlot?.remainingFraction ?? 0) - 0.64) < 0.001)
        #expect(topSlot?.paceMarkerFraction != nil)
        #expect(topSlot?.resetShortText == "2h")
        #expect(bottomSlot != nil)
        #expect(bottomSlot?.kind == .muse)
        #expect(abs((bottomSlot?.remainingFraction ?? 0) - 0.99) < 0.001)
        #expect(bottomSlot?.paceMarkerFraction != nil)
        #expect(bottomSlot?.resetShortText == "6d")
        #expect(vm.resolveCompactSlot(.none, now: now) == nil)

        // Compare widths across all menu bar layout styles (with row icons on & off)
        vm.menuBarLayoutStyle = .classicRings
        let classicWidth = vm.makeMenuBarImage().size.width

        vm.menuBarLayoutStyle = .barsOnly
        let barsOnlyWidth = vm.makeMenuBarImage().size.width

        vm.menuBarLayoutStyle = .compactStacked
        vm.showMenuBarRowIcons = false
        vm.compactMenuBarDetail = .percentOnly
        let percentOnlyNoIconsWidth = vm.makeMenuBarImage().size.width

        vm.showMenuBarRowIcons = true
        vm.compactMenuBarDetail = .barAndPercent
        let barAndPercentWithIconsWidth = vm.makeMenuBarImage().size.width

        vm.compactMenuBarDetail = .barPercentAndTime
        let barPercentAndTimeWithIconsWidth = vm.makeMenuBarImage().size.width

        #expect(barsOnlyWidth <= 26.0)
        #expect(percentOnlyNoIconsWidth <= 34.0)
        #expect(barAndPercentWithIconsWidth <= 68.0)
        #expect(barPercentAndTimeWithIconsWidth <= 88.0)
        #expect(barAndPercentWithIconsWidth < classicWidth * 0.72)
        #expect(barPercentAndTimeWithIconsWidth < classicWidth)
    }

    // MARK: - Orchestrator (Carbon) Mapping & Pricing

    @Test func testOrchestratorCarbonMappingAndPricing() {
        #expect(AgyStatsService.cleanAndMapModelName("orchestrator (carbon)") == "Orchestrator (Carbon)")
        #expect(AgyStatsService.cleanAndMapModelName("orchestrator-carbon") == "Orchestrator (Carbon)")

        let orchCarbon = knownModels.first { $0.name == "Orchestrator (Carbon)" }
        #expect(orchCarbon != nil)
        #expect(orchCarbon?.inputPricePerMillion == 4.00)
        #expect(orchCarbon?.outputPricePerMillion == 20.00)
        #expect(orchCarbon?.cachedInputPricePerMillion == 0.20)

        let query = QueryEntry(
            display: "Run orchestrator",
            timestamp: Date(),
            workspace: "/ws",
            conversationMeta: ConversationDbMeta(
                llmCalls: 1,
                totalOutputBytes: 0,
                inputTokens: 1_000_000,
                outputTokens: 1_000_000,
                cachedInputTokens: 1_000_000
            )
        )
        let base = orchCarbon!.estimateTokensAndCost(for: query)
        #expect(abs(base.cost - 24.20) < 0.0001)

        var gcpQ = query
        gcpQ.isGcp = true
        let gcp = orchCarbon!.estimateTokensAndCost(for: gcpQ)
        #expect(abs(gcp.cost - 26.62) < 0.0001)
    }

    @Test func testFlexibleDualBarPresetsStrictBucketsAndSmartGlyphs() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // 1. Symmetric Top/Bottom slot options
        #expect(MenuBarSlotSource.topSlotCases.contains(.geminiFiveHour))
        #expect(MenuBarSlotSource.topSlotCases.contains(.geminiWeekly))
        #expect(MenuBarSlotSource.topSlotCases.contains(.museWeekly))
        #expect(MenuBarSlotSource.topSlotCases.contains(.claudeFiveHour))
        #expect(MenuBarSlotSource.topSlotCases.contains(.claudeWeekly))
        #expect(MenuBarSlotSource.topSlotCases.contains(.agyActiveFiveHour))
        #expect(MenuBarSlotSource.topSlotCases.contains(.agyActiveWeekly))
        #expect(MenuBarSlotSource.topSlotCases.contains(.agyActiveAuto))
        #expect(!MenuBarSlotSource.topSlotCases.contains(.none))

        for source in MenuBarSlotSource.topSlotCases {
            #expect(MenuBarSlotSource.bottomSlotCases.contains(source))
        }
        #expect(MenuBarSlotSource.bottomSlotCases.contains(.none))

        // 2. Presets, auto-enabling Muse tracking on Muse presets, custom combos, and Swap
        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.showMuseTracking = false
        vm.showMenuBarSpend = false

        vm.applyBarPreset(.geminiDual)
        #expect(vm.compactTopSlot == .geminiFiveHour)
        #expect(vm.compactBottomSlot == .geminiWeekly)
        #expect(vm.activeBarPreset == .geminiDual)
        #expect(vm.showMuseTracking == false)
        #expect(vm.usesMuseInCompactBars == false)

        vm.applyBarPreset(.geminiAndMuse)
        #expect(vm.compactTopSlot == .geminiWeekly)
        #expect(vm.compactBottomSlot == .museWeekly)
        #expect(vm.activeBarPreset == .geminiAndMuse)
        #expect(vm.showMuseTracking == true)
        #expect(vm.usesMuseInCompactBars == true)

        vm.compactTopSlot = .claudeFiveHour
        vm.compactBottomSlot = .geminiWeekly
        #expect(vm.activeBarPreset == nil)

        vm.swapCompactSlots()
        #expect(vm.compactTopSlot == .geminiWeekly)
        #expect(vm.compactBottomSlot == .claudeFiveHour)

        vm.compactBottomSlot = .none
        vm.swapCompactSlots()
        #expect(vm.compactTopSlot == .geminiWeekly)
        #expect(vm.compactBottomSlot == .none)

        // 3. Strict bucket resolution: exhausted 5h must NOT clobber non-zero Weekly,
        // while weekly exhaustion disables 5h and reports 0%.
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "primary@acme.io",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(
                        bucketId: "gemini-5h",
                        displayName: "Five Hour Limit Remaining",
                        remainingFraction: 0.0,
                        resetDescription: "Resets in 2 hours",
                        disabled: false,
                        resetTime: iso.string(from: now.addingTimeInterval(2 * 3600)),
                        isTimerStarted: true
                    ),
                    AgyQuotaBucket(
                        bucketId: "gemini-weekly",
                        displayName: "Weekly Limit Remaining",
                        remainingFraction: 0.62,
                        resetDescription: "Resets in 4 days",
                        disabled: false,
                        resetTime: iso.string(from: now.addingTimeInterval(4 * 86400)),
                        isTimerStarted: true
                    )
                ]),
                AgyQuotaGroup(displayName: "Claude and GPT models", buckets: [
                    AgyQuotaBucket(
                        bucketId: "3p-5h",
                        displayName: "Five Hour Limit Remaining",
                        remainingFraction: 0.15,
                        resetDescription: "Weekly limit reached",
                        disabled: true,
                        resetTime: nil
                    ),
                    AgyQuotaBucket(
                        bucketId: "3p-weekly",
                        displayName: "Weekly Limit Remaining",
                        remainingFraction: 0.0,
                        resetDescription: "Resets in 2 days",
                        disabled: false,
                        resetTime: iso.string(from: now.addingTimeInterval(2 * 86400)),
                        isTimerStarted: true
                    )
                ])
            ]
        )
        vm.museQuota = MuseQuotaInfo(
            planName: "Muse Free",
            subscriptionType: "FREE",
            percentUsed: 25.0,
            resetsAt: now.addingTimeInterval(5 * 86400)
        )

        let strict5h = vm.resolveCompactSlot(.geminiFiveHour, now: now)
        let strictWeekly = vm.resolveCompactSlot(.geminiWeekly, now: now)
        #expect(strict5h?.remainingFraction == 0.0)
        #expect(strict5h?.windowBadge == .fiveHour)
        #expect(strict5h?.modelBadge == .gemini)
        #expect(abs((strictWeekly?.remainingFraction ?? 0.0) - 0.62) < 0.001)
        #expect(strictWeekly?.windowBadge == .weekly)
        #expect(strictWeekly?.modelBadge == .gemini)

        let claudeDisabled5h = vm.resolveCompactSlot(.claudeFiveHour, now: now)
        #expect(claudeDisabled5h?.remainingFraction == 0.0)

        // 4. Smart dual-AGY row glyph resolution
        let gem5hSlot = vm.resolveCompactSlot(.geminiFiveHour, now: now)!
        let gemWkSlot = vm.resolveCompactSlot(.geminiWeekly, now: now)!
        let museWkSlot = vm.resolveCompactSlot(.museWeekly, now: now)!
        let claudeWkSlot = vm.resolveCompactSlot(.claudeWeekly, now: now)!

        #expect(AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [gem5hSlot, gemWkSlot]) == [.text("5h"), .text("7d")])
        #expect(AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [gemWkSlot, museWkSlot]) == [.agyChevron, .museIcon])
        #expect(AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [gemWkSlot, claudeWkSlot]) == [.text("G"), .text("C")])
        #expect(AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [gem5hSlot, claudeWkSlot]) == [.text("G5"), .text("Cw")])

        // 5. Render Gemini 5h / Wk in both Compact Stacked (Bar + % + Time) and Bars Only
        vm.applyBarPreset(.geminiDual)
        vm.menuBarLayoutStyle = .compactStacked
        vm.compactMenuBarDetail = .barPercentAndTime
        vm.showMenuBarRowIcons = true
        let stackedImg = vm.makeMenuBarImage()
        #expect(stackedImg.size.width > 20.0 && stackedImg.size.width <= 94.0)

        vm.menuBarLayoutStyle = .barsOnly
        let barsImg = vm.makeMenuBarImage()
        #expect(barsImg.size.width > 18.0 && barsImg.size.width <= 26.0)
    }

    // MARK: - Gemini Web (gemini.google.com) Usage Tests

    @Test func testGeminiWebTokenExtractionCookieMergeAndBatchExecuteParsing() {
        // 1. WIZ_global_data token extraction (planName is nil here; GraphQL subscriptionTier is authoritative)
        let sampleHtml = #"""
        <script>window.WIZ_global_data = {"SNlM0e":"AM_xsrf_token_123","cfb2h":"boq_assistant-bard-web-server_20261208.01_p0","FdrFJe":"-1234567890123456789","oPEP7c":"user@gmail.com"};</script>
        <div>Get 5x more usage with Google AI Ultra</div>
        """#
        let tokens = GeminiWebQuotaService.extractPageTokens(from: sampleHtml)
        #expect(tokens?.snlm0e == "AM_xsrf_token_123")
        #expect(tokens?.buildLabel == "boq_assistant-bard-web-server_20261208.01_p0")
        #expect(tokens?.sessionId == "-1234567890123456789")
        #expect(tokens?.accountEmail == "user@gmail.com")
        #expect(tokens?.planName == nil)
        #expect(GeminiWebQuotaService.extractPageTokens(from: "<html>no tokens</html>") == nil)

        // 2. Manual cookie normalization, multi-domain merge, & strict RFC 6265 JSON scoping
        #expect(GeminiWebQuotaService.normalizeManualCookieHeader("  Cookie: SID=abc; __Secure-1PSID=xyz  ") == "SID=abc; __Secure-1PSID=xyz")
        #expect(GeminiWebQuotaService.normalizeManualCookieHeader("   ") == nil)
        let merged = GeminiWebQuotaService.mergeCookieHeaders([
            "SID=root1; __Secure-1PSID=psid1",
            "SID=override2; NID=nid2"
        ])
        #expect(merged == "SID=override2; __Secure-1PSID=psid1; NID=nid2")

        let jsonCookies = #"""
        [
          {"name":"SID","value":"root_sid","domain":".google.com","path":"/","secure":false},
          {"name":"__Host-1PLSID","value":"acct_lsid","domain":"accounts.google.com","path":"/","secure":true},
          {"name":"GMAIL_AT","value":"gmail_secret","domain":"mail.google.com","path":"/","secure":true},
          {"name":"SNID","value":"verify_only","domain":".google.com","path":"/verify","secure":true},
          {"name":"OSID","value":"mail_osid","domain":"mail.google.com","path":"/","secure":true},
          {"name":"OSID","value":"gemini_osid","domain":"gemini.google.com","path":"/","secure":true},
          {"name":"_ga","value":"ga_dot","domain":".gemini.google.com","path":"/","secure":false},
          {"name":"SID","value":"gemini_sid_override","domain":"gemini.google.com","path":"/","secure":true}
        ]
        """#.data(using: .utf8)!
        let scoped = GeminiWebQuotaService.buildScopedCookieHeader(fromJSON: jsonCookies, requestPath: "/")
        #expect(scoped != nil)
        #expect(scoped!.contains("SID=gemini_sid_override"))
        #expect(scoped!.contains("OSID=gemini_osid"))
        #expect(scoped!.contains("_ga=ga_dot"))
        #expect(!scoped!.contains("__Host-1PLSID"))
        #expect(!scoped!.contains("GMAIL_AT"))
        #expect(!scoped!.contains("SNID"))
        #expect(!scoped!.contains("mail_osid"))
        #expect(!scoped!.contains("root_sid"))

        // 3. batchexecute qpEbW fallback response parsing (including live `null` mode and `[..., limit, remaining]`)
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let reset5hSec = Int(now.timeIntervalSince1970 + 3 * 3600 + 1800) // +3h 30m
        let resetWeeklySec = Int(now.timeIntervalSince1970 + 4 * 86400 + 2 * 3600) // +4d 2h

        let liveLikeInner = "[[[[null,2],2,69,[\(reset5hSec),394355000],2400,739]],\"\"]"
        let escapedLiveInner = liveLikeInner.replacingOccurrences(of: "\"", with: "\\\"")
        let liveBatchBody = ")]}'\n\n160\n[[\"wrb.fr\",\"qpEbW\",\"\(escapedLiveInner)\",null,null,null,\"generic\"]]\n"
        let liveParsed = GeminiWebQuotaService.parseBatchExecuteResponse(
            liveBatchBody,
            accountEmail: "user@gmail.com",
            planName: "Gemini Pro",
            now: now
        )
        #expect(liveParsed != nil)
        #expect(abs((liveParsed?.fiveHour?.percentUsed ?? -1) - 69.0) < 0.001)
        #expect(liveParsed?.fiveHour?.limit == 2400.0)
        #expect(liveParsed?.fiveHour?.remaining == 739.0)

        // Intentionally swap unit numbers (2 for 5h, 1 for weekly) and include a non-compute row (action == 1)
        // to verify action==2 filtering and reset-distance classification.
        let innerJson = "[[[[1,1,0],1,99,[\(reset5hSec),0]],[[1,2,0],2,0.38,[\(reset5hSec),0],100,62],[[1,2,0],1,24,[\(resetWeeklySec),0],100,76]]]"
        let escapedInner = innerJson.replacingOccurrences(of: "\"", with: "\\\"")
        let batchBody = ")]}'\n\n123\n[[\"wrb.fr\",\"qpEbW\",\"\(escapedInner)\",null,null,null,\"generic\"]]\n"

        let parsed = GeminiWebQuotaService.parseBatchExecuteResponse(
            batchBody,
            accountEmail: "user@gmail.com",
            planName: "Gemini Ultra",
            now: now
        )
        #expect(parsed != nil)
        #expect(parsed?.accountEmail == "user@gmail.com")
        #expect(parsed?.shortPlanBadge == "ULTRA")
        #expect(abs((parsed?.fiveHour?.percentUsed ?? -1) - 38.0) < 0.001)
        #expect(abs((parsed?.fiveHour?.remainingFraction ?? -1) - 0.62) < 0.001)
        #expect(parsed?.fiveHour?.compactCountdown(now: now) == "3h 30m")
        #expect(parsed?.fiveHour?.ultraCompactCountdown(now: now) == "3h")
        #expect(abs((parsed?.weekly?.percentUsed ?? -1) - 24.0) < 0.001)
        #expect(abs((parsed?.weekly?.remainingFraction ?? -1) - 0.76) < 0.001)
        #expect(parsed?.weekly?.compactCountdown(now: now) == "4d 2h")
        #expect(parsed?.weekly?.ultraCompactCountdown(now: now) == "4d")

        // 4. Expired window automatically clears resetsAt even when percentUsed == 0, while preserving future weekly
        let after5h = Date(timeIntervalSince1970: Double(reset5hSec) + 60)
        let normalized = parsed!.normalizedForCurrentTime(now: after5h)
        #expect(normalized.fiveHour?.percentUsed == 0.0)
        #expect(normalized.fiveHour?.remainingFraction == 1.0)
        #expect(normalized.fiveHour?.resetsAt == nil)
        #expect(abs((normalized.weekly?.percentUsed ?? -1) - 24.0) < 0.001)

        let zeroExpired = GeminiWebWindowQuota(
            percentUsed: 0.0,
            resetsAt: Date(timeIntervalSince1970: Double(reset5hSec)),
            remaining: 2400,
            limit: 2400,
            windowDuration: 5.0 * 3600.0
        )
        #expect(zeroExpired.normalizedForCurrentTime(now: after5h).resetsAt == nil)

        // 5. Persisted round-trip in isolated UserDefaults
        let suiteName = "test-gw-persist-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
        GeminiWebQuotaService.savePersistedQuota(parsed!, userDefaults: isolatedDefaults)
        let loaded = GeminiWebQuotaService.loadPersistedQuota(userDefaults: isolatedDefaults, now: now)
        #expect(loaded == parsed)
    }

    @Test func testGeminiWebGraphQLParsingSignatureDiscoveryAndPersistence() {
        let now = Date(timeIntervalSince1970: 1_796_779_728) // 2026-12-09T01:28:48Z
        let realGraphQLBody = #"""
        [{
          "data": {
            "viewer": {
              "status": {
                "featureGates": {"canSeeUsageLimits": true},
                "accountAttributes": {
                  "isDasherAccount": false,
                  "isTier1ConsumerAccount": true,
                  "isTier2ConsumerAccount": false,
                  "isTierNeonConsumerAccount": false
                }
              },
              "if_can_see_usage_limits": {
                "rpcs": {
                  "getUsageInfo": {
                    "subscriptionTier": "TIER1",
                    "pools": [
                      {
                        "poolType": "GXU_FIVE_HOURLY",
                        "percentageUsed": 0.69,
                        "remainingCredits": "740",
                        "gxu": {"windowRefreshesAt": "2026-12-09T02:23:08.394355Z"}
                      },
                      {
                        "poolType": "GXU_WEEKLY",
                        "percentageUsed": 0.07791101,
                        "remainingCredits": "44614",
                        "gxu": {"windowRefreshesAt": "2026-12-15T13:23:08.394462Z"}
                      }
                    ]
                  }
                }
              }
            }
          },
          "path": []
        },
        {"data": {"__typename": "ViewerRpcs"}, "path": ["viewer", "if_can_see_g1_interventions"]}]
        """#

        let outcome = GeminiWebQuotaService.parseGraphQLUsageResponse(
            realGraphQLBody,
            accountEmail: "sam@gmail.com",
            now: now
        )
        guard case .quota(let info) = outcome else {
            Issue.record("Expected .quota outcome, got \(outcome)")
            return
        }
        #expect(info.accountEmail == "sam@gmail.com")
        #expect(info.planName == "Gemini Pro")
        #expect(info.shortPlanBadge == "PRO")
        #expect(abs((info.fiveHour?.percentUsed ?? -1) - 69.0) < 0.001)
        #expect(info.fiveHour?.remaining == 740.0)
        #expect(info.fiveHour?.resetsAt != nil)
        #expect(abs((info.weekly?.percentUsed ?? -1) - 7.791101) < 0.0001)
        #expect(info.weekly?.remaining == 44614.0)
        #expect(info.weekly?.resetsAt != nil)

        // Tier variants & 1.0 == 100% used
        let ultraBody = #"""
        {"data":{"viewer":{"status":{"featureGates":{"canSeeUsageLimits":true},"accountAttributes":{}},"if_can_see_usage_limits":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER_NEON","pools":[{"poolType":"GXU_FIVE_HOURLY","percentageUsed":1.0,"remainingCredits":"0","gxu":{"windowRefreshesAt":"2026-12-09T04:00:00Z"}}],"useOverageAiCredits":false}}}}}}
        """#
        let ultra = GeminiWebQuotaService.parseGraphQLUsageQuota(ultraBody, now: now)
        #expect(ultra?.planName == "Gemini Ultra")
        #expect(ultra?.shortPlanBadge == "ULTRA")
        #expect(ultra?.fiveHour?.percentUsed == 100.0)
        #expect(ultra?.fiveHour?.remainingFraction == 0.0)

        let plusBody = ultraBody.replacingOccurrences(of: "TIER_NEON", with: "TIER_HELIUM")
        let plus = GeminiWebQuotaService.parseGraphQLUsageQuota(plusBody, now: now)
        #expect(plus?.planName == "Gemini Plus")
        #expect(plus?.shortPlanBadge == "PLUS")

        let workspaceBody = #"""
        {"data":{"viewer":{"status":{"featureGates":{"canSeeUsageLimits":true},"accountAttributes":{"isDasherAccount":true}},"if_can_see_usage_limits":{"rpcs":{"getUsageInfo":{"subscriptionTier":"UNKNOWN","pools":[{"poolType":"GXU_WEEKLY","percentageUsed":0.25,"remainingCredits":"100","gxu":{"windowRefreshesAt":"2026-12-12T00:00:00Z"}}]}}}}}}
        """#
        let workspace = GeminiWebQuotaService.parseGraphQLUsageQuota(workspaceBody, now: now)
        #expect(workspace?.planName == "Google Workspace")
        #expect(workspace?.shortPlanBadge == "WORK")

        // Disabled gate, UNAUTHENTICATED, and VALIDATION_ERROR
        let disabledBody = #"""
        {"data":{"viewer":{"status":{"featureGates":{"canSeeUsageLimits":false},"accountAttributes":{}},"if_can_see_usage_limits":null}}}
        """#
        if case .unavailable = GeminiWebQuotaService.parseGraphQLUsageResponse(disabledBody, now: now) {
            // expected
        } else {
            Issue.record("Expected .unavailable for canSeeUsageLimits == false")
        }

        let unauthBody = #"""
        [{"data":null,"errors":[{"message":"Auth required","extensions":{"status":{"code":16,"status":"UNAUTHENTICATED"}}}]}]
        """#
        #expect(GeminiWebQuotaService.parseGraphQLUsageResponse(unauthBody, now: now) == .signedOut)

        let validationErrBody = #"""
        [{"data":null,"errors":[{"message":"no value for non-null variable","errorType":"VALIDATION_ERROR"}]}]
        """#
        #expect(GeminiWebQuotaService.parseGraphQLUsageResponse(validationErrBody, now: now) == .needsSignatureRediscovery)

        // UsagePageQuery JS bundle & signature discovery
        let usageHtml = #"""
        <script type="module" src="https://www.gstatic.com/bg3/boq-bard-web/islands/assets/usage-BzMWOouY.js"></script>
        """#
        #expect(GeminiWebQuotaService.extractUsageBundleURL(from: usageHtml) == "https://www.gstatic.com/bg3/boq-bard-web/islands/assets/usage-BzMWOouY.js")

        let usageJs = #"""
        import{r as d}from"./shared-5d031b2f-BZ4fKxoo.js";import{i as f}from"./shared-c647e33d-C4y_bRsJ.js";import{r as d2}from"./shared-5d031b2f-BZ4fKxoo.js";
        """#
        #expect(GeminiWebQuotaService.extractSharedChunkNames(from: usageJs) == [
            "shared-5d031b2f-BZ4fKxoo.js",
            "shared-c647e33d-C4y_bRsJ.js"
        ])

        let sharedChunkJs = #"""
        var h={kind:`PreloadableConcreteRequest`,params:{id:`2/5lDNmBrHIZkSoin7wYb4bP/STTnKMgWgTsrorauoKeg=`,metadata:{},name:`UsagePageQuery`,operationKind:`query`,text:null}};
        """#
        #expect(GeminiWebQuotaService.extractUsagePageQuerySignature(from: sharedChunkJs) == "2/5lDNmBrHIZkSoin7wYb4bP/STTnKMgWgTsrorauoKeg=")

        // Query signature UserDefaults round-trip
        let sigSuite = "test-gw-sig-\(UUID().uuidString)"
        let sigDefaults = UserDefaults(suiteName: sigSuite)!
        defer { sigDefaults.removePersistentDomain(forName: sigSuite) }
        GeminiWebQuotaService.saveQuerySignature("2/testSig==", userDefaults: sigDefaults)
        #expect(GeminiWebQuotaService.loadQuerySignature(userDefaults: sigDefaults) == "2/testSig==")
        GeminiWebQuotaService.saveQuerySignature(nil, userDefaults: sigDefaults)
        #expect(GeminiWebQuotaService.loadQuerySignature(userDefaults: sigDefaults) == nil)
    }

    @Test func testGeminiWebBrowserStorePrioritizationAndAuthCookieDetection() {
        // parseAgentCookieStores: trims, drops blanks, de-duplicates, preserves order
        let parsed = GeminiWebQuotaService.parseAgentCookieStores("  brave/Default \n\nchrome/Default\nbrave/Default\r\n   \nardia/Default\n")
        #expect(parsed == ["brave/Default", "chrome/Default", "ardia/Default"])

        // prioritizeBrowserStores: guest dropped, Brave first, natural profile ordering, Chrome, other */Default, rest
        let stores = [
            "ardia/Default", "chrome/Profile 1", "brave/Profile 10", "chrome/Guest Profile",
            "brave/Profile 2", "chrome/Default", "brave/Default", "dia/Profile 11", "brave/System Profile"
        ]
        let ordered = GeminiWebQuotaService.prioritizeBrowserStores(stores)
        #expect(ordered == [
            "brave/Default", "brave/Profile 2", "brave/Profile 10",
            "chrome/Default", "chrome/Profile 1",
            "ardia/Default", "dia/Profile 11"
        ])

        // preferredStore (case-insensitive) wins; unknown preferred is ignored
        let preferred = GeminiWebQuotaService.prioritizeBrowserStores(stores, preferredStore: "  CHROME/default ")
        #expect(preferred.first == "chrome/Default")
        #expect(preferred.count == ordered.count)
        let ignored = GeminiWebQuotaService.prioritizeBrowserStores(stores, preferredStore: "firefox/Default")
        #expect(ignored == ordered)

        // hasGoogleAuthCookie
        #expect(GeminiWebQuotaService.hasGoogleAuthCookie("NID=abc; SID=xyz; _ga=1"))
        #expect(GeminiWebQuotaService.hasGoogleAuthCookie("NID=abc; __Secure-1PSID=xyz"))
        #expect(!GeminiWebQuotaService.hasGoogleAuthCookie("NID=abc; _ga=1"))
        #expect(!GeminiWebQuotaService.hasGoogleAuthCookie("SID=; NID=abc"))
        #expect(!GeminiWebQuotaService.hasGoogleAuthCookie(""))

        // saveBrowserStore / loadBrowserStore round-trip
        let suite = "test-gw-store-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(GeminiWebQuotaService.loadBrowserStore(userDefaults: defaults) == nil)
        GeminiWebQuotaService.saveBrowserStore("brave/Default", userDefaults: defaults)
        #expect(GeminiWebQuotaService.loadBrowserStore(userDefaults: defaults) == "brave/Default")
        GeminiWebQuotaService.saveBrowserStore(nil, userDefaults: defaults)
        #expect(GeminiWebQuotaService.loadBrowserStore(userDefaults: defaults) == nil)
    }

    @Test func testGeminiWebTabSlotsSmartGlyphsAndMenuBarRendering() {
        let suiteName = "test-suite-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // 1. MenuBarSlotSource includes Gemini Web 5h & Weekly in both Top and Bottom slots
        #expect(MenuBarSlotSource.topSlotCases.contains(.geminiWebFiveHour))
        #expect(MenuBarSlotSource.topSlotCases.contains(.geminiWebWeekly))
        #expect(MenuBarSlotSource.bottomSlotCases.contains(.geminiWebFiveHour))
        #expect(MenuBarSlotSource.bottomSlotCases.contains(.geminiWebWeekly))

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.showMenuBarSpend = false
        vm.activeConsumerEmail = "primary@acme.io"
        var stats = AgyUsageStats.empty
        stats.discoveredConsumerEmails = ["primary@acme.io"]
        vm.stats = stats

        // 2. Gemini Web tab is enabled by default and hides cleanly when toggled off
        let hasGeminiWebTab: ([AccountTabItem]) -> Bool = { tabs in
            tabs.contains { if case .geminiWeb = $0 { return true }; return false }
        }
        #expect(hasGeminiWebTab(vm.primaryAccountTabs))
        vm.showGeminiWebTracking = false
        #expect(!hasGeminiWebTab(vm.primaryAccountTabs))
        vm.showGeminiWebTracking = true
        #expect(hasGeminiWebTab(vm.primaryAccountTabs))

        // 3. Slot resolution and smart glyphs
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        vm.stats.quotaInfo = AgyQuotaInfo(
            email: "primary@acme.io",
            plan: "Google AI Pro",
            groups: [
                AgyQuotaGroup(displayName: "Gemini Models", buckets: [
                    AgyQuotaBucket(
                        bucketId: "gemini-weekly",
                        displayName: "Weekly Limit Remaining",
                        remainingFraction: 0.72,
                        resetDescription: "Resets in 4 days",
                        disabled: false,
                        resetTime: iso.string(from: now.addingTimeInterval(4 * 86400)),
                        isTimerStarted: true
                    )
                ])
            ]
        )
        vm.geminiWebQuota = GeminiWebQuotaInfo(
            accountEmail: "primary@acme.io",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(
                percentUsed: 40.0,
                resetsAt: now.addingTimeInterval(2 * 3600),
                windowDuration: 5.0 * 3600.0
            ),
            weekly: GeminiWebWindowQuota(
                percentUsed: 15.0,
                resetsAt: now.addingTimeInterval(5 * 86400),
                windowDuration: 7.0 * 86400.0
            ),
            lastUpdated: now
        )

        let gw5h = vm.resolveCompactSlot(.geminiWebFiveHour, now: now)
        let gwWk = vm.resolveCompactSlot(.geminiWebWeekly, now: now)
        let agyWk = vm.resolveCompactSlot(.geminiWeekly, now: now)

        #expect(gw5h != nil)
        #expect(gw5h?.kind == .geminiWeb)
        #expect(abs((gw5h?.remainingFraction ?? 0) - 0.60) < 0.001)
        #expect(gw5h?.resetShortText == "2h")
        #expect(gwWk != nil)
        #expect(gwWk?.kind == .geminiWeb)
        #expect(abs((gwWk?.remainingFraction ?? 0) - 0.85) < 0.001)
        #expect(gwWk?.resetShortText == "5d")

        // Dual Gemini Web -> 5h / 7d labels; AGY + Gemini Web -> AGY chevron + Gemini Web sparkle
        #expect(AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [gw5h!, gwWk!]) == [.text("5h"), .text("7d")])
        #expect(AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [agyWk!, gwWk!]) == [.agyChevron, .geminiWebIcon])

        // Render in compact stacked layout
        vm.compactTopSlot = .geminiWeekly
        vm.compactBottomSlot = .geminiWebWeekly
        #expect(vm.usesGeminiWebInCompactBars == true)
        vm.menuBarLayoutStyle = .compactStacked
        vm.compactMenuBarDetail = .barPercentAndTime
        vm.showMenuBarRowIcons = true
        let img = vm.makeMenuBarImage()
        #expect(img.size.width > 20.0 && img.size.width <= 94.0)
    }

    @Test func testGeminiWebNeonCostEstimatorLedgerProfilesAndPersistence() {
        let suiteName = "test-gw-neon-cost-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // 1. Model identity & catalog: Gemini Web Neon is distinct from CLI Gemini 4 Neon
        let webNeonModel = knownModels.first { $0.name == "Gemini Web Neon (Low)" }
        #expect(webNeonModel != nil)
        #expect(webNeonModel?.inputPricePerMillion == 3.00)
        #expect(webNeonModel?.outputPricePerMillion == 15.00)
        #expect(webNeonModel?.cachedInputPricePerMillion == 0.15)
        #expect(canonicalModelDisplayName(from: "Gemini Web Neon (Low)") == "Gemini Web Neon")
        #expect(canonicalModelDisplayName(from: "Gemini Web Neon (Task)") == "Gemini Web Neon")
        #expect(canonicalModelDisplayName(from: "Gemini 4 Neon (Low)") == "Gemini 4 Neon")

        // 2. Window pool inference (explicit limit vs GraphQL inferred limit)
        let explicit5h = GeminiWebWindowQuota(
            percentUsed: 69.0,
            resetsAt: Date(timeIntervalSince1970: 1_796_800_000),
            remaining: 740.0,
            limit: 2400.0,
            windowDuration: 5.0 * 3600.0
        )
        #expect(explicit5h.effectiveLimit == 2400.0)
        #expect(explicit5h.usedCredits == 1660.0)

        // GraphQL weekly pool omits explicit limit: 44,614 remaining at 7.791101% used -> ~48,384 total, ~3,770 used
        let inferredWeekly = GeminiWebWindowQuota(
            percentUsed: 7.791101,
            resetsAt: Date(timeIntervalSince1970: 1_797_300_000),
            remaining: 44_614.0,
            limit: nil,
            windowDuration: 7.0 * 86400.0
        )
        #expect(inferredWeekly.effectiveLimit == 48_384.0)
        #expect(inferredWeekly.usedCredits == 3_770.0)

        // 3. GXU-delta ledger: initial anchor, exact same-window burn, jitter ignore, rollover, account switch, 7d sum
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = Date(timeIntervalSince1970: 1_796_774_400) // 2026-12-09 00:00:00 UTC
        let day2 = day1.addingTimeInterval(86_400)
        let resetWk1 = day1.addingTimeInterval(6 * 86_400)
        let resetWk2 = resetWk1.addingTimeInterval(7 * 86_400)

        var ledger = GeminiWebCostLedger.empty
        let snap0 = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 10.0, resetsAt: day1.addingTimeInterval(4 * 3600), remaining: 2160, limit: 2400, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 8.0, resetsAt: resetWk1, remaining: 44_513, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: day1
        )
        // First sample seeds anchor only (0 delta, no false multi-day carry-over)
        #expect(ledger.recordSnapshot(snap0, at: day1, calendar: utcCal) == 0.0)
        #expect(ledger.todayCredits(now: day1, calendar: utcCal) == 0.0)
        #expect(ledger.sampleCount == 1)

        // Same-window poll burns 1,200 GXU
        let snap1 = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 60.0, resetsAt: day1.addingTimeInterval(3 * 3600), remaining: 960, limit: 2400, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 10.48, resetsAt: resetWk1, remaining: 43_313, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: day1.addingTimeInterval(600)
        )
        #expect(abs(ledger.recordSnapshot(snap1, at: day1.addingTimeInterval(600), calendar: utcCal) - 1_200.0) < 0.001)
        #expect(abs(ledger.todayCredits(now: day1, calendar: utcCal) - 1_200.0) < 0.001)

        // Sub-0.5 GXU jitter is ignored
        let snapJitter = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            weekly: GeminiWebWindowQuota(percentUsed: 10.48, resetsAt: resetWk1, remaining: 43_312.7, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: day1.addingTimeInterval(900)
        )
        #expect(ledger.recordSnapshot(snapJitter, at: day1.addingTimeInterval(900), calendar: utcCal) == 0.0)

        // Weekly window rolls over on Day 2 with 500 GXU already used in the fresh window
        let snapRollover = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            weekly: GeminiWebWindowQuota(percentUsed: 1.033, resetsAt: resetWk2, remaining: 47_884, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: day2
        )
        #expect(abs(ledger.recordSnapshot(snapRollover, at: day2, calendar: utcCal) - 500.0) < 0.001)
        #expect(abs(ledger.todayCredits(now: day2, calendar: utcCal) - 500.0) < 0.001)
        #expect(abs(ledger.last7DaysCredits(now: day2, calendar: utcCal) - 1_700.0) < 0.001)

        // Account switch re-anchors without recording a false delta
        let snapOtherAccount = GeminiWebQuotaInfo(
            accountEmail: "other@gmail.com",
            planName: "Gemini Pro",
            weekly: GeminiWebWindowQuota(percentUsed: 50.0, resetsAt: resetWk2, remaining: 24_192, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: day2.addingTimeInterval(60)
        )
        #expect(ledger.recordSnapshot(snapOtherAccount, at: day2.addingTimeInterval(60), calendar: utcCal) == 0.0)
        #expect(abs(ledger.last7DaysCredits(now: day2, calendar: utcCal) - 1_700.0) < 0.001)

        // Formatting & USD conversion helpers
        #expect(GeminiWebCostLedger.formatGxu(740) == "740 GXU")
        #expect(GeminiWebCostLedger.formatGxu(3_770) == "3,770 GXU")
        #expect(GeminiWebCostLedger.formatGxu(48_384) == "48.4k GXU")
        #expect(abs(GeminiWebCostLedger.estimatedUSD(forCredits: 2_400, dollarsPer1000Gxu: 1.50) - 3.60) < 0.001)
        #expect(abs(GeminiWebCostLedger.estimatedUSD(forCredits: 2_400, dollarsPer1000Gxu: 2.50) - 6.00) < 0.001)

        // 4. ViewModel profile switching, Today 5h-window floor, total limit values, persistence & reset
        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        #expect(vm.geminiWebCostProfile == .neonTask)
        #expect(vm.geminiWebEffectiveDollarsPer1000Gxu == 2.50)

        vm.geminiWebCostProfile = .neonLow
        #expect(vm.geminiWebEffectiveDollarsPer1000Gxu == 1.50)

        vm.geminiWebCostProfile = .custom
        vm.geminiWebCustomDollarsPer1000Gxu = 3.25
        #expect(vm.geminiWebEffectiveDollarsPer1000Gxu == 3.25)

        // Pick a 5-hour reset time that is always strictly in the future relative to `now`
        // AND whose window start (`resetsAt - 5h`) falls on today's local calendar day at any hour of the day.
        let now = Date()
        let todayStart = Calendar.current.startOfDay(for: now)
        let resetsToday5h = max(now.addingTimeInterval(3600), todayStart.addingTimeInterval(5 * 3600 + 60))
        let live1 = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 25.0, resetsAt: resetsToday5h, remaining: 1800, limit: 2400, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 10.0, resetsAt: now.addingTimeInterval(6 * 86400), remaining: 43_546, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: now
        )
        #expect(live1.fiveHour?.startedToday(now: now) == true)

        let live2 = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 50.0, resetsAt: resetsToday5h, remaining: 1200, limit: 2400, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 11.24, resetsAt: now.addingTimeInterval(6 * 86400), remaining: 42_946, limit: 48_384, windowDuration: 7 * 86400),
            lastUpdated: now
        )
        vm.geminiWebQuota = live1
        vm.recordGeminiWebQuotaSnapshot(live1, at: now)
        vm.geminiWebQuota = live2
        vm.recordGeminiWebQuotaSnapshot(live2, at: now)

        // Ledger recorded 600 GXU delta; because the active 5h window started today (1,200 GXU used), Today reflects >= 1,200 GXU
        #expect(abs(vm.geminiWebTodayCredits - 1_200.0) < 0.001)
        #expect(abs(vm.geminiWebTodayEstimatedCost - (1_200.0 / 1000.0 * 3.25)) < 0.001)
        // 5h pool used = 1,200 GXU @ $3.25/1k = $3.90; total 5h limit = 2,400 GXU @ $3.25/1k = $7.80
        #expect(abs((vm.geminiWebFiveHourEstimatedCost ?? 0) - 3.90) < 0.001)
        #expect(abs((vm.geminiWebFiveHourTotalEstimatedValue ?? 0) - 7.80) < 0.001)

        // Reload in a fresh ViewModel instance using the same isolated UserDefaults suite
        let reloaded = AgyStatsViewModel(userDefaults: isolatedDefaults)
        #expect(reloaded.geminiWebCostProfile == .custom)
        #expect(reloaded.geminiWebCustomDollarsPer1000Gxu == 3.25)
        #expect(abs(reloaded.geminiWebCostLedger.todayCredits() - 600.0) < 0.001)

        // Reset clears tracked deltas and re-anchors
        reloaded.resetGeminiWebCostLedger()
        #expect(reloaded.geminiWebCostLedger.todayCredits() == 0.0)
        #expect(reloaded.geminiWebCostLedger.totalTrackedCredits == 0.0)
    }

    @Test func testGemini4HeliumCatalogPricingPlaceholdersAndRouting() {
        let suiteName = "test-helium-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let tiers: [(String, ModelCostInfo.ModelTier)] = [
            ("Gemini 4 Helium (Minimal)", .low),
            ("Gemini 4 Helium (Low)", .low),
            ("Gemini 4 Helium (Medium)", .medium),
            ("Gemini 4 Helium (High)", .high),
            ("Gemini 4 Helium (XHigh)", .high)
        ]
        for (name, expectedTier) in tiers {
            let model = knownModels.first { $0.name == name }
            #expect(model != nil, "Missing Helium model \(name)")
            #expect(model?.inputPricePerMillion == 1.50)
            #expect(model?.outputPricePerMillion == 7.50)
            #expect(model?.cachedInputPricePerMillion == 0.075)
            #expect(model?.tier == expectedTier)
            #expect(canonicalModelDisplayName(from: name) == "Gemini 4 Helium")
        }

        // GCP Vertex AI 'us' 1.10x multiplier applies automatically
        let heliumHigh = knownModels.first { $0.name == "Gemini 4 Helium (High)" }!
        let gcpQuery = QueryEntry(
            display: "helium test",
            timestamp: Date(),
            workspace: "/tmp",
            conversationMeta: ConversationDbMeta(
                llmCalls: 1,
                totalOutputBytes: 0,
                inputTokens: 1_000_000,
                outputTokens: 1_000_000,
                cachedInputTokens: 1_000_000
            ),
            modelName: "Gemini 4 Helium (High)",
            isGcp: true
        )
        let (_, _, gcpCost) = heliumHigh.estimateTokensAndCost(for: gcpQuery)
        #expect(abs(gcpCost - ((1.50 + 7.50 + 0.075) * 1.10)) < 0.0001)

        // Placeholders verified from live GetUserStatus
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M556") == "Gemini 4 Helium (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M557") == "Gemini 4 Helium (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M558") == "Gemini 4 Helium (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M559") == "Gemini 4 Helium (XHigh)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M427") == "Gemini 4 Carbon (High)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M438") == "Gemini 4 Carbon (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M667") == "Orchestrator (Carbon)")
        // Existing test contract preserved
        #expect(AgyStatsService.cleanAndMapModelName("MODEL_PLACEHOLDER_M437") == "Gemini 4 Carbon (High)")

        // String pattern mappings
        #expect(AgyStatsService.cleanAndMapModelName("gemini-4-helium") == "Gemini 4 Helium (High)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-helium-xhigh") == "Gemini 4 Helium (XHigh)")
        #expect(AgyStatsService.cleanAndMapModelName("gemini-helium-minimal") == "Gemini 4 Helium (Minimal)")
        #expect(AgyStatsService.cleanAndMapModelName("helium-low") == "Gemini 4 Helium (Low)")
        #expect(AgyStatsService.cleanAndMapModelName("helium-medium") == "Gemini 4 Helium (Medium)")
        #expect(AgyStatsService.cleanAndMapModelName("helium") == "Gemini 4 Helium (High)")

        // Pre-Sep 2026 date validity fallback
        let aug = Date(timeIntervalSince1970: 1_785_542_400) // 2026-08-01 UTC
        let sep = Date(timeIntervalSince1970: 1_788_307_200) // 2026-09-02 UTC
        #expect(AgyStatsService.enforceDateModelValidity(modelName: "Gemini 4 Helium (High)", date: aug.addingTimeInterval(-86_400), aug2026: aug, sep2026: sep) == "Gemini 3.6 Flash (High)")
        #expect(AgyStatsService.enforceDateModelValidity(modelName: "Gemini 4 Helium (High)", date: sep.addingTimeInterval(-86_400), aug2026: aug, sep2026: sep) == "Gemini 3.7 Flash (High)")
        #expect(AgyStatsService.enforceDateModelValidity(modelName: "Gemini 4 Helium (High)", date: sep.addingTimeInterval(86_400), aug2026: aug, sep2026: sep) == "Gemini 4 Helium (High)")

        // Quota summary, OverviewTabView helper & ViewModel routing
        let heliumGroup = AgyQuotaGroup(
            displayName: "Gemini Helium",
            buckets: [AgyQuotaBucket(bucketId: "h_5h", displayName: "5-Hour", remainingFraction: 0.72)]
        )
        let quota = AgyQuotaInfo(email: "sam@gmail.com", plan: "Pro", groups: [heliumGroup])
        #expect(quota.compactQuotaSummary == "Helium 72%")
        #expect(OverviewTabView.isGeminiQuotaGroup("Gemini Helium") == true)

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        var stats = AgyUsageStats.empty
        stats.quotaInfo = quota
        stats.recentQueries = [QueryEntry(display: "hi", timestamp: Date(), workspace: "/tmp", modelName: "Gemini 4 Helium (High)")]
        vm.stats = stats
        #expect(vm.getGroup(matchingModelName: "Gemini 4 Helium (High)")?.displayName == "Gemini Helium")
        #expect(vm.activeModelDisplayName == "Gemini 4 Helium (High)")
    }

    @Test func testGeminiWebDailyTrendsResetHandlingPoolResizeAndExhaustion() throws {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = Date(timeIntervalSince1970: 1_796_774_400) // 2026-12-09 00:00:00 UTC
        let day1Noon = day1.addingTimeInterval(12 * 3600)
        let day2 = day1.addingTimeInterval(86_400)
        let wkReset1 = day1.addingTimeInterval(5 * 86_400)
        let wkReset2 = wkReset1.addingTimeInterval(7 * 86_400)

        // 1. Legacy JSON without new fields decodes seamlessly preserving history
        let legacyJSON = """
        {
          "lastAccountKey": "sam@gmail.com",
          "lastPoolKey": "weekly",
          "lastRemainingCredits": 40000,
          "lastUsedCredits": 8384,
          "totalTrackedCredits": 3200,
          "dailyCreditsByDayKey": {"2026-12-08": 1200, "2026-12-09": 2000},
          "sampleCount": 12
        }
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(GeminiWebCostLedger.self, from: legacyJSON)
        #expect(decodedLegacy.dailyCreditsByDayKey["2026-12-08"] == 1200)
        #expect(decodedLegacy.dailyCreditsByDayKey["2026-12-09"] == 2000)
        #expect(decodedLegacy.lastKnownWeeklyLimit == nil)
        #expect(decodedLegacy.sameDayFloorByDayKey.isEmpty)

        // 2. Pool resize guard (48,384 -> 19,200 GXU) avoids phantom burn spike
        var ledger = GeminiWebCostLedger.empty
        let snapInitial = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 25.0, resetsAt: day1Noon.addingTimeInterval(3 * 3600), remaining: 1800, limit: nil, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 10.0, resetsAt: wkReset1, remaining: 43_546, limit: nil, windowDuration: 7 * 86_400),
            lastUpdated: day1Noon
        )
        #expect(ledger.recordSnapshot(snapInitial, at: day1Noon, calendar: utcCal) == 0.0)
        #expect(ledger.lastKnownFiveHourLimit == 2400.0)
        #expect(ledger.lastKnownWeeklyLimit == 48_384.0)
        // Same-day 5h floor persisted (600 GXU) even though delta was 0 on initial anchor
        #expect(abs(ledger.effectiveTodayCredits(now: day1Noon, calendar: utcCal) - 600.0) < 0.001)
        #expect(ledger.todayCredits(now: day1Noon, calendar: utcCal) == 0.0)

        // Google resizes weekly pool from ~48,384 to ~19,200 while user actually used ~300 extra GXU (4,838 -> 5,138)
        let snapResized = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 100.0, resetsAt: day1Noon.addingTimeInterval(3 * 3600), remaining: 0, limit: nil, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 26.7604, resetsAt: wkReset1, remaining: 14_062, limit: nil, windowDuration: 7 * 86_400),
            lastUpdated: day1Noon.addingTimeInterval(600)
        )
        let resizeDelta = ledger.recordSnapshot(snapResized, at: day1Noon.addingTimeInterval(600), calendar: utcCal)
        // Must NOT log a ~29,484 GXU phantom spike!
        #expect(resizeDelta < 1000.0)
        // 100% exhaustion on 5h window survives via lastKnownFiveHourLimit (2400 GXU)
        #expect(snapResized.fiveHour?.usedCredits(fallbackLimit: ledger.lastKnownFiveHourLimit) == 2400.0)
        #expect(abs(ledger.effectiveTodayCredits(now: day1Noon, calendar: utcCal) - 2400.0) < 0.001)

        // 3. Mid-day 5h window reset preserves the 2,400 GXU same-day floor!
        let snap5hReset = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 5.0, resetsAt: day1Noon.addingTimeInterval(5 * 3600 + 600), remaining: 2280, limit: nil, windowDuration: 5 * 3600),
            weekly: GeminiWebWindowQuota(percentUsed: 27.0, resetsAt: wkReset1, remaining: 14_016, limit: nil, windowDuration: 7 * 86_400),
            lastUpdated: day1Noon.addingTimeInterval(900)
        )
        _ = ledger.recordSnapshot(snap5hReset, at: day1Noon.addingTimeInterval(900), calendar: utcCal)
        #expect(ledger.effectiveTodayCredits(now: day1Noon, calendar: utcCal) >= 2400.0)

        // 4. Mid-day weekly reset on day 2 accumulates post-reset burn cleanly on top of earlier burn
        let d2Mid = day2.addingTimeInterval(6 * 3600)
        let snapD2Pre = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            weekly: GeminiWebWindowQuota(percentUsed: 30.0, resetsAt: wkReset1, remaining: 13_440, limit: nil, windowDuration: 7 * 86_400),
            lastUpdated: d2Mid
        )
        let d2Delta1 = ledger.recordSnapshot(snapD2Pre, at: d2Mid, calendar: utcCal)
        let snapD2Post = GeminiWebQuotaInfo(
            accountEmail: "sam@gmail.com",
            planName: "Gemini Pro",
            weekly: GeminiWebWindowQuota(percentUsed: 10.0, resetsAt: wkReset2, remaining: 17_280, limit: nil, windowDuration: 7 * 86_400),
            lastUpdated: d2Mid.addingTimeInterval(1800)
        )
        let d2Delta2 = ledger.recordSnapshot(snapD2Post, at: d2Mid.addingTimeInterval(1800), calendar: utcCal)
        #expect(abs(d2Delta2 - 1920.0) < 1.0)
        #expect(abs(ledger.todayCredits(now: d2Mid, calendar: utcCal) - (d2Delta1 + d2Delta2)) < 0.01)

        // 5. dailyBuckets zero-fills and dynamically recomputes USD when rate changes
        let buckets3d = ledger.dailyBuckets(days: 3, dollarsPer1000Gxu: 2.50, now: d2Mid, calendar: utcCal)
        let buckets3dLow = ledger.dailyBuckets(days: 3, dollarsPer1000Gxu: 1.50, now: d2Mid, calendar: utcCal)
        #expect(buckets3d.count == 3)
        #expect(buckets3d[0].credits == 0.0) // 2026-12-08 zero-filled
        #expect(buckets3d[1].credits >= 2400.0) // 2026-12-09 preserved floor
        #expect(abs(buckets3d[2].estimatedCost - (buckets3d[2].credits / 1000.0 * 2.50)) < 0.001)
        #expect(abs(buckets3dLow[2].estimatedCost - (buckets3dLow[2].credits / 1000.0 * 1.50)) < 0.001)

        let buckets7d = ledger.dailyBuckets(days: 7, dollarsPer1000Gxu: 2.50, now: d2Mid, calendar: utcCal)
        #expect(buckets7d.count == 7)
        let buckets30d = ledger.dailyBuckets(days: 30, dollarsPer1000Gxu: 2.50, now: d2Mid, calendar: utcCal)
        #expect(buckets30d.count == 30)
        let bucketsSince = ledger.dailyBuckets(days: nil, sinceDate: day1, dollarsPer1000Gxu: 2.50, now: d2Mid, calendar: utcCal)
        #expect(bucketsSince.count == 2)
        let bucketsAll = ledger.dailyBuckets(days: nil, sinceDate: nil, dollarsPer1000Gxu: 2.50, now: d2Mid, calendar: utcCal)
        #expect(bucketsAll.count == 7)
    }

    @Test func testViewModelSummaryCacheInvalidation() {
        let suiteName = "test-vm-cache-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        vm.activeConsumerEmail = "primary@acme.io"
        var stats = AgyUsageStats.empty
        stats.discoveredConsumerEmails = ["primary@acme.io", "secondary@acme.io"]
        stats.accountCostTotals = ["primary@acme.io": 5.0, "secondary@acme.io": 3.0]
        stats.accountTodayTotals = ["primary@acme.io": 2.0, "secondary@acme.io": 1.0]
        stats.gcpTotalCost = 10.0
        stats.gcpSpendEntries = [GcpSpendEntry(timestamp: Date().timeIntervalSince1970 - 60, cost: 10.0)]
        vm.stats = stats

        #expect(vm.subscriptionAccountSummaries.count == 2)
        vm.setAccountHidden(true, for: "secondary@acme.io")
        #expect(vm.subscriptionAccountSummaries.count == 1)
        #expect(vm.allKnownSubscriptionAccountSummaries.count == 2)
        #expect(!vm.primaryAccountTabs.contains(where: { $0.id == "sub:secondary@acme.io" }))

        vm.setAccountHidden(false, for: "secondary@acme.io")
        #expect(vm.subscriptionAccountSummaries.count == 2)
        #expect(vm.primaryAccountTabs.contains(where: { $0.id == "sub:secondary@acme.io" }))

        // GCP credit pool cache invalidation
        vm.gcpCreditPool = 100.0
        #expect(vm.gcpCostSinceBaseline == 0.0)
        vm.stats.gcpSpendEntries.append(GcpSpendEntry(timestamp: Date().timeIntervalSince1970 + 10, cost: 4.50))
        #expect(abs(vm.gcpCostSinceBaseline - 4.50) < 0.0001)

        // Per-account credit pool cache invalidation
        vm.setAccountCreditPool(50.0, for: "primary@acme.io")
        #expect(vm.accountCostSinceBaseline(for: "primary@acme.io") == 0.0)
        vm.stats.consumerSpendEntries.append(AccountSpendEntry(email: "primary@acme.io", timestamp: Date().timeIntervalSince1970 + 10, cost: 2.25))
        #expect(abs(vm.accountCostSinceBaseline(for: "primary@acme.io") - 2.25) < 0.0001)
    }

    @Test func testFastRFC3339ParserParity() {
        let isoStd = ISO8601DateFormatter()
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let samples = [
            "2026-12-18T19:30:00Z",
            "2026-12-18T19:30:00.123Z",
            "2026-12-18T19:30:00.123456Z",
            "2026-12-18T14:00:00+05:30",
            "2026-12-18T11:30:00-08:00"
        ]
        for s in samples {
            let expected = isoFrac.date(from: s) ?? isoStd.date(from: s)
            let actual = AgyQuotaInfo.parseResetTime(s)
            #expect(expected != nil && actual != nil, "Failed to parse \(s)")
            #expect(abs(actual!.timeIntervalSince1970 - expected!.timeIntervalSince1970) < 0.001)
        }
        // Epoch seconds & milliseconds
        #expect(AgyQuotaInfo.parseResetTime("1797622200")?.timeIntervalSince1970 == 1_797_622_200.0)
        #expect(AgyQuotaInfo.parseResetTime("1797622200000")?.timeIntervalSince1970 == 1_797_622_200.0)
    }

    @Test func testAgyQuotaOrderedSchemesFallback() {
        #expect(AgyQuotaService.orderedSchemes(forPort: 54399) == ["http", "https"])
        #expect(AgyQuotaService.orderedSchemes(forPort: 54399, preferred: "https") == ["https", "http"])
        #expect(
            AgyQuotaService.orderedSchemes(
                forPort: 54399,
                preferred: "http",
                portSchemes: [54399: "https"]
            ) == ["https", "http"]
        )
        #expect(
            AgyQuotaService.orderedSchemes(
                forPort: 54877,
                preferred: "https",
                portSchemes: [54877: "http"]
            ) == ["http", "https"]
        )
    }

    @Test func testMuseSessionCookieDetectionAndBrowserStorePersistence() {
        #expect(MuseQuotaService.hasMuseSessionCookie("datr=abc; hatch_sess=valid_token; wd=1440x900") == true)
        #expect(MuseQuotaService.hasMuseSessionCookie("datr=abc; hatch_native_auth_csrf=xyz; hatch_native_auth_state=123") == false)
        #expect(MuseQuotaService.hasMuseSessionCookie("hatch_sess=; datr=abc") == false)
        #expect(MuseQuotaService.hasMuseSessionCookie("") == false)

        let suiteName = "test-muse-store-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        #expect(MuseQuotaService.loadBrowserStore(userDefaults: isolatedDefaults) == nil)
        MuseQuotaService.saveBrowserStore("brave/Default", userDefaults: isolatedDefaults)
        #expect(MuseQuotaService.loadBrowserStore(userDefaults: isolatedDefaults) == "brave/Default")
        MuseQuotaService.saveBrowserStore("   ", userDefaults: isolatedDefaults)
        #expect(MuseQuotaService.loadBrowserStore(userDefaults: isolatedDefaults) == nil)
    }

    @Test func testMuseResilientDiscoveryScopedCookiesAndFlightParsing() {
        // 1. Tail-first scan ordering puts late app chunks (e.g. index 113/120) at the very front with zero 96-chunk cap
        let manyPaths = (0..<125).map { "/_next/static/immutable/chunks/chunk-\($0).js" }
        let ordered = MuseQuotaService.prioritizedScanOrder(manyPaths)
        #expect(ordered.count == 125)
        #expect(ordered.first == "/_next/static/immutable/chunks/chunk-124.js")
        #expect(ordered.last == "/_next/static/immutable/chunks/chunk-0.js")

        // 2. Subdirectory chunk path extraction
        let subHtml = """
        <script src="/_next/static/immutable/chunks/2jmgcmyhq1qdh.js"></script>
        <script src="/_next/static/chunks/app/subscriptions/page-abc.js"></script>
        """
        #expect(MuseQuotaService.extractChunkPaths(from: subHtml) == [
            "/_next/static/immutable/chunks/2jmgcmyhq1qdh.js",
            "/_next/static/chunks/app/subscriptions/page-abc.js"
        ])

        // 3. Action candidates: exact fetchSubscriptionAction prioritized ahead of fallback subscription/usage actions
        let multiActionsJS = """
        let a=(0,b.createServerReference)("1111111111111111111111111111111111111111",b.callServer,void 0,b.findSourceMapURL,"getSubscriptionUsageAction");
        let c=(0,b.createServerReference)('40c985ea28ddf1a46e03882544f090568fddef8571',b.callServer,void 0,b.findSourceMapURL,'fetchSubscriptionAction');
        """
        let candidates = MuseQuotaService.extractActionCandidates(from: multiActionsJS)
        #expect(candidates.count == 2)
        #expect(candidates[0].id == "40c985ea28ddf1a46e03882544f090568fddef8571")
        #expect(candidates[0].isExactMatch == true)
        #expect(candidates[1].id == "1111111111111111111111111111111111111111")
        #expect(candidates[1].isExactMatch == false)

        // 4. Lazy module loaders: handles both await x.A(id) and .A(id).then(...) variants
        let lazyJS = """
        let{HatchSettingsDialogContent:b}=await a.A(862035);
        a.A(434304).then(({preloadHatchSettingsData:a})=>a());
        a.A(94662).then(a=>({HatchPreShellSettingsDialog:a.HatchCvmReplacementSettingsDialog}));
        ,862035,a=>{a.v(b=>Promise.all(["static/immutable/chunks/237lm0-il.js"].map(b=>a.l(b))))}
        ,434304,a=>{a.v(b=>Promise.all(["static/immutable/chunks/2k15wo_12g5oq.js"].map(b=>a.l(b))))}
        """
        let modIDs = MuseQuotaService.extractRelevantLazyModuleIDs(from: lazyJS)
        #expect(modIDs.contains("862035"))
        #expect(modIDs.contains("434304"))
        #expect(modIDs.contains("94662"))
        let chunkMap = MuseQuotaService.extractAllModuleChunkMappings(from: lazyJS)
        #expect(chunkMap["862035"] == ["/_next/static/immutable/chunks/237lm0-il.js"])
        #expect(chunkMap["434304"] == ["/_next/static/immutable/chunks/2k15wo_12g5oq.js"])

        // 5. Rediscovery triggers on 400/404/405/409/422/500/200 but NEVER on 401/403/auth redirect
        #expect(MuseQuotaService.needsActionRediscovery(status: 409) == true)
        #expect(MuseQuotaService.needsActionRediscovery(status: 500, body: "Failed to find Server Action") == true)
        #expect(MuseQuotaService.needsActionRediscovery(status: 200, body: "0:E{\"message\":\"stale\"}") == true)
        #expect(MuseQuotaService.needsActionRediscovery(status: 401) == false)
        #expect(MuseQuotaService.needsActionRediscovery(status: 403) == false)
        #expect(MuseQuotaService.needsActionRediscovery(status: 302, location: "https://auth.muse.ai/login") == false)

        // 6. Strict RFC 6265 cookie scoping rejects auth.muse.ai and lets host-only override wildcard
        let cookieJSON = Data("""
        [
          {"name":"hatch_sess","value":"wildcard_old","domain":".muse.ai","path":"/"},
          {"name":"hatch_sess","value":"host_fresh","domain":"muse.ai","path":"/"},
          {"name":"hatch_sess","value":"auth_subdomain","domain":"auth.muse.ai","path":"/"},
          {"name":"datr","value":"d123","domain":".muse.ai","path":"/"},
          {"name":"other","value":"ignored","domain":"example.com","path":"/"}
        ]
        """.utf8)
        let scoped = MuseQuotaService.buildScopedCookieHeader(fromJSON: cookieJSON, requestPath: "/")
        #expect(scoped == "hatch_sess=host_fresh; datr=d123")

        // 7. Safe redirect guard
        #expect(MuseQuotaService.isSafeSameOriginRedirect(URL(string: "https://muse.ai/chat")!) == true)
        #expect(MuseQuotaService.isSafeSameOriginRedirect(URL(string: "https://muse.ai/login")!) == false)
        #expect(MuseQuotaService.isSafeSameOriginRedirect(URL(string: "https://auth.muse.ai/oauth")!) == false)
        #expect(MuseQuotaService.isSafeSameOriginRedirect(URL(string: "https://www.facebook.com/")!) == false)

        // 8. Resilient Flight response parsing (ms epoch + string percentUsed + nested data)
        let msFlight = """
        1:{"data":{"subscription":{"subscriptionType":"PRO","tier":{"name":"Muse Pro"},"usage":{"percentUsed":"14.5","resetsAt":1798650421000,"quotaStatus":"SUFFICIENT"}}}}
        """
        let now = Date(timeIntervalSince1970: 1798045621)
        let parsed = MuseQuotaService.parseFlightResponse(msFlight, now: now)
        #expect(parsed != nil)
        #expect(parsed?.planName == "Muse Pro")
        #expect(parsed?.percentUsed == 14.5)
        #expect(parsed?.resetsAt?.timeIntervalSince1970 == 1798650421.0)

        let failedFlight = #"1:{"success":false,"error":"Unauthorized"}"#
        #expect(MuseQuotaService.parseFlightResponse(failedFlight, now: now) == nil)
    }

    @Test func testGeminiWebMultiAccountPersistenceAndSwitching() {
        let now = Date()
        #expect(GeminiWebQuotaService.authUserPrefix(nil) == "")
        #expect(GeminiWebQuotaService.authUserPrefix(0) == "/u/0")
        #expect(GeminiWebQuotaService.authUserPrefix(2) == "/u/2")

        let acct0 = GeminiWebQuotaInfo(
            accountEmail: "primary@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 8, resetsAt: now.addingTimeInterval(3600), remaining: 2210, limit: 2400, windowDuration: 18000),
            weekly: GeminiWebWindowQuota(percentUsed: 80, resetsAt: now.addingTimeInterval(86400), remaining: 3790, limit: 19196, windowDuration: 604800),
            lastUpdated: now,
            authUserIndex: 0
        )
        let acct1 = GeminiWebQuotaInfo(
            accountEmail: "secondary@gmail.com",
            planName: "Gemini Pro",
            fiveHour: GeminiWebWindowQuota(percentUsed: 40, resetsAt: now.addingTimeInterval(3600), remaining: 1440, limit: 2400, windowDuration: 18000),
            weekly: GeminiWebWindowQuota(percentUsed: 4.5, resetsAt: now.addingTimeInterval(86400), remaining: 46219, limit: 48384, windowDuration: 604800),
            lastUpdated: now,
            authUserIndex: 1
        )
        #expect(acct0.usageURL == "https://gemini.google.com/u/0/usage")
        #expect(acct1.usageURL == "https://gemini.google.com/u/1/usage")
        #expect(acct0.normalizedForCurrentTime(now: now).authUserIndex == 0)
        #expect(acct1.shortAccountLabel == "secondary")

        let suiteName = "test-gw-multi-\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        // Legacy single-account fallback
        GeminiWebQuotaService.savePersistedQuota(acct0, userDefaults: isolatedDefaults)
        #expect(GeminiWebQuotaService.loadPersistedAccounts(userDefaults: isolatedDefaults, now: now).count == 1)

        // Multi-account save/load preserves order
        GeminiWebQuotaService.savePersistedAccounts([acct1, acct0], userDefaults: isolatedDefaults)
        let loaded = GeminiWebQuotaService.loadPersistedAccounts(userDefaults: isolatedDefaults, now: now)
        #expect(loaded.count == 2)
        #expect(loaded[0].accountEmail == "primary@gmail.com")
        #expect(loaded[1].accountEmail == "secondary@gmail.com")

        // ViewModel switches quota AND isolates per-account ledgers cleanly
        let vm = AgyStatsViewModel(userDefaults: isolatedDefaults)
        #expect(vm.geminiWebAccounts.count == 2)
        #expect(vm.geminiWebQuota?.accountEmail == "primary@gmail.com")

        _ = vm.recordGeminiWebQuotaSnapshot(acct0, at: now)
        _ = vm.recordGeminiWebQuotaSnapshot(acct1, at: now)
        vm.selectGeminiWebAccount(acct1.accountKey)
        #expect(vm.geminiWebQuota?.accountEmail == "secondary@gmail.com")
        #expect(vm.geminiWebCostLedger.lastAccountKey == acct1.accountKey)
        vm.selectGeminiWebAccount(acct0.accountKey)
        #expect(vm.geminiWebQuota?.accountEmail == "primary@gmail.com")
        #expect(vm.geminiWebCostLedger.lastAccountKey == acct0.accountKey)

        // Separate popover tabs for each Gemini Web account + legacy ID migration
        let gwTabs = vm.primaryAccountTabs.filter {
            if case .geminiWeb = $0 { return true }
            return false
        }
        #expect(gwTabs.count == 2)
        #expect(gwTabs[0].id == "gemini-web:primary@gmail.com")
        #expect(gwTabs[1].id == "gemini-web:secondary@gmail.com")
        #expect(OverviewTabView.resolveSelectedTabId(
            storedId: "gemini-web",
            primaryTabs: vm.primaryAccountTabs,
            overflowSubscriptions: []
        ) == "gemini-web:primary@gmail.com")

        // Turning off 'All' and 'GCP' never leaves a phantom 'All' tab
        vm.showGcpTab = false
        vm.showAllAccountTab = false
        #expect(!vm.primaryAccountTabs.contains(where: { $0.id == "all" }))
        #expect(OverviewTabView.resolveSelectedTabId(
            storedId: "all",
            primaryTabs: vm.primaryAccountTabs,
            overflowSubscriptions: []
        ) == vm.primaryAccountTabs.first?.id)

        // Dual Gemini Web menu bar slots produce distinct account tags ('P' and 'S')
        let topSlot = vm.resolveCompactSlot(.geminiWebWeekly, now: now, geminiWebAccountKey: acct0.accountKey)
        let bottomSlot = vm.resolveCompactSlot(.geminiWebWeekly, now: now, geminiWebAccountKey: acct1.accountKey)
        #expect(topSlot?.accountTag == "P")
        #expect(bottomSlot?.accountTag == "S")
        #expect(abs((topSlot?.displayPercent ?? 0) - 20.0) < 0.01)
        #expect(abs((bottomSlot?.displayPercent ?? 0) - 95.5) < 0.01)
        let glyphs = AgyMenuBarRenderer.resolveCompactRowGlyphs(for: [topSlot!, bottomSlot!])
        #expect(glyphs == [.text("P"), .text("S")])
    }
}



