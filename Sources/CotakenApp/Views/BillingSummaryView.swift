import SwiftUI
import CotakenCore

struct BillingSummaryView: View {
    @Environment(\.cotakenPalette) private var palette
    let store: MonitorStore
    let onConfigure: (SubscriptionAccount) -> Void

    private var sortedAccounts: [(SubscriptionAccount, Int?)] {
        store.enabledAccounts.map { account in
            let days = account.billingDay.map { TimeFormatting.daysUntilBilling(billingDay: $0, from: store.now) }
            return (account, days)
        }
        .sorted { lhs, rhs in
            switch (lhs.1, rhs.1) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                if lhs.0.provider != rhs.0.provider {
                    return lhs.0.provider.displayName < rhs.0.provider.displayName
                }
                return lhs.0.displayTitle < rhs.0.displayTitle
            }
        }
    }

    var body: some View {
        let totals = store.monthlyTotals()
        let rows = sortedAccounts

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("MONTHLY SPEND")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
                    .tracking(0.7)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if totals.usd > 0 || totals.vnd == 0 {
                        Text(TimeFormatting.formatCurrency(totals.usd, currency: .usd))
                            .font(.system(size: 26, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                    }
                    if totals.vnd > 0 {
                        Text(totals.usd > 0
                             ? "+ \(TimeFormatting.formatCurrency(totals.vnd, currency: .vnd))"
                             : TimeFormatting.formatCurrency(totals.vnd, currency: .vnd))
                            .font(.system(size: totals.usd > 0 ? 15 : 26, weight: totals.usd > 0 ? .medium : .bold, design: .monospaced))
                            .foregroundStyle(totals.usd > 0 ? palette.textSecondary : palette.textPrimary)
                    }
                }

                Text("\(store.enabledAccounts.count) active accounts · \(store.activeProvidersInOrder.count) providers")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.bgSpendHero)
            )

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.0.id) { index, item in
                    BillingAccountRowView(
                        account: item.0,
                        daysLeft: item.1,
                        now: store.now,
                        onConfigure: { onConfigure(item.0) }
                    )

                    if index < rows.count - 1 {
                        Rectangle()
                            .fill(palette.borderSubtle)
                            .frame(height: 1)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
    }
}

private struct BillingAccountRowView: View {
    @Environment(\.cotakenPalette) private var palette
    let account: SubscriptionAccount
    let daysLeft: Int?
    let now: Date
    let onConfigure: () -> Void

    @State private var isHovered = false

    private var isUrgent: Bool {
        (daysLeft ?? 99) <= 3
    }

    var body: some View {
        Button(action: onConfigure) {
            HStack(spacing: 9) {
                Circle()
                    .fill(palette.providerAccent(for: account.provider))
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(account.displayTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(account.planName)
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }

                    if let day = account.billingDay {
                        let nextDate = TimeFormatting.nextBillingDate(billingDay: day, from: now)
                        Text("Renews \(TimeFormatting.formatShortDate(nextDate))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.textSecondary)
                    } else {
                        let subtitle = account.emailOrNote.isEmpty ? "No renewal date" : account.emailOrNote
                        Text(subtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(TimeFormatting.formatCurrency(account.monthlyCost, currency: account.currency))
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.textPrimary)

                    if let daysLeft {
                        Text(daysLeft == 0 ? "Today" : "In \(daysLeft)d")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isUrgent ? palette.statusWarning : palette.textSecondary)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isHovered ? palette.textSecondary : palette.textTertiary.opacity(0.45))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? palette.bgCard : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help("Edit billing for \(account.displayTitle)")
    }
}
