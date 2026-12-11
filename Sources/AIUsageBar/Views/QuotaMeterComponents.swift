import SwiftUI
import AIUsageCore

extension AIProvider {
    var accentColor: Color {
        switch self {
        case .chatgpt:
            return Color(red: 0.06, green: 0.64, blue: 0.50) // #10A37F
        case .claude:
            return Color(red: 0.85, green: 0.47, blue: 0.34) // #D97757
        case .gemini:
            return Color(red: 0.26, green: 0.52, blue: 0.96) // #4285F4
        }
    }

    var secondaryAccentColor: Color {
        switch self {
        case .chatgpt:
            return Color(red: 0.13, green: 0.78, blue: 0.62)
        case .claude:
            return Color(red: 0.93, green: 0.60, blue: 0.44)
        case .gemini:
            return Color(red: 0.56, green: 0.46, blue: 1.0)
        }
    }

    var symbolName: String {
        switch self {
        case .chatgpt: return "bubble.left.and.text.bubble.right.fill"
        case .claude: return "sparkle"
        case .gemini: return "sparkles"
        }
    }
}

extension QuotaHealthLevel {
    func tintColor(defaultAccent: Color) -> Color {
        switch self {
        case .healthy:
            return defaultAccent
        case .warning:
            return .orange
        case .critical:
            return .red
        }
    }
}

/// Circular gradient badge identifying ChatGPT, Claude, or Gemini.
struct ProviderBadgeView: View {
    let provider: AIProvider
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [provider.accentColor, provider.secondaryAccentColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: provider.symbolName)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: provider.accentColor.opacity(0.25), radius: 3, y: 1)
    }
}

/// Horizontal quota bar showing 5-hour or weekly usage + reset countdown & exact clock time.
struct QuotaWindowRowView: View {
    let window: QuotaWindow
    let provider: AIProvider
    let displayMode: UsageDisplayMode
    let now: Date
    var compact: Bool = true

    private var shownPercent: Double {
        window.displayPercent(showRemaining: displayMode.showRemaining)
    }

    private var barColor: Color {
        window.healthLevel.tintColor(defaultAccent: provider.accentColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    window.kind.title,
                    systemImage: window.kind == .fiveHour ? "clock.fill" : "calendar"
                )
                .font(compact ? .caption.weight(.medium) : .subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 3) {
                    Text(ResetTimeFormatter.percentText(shownPercent))
                        .font((compact ? Font.subheadline : Font.title3).weight(.bold).monospacedDigit())
                        .foregroundStyle(barColor)
                    Text(displayMode.suffix)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.09))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [barColor, barColor.opacity(0.78)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * window.progressFraction(showRemaining: displayMode.showRemaining)))
                        .animation(.easeInOut(duration: 0.35), value: shownPercent)
                }
            }
            .frame(height: compact ? 6 : 8)

            HStack(spacing: 4) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("초기화: \(ResetTimeFormatter.combinedResetLabel(for: window.resetAt, now: now))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Circular progress ring used in the standalone Dashboard window.
struct QuotaRingGaugeView: View {
    let window: QuotaWindow?
    let kind: QuotaWindowKind
    let provider: AIProvider
    let displayMode: UsageDisplayMode
    let now: Date

    private var fraction: Double {
        window?.progressFraction(showRemaining: displayMode.showRemaining) ?? 0
    }

    private var tint: Color {
        guard let window else { return .secondary }
        return window.healthLevel.tintColor(defaultAccent: provider.accentColor)
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.09), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(
                        AngularGradient(
                            colors: [tint.opacity(0.75), tint],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.4), value: fraction)

                VStack(spacing: 1) {
                    if let window {
                        Text(ResetTimeFormatter.percentText(window.displayPercent(showRemaining: displayMode.showRemaining)))
                            .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(tint)
                        Text(displayMode.suffix)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("미제공")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 84, height: 84)

            VStack(spacing: 2) {
                Text(kind.title)
                    .font(.caption.weight(.semibold))
                if let window {
                    Text(ResetTimeFormatter.relativeCountdown(to: window.resetAt, now: now))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(tint)
                    if let exact = ResetTimeFormatter.exactTimeText(for: window.resetAt, now: now) {
                        Text(exact)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("제한 정보 없음")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
