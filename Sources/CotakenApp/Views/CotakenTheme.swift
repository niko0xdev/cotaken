import SwiftUI
import AppKit
import CotakenCore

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

enum CotakenTypography {
    static func brandWordmark(size: CGFloat) -> Font {
        .system(size: size, weight: .semibold, design: .serif).italic()
    }
}

struct CotakenPalette: Sendable, Equatable {
    let isDark: Bool

    // Surfaces (Minimalist ChatGPT-inspired pure white Light & neutral charcoal Dark)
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
    let bgGroup: Color

    // Borders (hairlines & outer edges only — zero nested borders)
    let borderSubtle: Color
    let borderStrong: Color

    // Typography
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color

    // Brand & Semantic Status
    let accent: Color
    let onAccent: Color
    let accentText: Color
    let barDefault: Color
    let statusReady: Color
    let statusReadyDot: Color
    let statusWarning: Color
    let statusWarningBar: Color
    let statusCritical: Color
    let statusCriticalBar: Color
    let switchOffTrack: Color
    let switchOffKnob: Color
    let switchOnKnob: Color
    let sidebarSelection: Color

    // Compatibility aliases
    var accentSky: Color { accent }
    var accentSkyText: Color { accentText }

    func providerAccent(for provider: ProviderID) -> Color {
        if isDark {
            switch provider {
            case .antigravity: return Color(hex: "#60A5FA")
            case .claude:      return Color(hex: "#E08963")
            case .chatgpt:     return Color(hex: "#34D399")
            case .gemini:      return Color(hex: "#60A5FA")
            case .opencodeGo:  return Color(hex: "#A78BFA")
            case .minimax:     return Color(hex: "#F472B6")
            }
        } else {
            switch provider {
            case .antigravity: return Color(hex: "#2563EB")
            case .claude:      return Color(hex: "#D97757")
            case .chatgpt:     return Color(hex: "#10A37F")
            case .gemini:      return Color(hex: "#3B82F6")
            case .opencodeGo:  return Color(hex: "#7C3AED")
            case .minimax:     return Color(hex: "#DB2777")
            }
        }
    }

    func onProviderAccent(for provider: ProviderID) -> Color {
        isDark ? Color(hex: "#0D0D0D") : .white
    }

    func providerCardBackground(for provider: ProviderID) -> Color {
        if isDark {
            switch provider {
            case .antigravity: return Color(hex: "#212832")
            case .claude:      return Color(hex: "#2D2522")
            case .chatgpt:     return Color(hex: "#1F2C27")
            case .gemini:      return Color(hex: "#212633")
            case .opencodeGo:  return Color(hex: "#282332")
            case .minimax:     return Color(hex: "#2E2229")
            }
        } else {
            switch provider {
            case .antigravity: return Color(hex: "#F0F6FF")
            case .claude:      return Color(hex: "#FDF5F1")
            case .chatgpt:     return Color(hex: "#EFFAF5")
            case .gemini:      return Color(hex: "#F1F5FE")
            case .opencodeGo:  return Color(hex: "#F6F2FE")
            case .minimax:     return Color(hex: "#FDF2F7")
            }
        }
    }

    func providerDivider(for provider: ProviderID) -> Color {
        providerAccent(for: provider).opacity(isDark ? 0.16 : 0.14)
    }

    func groupBackground(for accent: Color) -> Color {
        .clear
    }

