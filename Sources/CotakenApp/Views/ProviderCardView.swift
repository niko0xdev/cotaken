import SwiftUI
import CotakenCore

struct ProviderGroupSectionView: View {
    @Environment(\.cotakenPalette) private var palette
    let provider: ProviderID
    let accounts: [SubscriptionAccount]
    let store: MonitorStore
    let onConfigure: (SubscriptionAccount) -> Void
    let onAddAccount: () -> Void

    private var accent: Color {
        Color(hex: provider.accentHex)
    }

    private var isCollapsed: Bool {
        store.isProviderCollapsed(provider)
    }

    var body: some View {
        let summary = store.availabilitySummary(for: provider)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.toggleProviderCollapsed(provider)
                    }
                } label: {
                    HStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(accent.opacity(0.16))
                            Image(systemName: provider.sfSymbol)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        .frame(width: 20, height: 20)

                        Text(provider.displayName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)

                        Text("\(summary.ready)/\(summary.total) ready")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(summary.ready > 0 ? palette.statusReady : palette.textSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule().fill((summary.ready > 0 ? palette.statusReadyDot : palette.textTertiary).opacity(0.15))
                            )

                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(palette.textTertiary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                HoverIconButton(
                    systemName: "plus.circle",
                    fontSize: 12.5,
                    color: palette.textSecondary,
                    boxSize: 20,
                    helpText: "Add \(provider.displayName) account",
                    action: onAddAccount
                )
            }

            if isCollapsed {
                Text(store.collapsedGroupSummary(for: provider))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            } else {
                VStack(spacing: 6) {
                    ForEach(accounts) { account in
                        AccountCardView(
                            account: account,
                            snapshot: store.snapshot(for: account),
                            percentageStyle: store.settings.percentageStyle,
                            now: store.now,
                            isCompactInGroup: true,
                            isPinned: store.isPinned(account.id),
                            onPin: { store.togglePin(accountID: account.id) },
                            onRefresh: { Task { await store.refresh(accountID: account.id, force: true) } },
                            onConfigure: { onConfigure(account) },
                            onSetActive: { store.setActiveRotationAccount(account.id) },
                            onStart5hTimer: { store.startManualTimer(for: account.id) },
                            onStart7dTimer: { store.startManualWeeklyTimer(for: account.id) },
                            onQuickPercent: { pct in store.setManualUsedPercent(for: account.id, percent: pct) },
                            onLaunchAgyLogin: account.provider == .antigravity ? { store.launchAgyLoginInTerminal(for: account) } : nil
                        )
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.groupBackground(for: accent))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(accent.opacity(palette.isDark ? 0.28 : 0.25), lineWidth: 1)
        )
    }
}

struct AccountCardView: View {
    @Environment(\.cotakenPalette) private var palette
    let account: SubscriptionAccount
    let snapshot: ProviderSnapshot
    let percentageStyle: PercentageStyle
    let now: Date
    let isCompactInGroup: Bool
    let isPinned: Bool
    let onPin: () -> Void
    let onRefresh: () -> Void
    let onConfigure: () -> Void
    let onSetActive: () -> Void
    let onStart5hTimer: () -> Void
    let onStart7dTimer: () -> Void
    let onQuickPercent: (Double) -> Void
    let onLaunchAgyLogin: (() -> Void)?
    var onAddAccount: (() -> Void)? = nil

    @State private var isRefreshingLocal = false
    @State private var showQuickSync = false
    @State private var showAllWindows = false
    @State private var isTitleHovered = false

    private var accent: Color {
        Color(hex: account.provider.accentHex)
    }

    private var orderedWindows: [QuotaWindow] {
        guard isCompactInGroup && snapshot.windows.count > 2 && !showAllWindows else {
            return snapshot.windows
        }
        let used = snapshot.windows.filter { $0.usedPercent > 0.1 }
        let unused = snapshot.windows.filter { $0.usedPercent <= 0.1 }
        return Array((used + unused).prefix(2))
    }

