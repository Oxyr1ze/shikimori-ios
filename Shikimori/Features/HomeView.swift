import SwiftUI

struct HomeView: View {
    @State private var randomRef: MediaRef?
    @State private var refreshID = UUID()

    /// Текущий сезон по месяцу (зима: янв–мар, весна: апр–июн, лето: июл–сен, осень: окт–дек).
    private static var season: (code: String, title: String) {
        let cal = Calendar.current
        let m = cal.component(.month, from: Date())
        let y = cal.component(.year, from: Date())
        switch m {
        case 1...3: return ("winter_\(y)", "зимы \(y)")
        case 4...6: return ("spring_\(y)", "весны \(y)")
        case 7...9: return ("summer_\(y)", "лета \(y)")
        default: return ("fall_\(y)", "осени \(y)")
        }
    }

    var body: some View {
        let season = Self.season
        NavigationStack {
            ScrollView {
                // Ленивая колонка: блоки начинают загружаться только когда экран доходит до них
                LazyVStack(alignment: .leading, spacing: 28) {
                    HomeShortcuts(randomRef: $randomRef)

                    TodayRibbon()

                    PagedRibbon(
                        title: "Сейчас выходит",
                        subtitle: "Все онгоинги, сначала популярные",
                        model: PagedMedia(order: "popularity", status: "ongoing", cacheKey: "home-ongoing"))

                    PagedRibbon(
                        title: "Новинки на сайте",
                        subtitle: "Недавно добавленные тайтлы",
                        model: PagedMedia(order: "created_at_desc",
                                          filters: [URLQueryItem(name: "kind", value: "tv,movie,ova,ona")],
                                          cacheKey: "home-new"))

                    PagedRibbon(
                        title: "Лучшее \(season.title)",
                        subtitle: "По оценке пользователей",
                        model: PagedMedia(order: "ranked",
                                          filters: [URLQueryItem(name: "season", value: season.code),
                                                    URLQueryItem(name: "kind", value: "tv,movie,ova,ona")],
                                          cacheKey: "home-season-best"))

                    PagedRibbon(
                        title: "Скоро выйдет",
                        subtitle: "Анонсы, сначала ожидаемые",
                        model: PagedMedia(order: "popularity", status: "anons", cacheKey: "home-anons"))

                    NewsPreview()

                    PagedRibbon(
                        title: "Новая манга",
                        subtitle: "Недавно добавленная на сайт",
                        model: PagedMedia(kind: .manga, order: "created_at_desc",
                                          filters: [URLQueryItem(name: "kind", value: "manga,manhwa,manhua")],
                                          cacheKey: "home-new-manga"))
                }
                .padding(.vertical, 12)
                .padding(.bottom, 100)
                .id(refreshID)
            }
            .background(AppBackground())
            .navigationTitle("Shikimori")
            .navigationDestination(for: MediaRef.self) { TitleView(ref: $0) }
            .navigationDestination(item: $randomRef) { TitleView(ref: $0) }
            .refreshable {
                // потянули вниз: блоки создаются заново и загружаются свежими
                refreshID = UUID()
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }
}
