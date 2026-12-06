import SwiftUI

// MARK: Общий постраничный загрузчик

/// Постраничная подгрузка простого списка (участники, персонажи, картинки, клубы).
@MainActor
final class PagedLoader<T: Hashable>: ObservableObject {
    @Published private(set) var items: [T] = []
    @Published private(set) var loading = false
    @Published private(set) var hasMore = true
    @Published var error: String?
    private var page = 1
    private var generation = 0
    private let pageSize: Int
    private let fetch: (Int) async throws -> [T]

    init(pageSize: Int, fetch: @escaping (Int) async throws -> [T]) {
        self.pageSize = pageSize
        self.fetch = fetch
    }

    func start() async {
        guard items.isEmpty, !loading else { return }
        await load(reset: true)
    }

    func reload() async {
        generation += 1
        await load(reset: true)
    }

    func loadMore(after item: T) async {
        guard hasMore, !loading, let idx = items.firstIndex(of: item), idx >= items.count - 4 else { return }
        await load(reset: false)
    }

    private func load(reset: Bool) async {
        let gen = generation
        loading = true
        defer { if gen == generation { loading = false } }
        do {
            let result = try await fetch(reset ? 1 : page)
            guard gen == generation else { return }
            if reset {
                items = result
                page = 2
            } else {
                let known = Set(items)
                items += result.filter { !known.contains($0) }
                page += 1
            }
            hasMore = result.count >= pageSize
            error = nil
        } catch is CancellationError {
        } catch {
            if gen == generation, items.isEmpty { self.error = error.localizedDescription }
        }
    }
}

// MARK: Список клубов

@MainActor
final class ClubsModel: ObservableObject {
    @Published private(set) var items: [Club] = []
    @Published private(set) var pinned: [Club] = []
    @Published private(set) var loading = false
    @Published private(set) var hasMore = true
    @Published var error: String?
    private var page = 1
    private var search = ""
    /// Закреплённые клубы сайта (Clubs::Query::FAVOURED_IDS): на сайте они идут первыми, отдельно от остальных.
    static let pinnedIDs = [72, 315, 2046, 1093, 811, 4321]
    private var generation = 0
    private let pageSize = 30

    @Published private(set) var loaded = false
    private var pinnedStarted = false
    /// Закреплённые клубы, которые так и не удалось загрузить (показывается кнопка «повторить»).
    @Published private(set) var pinnedMissing: [Int] = []

    func retryPinned() {
        pinnedStarted = false
        pinnedMissing = []
        startPinned()
    }

    func load(search: String) async {
        generation += 1
        self.search = search
        page = 1
        hasMore = true
        error = nil
        if search.isEmpty {
            if items.isEmpty, let cached = DiskCache.load([Club].self, key: "clubs-first-v1") {
                items = cached.filter { !Self.pinnedIDs.contains($0.id) }
            }
            if pinned.isEmpty, let cached = DiskCache.load([Club].self, key: "clubs-pinned-v2") { pinned = cached }
            startPinned()
        } else {
            pinned = []
            items = []
            loaded = false
        }
        await fetch(reset: true)
    }

    /// Закреплённые клубы грузятся в фоне по одному (страница клуба у сайта тяжёлая) и не задерживают список.
    private func startPinned() {
        guard !pinnedStarted else { return }
        pinnedStarted = true
        Task { [weak self] in
            var found: [Int: Club] = [:]
            await withTaskGroup(of: (Int, Club?).self) { group in
                for id in Self.pinnedIDs {
                    group.addTask {
                        // тяжёлые клубы иногда не отвечают с первого раза: до трёх попыток с паузой
                        // у самых больших клубов ответ сайта очень тяжёлый: с каждой попыткой ждём дольше
                        for attempt in 0..<3 {
                            let wait: TimeInterval = [25, 60, 90][attempt]
                            if let club = try? await AuthManager.shared.club(id: id, timeout: wait) { return (id, club) }
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                        }
                        return (id, nil)
                    }
                }
                for await (id, club) in group {
                    guard let club else { continue }
                    found[id] = club
                    await MainActor.run {
                        guard let self, self.search.isEmpty else { return }
                        self.pinned = Self.pinnedIDs.compactMap { found[$0] }
                    }
                }
            }
            await MainActor.run {
                guard let self else { return }
                // сохраняем только полный набор, чтобы неполный результат не закрепился на телефоне
                self.pinnedMissing = Self.pinnedIDs.filter { found[$0] == nil }
                if found.count == Self.pinnedIDs.count { DiskCache.save(Self.pinnedIDs.compactMap { found[$0] }, key: "clubs-pinned-v2") }
                self.pinnedStarted = found.count == Self.pinnedIDs.count
            }
        }
    }

