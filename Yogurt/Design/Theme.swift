import SwiftUI

/// Yogurt's design language: calm, warm, native.
///
/// The palette leans on system semantic colors so the app feels at home in
/// light and dark mode, with a single warm berry accent reserved for the few
/// moments that deserve attention (live recording, primary actions).
enum Theme {

    // MARK: Color

    /// Warm berry — the only saturated color in the app.
    static let accent = Color(red: 0.72, green: 0.29, blue: 0.42)

    /// Soft cream used for subtle fills behind cards in light mode.
    static let cream = Color(nsColor: .windowBackgroundColor)

    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let subtleFill = Color.primary.opacity(0.045)
    static let hairline = Color.primary.opacity(0.08)

    /// Recording state — a calmer red than systemRed.
    static let live = Color(red: 0.85, green: 0.28, blue: 0.25)

    // MARK: Spacing

    /// 4pt base grid. Named steps keep layout rhythm consistent.
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let s: CGFloat = 6
        static let m: CGFloat = 10
        static let l: CGFloat = 14
    }

    // MARK: Type

    static func titleFont() -> Font { .system(.title2, design: .default).weight(.semibold) }
    static func sectionFont() -> Font { .system(.subheadline).weight(.semibold) }
    static func bodyFont() -> Font { .system(.body) }
    static func metaFont() -> Font { .system(.caption).weight(.medium) }
    static func monoTime() -> Font { .system(.caption, design: .monospaced) }
}

extension View {
    /// Standard card treatment: quiet surface, hairline border, soft radius.
    func yogurtCard() -> some View {
        self
            .background(Theme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
    }
}
