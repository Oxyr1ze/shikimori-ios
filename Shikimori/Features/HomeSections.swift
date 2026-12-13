import SwiftUI

/// Что именно загружать: вид, сортировка, статус, фильтры.
struct MediaSpec {
    var kind: MediaKind = .anime
    var order: String
    var status: String? = nil
    var filters: [URLQueryItem] = []
    var cacheKey: String? = nil
    /// Если по основным условиям ничего нет: повторить без статуса с этими фильтрами.
    var altFilters: [URLQueryItem]? = nil
    /// Скрывать аниме, которые уже есть в ваших списках (для «Рекомендаций»).
    var excludeOwned = false
}

/// Сезоны выхода аниме. Зима: янв–мар, весна: апр–июн, лето: июл–сен, осень: окт–дек.
enum AnimeSeason: String, CaseIterable, Identifiable {
    case winter, spring, summer, fall
    var id: String { rawValue }

    var title: String {
        switch self {
        case .winter: return "Зима"
        case .spring: return "Весна"
        case .summer: return "Лето"
        case .fall: return "Осень"
        }
    }

    static func current(_ date: Date = Date()) -> (season: AnimeSeason, year: Int) {
        let cal = Calendar.current
        let m = cal.component(.month, from: date)
        let y = cal.component(.year, from: date)
        switch m {
        case 1...3: return (.winter, y)
        case 4...6: return (.spring, y)
        case 7...9: return (.summer, y)
        default: return (.fall, y)
        }
    }

    static func next(_ date: Date = Date()) -> (season: AnimeSeason, year: Int) {
        let c = current(date)
        switch c.season {
        case .winter: return (.spring, c.year)
        case .spring: return (.summer, c.year)
        case .summer: return (.fall, c.year)
        case .fall: return (.winter, c.year + 1)
        }
    }
}

/// Постраничная выборка тайтлов для лент и экранов «Все».
@MainActor
final class PagedMedia: ObservableObject {
    private(set) var spec: MediaSpec
    let pageSize: Int

    @Published private(set) var items: [Media] = []
    @Published private(set) var loading = false
    @Published private(set) var hasMore = true
    @Published private(set) var loadedOnce = false
    @Published var error: String?
    private var page = 1
    private var started = false
    private var generation = 0

    var kind: MediaKind { spec.kind }

    init(spec: MediaSpec, pageSize: Int = 10) {
        self.spec = spec
        self.pageSize = pageSize
    }

    func start() async {
        guard !started else { return }
        started = true
        if let key = spec.cacheKey, let cached = DiskCache.load([Media].self, key: key) { items = cached }
        await fetch(reset: true)
    }

    func reload() async {
        started = true
        generation += 1
        await fetch(reset: true)
    }

    /// Новые условия (например, другой сезон или сортировка): список очищается и грузится заново.
    func apply(_ newSpec: MediaSpec) async {
        spec = newSpec
        started = true
        generation += 1
        items = []
        error = nil
        hasMore = true
        loadedOnce = false
        page = 1
        await fetch(reset: true)
    }

    /// Подгрузка, когда до конца списка остаётся несколько карточек.
    func loadMore(after item: Media) async {
        guard hasMore, !loading, let idx = items.firstIndex(where: { $0.id == item.id }), idx >= items.count - 4 else { return }
        await fetch(reset: false)
    }

    private func fetch(reset: Bool, attempt: Int = 0) async {
        if !reset && loading { return }
        let gen = generation
        loading = true
        defer { if gen == generation { loading = false; loadedOnce = true } }
        do {
            // При скрытии своих тайтлов может прийти почти пустая страница: берём следующие, пока не наберём.
            var result: [Media] = []
            var rawFull = false
            var pageNo = reset ? 1 : page
            var tries = 0
            let owned = Set(RateStore.shared.statuses.keys)
            repeat {
                let chunk = try await AuthManager.shared.media(
                    kind: spec.kind, order: spec.order, status: spec.status, filters: spec.filters,
                    page: pageNo, limit: pageSize)
                guard gen == generation else { return }
                rawFull = chunk.count >= pageSize
                result += spec.excludeOwned ? chunk.filter { !owned.contains("a-\($0.id)") } : chunk
                pageNo += 1
                tries += 1
            } while spec.excludeOwned && rawFull && result.count < pageSize && tries < 6
            if reset, result.isEmpty, let alt = spec.altFilters {
                spec.status = nil
                spec.filters = alt
                spec.altFilters = nil
                await fetch(reset: true, attempt: attempt)
                return
            }
            // Постеры, которые уже были у этих тайтлов, не теряем, если свежий ответ их не принёс
            var known: [Int: PosterURLs] = [:]
            for m in items { if let p = m.posterURLs { known[m.id] = p } }
            for i in result.indices where result[i].posterURLs == nil { result[i].posterURLs = known[result[i].id] }
            if reset {
                items = result
                page = pageNo
                if let key = spec.cacheKey, !result.isEmpty { DiskCache.save(result, key: key) }
            } else {
                let ids = Set(items.map(\.id))
                items += result.filter { !ids.contains($0.id) }
                page = pageNo
            }
            hasMore = rawFull
            error = nil
            let lacking = items.filter { $0.posterURLs == nil }.map(\.id)
            if !lacking.isEmpty { Task { await self.fillPosters(lacking, gen: gen) } }
        } catch is CancellationError {
        } catch {
            guard gen == generation else { return }
            if items.isEmpty, attempt < 2 {
                // сбой сети: пробуем ещё раз через пару секунд, не показывая ошибку сразу
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard gen == generation else { return }
                loading = false
                await fetch(reset: reset, attempt: attempt + 1)
                return
            }
            if items.isEmpty { self.error = error.localizedDescription }
        }
    }

