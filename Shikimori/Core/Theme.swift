import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Единая дизайн-система приложения (вариант А: Apple + Liquid Glass + Anime Premium).
enum Theme {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }

    static let background = Color(UIColor.systemBackground)
    static let card = Color(UIColor.secondarySystemBackground)
    /// Акцентный цвет приложения: системный синий.
    static let accent = dynamic(light: 0x007AFF, dark: 0x0A84FF)
    /// Градиент главных кнопок страницы тайтла: акцентный синий.
    static let accentDeep = Color(hex: 0x0060DF)
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Фон экранов: стандартный системный (чёрный в тёмной теме, белый в светлой).
struct AppBackground: View {
    var body: some View {
        Theme.background.ignoresSafeArea()
    }
}

/// Плавное растворение размытой картинки в фон: без заметной границы (страницы тайтла и профиля).
enum Backdrop {
    static let mask = LinearGradient(stops: [
        .init(color: .black, location: 0),
        .init(color: .black.opacity(0.85), location: 0.18),
        .init(color: .black.opacity(0.55), location: 0.4),
        .init(color: .black.opacity(0.25), location: 0.62),
        .init(color: .black.opacity(0.08), location: 0.82),
        .init(color: .clear, location: 1)
    ], startPoint: .top, endPoint: .bottom)
}
