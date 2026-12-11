import SwiftUI
import AIUsageCore

/// Compact label rendered directly inside the macOS top menu bar.
struct MenuBarLabelView: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: statusSymbolName)
                .symbolRenderingMode(.hierarchical)

            switch store.menuBarStyle {
            case .iconOnly:
                EmptyView()
            case .lowestOnly:
                if let lowest = store.lowestRemainingAcrossProviders {
                    let displayVal = store.displayMode.showRemaining ? lowest.percent : (100 - lowest.percent)
                    Text("\(lowest.provider.shortCode) \(ResetTimeFormatter.percentText(displayVal))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                } else {
                    Text("AI")
                        .font(.system(size: 12, weight: .medium))
                }
            case .allProviders:
                let items = summaryItems
                if items.isEmpty {
                    Text("AI 사용량")
                        .font(.system(size: 12, weight: .medium))
                } else {
                    Text(items.joined(separator: " · "))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                }
            }
        }
    }

    private var statusSymbolName: String {
        if store.isRefreshingAll {
            return "arrow.triangle.2.circlepath"
        }
        if let lowest = store.lowestRemainingAcrossProviders, lowest.percent <= 15 {
            return "exclamationmark.triangle.fill"
        }
        return "gauge.with.dots.needle.67percent"
    }

    private var summaryItems: [String] {
        AIProvider.allCases.compactMap { provider in
            guard let snap = store.snapshot(for: provider),
                  let window = snap.fiveHour ?? snap.weekly else {
                return nil
            }
            let val = window.displayPercent(showRemaining: store.displayMode.showRemaining)
            return "\(provider.shortCode) \(ResetTimeFormatter.percentText(val))"
        }
    }
}