    private var hiddenWindows: [QuotaWindow] {
        guard isCompactInGroup && snapshot.windows.count > 2 && !showAllWindows else {
            return []
        }
        let shownIDs = Set(orderedWindows.map(\.id))
        return snapshot.windows.filter { !shownIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompactInGroup ? 5 : 6) {
            headerRow
            bodyContent

            if showQuickSync {
                quickSyncStrip
            }
        }
        .padding(.horizontal, isCompactInGroup ? 9 : 10)
        .padding(.vertical, isCompactInGroup ? 7 : 8)
        .background(
            RoundedRectangle(cornerRadius: isCompactInGroup ? 8 : 10, style: .continuous)
                .fill(palette.bgCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: isCompactInGroup ? 8 : 10, style: .continuous)
                .strokeBorder(
                    isPinned ? accent.opacity(0.65) : (account.isActiveForRotation && isCompactInGroup ? accent.opacity(0.45) : palette.borderSubtle),
                    lineWidth: isPinned ? 1.2 : 1
                )
        )
    }

    private var headerRow: some View {
        HStack(spacing: 5) {
            if !isCompactInGroup {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(accent.opacity(0.16))
                    Image(systemName: account.provider.sfSymbol)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 20, height: 20)
            }

            HStack(spacing: 5) {
                Button(action: onConfigure) {
                    Text(account.displayTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isTitleHovered ? accent : palette.textPrimary)
                        .underline(isTitleHovered, color: accent.opacity(0.45))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.12)) {
                        isTitleHovered = hovering
                    }
                }
                .help("Configure \(account.displayTitle)")
                .accessibilityLabel("Configure \(account.displayTitle)")

                if let plan = snapshot.planName ?? (account.planName.isEmpty ? nil : account.planName),
                   !isCompactInGroup,
                   plan.caseInsensitiveCompare(account.displayTitle) != .orderedSame {
                    Text("· \(plan)")
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }

