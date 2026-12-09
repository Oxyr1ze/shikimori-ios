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
                        for attempt in 0..<3 {
                            if let club = try? await AuthManager.shared.club(id: id) { return (id, club) }
                            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
                        }
                        return (id, nil)
                    }
                }
                for await (id, club) in group {
                    guard let club else { continue }
                    found[id] = club
                    await MainActor.run {
                        guard let self, self.search.isEmpty else { return }
                        self.pinned = Self.pinnedIDs.compactMap { found[$0] }.filter { !(AppPrefs.hideAdult && $0.isCensored == true) }
                    }
                }
            }
            await MainActor.run {
                guard let self else { return }
                // сохраняем только полный набор, чтобы неполный результат не закрепился на телефоне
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
            var result = try await AuthManager.shared.clubs(search: search, page: page, limit: pageSize)
            guard gen == generation else { return }
            let fullCount = result.count
            if AppPrefs.hideAdult { result = result.filter { $0.isCensored != true } }
            if reset {
                items = result.filter { !Self.pinnedIDs.contains($0.id) || !search.isEmpty }
                if search.isEmpty { DiskCache.save(result, key: "clubs-first-v1") }
            } else {
                let known = Set(items.map(\.id))
                items += result.filter { !known.contains($0.id) && (!Self.pinnedIDs.contains($0.id) || !search.isEmpty) }
            }
            page += 1
            hasMore = fullCount >= pageSize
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