    func loadMore(after club: Club) async {
        guard hasMore, !loading, let idx = items.firstIndex(of: club), idx >= items.count - 5 else { return }
        await fetch(reset: false)
    }

    private func fetch(reset: Bool) async {
        let gen = generation
        loading = true
        defer { if gen == generation { loading = false } }
        do {
            let result = try await AuthManager.shared.clubs(search: search, page: page, limit: pageSize)
            guard gen == generation else { return }
            if reset {
                items = result.filter { !Self.pinnedIDs.contains($0.id) || !search.isEmpty }
                if search.isEmpty { DiskCache.save(result, key: "clubs-first-v1") }
            } else {
                let known = Set(items.map(\.id))
                items += result.filter { !known.contains($0.id) && (!Self.pinnedIDs.contains($0.id) || !search.isEmpty) }
            }
            page += 1
            hasMore = result.count >= pageSize
            error = nil
            loaded = true
        } catch is CancellationError {
        } catch {
            if gen == generation {
                loaded = true
                if items.isEmpty || search.isEmpty == false { items = reset ? [] : items }
                self.error = items.isEmpty ? error.localizedDescription : nil
            }
        }
    }
}

struct ClubsView: View {
    @StateObject private var model = ClubsModel()
    @State private var query = ""

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if !model.pinned.isEmpty {
                    Text("Избранные").font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
                    HScroll {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(model.pinned.enumerated()), id: \.element.id) { index, club in
                                NavigationLink { ClubView(club: club) } label: { PinnedClubCard(club: club) }
                                    .buttonStyle(.pressable)
                                    .ribbonScrollEffect()
                                    .appearTransition(index)
                            }
                        }
                    }
                    .padding(.horizontal, -20)
                    .padding(.leading, 20)
                    if !model.pinnedMissing.isEmpty && query.isEmpty {
                        Button {
                            model.retryPinned()
                        } label: {
                            Label("Не загрузились клубы: \(model.pinnedMissing.map(String.init).joined(separator: ", ")). Повторить", systemImage: "arrow.clockwise")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                    Text("Все клубы").font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, club in
                    NavigationLink { ClubView(club: club) } label: { ClubRow(club: club) }
                        .buttonStyle(.pressable)
                        .appearTransition(index)
                        .onAppear { Task { await model.loadMore(after: club) } }
                }
                if model.loading || !model.loaded { ProgressView().padding() }
                if let message = model.error {
                    ErrorBanner(message: message) { Task { await model.load(search: query) } }
                }
                if model.loaded, !model.loading, model.error == nil, model.items.isEmpty, model.pinned.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "Клубов пока нет" : "Ничего не найдено", systemImage: "person.3")
                        .padding(.top, 40)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Клубы")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Поиск клубов")
        .refreshable { await model.load(search: query) }
        .task(id: query) {
            // при вводе ждём паузу, чтобы не отправлять запрос на каждую букву
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 450_000_000) }
            guard !Task.isCancelled else { return }
            await model.load(search: query)
        }
    }
}

private func clubsHeader(_ title: String) -> some View {
    Text(title)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .textCase(.uppercase)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
}

struct ClubLogoView: View {
    let club: Club
    var size: CGFloat = 56

