import SwiftUI

@MainActor
final class CatalogModel: ObservableObject {
    @Published var kind: MediaKind = .anime
    @Published var filters = CatalogFilters()
    @Published var query = ""
    @Published var items: [Media] = []
    @Published var loading = false
    @Published var error: String?
    private var page = 1
    private var hasMore = true
    private var generation = 0

    /// Ключ кэша: тип, сортировка, поиск и все выбранные фильтры (первая страница результата).
    private var cacheKey: String {
        let q = filters.queryItems(kind: kind).map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        let text = query.trimmingCharacters(in: .whitespaces)
        return "catalog-\(kind.path)-\(filters.order)-\(text)-\(Self.stableHash(q))"
    }

    /// hashValue в Swift меняется при каждом запуске приложения, поэтому нужен свой постоянный хэш.
    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
        return String(h, radix: 16)
    }

    func reload() async {
        generation += 1
        page = 1
        hasMore = true
        // Сохранённая первая страница показывается сразу, свежие данные заменят её
        if let cached = DiskCache.load([Media].self, key: cacheKey), !cached.isEmpty {
            items = cached
            fromCache = true
        } else {
            items = []
            fromCache = false
        }
        await loadMore()
    }

    @Published var fromCache = false

    func loadMore(after current: Media? = nil) async {
        if let current, let last = items.suffix(6).first, current.id != last.id,
           !items.suffix(6).contains(where: { $0.id == current.id }) { return }
        guard hasMore, !loading else { return }
        loading = true
        error = nil
        let gen = generation
        do {
            let result = try await AuthManager.shared.media(
                kind: kind, order: filters.order, search: query.trimmingCharacters(in: .whitespaces),
                filters: filters.queryItems(kind: kind), page: page, limit: 24)
            guard gen == generation else { loading = false; return }
            if page == 1 {
                items = result
                fromCache = false
                if !result.isEmpty { DiskCache.save(result, key: cacheKey) }
            } else {
                let known = Set(items.map(\.id))
                items += result.filter { !known.contains($0.id) }
            }
            hasMore = result.count >= 24
            page += 1
        } catch is CancellationError {
        } catch {
            if gen == generation {
                // Нет сети: оставляем сохранённую страницу и сообщаем об этом
                self.error = (fromCache && !items.isEmpty) ? offlineMessage : error.localizedDescription
            }
        }
        loading = false
    }
}

private struct SearchKey: Equatable {
    let filters: CatalogFilters
    let query: String
}