    /// Повторный запрос постеров для тех, у кого их нет (первый запрос мог не пройти при большой нагрузке).
    private func fillPosters(_ ids: [Int], gen: Int) async {
        let posters = await AuthManager.shared.fetchPosters(ids: ids, kind: spec.kind)
        guard gen == generation, !posters.isEmpty else { return }
        for i in items.indices where items[i].posterURLs == nil {
            if let p = posters[items[i].id] { items[i].posterURLs = p }
        }
        if let key = spec.cacheKey, !items.isEmpty, page <= 2 { DiskCache.save(Array(items.prefix(pageSize)), key: key) }
    }
}

/// Лента на главной: 10 тайтлов, остальное — по нажатию на название блока.
struct PagedRibbon: View {
    let title: String
    let subtitle: String?
    /// Если задан, заголовок ведёт на экран сезона с фильтром, а не на обычный список.
    let season: (season: AnimeSeason, year: Int, sort: String)?
    @StateObject private var model: PagedMedia

    init(title: String, subtitle: String? = nil,
         season: (season: AnimeSeason, year: Int, sort: String)? = nil,
         spec: @autoclosure @escaping () -> MediaSpec) {
        self.title = title
        self.subtitle = subtitle
        self.season = season
        _model = StateObject(wrappedValue: PagedMedia(spec: spec(), pageSize: 10))
    }

    @ViewBuilder private var destination: some View {
        if let season {
            SeasonScreen(season: season.season, year: season.year, sort: season.sort)
        } else {
            MediaListScreen(title: title, spec: model.spec)
        }
    }

    /// Пустой список (например, нет анонсов) и без ошибки: блок не показываем.
    private var isEmptyResult: Bool { model.loadedOnce && !model.loading && model.items.isEmpty && model.error == nil }

    var body: some View {
        Group {
            if isEmptyResult { Color.clear.frame(height: 0) } else { content }
        }
        .task { await model.start() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                destination
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.bold))
                        if let subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HScroll {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        NavigationLink {
                            TitleView(ref: MediaRef(id: item.id, kind: model.kind))
                        } label: {
                            TitleCard(media: item, kind: model.kind, width: 124)
                        }
                        .buttonStyle(.pressable)
                        .ribbonScrollEffect()
                        .appearTransition(index)
                    }
                    if model.loading && model.items.isEmpty || (model.items.isEmpty && model.error == nil) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Theme.card)
                                .frame(width: 124, height: 186)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .appAnimation(.smooth(duration: 0.4), value: model.items.count)
                // фиксированная высота: карточка с названием не обрезается, даже если лента сначала показала заглушки
                .frame(height: 252, alignment: .top)
            }
            if let message = model.error, model.items.isEmpty {
                ErrorBanner(message: message) { Task { await model.reload() } }
                    .padding(.horizontal, 20)
            }
        }
    }
}

/// Сетка тайтлов с подгрузкой при прокрутке.
struct MediaGrid: View {
    @ObservedObject var source: PagedMedia
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 14, alignment: .top)] }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(source.items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink {
                        TitleView(ref: MediaRef(id: item.id, kind: source.kind))
                    } label: {
                        TitleCard(media: item, kind: source.kind)
                    }
                    .buttonStyle(.pressable)
                    .appearTransition(index)
                    .onAppear { Task { await source.loadMore(after: item) } }
                }
            }
            .padding(.horizontal, 20)
            if source.loading { ProgressView().padding() }
            if let message = source.error {
                ErrorBanner(message: message) { Task { await source.reload() } }.padding()
            }
            if source.loadedOnce, !source.loading, source.error == nil, source.items.isEmpty {
                ContentUnavailableView("Ничего не найдено", systemImage: "tray")
                    .padding(.top, 40)
            }
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
    }
}

/// Полный список ленты: свой постраничный загрузчик по 24 тайтла.
struct MediaListScreen: View {
    let title: String
    @StateObject private var source: PagedMedia

    init(title: String, spec: MediaSpec) {
        self.title = title
        var s = spec
        s.cacheKey = nil
        _source = StateObject(wrappedValue: PagedMedia(spec: s, pageSize: 24))
    }

    var body: some View {
        MediaGrid(source: source)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task { await source.start() }
    }
}

/// Экран сезона: заголовок и список меняются вместе с фильтром. Фильтр живёт только на этом экране и сбрасывается при выходе.
struct SeasonScreen: View {
    @State private var season: AnimeSeason
    @State private var year: Int
    @State private var sort: String
    @StateObject private var source: PagedMedia