    var body: some View {
        Color(UIColor.tertiarySystemFill)
            .frame(width: size, height: size)
            .overlay { RemoteImage(urls: club.logoURLs, placeholder: "person.3.fill") }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// Карточка закреплённого клуба в ленте: крупный логотип и название.
struct PinnedClubCard: View {
    let club: Club

    var body: some View {
        VStack(spacing: 10) {
            ClubLogoView(club: club, size: 84)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            Text(club.name)
                .font(.subheadline.weight(.bold))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 10)
        .frame(width: 150)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct ClubRow: View {
    let club: Club

    var body: some View {
        HStack(spacing: 14) {
            ClubLogoView(club: club, size: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(club.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if club.isCensored == true {
                    Text("18+")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.red.opacity(0.15), in: Capsule())
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
    }
}

// MARK: Страница клуба

@MainActor
final class ClubModel: ObservableObject {
    @Published var profile: ClubProfile?
    @Published var descriptionPreview = ""
    @Published var topics: [Topic] = []
    @Published var pages: [ClubPageLink] = []
    @Published var membersCount: Int?
    @Published var descriptionLoading = true
    @Published var descriptionError: String?
    private var started = false

    /// Каждый раздел клуба загружается отдельным запросом и появляется, как только готов:
    /// «профиль» клуба у сайта тяжёлый (особенно у больших клубов) и не должен задерживать остальное.
    func load(_ club: Club) async {
        guard !started else { return }
        started = true
        profile = ClubProfile(club: club)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadDescription(club) }
            group.addTask { await self.loadMembers(club) }
            group.addTask { await self.loadMedia(club, .anime) }
            group.addTask { await self.loadMedia(club, .manga) }
            group.addTask { await self.loadMedia(club, .ranobe) }
            group.addTask { await self.loadCharacters(club) }
            group.addTask { await self.loadImages(club) }
            group.addTask { await self.loadTopics(club) }
            group.addTask { await self.loadPages(club) }
        }
    }

    var ranobe: [Media] = []

    func retry(_ club: Club) async {
        started = false
        descriptionError = nil
        descriptionLoading = true
        await load(club)
    }

    private func loadDescription(_ club: Club) async {
        do {
            let p = try await AuthManager.shared.clubProfile(id: club.id)
            profile?.descriptionHtml = p.descriptionHtml
            profile?.topicId = p.topicId
            // описания клубов оформлены своими стилями и сетками: в приложении короткая выдержка, остальное на сайте
            let html = String(p.descriptionHtml?.prefix(12000) ?? "")
            descriptionPreview = await Task.detached(priority: .userInitiated) { Self.preview(html) }.value
            descriptionError = nil
        } catch is CancellationError {
        } catch {
            descriptionError = "Описание не загрузилось: \(error.localizedDescription)"
        }
        descriptionLoading = false
    }

    nonisolated static func preview(_ html: String) -> String {
        var t = html
        for pattern in ["<style[^>]*>.*?</style>", "<script[^>]*>.*?</script>", "<[^>]+>"] {
            t = t.replacingOccurrences(of: pattern, with: pattern == "<[^>]+>" ? " " : "", options: [.regularExpression, .caseInsensitive])
        }
        for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count > 320 {
            var cut = String(t.prefix(320))
            if let sp = cut.lastIndex(of: " ") { cut = String(cut[..<sp]) }
            return cut + "…"
        }
        return t
    }

    private func loadTopics(_ club: Club) async {
        topics = (try? await AuthManager.shared.clubTopics(id: club.id, page: 1, limit: 10)) ?? []
    }

    private func loadPages(_ club: Club) async {
        let info = await AuthManager.shared.clubSiteInfo(id: club.id)
        pages = info.pages
        membersCount = info.members
    }

    private func loadMembers(_ club: Club) async {
        if let list = try? await AuthManager.shared.clubMembers(id: club.id, page: 1, limit: 12) { profile?.members = list }
    }

    private func loadMedia(_ club: Club, _ kind: MediaKind) async {
        guard let list = try? await AuthManager.shared.clubMedia(id: club.id, kind: kind, page: 1, limit: 12) else { return }
        switch kind {
        case .anime: profile?.animes = list
        case .manga: profile?.mangas = list
        case .ranobe: ranobe = list; objectWillChange.send()
        }
    }

    private func loadCharacters(_ club: Club) async {
        if let list = try? await AuthManager.shared.clubCharacters(id: club.id, page: 1, limit: 12) { profile?.characters = list }
    }

    private func loadImages(_ club: Club) async {
        if let list = try? await AuthManager.shared.clubImages(id: club.id, page: 1, limit: 12) { profile?.images = list }
    }
}

struct ClubView: View {
    let club: Club
    @StateObject private var model = ClubModel()
    @State private var siteURL: URL?
    @State private var sitePage: ClubPageLink?
    @State private var viewer: ViewerState?
    @State private var scrollY: CGFloat = 0
    private let previewCount = 12

    var body: some View {
        let p = model.profile
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                shortcuts
                description
                if let p {
                    topicsBlock
                    members(p)
                    mediaStrip("Аниме", p.animes, .anime)
                    mediaStrip("Манга", p.mangas, .manga)
                    mediaStrip("Ранобэ", model.ranobe, .ranobe)
                    characters(p)
                    images(p)
                    CommentsLink(topicID: p.topicId, title: club.name)
                }
            }
            .padding(20)
            .padding(.top, 40)
            .padding(.bottom, 100)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, new in
            scrollY = max(0, new)
        }
        .background(alignment: .top) { PosterBackdrop(urls: club.logoURLs, scrollY: scrollY) }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let url = club.pageURL {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .tint(.primary)
                }
            }
        }
        .task { await model.load(club) }
        .fullScreenCover(item: $viewer) { ImageViewer(images: $0.images, index: $0.index) }
        .sheet(item: $sitePage) { page in
            SafariSheet(url: page.url(clubID: club.id)).ignoresSafeArea()
        }
        .sheet(item: Binding(get: { siteURL.map { IdentifiedURL(url: $0) } }, set: { siteURL = $0?.url })) { item in
            SafariSheet(url: item.url).ignoresSafeArea()
        }
    }

    // MARK: Блоки

    private var header: some View {
        VStack(spacing: 8) {
            ClubLogoView(club: club, size: 140)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                .padding(.bottom, 8)
            Text(club.name)
                .font(.system(size: 28, weight: .heavy))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            let chips = [club.isCensored == true ? "18+" : nil,
                         model.membersCount.map { "\($0.formatted()) участников" },
                         club.joinText, club.commentText].compactMap { $0 }
            if !chips.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(chips, id: \.self) { c in
                        Text(c)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(c == "18+" ? Color.red : Color.primary)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(c == "18+" ? Color.red.opacity(0.16) : Color.primary.opacity(0.1), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func shortcutTile(_ title: String, _ icon: String, _ colors: [Color]) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            Text(title).font(.footnote.weight(.bold)).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
    }

    /// Быстрые плитки: участники, страницы клуба (меню), картинки.
    private var shortcuts: some View {
        HStack(spacing: 10) {
            NavigationLink { ClubMembersPage(club: club) } label: {
                shortcutTile("Участники", "person.2.fill", [Color(red: 0.35, green: 0.66, blue: 0.9), Color(red: 0.16, green: 0.24, blue: 0.4)])
            }
            .buttonStyle(.pressable)
            if !model.pages.isEmpty {
                Menu {
                    ForEach(model.pages) { page in
                        Button(page.title) { sitePage = page }
                    }
                } label: {
                    shortcutTile("Страницы", "doc.text.fill", [Color(red: 0.69, green: 0.44, blue: 0.88), Color(red: 0.12, green: 0.06, blue: 0.25)])
                }
                .buttonStyle(.pressable)
            }
            NavigationLink { ClubImagesPage(club: club) } label: {
                shortcutTile("Картинки", "photo.fill", [Color(red: 0.88, green: 0.69, blue: 0.31), Color(red: 0.29, green: 0.19, blue: 0.09)])
            }
            .buttonStyle(.pressable)
        }
    }

    @ViewBuilder private var topicsBlock: some View {
        if !model.topics.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLink(title: "Топики") { ClubTopicsPage(club: club) }
                ForEach(model.topics.prefix(5)) { t in ClubTopicRow(topic: t) }
            }
        }
    }

    @ViewBuilder private var description: some View {
        if model.descriptionLoading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
        } else if let message = model.descriptionError {
            ErrorBanner(message: message) { Task { await model.retry(club) } }
        } else if !model.descriptionPreview.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.descriptionPreview)
                    .font(.body)
                    .lineSpacing(3)
                Button("Читать на сайте") { siteURL = club.pageURL }
                    .font(.subheadline.weight(.bold))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    @ViewBuilder private func members(_ p: ClubProfile) -> some View {
        if !p.members.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Участники") { ClubMembersPage(club: club) }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(p.members.prefix(previewCount), id: \.id) { u in
                            NavigationLink { UserView(user: u) } label: {
                                VStack(spacing: 8) {
                                    ClubAvatar(user: u, size: 64)
                                    Text(u.nickname).font(.caption.weight(.semibold)).lineLimit(1).frame(width: 80)
                                }
                                .padding(.vertical, 12).padding(.horizontal, 6)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder private func mediaStrip(_ title: String, _ items: [Media], _ kind: MediaKind) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: title) { ClubMediaPage(club: club, kind: kind, title: title) }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(items.prefix(10)) { item in
                            NavigationLink { TitleView(ref: MediaRef(id: item.id, kind: kind)) } label: {
                                TitleCard(media: item, kind: kind, width: 112)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder private func characters(_ p: ClubProfile) -> some View {
        if !p.characters.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Персонажи") { ClubCharactersPage(club: club) }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(p.characters.prefix(previewCount), id: \.id) { c in
                            NavigationLink { CharacterView(id: c.id) } label: { CastAvatar(person: c) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder private func images(_ p: ClubProfile) -> some View {
        if !p.images.isEmpty {
            let all = p.images.map(\.fullURLs)
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Картинки") { ClubImagesPage(club: club) }
                HScroll {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(Array(p.images.prefix(12).enumerated()), id: \.offset) { i, img in
                            Button { viewer = ViewerState(images: all, index: i) } label: {
                                Color(UIColor.tertiarySystemFill)
                                    .frame(width: 170, height: 96)
                                    .overlay { RemoteImage(urls: img.thumbURLs) }
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }
}

struct ClubAvatar: View {
    let user: ShikiUser
    var size: CGFloat = 48

    var body: some View {
        Color(UIColor.tertiarySystemFill)
            .frame(width: size, height: size)
            .overlay { if let url = user.avatarURL { RemoteImage(urls: [url]) } }
            .clipShape(Circle())
    }
}

// MARK: Полные списки клуба

struct ClubMembersPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<ShikiUser>
    @State private var search = ""

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 100) { page in
            try await AuthManager.shared.clubMembers(id: club.id, page: page)
        })
    }

    private var shown: [ShikiUser] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? loader.items : loader.items.filter { $0.nickname.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(shown.enumerated()), id: \.element) { index, u in
                    NavigationLink { UserView(user: u) } label: {
                        HStack(spacing: 14) {
                            ClubAvatar(user: u, size: 48)
                            Text(u.nickname).font(.body.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .appearTransition(index)
                    .onAppear { Task { await loader.loadMore(after: u) } }
                }
                PageFooter(loading: loader.loading, error: loader.error, empty: shown.isEmpty,
                           emptyText: "Участников не найдено") { Task { await loader.reload() } }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Участники")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Поиск среди загруженных")
        .task { await loader.start() }
    }
}

struct ClubMediaPage: View {
    let club: Club
    let kind: MediaKind
    let title: String
    @StateObject private var loader: PagedLoader<Media>
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 14, alignment: .top)] }

    init(club: Club, kind: MediaKind, title: String) {
        self.club = club
        self.kind = kind
        self.title = title
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 20) { page in
            try await AuthManager.shared.clubMedia(id: club.id, kind: kind, page: page, limit: 20)
        })
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { index, item in
                    NavigationLink { TitleView(ref: MediaRef(id: item.id, kind: kind)) } label: {
                        TitleCard(media: item, kind: kind)
                    }
                    .buttonStyle(.pressable)
                    .appearTransition(index)
                    .onAppear { Task { await loader.loadMore(after: item) } }
                }
            }
            .padding(.horizontal, 20)
            PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                       emptyText: "Ничего не найдено") { Task { await loader.reload() } }
                .padding(.horizontal, 20)
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
    }
}

