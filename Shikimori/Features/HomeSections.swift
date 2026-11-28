import SwiftUI

/// Постраничная выборка тайтлов для лент и экранов «Все»: первая страница из кэша сразу, остальные подгружаются при прокрутке.
@MainActor
final class PagedMedia: ObservableObject {
    let kind: MediaKind
    let order: String
    let status: String?
    let filters: [URLQueryItem]
    let pageSize: Int
    let cacheKey: String?

    @Published private(set) var items: [Media] = []
    @Published private(set) var loading = false
    @Published private(set) var hasMore = true
    @Published var error: String?
    private var page = 1
    private var started = false

    init(kind: MediaKind = .anime, order: String, status: String? = nil, filters: [URLQueryItem] = [], pageSize: Int = 12, cacheKey: String? = nil) {
        self.kind = kind
        self.order = order
        self.status = status
        self.filters = filters
        self.pageSize = pageSize
        self.cacheKey = cacheKey
    }

    func start() async {
        guard !started else { return }
        started = true
        if let key = cacheKey, let cached = DiskCache.load([Media].self, key: key) { items = cached }
        await fetch(reset: true)
    }

    func reload() async {
        started = true
        await fetch(reset: true)
    }

    /// Подгрузка, когда до конца ленты остаётся несколько карточек.
    func loadMore(after item: Media) async {
        guard hasMore, !loading, let idx = items.firstIndex(where: { $0.id == item.id }), idx >= items.count - 4 else { return }
        await fetch(reset: false)
    }

    private func fetch(reset: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await AuthManager.shared.media(
                kind: kind, order: order, status: status, filters: filters, page: reset ? 1 : page, limit: pageSize)
            if reset {
                items = result
                page = 2
                if let key = cacheKey, !result.isEmpty { DiskCache.save(result, key: key) }
            } else {
                let known = Set(items.map(\.id))
                items += result.filter { !known.contains($0.id) }
                page += 1
            }
            hasMore = result.count >= pageSize
            error = nil
        } catch is CancellationError {
        } catch {
            if items.isEmpty { self.error = error.localizedDescription }
        }
    }
}

/// Лента на главной: подгружается, когда экран дошёл до неё, и дальше по мере прокрутки вправо.
struct PagedRibbon: View {
    let title: String
    let subtitle: String?
    @StateObject private var model: PagedMedia

    init(title: String, subtitle: String? = nil, model: @autoclosure @escaping () -> PagedMedia) {
        self.title = title
        self.subtitle = subtitle
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                MediaListScreen(title: title, source: model)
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

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(model.items) { item in
                        NavigationLink {
                            TitleView(ref: MediaRef(id: item.id, kind: model.kind))
                        } label: {
                            TitleCard(media: item, kind: model.kind, width: 124)
                        }
                        .buttonStyle(.plain)
                        .onAppear { Task { await model.loadMore(after: item) } }
                    }
                    if model.loading || (model.items.isEmpty && model.error == nil) {
                        ForEach(0..<(model.items.isEmpty ? 3 : 1), id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Theme.card)
                                .frame(width: 124, height: 186)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            if let message = model.error, model.items.isEmpty {
                ErrorBanner(message: message) { Task { await model.reload() } }
                    .padding(.horizontal, 20)
            }
        }
        .task { await model.start() }
    }
}

/// Полный список ленты сеткой, с подгрузкой при прокрутке.
struct MediaListScreen: View {
    let title: String
    @ObservedObject var source: PagedMedia
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(source.items) { item in
                    NavigationLink {
                        TitleView(ref: MediaRef(id: item.id, kind: source.kind))
                    } label: {
                        TitleCard(media: item, kind: source.kind)
                    }
                    .buttonStyle(.plain)
                    .onAppear { Task { await source.loadMore(after: item) } }
                }
            }
            .padding(.horizontal, 20)
            if source.loading { ProgressView().padding() }
            if let message = source.error {
                ErrorBanner(message: message) { Task { await source.reload() } }.padding()
            }
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await source.start() }
    }
}

/// «Сегодня выходит»: серии из календаря на сегодня, со временем выхода.
struct TodayRibbon: View {
    @StateObject private var model = CalendarModel()

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    private var items: [CalendarItem] {
        let today = Calendar.current.startOfDay(for: Date())
        return model.days.first(where: { $0.id == today })?.items ?? []
    }

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink {
                        CalendarView()
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Сегодня выходит").font(.title3.weight(.bold))
                                Text("\(items.count) серий · календарь").font(.caption).foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 20)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(items) { item in
                                NavigationLink {
                                    TitleView(ref: MediaRef(id: item.anime.id, kind: .anime))
                                } label: {
                                    card(item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
        }
        .task {
            model.restore()
            await model.load()
        }
    }

    private func card(_ item: CalendarItem) -> some View {
        let aired = (item.date ?? .distantFuture) < Date()
        return VStack(alignment: .leading, spacing: 6) {
            PosterView(urls: item.anime.thumbCandidates, radius: 20, rateKey: RateStore.key(.anime, item.anime.id))
                .frame(width: 124, height: 186)
            Text(item.anime.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: 124, alignment: .leading)
            HStack(spacing: 5) {
                if let n = item.nextEpisode { Text("Эп \(n)").foregroundStyle(.secondary) }
                if let d = item.date {
                    if aired {
                        Label("вышла", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text(Self.timeFormat.string(from: d)).foregroundStyle(Theme.accent).fontWeight(.semibold)
                    }
                }
            }
            .font(.caption2)
        }
        .opacity(aired ? 0.8 : 1)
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
    @Binding var randomRef: MediaRef?
    @State private var busy = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                NavigationLink { CalendarView() } label: { chip("Календарь", "calendar") }
                NavigationLink { ForumView() } label: { chip("Форум", "bubble.left.and.bubble.right") }
                Button {
                    guard !busy else { return }
                    busy = true
                    Task {
                        if let list = try? await AuthManager.shared.media(kind: .anime, order: "random", page: 1, limit: 1), let first = list.first {
                            randomRef = MediaRef(id: first.id, kind: .anime)
                        }
                        busy = false
                    }
                } label: {
                    chip(busy ? "Ищу…" : "Случайное аниме", "dice")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    private func chip(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.card, in: Capsule())
    }
}
