import Foundation
import WidgetKit

/// Передаёт виджету номера аниме из ваших списков (смотрю, запланировано, пересматриваю)
/// через общую группу приложения. Если группа недоступна, виджет показывает общий календарь.
enum WidgetSync {
    static let group = "group.app.panda1248.maroon8441"

    static func push(_ statuses: [String: String]) {
        let wanted: Set<String> = ["watching", "planned", "rewatching"]
        let ids = statuses.compactMap { key, status -> Int? in
            guard key.hasPrefix("a-"), wanted.contains(status) else { return nil }
            return Int(key.dropFirst(2))
        }.sorted()
        guard let defaults = UserDefaults(suiteName: group) else { return }
        if (defaults.array(forKey: "widget.anime.ids") as? [Int]) != ids {
            defaults.set(ids, forKey: "widget.anime.ids")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
