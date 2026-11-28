import SwiftUI
import TokenPulseCore

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (79, 139, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

struct CardSurface: ViewModifier {
    var padding: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func cardSurface(padding: CGFloat = 12) -> some View {
        modifier(CardSurface(padding: padding))
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.14))
        )
    }
}

struct QuotaRingView: View {
    let remainingPercent: Double
    let usedPercent: Double
    let warningThreshold: Double
    var hasOverflowCredits: Bool = false
    var primaryText: String? = nil
    var secondaryText: String? = nil
    var size: CGFloat = 48

    private var ringColor: Color {
        if hasOverflowCredits { return .blue }
        if usedPercent >= 95 { return .red }
        if usedPercent >= warningThreshold * 100 { return .orange }
        return .green
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(ringColor.opacity(0.08))
            Circle()
                .stroke(Color.primary.opacity(0.10), lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: CGFloat(max(0.02, min(1.0, remainingPercent / 100.0))))
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: remainingPercent)

            VStack(spacing: -1) {
                Text(primaryText ?? "\(Int(remainingPercent.rounded()))%")
                    .font(.system(size: primaryText == nil ? 11.5 : 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(secondaryText ?? "余量")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 5)
        }
        .frame(width: size, height: size)
    }
}

struct StackedTokenBar: View {
    let breakdown: TokenBreakdown
    var height: CGFloat = 7

    var body: some View {
        let total = max(1, breakdown.totalTokens)
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(TokenTypeKind.allCases) { kind in
                    let count = breakdown.count(for: kind)
                    if count > 0 {
                        let frac = CGFloat(count) / CGFloat(total)
                        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                            .fill(Color(hex: kind.accentHex))
                            .frame(width: max(3, geo.size.width * frac - 1.5))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: height)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
        .clipShape(Capsule(style: .continuous))
    }
}