    private static let sorts: [(String, String)] = [
        ("popularity", "Популярность"), ("ranked", "Оценка"), ("aired_on", "Дата выхода"), ("name", "Название")
    ]

    init(season: AnimeSeason, year: Int, sort: String) {
        _season = State(initialValue: season)
        _year = State(initialValue: year)
        _sort = State(initialValue: sort)
        _source = StateObject(wrappedValue: PagedMedia(spec: Self.spec(season, year, sort), pageSize: 24))
    }

    private static func spec(_ season: AnimeSeason, _ year: Int, _ sort: String) -> MediaSpec {
        MediaSpec(order: sort,
                  filters: [URLQueryItem(name: "season", value: "\(season.rawValue)_\(year)"),
                            URLQueryItem(name: "kind", value: "tv,movie,ova,ona")])
    }

    private var years: [Int] {
        let top = AnimeSeason.next().year + 1
        return Array((1960...top).reversed())
    }

    var body: some View {
        MediaGrid(source: source)
            .navigationTitle("\(season.title) \(String(year))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Menu("Сортировка") {
                            Picker("Сортировка", selection: $sort) {
                                ForEach(Self.sorts, id: \.0) { Text($0.1).tag($0.0) }
                            }
                        }
                        Menu("Сезон") {
                            Picker("Сезон", selection: $season) {
                                ForEach(AnimeSeason.allCases) { Text($0.title).tag($0) }
                            }
                        }
                        Menu("Год") {
                            Picker("Год", selection: $year) {
                                ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                    }
                    .tint(.primary)
                }
            }
            .task(id: "\(season.rawValue)-\(year)-\(sort)") {
                await source.apply(Self.spec(season, year, sort))
            }
    }
}

/// Свежие новости сайта: пять последних тем.
struct NewsPreview: View {
    @State private var topics: [Topic] = []
    @State private var started = false
    @ObservedObject private var names = CollectionNames.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                ForumView()
            } label: {
                HStack(spacing: 6) {
                    Text("Новости").font(.title3.weight(.bold))
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(spacing: 10) {
                ForEach(topics) { t in
                    NavigationLink {
                        TopicView(topic: t)
                    } label: {
                        row(t)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .task {
            guard !started else { return }
            started = true
            if let cached = DiskCache.load([Topic].self, key: "home-news") { topics = cached }
            if let fresh = try? await AuthManager.shared.topics(forum: "news", page: 1, limit: 5), !fresh.isEmpty {
                topics = Array(fresh.prefix(5))
                DiskCache.save(topics, key: "home-news")
            }
        }
    }

    private func row(_ t: Topic) -> some View {
        HStack(alignment: .center, spacing: 12) {
            let posters = t.posterURLs
            if !posters.isEmpty {
                PosterView(urls: posters, radius: 10).frame(width: 46)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(t.dateText).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Label("\(t.commentsCount ?? 0)", systemImage: "bubble.left").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Быстрые переходы под заголовком.
struct HomeShortcuts: View {
    let kind: MediaKind
    @Binding var randomRef: MediaRef?
    @State private var busy = false

    private var randomTitle: String { busy ? "Ищу…" : "Случайное" }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                if kind == .anime {
                    NavigationLink { CalendarView() } label: {
                        tile("Календарь", "calendar", [Color(red: 0.29, green: 0.64, blue: 1.0), Color(red: 0.18, green: 0.42, blue: 0.88)])
                    }
                }
                NavigationLink { ForumView() } label: {
                    tile("Форум", "bubble.left.and.bubble.right.fill", [Color(red: 0.63, green: 0.49, blue: 1.0), Color(red: 0.42, green: 0.29, blue: 0.88)])
                }
                NavigationLink { ClubsView() } label: {
                    tile("Клубы", "person.3.fill", [Color(red: 0.25, green: 0.76, blue: 0.42), Color(red: 0.12, green: 0.56, blue: 0.29)])
                }
                Button {
                    guard !busy else { return }
                    busy = true
                    Task {
                        if let list = try? await AuthManager.shared.media(kind: kind, order: "random", page: 1, limit: 1), let first = list.first {
                            randomRef = MediaRef(id: first.id, kind: kind)
                        }
                        busy = false
                    }
                } label: {
                    tile(randomTitle, "dice.fill", [Color(red: 1.0, green: 0.62, blue: 0.29), Color(red: 0.88, green: 0.39, blue: 0.16)])
                }
            }
            if kind == .anime {
                NavigationLink { RecommendView() } label: { banner }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    /// Широкая карточка «Рекомендации»: главный переход из быстрых.
    private var banner: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(LinearGradient(colors: [Color(red: 1.0, green: 0.42, blue: 0.62), Color(red: 0.85, green: 0.22, blue: 0.45)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Рекомендации").font(.headline.weight(.bold))
                Text("Что посмотреть по вашим жанрам и оценкам").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func tile(_ title: String, _ icon: String, _ colors: [Color]) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
