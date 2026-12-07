import Foundation
import WidgetKit

/// Передаёт виджету номера аниме из ваших списков (смотрю, запланировано, пересматриваю).
/// Работает только если у приложения есть общая группа; с бесплатным сертификатом её обычно нет,
/// тогда виджет показывает общий календарь сайта.
enum WidgetSync {
    static func push(_ statuses: [String: String]) {
        let wanted: Set<String> = ["watching", "planned", "rewatching"]
        let ids = statuses.compactMap { key, status -> Int? in
            guard key.hasPrefix("a-"), wanted.contains(status) else { return nil }
            return Int(key.dropFirst(2))
        }
        UserDefaults(suiteName: "group.app.panda1248.maroon8441")?.set(ids, forKey: "widget.anime.ids")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
