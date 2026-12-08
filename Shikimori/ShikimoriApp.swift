import SwiftUI
import UserNotifications

@main
struct ShikimoriApp: App {
    @StateObject private var auth = AuthManager.shared

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        // Общий сетевой кэш (ответы сайта, смайлики). Постеры хранятся отдельно в ImageCache.
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 200 * 1024 * 1024)
        // Лишние старые картинки удаляются в фоне, чтобы приложение не разрасталось
        Task.detached(priority: .utility) { ImageCache.trimDisk() }
    }

    /// Тема: 0 — как в системе, 1 — светлая, 2 — тёмная (меняется в «Настройках»)
    @AppStorage("app.theme") private var theme = 0

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .preferredColorScheme(theme == 1 ? .light : (theme == 2 ? .dark : nil))
        }
    }
}

struct RootView: View {
    @EnvironmentObject var auth: AuthManager

    var body: some View {
        Group {
            if !auth.isReady {
                ZStack {
                    AppBackground()
                    ProgressView()
                }
            } else {
                // Приложение открыто и без аккаунта: вход нужен только для списков, профиля, избранного и комментариев
                MainTabs()
            }
        }
        .tint(Theme.accent)
        .task { await auth.restore() }
        .sheet(isPresented: $auth.showLogin) {
            NavigationStack {
                SetupView()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Отмена") { auth.showLogin = false }
                        }
                    }
            }
        }
        .onChange(of: auth.isAuthorized) { _, now in
            if now { auth.showLogin = false }
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var rates = RateStore.shared
    @ObservedObject private var router = NotificationRouter.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var selection = AppPrefs.startTab

    var body: some View {
        TabView(selection: $selection) {
            Tab("Главная", systemImage: "house.fill", value: 0) { HomeView() }
            Tab("Каталог", systemImage: "square.grid.2x2.fill", value: 1) { CatalogView() }
            Tab("Списки", systemImage: "bookmark.fill", value: 2) {
                if auth.isAuthorized {
                    ListsView()
                } else {
                    GuestPrompt(icon: "bookmark.fill", title: "Ваши списки",
                                text: "Войдите в аккаунт Shikimori, чтобы вести списки: смотрю, запланировано, просмотрено, отмечать серии и ставить оценки.")
                }
            }
            Tab("Профиль", systemImage: "person.fill", value: 3) { ProfileView() }
            Tab(value: 4, role: .search) { SearchView() }
        }
        .task {
            RateStore.shared.restore()
            await RateStore.shared.refresh()
            await EpisodeNotifications.shared.reschedule()
        }
        // вошли в аккаунт: подтягиваем списки и пересчитываем напоминания
        .onChange(of: auth.isAuthorized) { _, now in
            guard now else { return }
            Task {
                RateStore.shared.restore()
                await RateStore.shared.refresh()
                await EpisodeNotifications.shared.reschedule()
            }
        }
        // нажатие на уведомление о серии открывает страницу тайтла поверх приложения
        // нажатие на виджет: shikimori://anime/123 открывает страницу тайтла
        .onOpenURL { url in
            guard url.scheme == "shikimori", url.host == "anime",
                  let id = Int(url.lastPathComponent) else { return }
            router.pending = OpenTitle(ref: MediaRef(id: id, kind: .anime))
        }
        .sheet(item: $router.pending) { open in
            NavigationStack {
                TitleView(ref: open.ref)
                    .navigationDestination(for: MediaRef.self) { TitleView(ref: $0) }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { router.pending = nil } label: { Image(systemName: "xmark") }
                                .tint(.primary)
                        }
                    }
            }
        }
        // списки изменились (например, тайтл добавлен в «Смотрю»): напоминания пересчитываются
        .onChange(of: rates.statuses) { _, _ in EpisodeNotifications.shared.rescheduleSoon() }
        // вернулись в приложение: расписание обновляется (не чаще раза в 10 минут)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await EpisodeNotifications.shared.reschedule() } }
        }
    }
}
