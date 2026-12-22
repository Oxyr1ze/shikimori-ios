import SwiftUI

struct HomeView: View {
    @ObservedObject private var auth = AuthManager.shared
    @State private var randomRef: MediaRef?
    @State private var refreshID = UUID()
    @State private var kindRaw = AppPrefs.startKind.rawValue
    @State private var mailURL: IdentifiedURL?

    private var kind: MediaKind { MediaKind(rawValue: kindRaw) ?? .anime }
    private var kindBinding: Binding<MediaKind> {
        Binding(get: { kind }, set: { kindRaw = $0.rawValue })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Ленивая колонка: блоки начинают загружаться только когда экран доходит до них
                LazyVStack(alignment: .leading, spacing: 28) {
                    // Переключатель стоит вне блоков, которые пересоздаются при смене раздела
                    GlassTabBar(items: MediaKind.allCases, selection: kindBinding, stretch: true) { $0.title }
                        .padding(.horizontal, 20)

                    // Блоки меняются сразу, без наложения старых на новые (раньше «перетекание» оставляло призраки)
                    LazyVStack(alignment: .leading, spacing: 28) {
                        HomeShortcuts(kind: kind, randomRef: $randomRef)

                        switch kind {
                        case .anime: animeBlocks
                        case .manga: bookBlocks(.manga)
                        case .ranobe: bookBlocks(.ranobe)
                        }
                    }
                    .id("\(refreshID)-\(kindRaw)")
                }
                .padding(.vertical, 12)
                .padding(.bottom, 100)
            }
            .background(AppBackground())
            .navigationTitle("Shikimori")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if auth.isAuthorized {
                    // Почта сайта (новости, уведомления, сообщения) открывается как сам сайт; вкладки переключаются на нём
                    Button {
                        if let name = AuthManager.shared.user?.nickname {
                            let path = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                            if let url = URL(string: "\(ShikiConfig.host)/\(path)/messages/news") { mailURL = IdentifiedURL(url: url) }
                        }
                    } label: { Image(systemName: "envelope") }
                    .tint(.primary)
                    .accessibilityLabel("Почта")
                    }
                }
            }
            .sheet(item: $mailURL) { SafariSheet(url: $0.url).ignoresSafeArea() }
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

        PagedRibbon(
            title: "Сейчас выходит",
            subtitle: "Онгоинги",
            spec: MediaSpec(order: "popularity", status: "ongoing", cacheKey: "home-ongoing"))

        PagedRibbon(
            title: "\(current.season.title) \(String(current.year))",
            subtitle: "Аниме сезона",
            season: (current.season, current.year, "popularity"),
            spec: MediaSpec(order: "popularity",
                            filters: [URLQueryItem(name: "season", value: "\(current.season.rawValue)_\(current.year)"), tvKinds],
                            cacheKey: "home-season-pop"))

        PagedRibbon(
            title: "\(next.season.title) \(String(next.year))",
            subtitle: "Анонсы сезона",
            season: (next.season, next.year, "popularity"),
            spec: MediaSpec(order: "popularity",
                            filters: [URLQueryItem(name: "season", value: "\(next.season.rawValue)_\(next.year)"), tvKinds],
                            cacheKey: "home-season-next"))

        PagedRibbon(
            title: "Скоро выйдет",
            subtitle: "Анонсы",
            spec: MediaSpec(order: "popularity", status: "anons", cacheKey: "home-anons"))

        PagedRibbon(
            title: "Новинки на сайте",
            subtitle: "Недавно добавленные",
            spec: MediaSpec(order: "created_at_desc", filters: [tvKinds], cacheKey: "home-new"))

        NewsPreview()
    }

    // MARK: Манга и ранобэ

    @ViewBuilder private func bookBlocks(_ kind: MediaKind) -> some View {
        let tag = kind.rawValue

        PagedRibbon(
            title: "Сейчас выходит",
            subtitle: "Онгоинги",
            spec: MediaSpec(kind: kind, order: "popularity", status: "ongoing", cacheKey: "home-\(tag)-ongoing"))

        if kind == .manga {
            PagedRibbon(
                title: "Скоро выйдет",
                subtitle: "Анонсы",
                spec: MediaSpec(kind: kind, order: "popularity", status: "anons", cacheKey: "home-\(tag)-anons"))
        }

        PagedRibbon(
            title: "Новинки на сайте",
            subtitle: "Недавно добавленные",
            spec: MediaSpec(kind: kind, order: "created_at_desc", cacheKey: "home-\(tag)-new"))

        NewsPreview()
    }
}