    static let dark = CotakenPalette(
        isDark: true,
        bgPopover: Color(hex: "#1C1C1C"),
        bgCard: Color(hex: "#272727"),
        bgCardElevated: Color(hex: "#323232"),
        bgInput: Color(hex: "#2A2A2A"),
        bgSidebar: Color(hex: "#171717"),
        bgTitleBar: Color(hex: "#171717"),
        bgSegmentTrack: Color(hex: "#FFFFFF", opacity: 0.07),
        bgSegmentActive: Color(hex: "#343434"),
        bgSpendHero: Color(hex: "#2A2A2A"),
        bgPillInactive: Color(hex: "#FFFFFF", opacity: 0.07),
        trackBackground: Color(hex: "#FFFFFF", opacity: 0.10),
        bgGroup: .clear,
        borderSubtle: Color(hex: "#FFFFFF", opacity: 0.08),
        borderStrong: Color(hex: "#FFFFFF", opacity: 0.14),
        textPrimary: Color(hex: "#ECECEC"),
        textSecondary: Color(hex: "#B4B4B4"),
        textTertiary: Color(hex: "#787878"),
        accent: Color(hex: "#FFFFFF"),
        onAccent: Color(hex: "#0D0D0D"),
        accentText: Color(hex: "#ECECEC"),
        barDefault: Color(hex: "#E5E5E5"),
        statusReady: Color(hex: "#34D399"),
        statusReadyDot: Color(hex: "#10A37F"),
        statusWarning: Color(hex: "#FBBF24"),
        statusWarningBar: Color(hex: "#F59E0B"),
        statusCritical: Color(hex: "#F87171"),
        statusCriticalBar: Color(hex: "#EF4444"),
        switchOffTrack: Color(hex: "#3E3E3E"),
        switchOffKnob: Color(hex: "#ECECEC"),
        switchOnKnob: Color(hex: "#0D0D0D"),
        sidebarSelection: Color(hex: "#2A2A2A")
    )

    static let light = CotakenPalette(
        isDark: false,
        bgPopover: Color(hex: "#FFFFFF"),
        bgCard: Color(hex: "#F5F6F8"),
        bgCardElevated: Color(hex: "#EFEFF1"),
        bgInput: Color(hex: "#FFFFFF"),
        bgSidebar: Color(hex: "#F9F9F9"),
        bgTitleBar: Color(hex: "#F9F9F9"),
        bgSegmentTrack: Color(hex: "#F2F2F2"),
        bgSegmentActive: Color(hex: "#FFFFFF"),
        bgSpendHero: Color(hex: "#F5F6F8"),
        bgPillInactive: Color(hex: "#F2F2F2"),
        trackBackground: Color(hex: "#E6E7EA"),
        bgGroup: .clear,
        borderSubtle: Color(hex: "#E6E7EA"),
        borderStrong: Color(hex: "#E2E2E2"),
        textPrimary: Color(hex: "#0D0D0D"),
        textSecondary: Color(hex: "#5D5D5D"),
        textTertiary: Color(hex: "#8F8F8F"),
        accent: Color(hex: "#0D0D0D"),
        onAccent: Color(hex: "#FFFFFF"),
        accentText: Color(hex: "#0D0D0D"),
        barDefault: Color(hex: "#18181B"),
        statusReady: Color(hex: "#10A37F"),
        statusReadyDot: Color(hex: "#10A37F"),
        statusWarning: Color(hex: "#B45309"),
        statusWarningBar: Color(hex: "#F59E0B"),
        statusCritical: Color(hex: "#DC2626"),
        statusCriticalBar: Color(hex: "#EF4444"),
        switchOffTrack: Color(hex: "#DCDCDC"),
        switchOffKnob: Color(hex: "#FFFFFF"),
        switchOnKnob: Color(hex: "#FFFFFF"),
        sidebarSelection: Color(hex: "#EAEAEA")
    )
}

private struct CotakenPaletteKey: EnvironmentKey {
    static let defaultValue: CotakenPalette = .light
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
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, equalWidth ? 10 : 13)
                        .padding(.vertical, 5)
                        .frame(maxWidth: equalWidth ? .infinity : nil)
                        .background(
                            Capsule()
                                .fill(isSelected ? palette.bgSegmentActive : Color.clear)
                                .shadow(
                                    color: (!palette.isDark && isSelected) ? Color.black.opacity(0.06) : .clear,
                                    radius: 2,
                                    x: 0,
                                    y: 1
                                )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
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
    var cornerRadius: CGFloat = 8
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
