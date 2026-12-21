import SwiftUI

enum Theme {
    static let accent = Color(red: 0.55, green: 0.45, blue: 1.0)       // soft violet
    static let accent2 = Color(red: 0.30, green: 0.60, blue: 1.0)      // blue
    static let background = Color(red: 0.04, green: 0.04, blue: 0.07)
    static let card = Color(white: 1, opacity: 0.06)
    static let cardStroke = Color(white: 1, opacity: 0.08)
    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let corner: CGFloat = 16
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).stroke(Theme.cardStroke))
    }
}

extension View {
    func card() -> some View { modifier(CardStyle()) }
}
