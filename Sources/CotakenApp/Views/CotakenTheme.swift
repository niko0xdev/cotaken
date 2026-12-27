import SwiftUI
import AppKit

extension Color {
    init(hex: String, opacity: Double = 1.0) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.5; g = 0.5; b = 0.5
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

struct CotakenPalette: Sendable, Equatable {
    let isDark: Bool

    // Surfaces
    let bgPopover: Color
    let bgCard: Color
    let bgCardElevated: Color
    let bgInput: Color
    let bgSidebar: Color
    let bgTitleBar: Color
    let bgSegmentTrack: Color
    let bgSegmentActive: Color
    let bgSpendHero: Color
    let bgPillInactive: Color
    let trackBackground: Color

    // Borders
    let borderSubtle: Color
    let borderStrong: Color

    // Typography
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color

    // Brand & Semantic Status
    let accentSky: Color
    let accentSkyText: Color
    let statusReady: Color
    let statusReadyDot: Color
    let statusWarning: Color
    let statusWarningBar: Color
    let statusCritical: Color
    let statusCriticalBar: Color

    func groupBackground(for accent: Color) -> Color {
        if isDark {
            return Color(hex: "#11141C", opacity: 0.72)
        } else {
            return accent.opacity(0.06)
        }
    }

    static let dark = CotakenPalette(
        isDark: true,
        bgPopover: Color(hex: "#151821"),
        bgCard: Color(hex: "#1D212D"),
        bgCardElevated: Color(hex: "#242938"),
        bgInput: Color(hex: "#12151D"),
        bgSidebar: Color(hex: "#12151D"),
        bgTitleBar: Color(hex: "#1D202B"),
        bgSegmentTrack: Color(hex: "#FFFFFF", opacity: 0.06),
        bgSegmentActive: Color(hex: "#2A3042"),
        bgSpendHero: Color(hex: "#162338"),
        bgPillInactive: Color(hex: "#FFFFFF", opacity: 0.07),
        trackBackground: Color(hex: "#FFFFFF", opacity: 0.10),
        borderSubtle: Color(hex: "#FFFFFF", opacity: 0.09),
        borderStrong: Color(hex: "#FFFFFF", opacity: 0.14),
        textPrimary: Color(hex: "#F8FAFC"),
        textSecondary: Color(hex: "#94A3B8"),
        textTertiary: Color(hex: "#64748B"),
        accentSky: Color(hex: "#0EA5E9"),
        accentSkyText: Color(hex: "#38BDF8"),
        statusReady: Color(hex: "#4ADE80"),
        statusReadyDot: Color(hex: "#22C55E"),
        statusWarning: Color(hex: "#FBBF24"),
        statusWarningBar: Color(hex: "#F59E0B"),
        statusCritical: Color(hex: "#F87171"),
        statusCriticalBar: Color(hex: "#EF4444")
    )

    static let light = CotakenPalette(
        isDark: false,
        bgPopover: Color(hex: "#F6F7FA"),
        bgCard: Color(hex: "#FFFFFF"),
        bgCardElevated: Color(hex: "#F0F2F7"),
        bgInput: Color(hex: "#FFFFFF"),
        bgSidebar: Color(hex: "#EFEFF4"),
        bgTitleBar: Color(hex: "#ECEEF2"),
        bgSegmentTrack: Color(hex: "#0F172A", opacity: 0.06),
        bgSegmentActive: Color(hex: "#FFFFFF"),
        bgSpendHero: Color(hex: "#EFF6FF"),
        bgPillInactive: Color(hex: "#0F172A", opacity: 0.06),
        trackBackground: Color(hex: "#0F172A", opacity: 0.08),
        borderSubtle: Color(hex: "#0F172A", opacity: 0.10),
        borderStrong: Color(hex: "#0F172A", opacity: 0.14),
        textPrimary: Color(hex: "#0F172A"),
        textSecondary: Color(hex: "#475569"),
        textTertiary: Color(hex: "#94A3B8"),
        accentSky: Color(hex: "#0284C7"),
        accentSkyText: Color(hex: "#0284C7"),
        statusReady: Color(hex: "#15803D"),
        statusReadyDot: Color(hex: "#16A34A"),
        statusWarning: Color(hex: "#B45309"),
        statusWarningBar: Color(hex: "#D97706"),
        statusCritical: Color(hex: "#DC2626"),
        statusCriticalBar: Color(hex: "#DC2626")
    )
}

private struct CotakenPaletteKey: EnvironmentKey {
    static let defaultValue: CotakenPalette = .dark
}

extension EnvironmentValues {
    var cotakenPalette: CotakenPalette {
        get { self[CotakenPaletteKey.self] }
        set { self[CotakenPaletteKey.self] = newValue }
    }
}

struct CotakenSegmentedControl<T: Hashable & Identifiable>: View {
    @Environment(\.cotakenPalette) private var palette
    let options: [T]
    @Binding var selection: T
    let title: (T) -> String
    var equalWidth: Bool = true

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selection = option
                    }
                } label: {
                    Text(title(option))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, equalWidth ? 10 : 12)
                        .padding(.vertical, 5)
                        .frame(maxWidth: equalWidth ? .infinity : nil)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? palette.bgSegmentActive : Color.clear)
                                .shadow(
                                    color: (!palette.isDark && isSelected) ? Color.black.opacity(0.08) : .clear,
                                    radius: 2,
                                    x: 0,
                                    y: 1
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.bgSegmentTrack)
        )
    }
}

struct HoverIconButton: View {
    @Environment(\.cotakenPalette) private var palette
    let systemName: String
    var fontSize: CGFloat = 11
    var weight: Font.Weight = .medium
    var color: Color? = nil
    var boxSize: CGFloat = 20
    var cornerRadius: CGFloat = 5
    var rotationDegrees: Double = 0
    var animateRotation: Bool = false
    var isDisabled: Bool = false
    var helpText: String
    var accessibilityLabelText: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: fontSize, weight: weight))
                .foregroundStyle(color ?? (isHovered ? palette.textPrimary : palette.textSecondary))
                .rotationEffect(.degrees(rotationDegrees))
                .animation(animateRotation ? .linear(duration: 0.6) : .default, value: rotationDegrees)
                .frame(width: boxSize, height: boxSize)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isHovered && !isDisabled ? palette.bgPillInactive : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1.0)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText ?? helpText)
    }
}