                if isCompactInGroup {
                    Button(action: onSetActive) {
                        Text(account.isActiveForRotation ? "Active" : "Use")
                            .font(.system(size: 8.5, weight: account.isActiveForRotation ? .semibold : .medium))
                            .foregroundStyle(account.isActiveForRotation ? .white : palette.textTertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(account.isActiveForRotation ? accent : palette.bgPillInactive)
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }

            Spacer(minLength: 4)

            statusDot

            if snapshot.status == .manual || account.authMode == .manualTimerOnly {
                HoverIconButton(
                    systemName: "slider.horizontal.3",
                    fontSize: 10,
                    color: showQuickSync ? accent : palette.textTertiary,
                    boxSize: 18,
                    helpText: "Quick sync % / timer"
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showQuickSync.toggle()
                    }
                }
            }

            if !isCompactInGroup, let onAddAccount {
                HoverIconButton(
                    systemName: "plus.circle",
                    fontSize: 11,
                    color: palette.textSecondary,
                    boxSize: 18,
                    helpText: "Add \(account.provider.displayName) account",
                    action: onAddAccount
                )
            }

            HoverIconButton(
                systemName: isPinned ? "pin.fill" : "pin",
                fontSize: 10,
                color: isPinned ? accent : palette.textTertiary,
                boxSize: 18,
                helpText: isPinned ? "Unpin from menu bar" : "Pin to menu bar",
                action: onPin
            )

            HoverIconButton(
                systemName: "arrow.clockwise",
                fontSize: 10,
                color: palette.textSecondary,
                boxSize: 18,
                rotationDegrees: isRefreshingLocal ? 360 : 0,
                animateRotation: isRefreshingLocal,
                helpText: "Refresh \(account.displayTitle)"
            ) {
                isRefreshingLocal = true
                onRefresh()
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    isRefreshingLocal = false
                }
            }
        }
    }

    private var statusDot: some View {
        let color: Color = {
            switch snapshot.status {
            case .live:
                if let worst = snapshot.mostConstrainedWindow {
                    if worst.severity == .critical { return palette.statusCriticalBar }
                    if worst.severity == .warning { return palette.statusWarningBar }
                }
                return palette.statusReadyDot
            case .manual:
                if let worst = snapshot.mostConstrainedWindow {
                    if worst.severity == .critical { return palette.statusCriticalBar }
                    if worst.severity == .warning { return palette.statusWarningBar }
                }
                return palette.accentSky
            case .needsSetup: return palette.textTertiary
            case .authExpired: return palette.statusWarningBar
            case .rateLimited: return palette.statusWarning
            case .error: return palette.statusCriticalBar
            }
        }()

        return Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .help(snapshot.status.label)
            .accessibilityLabel("Status: \(snapshot.status.label)")
    }

    @ViewBuilder
    private var bodyContent: some View {
        if !snapshot.windows.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(orderedWindows) { window in
                    quotaWindowRow(window)
                }

                if isCompactInGroup && snapshot.windows.count > 2 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAllWindows.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: showAllWindows ? "chevron.up" : "chevron.down")
                                .font(.system(size: 7.5, weight: .bold))
                            if showAllWindows {
                                Text("Less")
                            } else {
                                let allFull = hiddenWindows.allSatisfy { $0.remainingPercent >= 99.5 }
                                Text(allFull
                                     ? "+\(hiddenWindows.count) more (100%)"
                                     : "+\(hiddenWindows.count) more")
                            }
                        }
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.bgPillInactive))
                    }
                    .buttonStyle(.plain)
                }

                if let msg = snapshot.statusMessage,
                   snapshot.status == .rateLimited || snapshot.status == .error {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(palette.statusWarningBar)
                        Text(msg)
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(snapshot.statusMessage ?? account.provider.setupHint)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(2)

                HStack(spacing: 5) {
                    if let onLaunchAgyLogin, account.authMode == .auto {
                        Button(action: onLaunchAgyLogin) {
                            Label("Sign in AGY", systemImage: "arrow.right.to.line.compact")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(palette.accentSky)
                                )
                        }
                        .buttonStyle(.plain)

                        compactActionChip("5h", action: onStart5hTimer)
                        compactActionChip("7d", action: onStart7dTimer)

                        Button(action: onConfigure) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.textSecondary)
                                .frame(width: 24, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(palette.bgPillInactive)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Configure")
                    } else {
                        Button(action: onConfigure) {
                            Text("Configure")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(accent)
                                )
                        }
                        .buttonStyle(.plain)

                        compactActionChip("5h", action: onStart5hTimer)
                        if account.provider == .antigravity || account.provider == .gemini || account.provider == .chatgpt {
                            compactActionChip("7d", action: onStart7dTimer)
                        }
                    }
                }
            }
        }
    }

    private func compactActionChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(palette.bgPillInactive)
                )
        }
        .buttonStyle(.plain)
    }

    private var quickSyncStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle()
                .fill(palette.borderSubtle)
                .frame(height: 1)
            HStack(spacing: 4) {
                Text("Used:")
                    .font(.system(size: 9))
                    .foregroundStyle(palette.textSecondary)
                ForEach([0, 25, 50, 75, 100], id: \.self) { pct in
                    let isSelected = account.manualUsedPercent == Double(pct)
                    Button("\(pct)%") {
                        onQuickPercent(Double(pct))
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? .white : palette.textPrimary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? accent : palette.bgPillInactive)
                    )
                }
                Spacer()
                compactActionChip("5h", action: onStart5hTimer)
                compactActionChip("7d", action: onStart7dTimer)
            }
        }
    }

    private func quotaWindowRow(_ window: QuotaWindow) -> some View {
        let pct = Int(round(window.displayedPercent(style: percentageStyle)))
        let pctText = percentageStyle == .remaining ? "\(pct)%" : "\(pct)% used"
        let pctColor: Color = {
            if window.severity == .critical { return palette.statusCritical }
            if window.severity == .warning { return palette.statusWarning }
            if percentageStyle == .remaining && window.remainingPercent >= 99.5 { return palette.statusReady }
            return palette.textPrimary
        }()

        let helpText: String = {
            if let resetAt = window.resetsAt {
                let cd = TimeFormatting.countdownShort(to: resetAt, from: now)
                let clock = TimeFormatting.resetClockLabel(for: resetAt, now: now)
                return cd == "Reset" ? "Reset · \(clock)" : "Resets in \(cd) · \(clock)"
            }
            return window.usedPercent <= 0.1 ? "Ready" : window.label
        }()

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(window.label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let resetAt = window.resetsAt {
                    let cd = TimeFormatting.countdownShort(to: resetAt, from: now)
                    if !(cd == "Reset" && window.remainingPercent >= 99.5) {
                        Text("\(cd) ·")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                }

                Text(pctText)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(pctColor)
                    .lineLimit(1)
            }

            QuotaProgressBar(usedPercent: window.usedPercent, accentColor: accent)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(window.label), \(pctText), \(helpText)")
        .help(helpText)
    }
}
