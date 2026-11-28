import SwiftUI

struct HomeView: View {
    @State private var randomRef: MediaRef?
    @State private var refreshID = UUID()
    @AppStorage("home-kind") private var kindRaw = MediaKind.anime.rawValue

    private var kind: MediaKind { MediaKind(rawValue: kindRaw) ?? .anime }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Ленивая колонка: блоки начинают загружаться только когда экран доходит до них
                LazyVStack(alignment: .leading, spacing: 28) {
                    Picker("Раздел", selection: $kindRaw) {
                        ForEach(MediaKind.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20)

                    HomeShortcuts(kind: kind, randomRef: $randomRef)

                    switch kind {
                    case .anime: animeBlocks
                    case .manga: bookBlocks(.manga)
                    case .ranobe: bookBlocks(.ranobe)
                    }
                }
                .padding(.vertical, 12)
                .padding(.bottom, 100)
                .id("\(refreshID)-\(kindRaw)")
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

    // MARK: Аниме

    @ViewBuilder private var animeBlocks: some View {
        let current = AnimeSeason.current()
        let next = AnimeSeason.next()
        let tvKinds = URLQueryItem(name: "kind", value: "tv,movie,ova,ona")

        TodayRibbon()

        PagedRibbon(
            title: "Сейчас выходит",
            subtitle: "Онгоинги, сначала популярные",
            spec: MediaSpec(order: "popularity", status: "ongoing", cacheKey: "home-ongoing"))

        PagedRibbon(
            title: "\(current.season.title) \(String(current.year))",
            subtitle: "Лучшее по оценке · можно выбрать другой сезон",
            season: (current.season, current.year, "ranked"),
            spec: MediaSpec(order: "ranked",
                            filters: [URLQueryItem(name: "season", value: "\(current.season.rawValue)_\(current.year)"), tvKinds],
                            cacheKey: "home-season-best"))

        PagedRibbon(
            title: "\(next.season.title) \(String(next.year))",
            subtitle: "Анонсы следующего сезона по популярности",
            season: (next.season, next.year, "popularity"),
            spec: MediaSpec(order: "popularity",
                            filters: [URLQueryItem(name: "season", value: "\(next.season.rawValue)_\(next.year)"), tvKinds],
                            cacheKey: "home-season-next"))

        PagedRibbon(
            title: "Скоро выйдет",
            subtitle: "Анонсы, сначала ожидаемые",
            spec: MediaSpec(order: "popularity", status: "anons", cacheKey: "home-anons"))

        PagedRibbon(
            title: "Новинки на сайте",
            subtitle: "Недавно добавленные тайтлы",
            spec: MediaSpec(order: "created_at_desc", filters: [tvKinds], cacheKey: "home-new"))

        NewsPreview()
    }

    // MARK: Манга и ранобэ

    @ViewBuilder private func bookBlocks(_ kind: MediaKind) -> some View {
        let name = kind == .manga ? "манга" : "ранобэ"
        let tag = kind.rawValue

        PagedRibbon(
            title: "Сейчас выходит",
            subtitle: "Выходящая \(name), сначала популярная",
            spec: MediaSpec(kind: kind, order: "popularity", status: "ongoing", cacheKey: "home-\(tag)-ongoing"))

        PagedRibbon(
            title: "Лучшее",
            subtitle: "По оценке пользователей",
            spec: MediaSpec(kind: kind, order: "ranked", cacheKey: "home-\(tag)-best"))

        PagedRibbon(
            title: "Скоро выйдет",
            subtitle: "Анонсы, сначала ожидаемые",
            spec: MediaSpec(kind: kind, order: "popularity", status: "anons", cacheKey: "home-\(tag)-anons"))

        PagedRibbon(
            title: "Завершённое",
            subtitle: "Полностью изданное, сначала популярное",
            spec: MediaSpec(kind: kind, order: "popularity", status: "released", cacheKey: "home-\(tag)-released"))

        PagedRibbon(
            title: "Новинки на сайте",
            subtitle: "Недавно добавленные тайтлы",
            spec: MediaSpec(kind: kind, order: "created_at_desc", cacheKey: "home-\(tag)-new"))

        NewsPreview()
    }
}