struct CatalogView: View {
    @Namespace private var zoom
    @StateObject private var model = CatalogModel()
    @StateObject private var data = FilterData()
    @State private var showFilters = false
    @State private var randomRef: MediaRef?
    @State private var randomBusy = false
    @State private var applied = CatalogFilters()
    @State private var appliedQuery = ""
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    private var cardSize: CardSize { CardSize(rawValue: cardSizeRaw) ?? .medium }
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: cardSize.minWidth), spacing: 14, alignment: .top)] }

    private func openRandom() async {
        guard !randomBusy else { return }
        randomBusy = true
        defer { randomBusy = false }
        let kind = model.kind
        if let list = try? await AuthManager.shared.media(
            kind: kind, order: "random", search: model.query.trimmingCharacters(in: .whitespaces), filters: model.filters.queryItems(kind: kind), page: 1, limit: 1),
           let first = list.first {
            randomRef = MediaRef(id: first.id, kind: kind)
        }
    }


    // MARK: Плашки включённых фильтров

    private struct FilterChip: Identifiable {
        let id: String
        let title: String
        let clear: (inout CatalogFilters) -> Void
    }

    private var activeChips: [FilterChip] {
        let f = model.filters
        var r: [FilterChip] = []
        func add(_ id: String, _ title: String, _ clear: @escaping (inout CatalogFilters) -> Void) {
            r.append(FilterChip(id: id, title: title, clear: clear))
        }
        if f.order != CatalogFilters.defaultOrder {
            let name = CatalogOptions.orders(for: model.kind).first { $0.0 == f.order }?.1 ?? "Сортировка"
            add("order", name) { $0.order = CatalogFilters.defaultOrder }
        }
        if !f.myList.isEmpty { add("myList", "Мой список · \(f.myList.count)") { $0.myList = [] } }
        if !f.statuses.isEmpty { add("statuses", "Статус · \(f.statuses.count)") { $0.statuses = [] } }
        if !f.kinds.isEmpty { add("kinds", "Тип · \(f.kinds.count)") { $0.kinds = [] } }
        if !f.genreIDs.isEmpty { add("genres", "Жанры · \(f.genreIDs.count)") { $0.genreIDs = [] } }
        if !f.seasons.isEmpty || f.yearFrom > 0 || f.yearTo > 0 {
            add("years", "Год") { $0.seasons = []; $0.yearFrom = 0; $0.yearTo = 0 }
        }
        if !f.durations.isEmpty { add("durations", "Длительность") { $0.durations = [] } }
        if !f.ratings.isEmpty { add("ratings", "Возраст") { $0.ratings = [] } }
        if !f.origins.isEmpty { add("origins", "Первоисточник") { $0.origins = [] } }
        if !f.studioIDs.isEmpty { add("studios", "Студия") { $0.studioIDs = [] } }
        if !f.publisherIDs.isEmpty { add("publishers", "Издатель") { $0.publisherIDs = [] } }
        if f.minScore > 0 { add("score", "Оценка от \(f.minScore)") { $0.minScore = 0 } }
        return r
    }

    private var chipsRow: some View {
        HScroll {
            HStack(spacing: 8) {
                ForEach(activeChips) { chip in
                    Button {
                        var f = model.filters
                        chip.clear(&f)
                        model.filters = f
                    } label: {
                        HStack(spacing: 5) {
                            Text(chip.title)
                            Image(systemName: "xmark").font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Убрать фильтр: \(chip.title)")
                }
                Button {
                    model.filters = CatalogFilters()
                } label: {
                    Text("Сбросить").font(.footnote.weight(.bold)).foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Тип", selection: $model.kind) {
                        ForEach(MediaKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if !activeChips.isEmpty { chipsRow }

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            NavigationLink(value: MediaRef(id: item.id, kind: model.kind)) {
                                TitleCard(media: item, kind: model.kind)
                            }
                            .buttonStyle(.pressable)
                            .matchedTransitionSource(id: MediaRef(id: item.id, kind: model.kind), in: zoom)
                            .appearTransition(index % 12)
                            .onAppear { Task { await model.loadMore(after: item) } }
                        }
                    }
                    .animation(.smooth(duration: 0.35), value: "\(model.kind.rawValue)|\(model.items.first?.id ?? 0)|\(model.items.count)")

                    if model.loading { ProgressView().padding() }
                    if let message = model.error {
                        ErrorBanner(message: message) { Task { await model.loadMore() } }
                    }
                    if !model.loading && model.error == nil && model.items.isEmpty && !applied.isEmpty || (!model.loading && model.items.isEmpty && !model.query.isEmpty && model.error == nil) {
                        ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass",
                                               description: Text("Измените запрос или уберите часть фильтров"))
                            .padding(.top, 20)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
            .background(AppBackground())
            .navigationTitle("Каталог")
            .searchable(text: $model.query, prompt: "Поиск в каталоге")
            .navigationDestination(for: MediaRef.self) { TitleView(ref: $0).navigationTransition(.zoom(sourceID: $0, in: zoom)) }
            .task { if model.items.isEmpty { await model.reload() } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if randomBusy {
                        ProgressView()
                    } else {
                        Button { Task { await openRandom() } } label: { Image(systemName: "shuffle") }
                            .tint(.primary)
                            .accessibilityLabel("Случайное")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showFilters = true } label: {
                        Image(systemName: model.filters.count > 0
                              ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    }
                    .tint(.primary)
                    .accessibilityLabel("Фильтры и сортировка")
                }
            }
            .navigationDestination(item: $randomRef) { TitleView(ref: $0) }
            .sheet(isPresented: $showFilters) {
                CatalogFiltersView(kind: model.kind, filters: $model.filters, data: data)
                    .presentationDetents([.large])
            }
            .task(id: model.kind) { await data.load(kind: model.kind) }
            .task(id: SearchKey(filters: model.filters, query: model.query)) {
                // Небольшая пауза: пока человек отмечает пункты в меню или печатает, список не перестраивается
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
                if applied != model.filters || appliedQuery != model.query {
                    applied = model.filters
                    appliedQuery = model.query
                    await model.reload()
                }
            }
            .onChange(of: model.kind) { _, _ in
                model.filters = CatalogFilters()
                applied = CatalogFilters()
                Task { await model.reload() }
            }
        }
    }
}
