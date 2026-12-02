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
            } else if !auth.isAuthorized {
                SetupView()
            } else {
                MainTabs()
            }
        }
        .tint(Theme.accent)
        .task { await auth.restore() }
    }
}

struct MainTabs: View {
    @ObservedObject private var rates = RateStore.shared
    @ObservedObject private var router = NotificationRouter.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Главная", systemImage: "house.fill") { HomeView() }
            Tab("Каталог", systemImage: "square.grid.2x2.fill") { CatalogView() }
            Tab("Списки", systemImage: "bookmark.fill") { ListsView() }
            Tab("Профиль", systemImage: "person.fill") { ProfileView() }
            Tab(role: .search) { SearchView() }
        }
        .task {
            RateStore.shared.restore()
            await RateStore.shared.refresh()
            await EpisodeNotifications.shared.reschedule()
        }
        // нажатие на уведомление о серии открывает страницу тайтла поверх приложения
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
