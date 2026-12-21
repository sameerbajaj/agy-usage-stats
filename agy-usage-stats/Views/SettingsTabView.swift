//
//  SettingsTabView.swift
//  agy-usage-stats
//

import SwiftUI
import AppKit

struct SettingsTabView: View {
    private enum SettingsSection: String, CaseIterable, Identifiable {
        case menuBar = "Menu Bar"
        case accounts = "Accounts"
        case general = "General"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .menuBar: return "menubar.rectangle"
            case .accounts: return "person.2"
            case .general: return "slider.horizontal.3"
            }
        }
    }

    @Bindable var viewModel: AgyStatsViewModel
    var onBack: (() -> Void)? = nil
    @Environment(\.colorScheme) var colorScheme

    @State private var selectedSection: SettingsSection = .menuBar
    @State private var isEditingDir = false
    @State private var tempDir = ""
    @State private var isEditingMuseCookie = false
    @State private var draftMuseCookie = ""
    @State private var isEditingGeminiWebCookie = false
    @State private var draftGeminiWebCookie = ""
    @State private var showGeminiWebAdvanced = false

    private var theme: ThemeColors { ThemeColors.colors(for: viewModel.selectedTheme, colorScheme: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            if let onBack {
                HStack {
                    Button(action: onBack) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Back")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(theme.surfaceSecondary))
                        .overlay(Capsule().stroke(theme.cardStroke, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text("SETTINGS")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(theme.surfacePrimary)

                settingsDivider
            }

            subTabStrip

            settingsDivider

            if selectedSection == .menuBar {
                pinnedMenuBarPreviewStrip
                settingsDivider
            }

            ScrollView {
                VStack(spacing: 12) {
                    switch selectedSection {
                    case .menuBar:
                        menuBarTabContent
                    case .accounts:
                        accountsTabContent
                    case .general:
                        generalTabContent
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .background(theme.surfacePrimary)
        }
        .background(theme.surfacePrimary)
    }

    // MARK: - Sub-Tab Strip

    private var subTabStrip: some View {
        HStack(spacing: 2) {
            ForEach(SettingsSection.allCases) { section in
                let isSelected = (selectedSection == section)
                Button {
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
                        selectedSection = section
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: section.icon)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isSelected ? theme.geminiAccent : theme.textTertiary)
                        Text(section.rawValue)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isSelected ? theme.cardFillHovered : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isSelected ? theme.cardStroke : Color.clear, lineWidth: 0.75)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.surfaceSecondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(theme.cardStroke.opacity(0.65), lineWidth: 0.75)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.surfacePrimary)
    }

    // MARK: - Pinned Live Menu Bar Preview

    private var pinnedMenuBarPreviewStrip: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill(theme.costGreen)
                    .frame(width: 5, height: 5)
                Text("LIVE PREVIEW")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.textSecondary)
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Image(nsImage: viewModel.makeMenuBarImage())
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(colorScheme == .dark ? 0.50 : 0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.22), lineWidth: 0.75)
                    )
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(theme.surfaceSecondary.opacity(0.65))
    }

    // MARK: - Reusable Compact Building Blocks

    private var settingsDivider: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(height: 1)
    }

    private func settingsCard<Content: View>(
        title: String,
        trailing: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        settingsCard(title: title, trailingContent: {
            if let trailing {
                Text(trailing)
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.textTertiary)
            }
        }, content: content)
    }

    private func settingsCard<Content: View, TrailingContent: View>(
        title: String,
        @ViewBuilder trailingContent: () -> TrailingContent,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                trailingContent()
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .themedCardStyle(theme: theme)
        }
    }

    private func settingsRow<Control: View>(
        _ title: String,
        subtitle: String? = nil,
        subtitleColor: Color? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary.opacity(0.9))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 8.5, weight: .regular))
                        .foregroundStyle(subtitleColor ?? theme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            control()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Tab 1: Menu Bar

    @ViewBuilder
    private var menuBarTabContent: some View {
        settingsCard(title: "LAYOUT") {
            settingsRow("Style") {
                layoutStyleSegmentedPicker
            }

            if viewModel.menuBarLayoutStyle != .classicRings {
                if viewModel.menuBarLayoutStyle == .compactStacked {
                    settingsDivider
                    settingsRow("Details") {
                        Picker("", selection: $viewModel.compactMenuBarDetail) {
                            ForEach(CompactMenuBarDetail.allCases) { detail in
                                Text(detail.rawValue).tag(detail)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    settingsDivider
                    settingsRow("Row Icons") {
                        Toggle("", isOn: $viewModel.showMenuBarRowIcons.animation(.easeInOut(duration: 0.15)))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }

                    if viewModel.showMenuBarRowIcons && viewModel.usesMuseInCompactBars {
                        settingsDivider
                        settingsRow("Muse Icon") {
                            Picker("", selection: $viewModel.museMenuBarIconStyle) {
                                ForEach(MuseMenuBarIconStyle.allCases) { icon in
                                    Text(icon.rawValue).tag(icon)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }
                }
            } else {
                settingsDivider
                settingsRow("Show AGY %") {
                    Toggle("", isOn: $viewModel.showModelUsageInIcon.animation(.easeInOut(duration: 0.15)))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                if viewModel.showModelUsageInIcon {
                    settingsDivider
                    settingsRow("Tracked Model") {
                        Picker("", selection: $viewModel.selectedModelForIcon) {
                            ForEach(IconModelSelection.primaryCases) { sel in
                                Text(sel.rawValue).tag(sel)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    settingsDivider
                    settingsRow("% Window") {
                        Picker("", selection: $viewModel.iconQuotaLimitTarget) {
                            ForEach(IconQuotaLimitTarget.allCases) { sel in
                                Text(sel.rawValue).tag(sel)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    settingsDivider
                    settingsRow("Ring Window") {
                        Picker("", selection: $viewModel.iconCircleFillMetric) {
                            ForEach(IconCircleFillMetric.allCases) { sel in
                                Text(sel.rawValue).tag(sel)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }

                settingsDivider
                settingsRow("Show Muse Ring") {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { viewModel.showMuseTracking && viewModel.showMuseInMenuBar },
                            set: { enabled in
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    if enabled && !viewModel.showMuseTracking {
                                        viewModel.showMuseTracking = true
                                    }
                                    viewModel.showMuseInMenuBar = enabled
                                }
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }

                if viewModel.showMuseTracking && viewModel.showMuseInMenuBar {
                    settingsDivider
                    settingsRow("Muse Format") {
                        Picker("", selection: $viewModel.museMenuBarDisplayStyle) {
                            ForEach(MuseMenuBarDisplayStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    settingsDivider
                    settingsRow("Muse Icon") {
                        Picker("", selection: $viewModel.museMenuBarIconStyle) {
                            ForEach(MuseMenuBarIconStyle.allCases) { icon in
                                Text(icon.rawValue).tag(icon)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }
            }
        }

        if viewModel.menuBarLayoutStyle != .classicRings {
            settingsCard(title: "BARS", trailingContent: {
                if viewModel.compactBottomSlot != .none {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            viewModel.swapCompactSlots()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text("Swap")
                                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(theme.linkBlue)
                    }
                    .buttonStyle(.plain)
                    .help("Swap Top and Bottom bars")
                }
            }) {
                barPresetPickerStrip
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)

                settingsDivider
                let topSlotSubtitle: String? = {
                    if viewModel.compactTopSlot == .museWeekly && viewModel.museQuota == nil {
                        return "Connect Muse in Accounts tab"
                    }
                    let gw = viewModel.geminiWebQuota(forAccountKey: viewModel.compactTopGeminiWebAccountKey)?.normalizedForCurrentTime()
                    if viewModel.compactTopSlot == .geminiWebFiveHour && gw?.fiveHour == nil {
                        return "Connect Gemini Web in Accounts tab"
                    }
                    if viewModel.compactTopSlot == .geminiWebWeekly && gw?.weekly == nil {
                        return "Connect Gemini Web in Accounts tab"
                    }
                    return nil
                }()
                settingsRow(
                    "Top Bar",
                    subtitle: topSlotSubtitle,
                    subtitleColor: theme.textTertiary
                ) {
                    Picker(
                        "",
                        selection: Binding(
                            get: { viewModel.compactTopSlot },
                            set: { newSlot in
                                viewModel.compactTopSlot = newSlot
                                if newSlot == .museWeekly && !viewModel.showMuseTracking {
                                    viewModel.showMuseTracking = true
                                }
                                if (newSlot == .geminiWebFiveHour || newSlot == .geminiWebWeekly) && !viewModel.showGeminiWebTracking {
                                    viewModel.showGeminiWebTracking = true
                                }
                            }
                        )
                    ) {
                        ForEach(MenuBarSlotSource.topSlotCases) { src in
                            Text(src.rawValue).tag(src)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                }

                if (viewModel.compactTopSlot == .geminiWebFiveHour || viewModel.compactTopSlot == .geminiWebWeekly)
                    && viewModel.geminiWebAccounts.count > 1 {
                    settingsDivider
                    settingsRow("Top Account") {
                        Picker(
                            "",
                            selection: Binding(
                                get: {
                                    let current = viewModel.compactTopGeminiWebAccountKey
                                    return current.isEmpty
                                        ? (viewModel.geminiWebAccounts.first?.accountKey ?? "")
                                        : current
                                },
                                set: { viewModel.compactTopGeminiWebAccountKey = $0 }
                            )
                        ) {
                            ForEach(viewModel.geminiWebAccounts, id: \.accountKey) { acct in
                                Text(acct.shortAccountLabel).tag(acct.accountKey)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                    .padding(.leading, 8)
                }

                settingsDivider
                let bottomSlotSubtitle: String? = {
                    if viewModel.compactBottomSlot == .museWeekly && viewModel.museQuota == nil {
                        return "Connect Muse in Accounts tab"
                    }
                    let gw = viewModel.geminiWebQuota(forAccountKey: viewModel.compactBottomGeminiWebAccountKey)?.normalizedForCurrentTime()
                    if viewModel.compactBottomSlot == .geminiWebFiveHour && gw?.fiveHour == nil {
                        return "Connect Gemini Web in Accounts tab"
                    }
                    if viewModel.compactBottomSlot == .geminiWebWeekly && gw?.weekly == nil {
                        return "Connect Gemini Web in Accounts tab"
                    }
                    return nil
                }()
                settingsRow(
                    "Bottom Bar",
                    subtitle: bottomSlotSubtitle,
                    subtitleColor: theme.textTertiary
                ) {
                    Picker(
                        "",
                        selection: Binding(
                            get: { viewModel.compactBottomSlot },
                            set: { newSlot in
                                viewModel.compactBottomSlot = newSlot
                                if newSlot == .museWeekly && !viewModel.showMuseTracking {
                                    viewModel.showMuseTracking = true
                                }
                                if (newSlot == .geminiWebFiveHour || newSlot == .geminiWebWeekly) && !viewModel.showGeminiWebTracking {
                                    viewModel.showGeminiWebTracking = true
                                }
                            }
                        )
                    ) {
                        ForEach(MenuBarSlotSource.bottomSlotCases) { src in
                            Text(src.rawValue).tag(src)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                }

                if (viewModel.compactBottomSlot == .geminiWebFiveHour || viewModel.compactBottomSlot == .geminiWebWeekly)
                    && viewModel.geminiWebAccounts.count > 1 {
                    settingsDivider
                    settingsRow("Bottom Account") {
                        Picker(
                            "",
                            selection: Binding(
                                get: {
                                    let current = viewModel.compactBottomGeminiWebAccountKey
                                    return current.isEmpty
                                        ? (viewModel.geminiWebAccounts.first?.accountKey ?? "")
                                        : current
                                },
                                set: { viewModel.compactBottomGeminiWebAccountKey = $0 }
                            )
                        ) {
                            ForEach(viewModel.geminiWebAccounts, id: \.accountKey) { acct in
                                Text(acct.shortAccountLabel).tag(acct.accountKey)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                    .padding(.leading, 8)
                }
            }
        }

        settingsCard(title: "INDICATORS") {
            settingsRow("Pace Marker", subtitle: "Steady linear pace tick") {
                Toggle("", isOn: $viewModel.showMenuBarPaceIndicator.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            settingsDivider
            settingsRow("Color by Pacing", subtitle: "Green on pace, amber/red behind") {
                Toggle("", isOn: $viewModel.colorMenuBarByPacing.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            settingsDivider
            settingsRow("Spend Badge") {
                Toggle("", isOn: $viewModel.showMenuBarSpend.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            if viewModel.showMenuBarSpend {
                settingsDivider
                settingsRow("Spend Source") {
                    Picker("", selection: $viewModel.menuBarSpendSource) {
                        ForEach(MenuBarSpendSource.allCases) { source in
                            Text(source.rawValue).tag(source)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                }
            }
        }
    }

    private var layoutStyleSegmentedPicker: some View {
        let options: [(style: MenuBarLayoutStyle, label: String)] = [
            (.compactStacked, "Compact"),
            (.barsOnly, "Bars"),
            (.classicRings, "Rings")
        ]

        return HStack(spacing: 2) {
            ForEach(options, id: \.style) { option in
                let isSelected = (viewModel.menuBarLayoutStyle == option.style)
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.menuBarLayoutStyle = option.style
                    }
                } label: {
                    Text(option.label)
                        .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(isSelected ? theme.cardFillHovered : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(isSelected ? theme.cardStroke : Color.clear, lineWidth: 0.5)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(theme.surfaceSecondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(theme.cardStroke.opacity(0.55), lineWidth: 0.5)
        )
    }

    private var barPresetPickerStrip: some View {
        let activePreset = viewModel.activeBarPreset
        return HStack(spacing: 2) {
            ForEach(MenuBarBarPreset.allCases) { preset in
                let isSelected = (activePreset == preset)
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.applyBarPreset(preset)
                    }
                } label: {
                    Text(preset.rawValue)
                        .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                        .lineLimit(1)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(isSelected ? theme.cardFillHovered : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(isSelected ? theme.cardStroke : Color.clear, lineWidth: 0.5)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(theme.surfaceSecondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(theme.cardStroke.opacity(0.55), lineWidth: 0.5)
        )
    }

    // MARK: - Tab 2: Accounts

    @ViewBuilder
    private var accountsTabContent: some View {
        let summaries = viewModel.allKnownSubscriptionAccountSummaries
        let visibleCount = summaries.filter { !viewModel.isAccountHidden($0.email) }.count
        let countTrailing: String? = summaries.isEmpty ? nil : (
            visibleCount < summaries.count
                ? "\(visibleCount)/\(summaries.count) shown"
                : "\(summaries.count) account\(summaries.count == 1 ? "" : "s")"
        )
        let museAccent = Color(red: 0.45, green: 0.42, blue: 1.0)

        settingsCard(title: "AGY SUBSCRIPTIONS", trailing: countTrailing) {
            if summaries.isEmpty {
                HStack {
                    Text("No accounts detected. Run agy /login in terminal.")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            } else {
                ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                    if index > 0 {
                        settingsDivider
                    }
                    SubscriptionAccountRowView(
                        summary: summary,
                        viewModel: viewModel,
                        theme: theme
                    )
                }

                settingsDivider

                HStack {
                    Text("Switch active accounts anytime via agy /login.")
                        .font(.system(size: 8.5, weight: .regular))
                        .foregroundStyle(theme.textTertiary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
        }

        settingsCard(title: "MUSE (MUSE.AI)") {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("Track Muse Usage")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary.opacity(0.9))
                        if viewModel.showMuseTracking, let q = viewModel.museQuota {
                            Text("\(q.shortPlanBadge) · \(QuotaPacing.formatSmartPercent(q.remainingPercent)) left")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(museAccent)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(museAccent.opacity(0.14)))
                        }
                    }
                    Text(viewModel.showMuseTracking ? museStatusCaption : "Weekly quota & reset timer")
                        .font(.system(size: 8.5, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: $viewModel.showMuseTracking.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if viewModel.showMuseTracking {
                settingsDivider

                let isManual = !viewModel.museManualCookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                settingsRow(
                    "Session Sync",
                    subtitle: isManual ? "Manual Cookie" : "Auto (Brave)"
                ) {
                    HStack(spacing: 8) {
                        Button(isEditingMuseCookie ? "Done" : "Cookie") {
                            if isEditingMuseCookie {
                                isEditingMuseCookie = false
                            } else {
                                draftMuseCookie = viewModel.museManualCookieHeader
                                isEditingMuseCookie = true
                            }
                        }
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.textSecondary)
                        .buttonStyle(.plain)

                        Button {
                            Task {
                                await viewModel.refreshMuseQuota(forceRefresh: true)
                            }
                        } label: {
                            if viewModel.isRefreshingMuse {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Text("Sync")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(museAccent)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isRefreshingMuse)
                    }
                }

                if isEditingMuseCookie {
                    settingsDivider
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Optional manual Cookie header (leave empty for Auto)", text: $draftMuseCookie)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 9.5, design: .monospaced))
                            .controlSize(.small)

                        HStack(spacing: 8) {
                            Button("Save & Sync") {
                                viewModel.museManualCookieHeader = draftMuseCookie
                                MuseQuotaService.clearCache(clearCookie: true)
                                isEditingMuseCookie = false
                                Task { await viewModel.refreshMuseQuota(forceRefresh: true) }
                            }
                            .font(.system(size: 9, weight: .bold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)

                            if !viewModel.museManualCookieHeader.isEmpty {
                                Button("Clear (Auto)") {
                                    draftMuseCookie = ""
                                    viewModel.museManualCookieHeader = ""
                                    MuseQuotaService.clearCache(clearCookie: true)
                                    isEditingMuseCookie = false
                                    Task { await viewModel.refreshMuseQuota(forceRefresh: true) }
                                }
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }

        let geminiWebAccent = Color(red: 0.26, green: 0.52, blue: 0.96)
        let gwCountTrailing: String? = (viewModel.showGeminiWebTracking && !viewModel.geminiWebAccounts.isEmpty)
            ? "\(viewModel.geminiWebAccounts.count) detected"
            : nil
        settingsCard(title: "GEMINI WEB", trailing: gwCountTrailing) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Track Gemini Web")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary.opacity(0.9))
                    Text(viewModel.showGeminiWebTracking ? geminiWebStatusCaption : "Auto-detects signed-in Brave accounts")
                        .font(.system(size: 8.5, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                if viewModel.showGeminiWebTracking {
                    Button {
                        Task {
                            await viewModel.refreshGeminiWebQuota(forceRefresh: true)
                        }
                    } label: {
                        if viewModel.isRefreshingGeminiWeb {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Text("Sync")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(geminiWebAccent)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isRefreshingGeminiWeb)
                }
                Toggle("", isOn: $viewModel.showGeminiWebTracking.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if viewModel.showGeminiWebTracking {
                ForEach(viewModel.geminiWebAccounts, id: \.accountKey) { acct in
                    let norm = acct.normalizedForCurrentTime()
                    let isPrimary = norm.accountKey == viewModel.geminiWebQuota?.accountKey
                    let pillParts: [String] = [
                        norm.fiveHour.map { "5h \(QuotaPacing.formatSmartPercent($0.remainingPercent))" },
                        norm.weekly.map { "7d \(QuotaPacing.formatSmartPercent($0.remainingPercent))" }
                    ].compactMap { $0 }

                    settingsDivider
                    HStack(spacing: 8) {
                        Circle()
                            .fill(geminiWebAccent.opacity(isPrimary ? 1.0 : 0.45))
                            .frame(width: 5, height: 5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(norm.accountEmail ?? norm.shortAccountLabel)
                                .font(.system(size: 9.5, weight: isPrimary ? .semibold : .medium, design: .monospaced))
                                .foregroundStyle(theme.textPrimary.opacity(0.9))
                                .lineLimit(1)
                            if !pillParts.isEmpty {
                                Text("\(norm.shortPlanBadge) · \(pillParts.joined(separator: " · "))")
                                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 4)
                        if viewModel.geminiWebAccounts.count > 1 {
                            Button {
                                viewModel.selectGeminiWebAccount(norm.accountKey)
                            } label: {
                                Text(isPrimary ? "Primary" : "Set Primary")
                                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(isPrimary ? geminiWebAccent : theme.textTertiary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Capsule().fill(isPrimary ? geminiWebAccent.opacity(0.14) : theme.surfaceSecondary))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                }

                settingsDivider
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showGeminiWebAdvanced.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("Advanced (Cookie, Cost Profile, Reset Δ)")
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        Image(systemName: showGeminiWebAdvanced ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showGeminiWebAdvanced {
                    let isManual = !viewModel.geminiWebManualCookieHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    settingsDivider
                    settingsRow(
                        "Session Cookie",
                        subtitle: isManual ? "Manual override active" : "Auto (Brave)"
                    ) {
                        Button(isEditingGeminiWebCookie ? "Done" : "Edit") {
                            if isEditingGeminiWebCookie {
                                isEditingGeminiWebCookie = false
                            } else {
                                draftGeminiWebCookie = viewModel.geminiWebManualCookieHeader
                                isEditingGeminiWebCookie = true
                            }
                        }
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.linkBlue)
                        .buttonStyle(.plain)
                    }

                    if isEditingGeminiWebCookie {
                        settingsDivider
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Optional manual Cookie header (empty = Auto)", text: $draftGeminiWebCookie)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 9.5, design: .monospaced))
                                .controlSize(.small)

                            HStack(spacing: 8) {
                                Button("Save & Sync") {
                                    viewModel.geminiWebManualCookieHeader = draftGeminiWebCookie
                                    GeminiWebQuotaService.clearCache(clearCookie: true)
                                    isEditingGeminiWebCookie = false
                                    Task { await viewModel.refreshGeminiWebQuota(forceRefresh: true) }
                                }
                                .font(.system(size: 9, weight: .bold))
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)

                                if !viewModel.geminiWebManualCookieHeader.isEmpty {
                                    Button("Clear (Auto)") {
                                        draftGeminiWebCookie = ""
                                        viewModel.geminiWebManualCookieHeader = ""
                                        GeminiWebQuotaService.clearCache(clearCookie: true)
                                        isEditingGeminiWebCookie = false
                                        Task { await viewModel.refreshGeminiWebQuota(forceRefresh: true) }
                                    }
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(theme.textSecondary)
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }

                    settingsDivider
                    settingsRow(
                        "Cost Profile",
                        subtitle: viewModel.geminiWebCostProfile.caption
                    ) {
                        Picker("", selection: $viewModel.geminiWebCostProfile) {
                            ForEach(GeminiWebCostProfile.allCases) { profile in
                                Text(profile.shortLabel).tag(profile)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    if viewModel.geminiWebCostProfile == .custom {
                        settingsDivider
                        settingsRow("Rate ($ / 1k GXU)", subtitle: "Gemini Web Neon calibration") {
                            TextField(
                                "1.50",
                                value: $viewModel.geminiWebCustomDollarsPer1000Gxu,
                                format: .number.precision(.fractionLength(0...2))
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(width: 68)
                            .multilineTextAlignment(.trailing)
                            .controlSize(.small)
                        }
                        .padding(.leading, 8)
                    }

                    if viewModel.geminiWebCostLedger.totalTrackedCredits > 0 {
                        settingsDivider
                        settingsRow(
                            "Tracked Delta",
                            subtitle: String(
                                format: "Today: %@ · 7d: $%.2f",
                                GeminiWebCostLedger.formatGxu(viewModel.geminiWebTodayCredits),
                                viewModel.geminiWebLast7DaysEstimatedCost
                            )
                        ) {
                            Button("Reset Δ") {
                                viewModel.resetGeminiWebCostLedger()
                            }
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(theme.dangerRed)
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }

        settingsCard(title: "OPTIONAL TABS") {
            settingsRow("GCP Cloud Billing") {
                Toggle("", isOn: $viewModel.showGcpTab.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            if viewModel.showGcpTab {
                settingsDivider
                let hasPoolBalance = viewModel.gcpCreditPool > 0 && viewModel.gcpCostSinceBaseline > 0
                let poolSubtitle = hasPoolBalance
                    ? String(format: "$%.2f left ($%.2f used)", viewModel.gcpCreditRemaining, viewModel.gcpCostSinceBaseline)
                    : "0 = unlimited"
                settingsRow(
                    "Credit Pool ($)",
                    subtitle: poolSubtitle,
                    subtitleColor: hasPoolBalance ? theme.costGreen : theme.textTertiary
                ) {
                    TextField("0", value: $viewModel.gcpCreditPool, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10, design: .monospaced))
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                        .controlSize(.small)
                }
                .padding(.leading, 8)
            }

            settingsDivider
            settingsRow("Combined 'All' Tab") {
                Toggle("", isOn: $viewModel.showAllAccountTab.animation(.easeInOut(duration: 0.15)))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
        }
    }

    private var museStatusCaption: String {
        switch viewModel.museFetchStatus {
        case .connected:
            if let q = viewModel.museQuota, let cd = q.compactCountdown() {
                return "Connected · resets in \(cd)"
            }
            return "Connected to muse.ai"
        case .loading:
            return "Syncing latest usage…"
        case .idle:
            return "Ready to sync"
        case .missingSession(let msg), .sessionExpired(let msg), .error(let msg):
            return msg
        }
    }

    private var geminiWebStatusCaption: String {
        switch viewModel.geminiWebFetchStatus {
        case .connected:
            let count = viewModel.geminiWebAccounts.count
            let countPrefix = count > 1 ? "\(count) accounts · " : ""
            if let gw = viewModel.geminiWebQuota?.normalizedForCurrentTime(), let cd = gw.primaryWindow?.compactCountdown() {
                return "\(countPrefix)Connected · resets in \(cd)"
            }
            return "\(countPrefix)Connected to gemini.google.com"
        case .loading:
            return "Syncing latest usage…"
        case .idle:
            return "Ready to sync"
        case .missingSession(let msg), .sessionExpired(let msg), .error(let msg):
            return msg
        }
    }

    // MARK: - Tab 3: General

    @ViewBuilder
    private var generalTabContent: some View {
        settingsCard(title: "APPEARANCE") {
            settingsRow("Theme") {
                Picker("", selection: $viewModel.selectedTheme) {
                    ForEach(AppTheme.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
            }
        }

        settingsCard(title: "CLI DATA SOURCE") {
            if isEditingDir {
                HStack(spacing: 6) {
                    TextField("Path", text: $tempDir)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .controlSize(.small)

                    Button("Save") {
                        viewModel.cliDir = tempDir
                        isEditingDir = false
                    }
                    .font(.system(size: 9.5, weight: .bold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Cancel") {
                        isEditingDir = false
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textSecondary)
                    .font(.system(size: 9.5, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else {
                settingsRow("History Directory", subtitle: viewModel.cliDir) {
                    Button("Edit") {
                        tempDir = viewModel.cliDir
                        isEditingDir = true
                    }
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(theme.linkBlue)
                    .buttonStyle(.plain)
                }
            }

            settingsDivider
            settingsRow("Data Folder") {
                Button(action: viewModel.revealInFinder) {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Show in Finder")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(theme.linkBlue)
                }
                .buttonStyle(.plain)
            }
        }

        settingsCard(title: "UPDATES") {
            settingsRow("Version", subtitle: "v\(UpdateChecker.currentVersion)") {
                Button {
                    Task {
                        await viewModel.checkForUpdates(showUpToDateFeedback: true)
                    }
                } label: {
                    if viewModel.isCheckingForUpdates {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text("Check for Updates")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    }
                }
                .disabled(viewModel.isCheckingForUpdates)
                .buttonStyle(.plain)
                .foregroundStyle(theme.linkBlue)
            }

            if let update = viewModel.availableUpdate {
                settingsDivider
                VStack(alignment: .leading, spacing: 6) {
                    Text(update.isRolling ? "New build available" : "Version v\(update.version) available")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(theme.costGreen)

                    if let notes = update.releaseNotes, !notes.isEmpty {
                        Text(notes)
                            .font(.system(size: 9))
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(2)
                    }

                    switch viewModel.selfUpdateState {
                    case .idle:
                        HStack(spacing: 8) {
                            Button(action: { viewModel.installUpdate() }) {
                                Text("Install")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(theme.costGreen))
                            }
                            .buttonStyle(.plain)

                            Button(action: { viewModel.dismissUpdate() }) {
                                Text("Dismiss")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(theme.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }

                    case .downloading(let progress):
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Downloading (\(Int(progress * 100))%)…")
                                .font(.system(size: 8.5))
                                .foregroundStyle(theme.textPrimary.opacity(0.75))

                            ProgressView(value: progress)
                                .progressViewStyle(.linear)
                                .tint(theme.costGreen)
                        }

                    case .installing:
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Installing & relaunching…")
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.textPrimary)
                        }

                    case .failed(let errorMsg):
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Update Failed")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(theme.dangerRed)
                            Text(errorMsg)
                                .font(.system(size: 8.5))
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else if let msg = viewModel.updateCheckMessage {
                settingsDivider
                HStack {
                    Text(msg)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(theme.costGreen)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
        }
    }
}

// MARK: - Compact Collapsible Account Row

private struct SubscriptionAccountRowView: View {
    let summary: SubscriptionAccountSummary
    @Bindable var viewModel: AgyStatsViewModel
    let theme: ThemeColors

    @State private var isExpanded = false
    @State private var isAddingPool = false
    @State private var draftPoolText = ""

    private var compactPlanLabel: String? {
        guard let raw = summary.plan?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.contains("ultra") { return "ULTRA" }
        if lower.contains("pro") { return "PRO" }
        if lower.contains("free") { return "FREE" }
        return raw.uppercased()
    }

    private var isHidden: Bool {
        viewModel.isAccountHidden(summary.email)
    }

    private var quotaAndCreditsLine: String {
        guard let q = summary.quotaInfo, !q.groups.isEmpty else {
            return "Quota snapshot pending (open an agy session to sync)"
        }
        var line = "Quota: \(q.compactQuotaSummary)"
        if let aiCredits = summary.googleOneAiCredits {
            if aiCredits > 0 {
                let delta = summary.googleOneAiCreditsUsed > 0
                    ? " (\(summary.googleOneAiCreditsUsed) used)"
                    : " (untouched)"
                line += " · AI Credits: \(aiCredits) left\(delta)"
            } else {
                line += " · 0 overage credits"
            }
        }
        return line
    }

    private var usageLine: String {
        if summary.hasAnyHistoricalUsage {
            return String(
                format: "Spend: $%.2f today (%d q) · $%.2f 7d · $%.2f total",
                summary.todayCost,
                summary.todayQueries,
                summary.weeklyCost,
                summary.totalCost
            )
        }
        return "Spend: $0.00 · 0 queries"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Compact 1-line primary row
            HStack(spacing: 6) {
                Circle()
                    .fill(summary.isActive ? theme.costGreen : theme.textTertiary.opacity(0.6))
                    .frame(width: 6, height: 6)

                Text(summary.email)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isHidden ? theme.textSecondary : theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let planLabel = compactPlanLabel {
                    Text(planLabel)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.geminiAccent)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(theme.geminiAccent.opacity(0.14)))
                }

                Spacer(minLength: 4)

                if summary.isActive {
                    Text("ACTIVE")
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.costGreen)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.costGreen.opacity(0.14)))
                } else {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { !viewModel.isAccountHidden(summary.email) },
                            set: { show in
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    viewModel.setAccountHidden(!show, for: summary.email)
                                }
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .help(isHidden ? "Show account in top tab bar" : "Hide account from top tab bar")
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide account details" : "Show account details")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            // Expandable details & credit pool inset panel
            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text(quotaAndCreditsLine)
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(summary.quotaInfo?.groups.isEmpty == false ? theme.textSecondary : theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .center, spacing: 6) {
                        Text(usageLine)
                            .font(.system(size: 8.5, weight: .regular, design: .monospaced))
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        if !isHidden && summary.creditPool <= 0 && !isAddingPool {
                            Button {
                                draftPoolText = ""
                                isAddingPool = true
                            } label: {
                                Text("+ Track Credit $")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(theme.linkBlue)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if summary.creditPool > 0 {
                        let remainingFraction = max(0.0, min(1.0, summary.creditRemaining / summary.creditPool))
                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(theme.progressTrack)
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(remainingFraction > 0.25 ? theme.costGreen : theme.claudeAccent)
                                        .frame(width: max(0, geo.size.width * CGFloat(remainingFraction)))
                                }
                            }
                            .frame(height: 4)

                            HStack(spacing: 6) {
                                Text(String(format: "$%.2f left ($%.2f used)", summary.creditRemaining, summary.costSinceBaseline))
                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(theme.costGreen)

                                Spacer()

                                Text("Pool $")
                                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                                    .foregroundStyle(theme.textTertiary)

                                TextField(
                                    "0",
                                    value: Binding(
                                        get: { summary.creditPool },
                                        set: { viewModel.setAccountCreditPool($0, for: summary.email) }
                                    ),
                                    format: .number
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 9.5, design: .monospaced))
                                .frame(width: 56)
                                .multilineTextAlignment(.trailing)
                                .controlSize(.mini)

                                Button {
                                    viewModel.resetAccountCreditBaseline(for: summary.email)
                                } label: {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                .buttonStyle(.plain)
                                .help("Reset credit usage baseline to now")

                                Button {
                                    viewModel.setAccountCreditPool(0, for: summary.email)
                                    isAddingPool = false
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(theme.textTertiary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove credit pool tracking")
                            }
                        }
                        .padding(.top, 2)
                    } else if isAddingPool {
                        HStack(spacing: 6) {
                            Text("Credit Pool ($)")
                                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(theme.textSecondary)

                            TextField("100", text: $draftPoolText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 9.5, design: .monospaced))
                                .frame(width: 64)
                                .multilineTextAlignment(.trailing)
                                .controlSize(.mini)
                                .onSubmit {
                                    commitDraftPool()
                                }

                            Button("Save") {
                                commitDraftPool()
                            }
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(theme.costGreen)
                            .buttonStyle(.plain)

                            Button("Cancel") {
                                isAddingPool = false
                            }
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                            .buttonStyle(.plain)

                            Spacer()
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.surfaceSecondary.opacity(0.65))
                )
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
    }

    private func commitDraftPool() {
        let cleaned = draftPoolText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let val = Double(cleaned), val > 0 {
            viewModel.setAccountCreditPool(val, for: summary.email)
        }
        isAddingPool = false
    }
}
