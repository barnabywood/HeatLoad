import SwiftUI

/// A short, one-time walkthrough shown the first time the iPhone app opens.
/// It is intentionally concise: users can swipe through it or skip straight to the app.
struct FirstOpenTipsView: View {
    let onFinished: () -> Void
    @State private var currentPage = 0

    private struct Tip {
        let iconIndex: Int
        let titleKey: String
        let bodyKey: String
        let tint: Color
    }

    private let tips = [
        Tip(iconIndex: 0, titleKey: "first_open.tips.start.title", bodyKey: "first_open.tips.start.body", tint: AppTheme.steam),
        Tip(iconIndex: 1, titleKey: "first_open.tips.watch.title", bodyKey: "first_open.tips.watch.body", tint: AppTheme.ember),
        Tip(iconIndex: 2, titleKey: "first_open.tips.progress.title", bodyKey: "first_open.tips.progress.body", tint: AppTheme.steam)
    ]

    var body: some View {
        ZStack {
            AppTheme.iOSBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(verbatim: L10n.string("first_open.title"))
                        .font(AppTheme.titleFont(24))
                        .foregroundStyle(AppTheme.sand)
                    Spacer()
                    Button(L10n.string("first_open.skip"), action: onFinished)
                        .font(AppTheme.accentFont(15))
                        .foregroundStyle(AppTheme.sand.opacity(0.78))
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                TabView(selection: $currentPage) {
                    ForEach(Array(tips.enumerated()), id: \.offset) { index, tip in
                        tipPage(tip).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button(action: advance) {
                    Text(verbatim: L10n.string(currentPage == tips.count - 1 ? "first_open.done" : "first_open.next"))
                        .font(AppTheme.accentFont(16))
                        .foregroundStyle(AppTheme.charcoal)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(AppTheme.steam, in: Capsule())
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func tipPage(_ tip: Tip) -> some View {
        VStack(spacing: 24) {
            Spacer()
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                Image("FirstOpenTips")
                    .resizable()
                    .scaledToFill()
                    .frame(width: side * 3, height: side)
                    .offset(x: -side * CGFloat(tip.iconIndex))
                    .frame(width: side, height: side, alignment: .leading)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
                    .accessibilityHidden(true)
            }
            .frame(width: 180, height: 150)
            VStack(spacing: 12) {
                Text(verbatim: L10n.string(tip.titleKey))
                    .font(AppTheme.titleFont(27))
                    .foregroundStyle(AppTheme.sand)
                    .multilineTextAlignment(.center)
                Text(verbatim: L10n.string(tip.bodyKey))
                    .font(AppTheme.bodyFont(16))
                    .foregroundStyle(AppTheme.sand.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func advance() {
        if currentPage < tips.count - 1 {
            withAnimation(.easeInOut(duration: 0.2)) { currentPage += 1 }
        } else {
            AnalyticsManager.shared.capture("first_open_tips_completed")
            onFinished()
        }
    }
}