struct ClubCharactersPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<CastPerson>
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)]

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 20) { page in
            try await AuthManager.shared.clubCharacters(id: club.id, page: page, limit: 20)
        })
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { index, c in
                    NavigationLink { CharacterView(id: c.id) } label: { CastAvatar(person: c) }
                        .buttonStyle(.pressable)
                        .appearTransition(index)
                        .onAppear { Task { await loader.loadMore(after: c) } }
                }
            }
            .padding(.horizontal, 20)
            PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                       emptyText: "Персонажей нет") { Task { await loader.reload() } }
                .padding(.horizontal, 20)
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle("Персонажи")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
    }
}

struct ClubImagesPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<ClubImage>
    @State private var viewer: ViewerState?
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 100) { page in
            try await AuthManager.shared.clubImages(id: club.id, page: page)
        })
    }

    var body: some View {
        let all = loader.items.map(\.fullURLs)
        ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { i, img in
                    Button { viewer = ViewerState(images: all, index: i) } label: {
                        Color(UIColor.tertiarySystemFill)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay { RemoteImage(urls: img.thumbURLs) }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .appearTransition(i)
                    .onAppear { Task { await loader.loadMore(after: img) } }
                }
            }
            .padding(.horizontal, 20)
            PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                       emptyText: "Картинок нет") { Task { await loader.reload() } }
                .padding(.horizontal, 20)
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle("Картинки")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
        .fullScreenCover(item: $viewer) { ImageViewer(images: $0.images, index: $0.index) }
    }
}

