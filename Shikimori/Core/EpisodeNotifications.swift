import SwiftUI
import UserNotifications

/// Показывает уведомления, даже когда приложение открыто.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    /// Нажатие на уведомление: открываем страницу тайтла.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["animeID"] as? Int {
            Task { @MainActor in NotificationRouter.shared.pending = OpenTitle(ref: MediaRef(id: id, kind: .anime)) }
        }
        completionHandler()
    }
}

/// Тайтл, который нужно открыть после нажатия на уведомление.
struct OpenTitle: Identifiable {
    let ref: MediaRef
    var id: Int { ref.id }
}

@MainActor
final class NotificationRouter: ObservableObject {
    static let shared = NotificationRouter()
    @Published var pending: OpenTitle?
}

/// Серия, о выходе которой напомнит приложение.
struct PlannedEpisode: Identifiable {
    let id: String
    let media: Media
    let episode: Int?
    let air: Date
    let fire: Date
}

/// Локальные напоминания о выходе серий: берём расписание сайта, оставляем тайтлы из выбранных списков пользователя
/// и ставим уведомления на телефоне (работает без сервера; список обновляется при открытии приложения).
@MainActor
final class EpisodeNotifications: ObservableObject {
    static let shared = EpisodeNotifications()

    /// Системный предел: iOS хранит не больше 64 запланированных уведомлений.
    private static let limit = 60
    private static let calendarCacheKey = "calendar-items-v1"

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "notif.enabled") } }
    @Published var statuses: Set<String> { didSet { defaults.set(Array(statuses), forKey: "notif.statuses") } }
    /// За сколько минут до выхода напомнить (0 — в момент выхода).
    @Published var leadMinutes: Int { didSet { defaults.set(leadMinutes, forKey: "notif.lead") } }
    @Published private(set) var planned: [PlannedEpisode] = []
    @Published private(set) var permission: UNAuthorizationStatus = .notDetermined
    @Published private(set) var working = false

    private let defaults = UserDefaults.standard
    private var running = false
    private var again = false
    private var lastRun = Date.distantPast
    private var soon: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "notif.enabled")
        statuses = Set(d.stringArray(forKey: "notif.statuses") ?? ["watching", "rewatching"])
        leadMinutes = d.object(forKey: "notif.lead") as? Int ?? 0
    }

    var isAuthorized: Bool {
        permission == .authorized || permission == .provisional || permission == .ephemeral
    }

    func refreshPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Включение: сначала просим разрешение у системы. Возвращает false, если пользователь отказал.
    func setEnabled(_ on: Bool) async -> Bool {
        if !on {
            enabled = false
            await reschedule(force: true)
            return true
        }
        await refreshPermission()
        if permission == .notDetermined {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshPermission()
        }
        guard isAuthorized else {
            enabled = false
            return false
        }
        enabled = true
        await reschedule(force: true)
        return true
    }

    /// Пересчитать расписание не сразу, а через пару секунд (чтобы несколько изменений подряд дали один пересчёт).
    func rescheduleSoon() {
        guard enabled else { return }
        soon?.cancel()
        soon = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.reschedule(force: true)
        }
    }

    /// Пересоздаёт все наши уведомления по свежему расписанию. Без force не чаще раза в 10 минут.
    func reschedule(force: Bool = false) async {
        if running { again = true; return }
        if !force, Date().timeIntervalSince(lastRun) < 600 { return }
        running = true
        working = true
        defer { running = false; working = false }
        repeat {
            again = false
            await run()
        } while again
        lastRun = Date()
    }

    private func run() async {
        await refreshPermission()
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix("ep-") }
        center.removePendingNotificationRequests(withIdentifiers: ours)
        guard enabled, isAuthorized else {
            planned = []
            return
        }

        // Расписание: свежее из сохранённого (не старше 30 минут), иначе с сайта; при сбое сети — что есть на телефоне
        var items: [CalendarItem] = []
        let age = DiskCache.age(key: Self.calendarCacheKey)
        if let age, age < 1800, let cached = DiskCache.load([CalendarItem].self, key: Self.calendarCacheKey) {
            items = cached
        } else if let fresh = try? await AuthManager.shared.calendar(), !fresh.isEmpty {
            items = fresh
            DiskCache.save(fresh, key: Self.calendarCacheKey)
        } else if let cached = DiskCache.load([CalendarItem].self, key: Self.calendarCacheKey) {
            items = cached
        }

        if RateStore.shared.statuses.isEmpty { RateStore.shared.restore() }
        let lead = TimeInterval(leadMinutes * 60)
        let now = Date()
        var seen = Set<String>()
        var list: [PlannedEpisode] = []
        for item in items {
            guard let air = item.date else { continue }
            let fire = air.addingTimeInterval(-lead)
            guard fire > now.addingTimeInterval(5) else { continue }
            guard let status = RateStore.shared.status(RateStore.key(.anime, item.anime.id)), statuses.contains(status) else { continue }
            let id = "ep-\(item.anime.id)-\(Int(air.timeIntervalSince1970))"
            guard seen.insert(id).inserted else { continue }
            list.append(PlannedEpisode(id: id, media: item.anime, episode: item.nextEpisode, air: air, fire: fire))
        }
        list.sort { $0.fire < $1.fire }
        list = Array(list.prefix(Self.limit))

        for p in list {
            let content = UNMutableNotificationContent()
            content.title = p.media.title
            content.body = Self.body(episode: p.episode, lead: leadMinutes)
            content.sound = .default
            content.userInfo = ["animeID": p.media.id]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, p.fire.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: p.id, content: content, trigger: trigger))
        }
        planned = list
    }

    private static func body(episode: Int?, lead: Int) -> String {
        let ep = episode.map { "серия \($0)" } ?? "новая серия"
        switch lead {
        case 0: return "Вышла \(ep)"
        case 60: return "Через час выйдет \(ep)"
        default: return "Через \(lead) минут выйдет \(ep)"
        }
    }

    /// Проверочное уведомление через 5 секунд.
    func sendTest() async {
        await refreshPermission()
        guard isAuthorized else { return }
        let content = UNMutableNotificationContent()
        content.title = "Shikimori"
        content.body = "Так будут выглядеть напоминания о новых сериях"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-notification", content: content, trigger: trigger))
    }

    /// Выход из аккаунта: все напоминания снимаются.
    func clearAll() {
        enabled = false
        planned = []
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
