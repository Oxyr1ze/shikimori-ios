import SwiftUI

/// Пользовательские настройки поведения (экран «Настройки»). Читаются из UserDefaults при каждом обращении.
enum AppPrefs {
    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    /// Как показывать названия: 0 — русские, 1 — английские (латиницей), 2 — японские (оригинал).
    static var titleMode: Int { UserDefaults.standard.integer(forKey: "app.titleMode") }
    static var haptics: Bool { bool("app.haptics", true) }
    static var animations: Bool { bool("app.animations", true) }
    static var hideAdult: Bool { bool("app.hideAdult", false) }
    /// Вкладка при запуске: 0 — Главная, 1 — Каталог, 2 — Списки, 3 — Профиль.
    static var startTab: Int { min(max(UserDefaults.standard.integer(forKey: "app.startTab"), 0), 3) }
    /// Раздел на Главной при запуске: 0 — аниме, 1 — манга, 2 — ранобэ.
    static var startKind: MediaKind {
        let all: [MediaKind] = [.anime, .manga, .ranobe]
        return all[min(max(UserDefaults.standard.integer(forKey: "app.startKind"), 0), 2)]
    }

    /// Название по выбранному режиму; чего нет, заменяется ближайшим доступным.
    static func pickTitle(russian: String?, name: String?, english: String?, japanese: String?) -> String {
        func ok(_ s: String?) -> String? {
            guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
            return s
        }
        switch titleMode {
        case 1: return ok(english) ?? ok(name) ?? ok(russian) ?? ""
        case 2: return ok(japanese) ?? ok(name) ?? ok(russian) ?? ""
        default: return ok(russian) ?? ok(name) ?? ""
        }
    }
}

/// Анимация с учётом настройки «Анимации».
func withAppAnimation<R>(_ animation: Animation? = .default, _ body: () throws -> R) rethrows -> R {
    try withAnimation(AppPrefs.animations ? animation : nil, body)
}

extension View {
    func appAnimation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        self.animation(AppPrefs.animations ? animation : nil, value: value)
    }

    /// Вибрация с учётом настройки «Вибрация».
    func haptic<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in AppPrefs.haptics ? feedback : nil }
    }
}