/// Низ списка: индикатор загрузки, ошибка с кнопкой повтора или сообщение «ничего нет».
struct PageFooter: View {
    let loading: Bool
    let error: String?
    let empty: Bool
    let emptyText: String
    let retry: () -> Void

    var body: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if let error {
            ErrorBanner(message: error, retry: retry)
        } else if empty {
            ContentUnavailableView(emptyText, systemImage: "tray").padding(.top, 30)
        }
    }
}


// MARK: Топики клуба

struct ClubTopicRow: View {
    let topic: Topic

    var body: some View {
        NavigationLink { TopicView(topic: topic) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(topic.title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                let author = HStack(spacing: 10) {
                    if let n = topic.user?.nickname { Text(n).fontWeight(.bold).lineLimit(1) }
                    if !topic.dateText.isEmpty { Text(topic.dateText).foregroundStyle(.secondary).lineLimit(1) }
                }
                let count = Label("\(topic.commentsCount ?? 0)", systemImage: "bubble.left")
                    .fontWeight(.bold)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.1), in: Capsule())
                // если число не помещается рядом с автором, оно целиком уходит на свою строку справа
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { author.fixedSize(); Spacer(minLength: 4); if topic.commentsCount != nil { count } }
                    VStack(alignment: .leading, spacing: 6) {
                        author
                        if topic.commentsCount != nil { count.frame(maxWidth: .infinity, alignment: .trailing) }
                    }
                }
                .font(.caption)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ClubTopicsPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<Topic>

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 20) { page in
            try await AuthManager.shared.clubTopics(id: club.id, page: page, limit: 20)
        })
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { index, t in
                    ClubTopicRow(topic: t)
                        .appearTransition(index)
                        .onAppear { Task { await loader.loadMore(after: t) } }
                }
                PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                           emptyText: "Топиков нет") { Task { await loader.reload() } }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Топики")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
    }
}

// MARK: Страницы клуба на сайте открываются во встроенном браузере

import SafariServices

struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}


struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

// MARK: Клубы пользователя в профиле

struct UserClubsSection: View {
    let clubs: [Club]

    var body: some View {
        if !clubs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink { UserClubsPage(clubs: clubs) } label: {
                    HStack(spacing: 6) {
                        Text("Клубы (\(clubs.count))").font(.title3.weight(.bold))
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(clubs.prefix(12)) { club in
                            NavigationLink { ClubView(club: club) } label: {
                                VStack(spacing: 8) {
                                    ClubLogoView(club: club, size: 64)
                                    Text(club.name).font(.caption.weight(.semibold)).lineLimit(2)
                                        .multilineTextAlignment(.center).frame(width: 84)
                                }
                                .padding(.vertical, 12)
                                .padding(.horizontal, 6)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct UserClubsPage: View {
    let clubs: [Club]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(clubs.enumerated()), id: \.element.id) { index, club in
                    NavigationLink { ClubView(club: club) } label: { ClubRow(club: club) }
                        .buttonStyle(.plain)
                        .appearTransition(index)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Клубы (\(clubs.count))")
        .navigationBarTitleDisplayMode(.inline)
    }
}
