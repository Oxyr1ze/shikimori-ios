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
    /// Акцентный цвет берётся из настроек (по умолчанию синий). Читается из AppearanceStore,
    /// поэтому экраны, использующие его, перекрашиваются сразу после смены цвета.
    static var accent: Color { AppearanceStore.shared.accent }
}

/// Вариант акцентного цвета (и такой же иконки приложения).
struct AccentOption: Identifiable {
    let id: String
    let title: String
    let light: UInt32
    let dark: UInt32
    var color: Color { Theme.dynamic(light: light, dark: dark) }

    static let all: [AccentOption] = [
        AccentOption(id: "blue", title: "Синий", light: 0x007AFF, dark: 0x0A84FF),
        AccentOption(id: "pink", title: "Розовый", light: 0xE6285A, dark: 0xFF375F),
        AccentOption(id: "indigo", title: "Индиго", light: 0x5856D6, dark: 0x7D7AFF),
        AccentOption(id: "coral", title: "Коралловый", light: 0xF0552D, dark: 0xFF6B4A),
        AccentOption(id: "red", title: "Красный", light: 0xE8112D, dark: 0xFF2D44)
    ]
}

/// Выбранный акцентный цвет. Наблюдаемый объект: SwiftUI сам обновляет экраны, которые читали цвет.
@Observable
final class AppearanceStore {
    static let shared = AppearanceStore()
    private(set) var accentID: String

    private init() {
        let saved = UserDefaults.standard.string(forKey: "app.accent") ?? "blue"
        accentID = AccentOption.all.contains { $0.id == saved } ? saved : "blue"
    }

    var accent: Color {
        (AccentOption.all.first { $0.id == accentID } ?? AccentOption.all[0]).color
    }

    func setAccent(_ id: String) {
        guard AccentOption.all.contains(where: { $0.id == id }) else { return }
        accentID = id
        UserDefaults.standard.set(id, forKey: "app.accent")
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
