import SwiftUI
import AppKit
import CotakenCore

enum PopoverTab: String, CaseIterable, Identifiable {
    case quota = "Quota"
    case billing = "Billing"
    var id: String { rawValue }
}

struct PopoverRootView: View {
    @Environment(\.cotakenPalette) private var palette
    @Bindable var store: MonitorStore
    var onOpenSettings: ((SubscriptionAccount?) -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @State private var selectedTab: PopoverTab = .quota

    private var visibleProviders: [ProviderID] {
        if let filter = store.selectedProviderFilter {
            let accounts = store.enabledAccounts(for: filter)
            return accounts.isEmpty ? store.activeProvidersInOrder : [filter]
        }
        return store.activeProvidersInOrder
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Rectangle()
                .fill(palette.borderSubtle)
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    if selectedTab == .quota {
                        let providers = visibleProviders
                        if providers.isEmpty {
                            emptyState
                        } else {
                            ForEach(providers) { provider in
                                let accounts = store.enabledAccounts(for: provider)
                                if accounts.count == 1, let single = accounts.first {
                                    AccountCardView(
                                        account: single,
                                        snapshot: store.snapshot(for: single),
                                        percentageStyle: store.settings.percentageStyle,
                                        now: store.now,
                                        isCompactInGroup: false,
                                        isPinned: store.isPinned(single.id),
                                        onPin: { store.togglePin(accountID: single.id) },
                                        onRefresh: { Task { await store.refresh(accountID: single.id, force: true) } },
                                        onConfigure: { openSettings(for: single) },
                                        onSetActive: { store.setActiveRotationAccount(single.id) },
                                        onStart5hTimer: { store.startManualTimer(for: single.id) },
                                        onStart7dTimer: { store.startManualWeeklyTimer(for: single.id) },
                                        onQuickPercent: { pct in store.setManualUsedPercent(for: single.id, percent: pct) },
                                        onLaunchAgyLogin: single.provider == .antigravity ? {
                                            onClose?()
                                            store.launchAgyLoginInTerminal(for: single)
                                        } : nil,
                                        onAddAccount: {
                                            let created = store.addAccount(for: provider)
                                            openSettings(for: created)
                                        }
                                    )
                                } else {
                                    ProviderGroupSectionView(
                                        provider: provider,
                                        accounts: accounts,
                                        store: store,
                                        onConfigure: { openSettings(for: $0) },
                                        onAddAccount: {
                                            let created = store.addAccount(for: provider)
                                            openSettings(for: created)
                                        }
                                    )
                                }
                            }
                        }
                    } else {
                        BillingSummaryView(store: store) { account in
                            openSettings(for: account)
                        }
                    }
                }
                .padding(12)
            }
            .frame(height: 480)

            Rectangle()
                .fill(palette.borderSubtle)
                .frame(height: 1)

            footerBar
        }
        .frame(width: 380)
        .background(palette.bgPopover)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.borderStrong, lineWidth: 1)
        )
        .foregroundStyle(palette.textPrimary)
    }

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.accentText)

                Text("Cotaken")
                    .font(CotakenTypography.brandWordmark(size: 15))
                    .foregroundStyle(palette.textPrimary)

                Text("\(store.liveCount)/\(store.enabledAccounts.count) live")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.bgPillInactive))

                Spacer()

                HoverIconButton(
                    systemName: palette.isDark ? "sun.max.fill" : "moon.fill",
                    fontSize: 11,
                    boxSize: 22,
                    cornerRadius: 6,
                    helpText: palette.isDark ? "Switch to Light mode" : "Switch to Dark mode"
                ) {
                    store.toggleTheme()
                }

                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 22, height: 22)
                        .accessibilityLabel("Refreshing")
                } else {
                    HoverIconButton(
                        systemName: "arrow.clockwise",
                        fontSize: 11.5,
                        boxSize: 22,
                        cornerRadius: 6,
                        helpText: "Refresh all"
                    ) {
                        Task { await store.refreshAll(force: true) }
                    }
                }

                HoverIconButton(
                    systemName: "gearshape",
                    fontSize: 11.5,
                    boxSize: 22,
                    cornerRadius: 6,
                    helpText: "Open Settings"
                ) {
                    openSettings(for: store.settings.accounts.first)
                }
            }

            CotakenSegmentedControl(
                options: PopoverTab.allCases,
                selection: $selectedTab,
                title: { $0.rawValue }
            )

            if selectedTab == .quota && store.activeProvidersInOrder.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3.5) {
                        filterPill(title: "All", provider: nil, accent: palette.accent, onAccent: palette.onAccent)
                        ForEach(store.activeProvidersInOrder) { provider in
                            let count = store.enabledAccounts(for: provider).count
                            let title = count > 1 ? "\(provider.shortName) (\(count))" : provider.shortName
                            filterPill(
                                title: title,
                                provider: provider,
                                accent: palette.accent,
                                onAccent: palette.onAccent
                            )
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func filterPill(title: String, provider: ProviderID?, accent: Color, onAccent: Color) -> some View {
        let isSelected = store.selectedProviderFilter == provider
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                store.selectedProviderFilter = provider
            }
        } label: {
            HStack(spacing: 3.5) {
                if let provider, !isSelected {
                    Circle()
                        .fill(palette.providerAccent(for: provider))
                        .frame(width: 4.5, height: 4.5)
                }
                Text(title)
                    .font(.system(size: 9.2, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? onAccent : palette.textSecondary)
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(isSelected ? accent : palette.bgPillInactive)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var footerBar: some View {
        HStack {
            if let last = store.lastFullRefresh {
                Text("Updated \(TimeFormatting.resetClockLabel(for: last, now: store.now))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.textTertiary)
            } else {
                Text("Starting...")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.textTertiary)
            }

            Spacer()

            Button("Settings") {
                openSettings(for: store.settings.accounts.first)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.accentSkyText)

            Text("·")
                .font(.system(size: 10))
                .foregroundStyle(palette.textTertiary)

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 22))
                .foregroundStyle(palette.textTertiary)
            Text("No accounts enabled")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textPrimary)
            Button("Open Settings") {
                openSettings(for: store.settings.accounts.first)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 36)
    }

    private func openSettings(for account: SubscriptionAccount?) {
        if let onOpenSettings {
            onOpenSettings(account)
        } else if let account {
            store.selectedSettingsAccountID = account.id
        }
    }
}
