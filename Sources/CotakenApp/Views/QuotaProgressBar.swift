import SwiftUI
import CotakenCore

struct QuotaProgressBar: View {
    @Environment(\.cotakenPalette) private var palette
    let usedPercent: Double
    let accentColor: Color

    private var barColor: Color {
        if usedPercent >= 90 {
            return palette.statusCriticalBar
        } else if usedPercent >= 75 {
            return palette.statusWarningBar
        } else {
            return accentColor
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let fraction = min(1.0, max(0.0, usedPercent / 100.0))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.trackBackground)
                if usedPercent > 0.1 {
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(5, proxy.size.width * fraction))
                        .animation(.easeInOut(duration: 0.35), value: fraction)
                }
            }
        }
        .frame(height: 4)
    }
}
