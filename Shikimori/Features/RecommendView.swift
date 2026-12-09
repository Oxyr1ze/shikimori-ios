import SwiftUI

/// «Рекомендации»: подборки аниме по вашим спискам. Жанры тайтлов из списка (кроме «Запланировано»)
/// получают вес по числу тайтлов и вашим оценкам; по ним и по любимым тайтлам (оценка 8 и выше)
/// ищутся лучшие тайтлы, которых нет в ваших списках.
@MainActor
final class RecommendModel: ObservableObject {
    struct Link: Codable {
        var order: String
        var status: String?
        var filters: [[String]]
        var spec: MediaSpec {
            MediaSpec(kind: .anime, order: order, status: status, filters: filters.map { URLQueryItem(name: $0[0], value: $0[1]) })
        }
    }

    struct Section: Identifiable, Codable {
        var id: String
        var title: String
        var subtitle: String?
        var items: [Media]
        var link: Link?
    }

    enum Phase { case idle, loading, ready, failed, guest, empty }
    @Published var phase: Phase = .idle
    @Published var sections: [Section] = []
    @Published var progress = ""
    @Published var refreshing = false

    private var running = false
    private let perSection = 20

    func load(force: Bool = false) async {
        guard !running else { return }
        guard let userID = AuthManager.shared.user?.id else { phase = .guest; return }
        if !force, phase == .ready { return }
        running = true
        defer { running = false }

        let cacheKey = DiskCache.userKey("recommend-v2-\(userID)")
        if sections.isEmpty, let cached = DiskCache.load([Section].self, key: cacheKey), !cached.isEmpty {
            sections = cached
            phase = .ready
        }
        refreshing = true
        defer { refreshing = false }
        if sections.isEmpty { phase = .loading }
        progress = "Изучаю ваши списки…"

        let gm = GenreStatsModel()
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if gm.total > 0 { self.progress = "Изучаю жанры: \(gm.done) из \(gm.total)" }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        await gm.load(userID: userID)
        watcher.cancel()

        // вес жанра: число тайтлов, умноженное на (средняя оценка / 10) в квадрате
        func weight(_ g: GenreStat) -> Double {
            let q = (g.average ?? 7.0) / 10.0
            return Double(g.count) * q * q
        }
        let withID = gm.stats.filter { $0.genreID != nil }
        let genres = withID.filter { $0.kind == "genre" }.sorted { weight($0) > weight($1) }
        let themes = withID.filter { $0.kind == "theme" }.sorted { weight($0) > weight($1) }
        guard !genres.isEmpty else {
            if sections.isEmpty { phase = gm.phase == .failed ? .failed : .empty }
            return
        }

        progress = "Ищу, что вам понравится…"
        let owned = Set(RateStore.shared.statuses.keys)
        var seen = Set<Int>()
        var result: [Section] = []
        let limit = perSection

        func fresh(_ items: [Media]) -> [Media] {
            var out: [Media] = []
            for m in items where !owned.contains("a-\(m.id)") && !seen.contains(m.id) {
                seen.insert(m.id)
                out.append(m)
                if out.count >= limit { break }
            }
            return out
        }
        func link(order: String, status: String?, _ filters: [[String]]) -> Link { Link(order: order, status: status, filters: filters) }
        let titleKinds = ["kind", "tv,movie,ova,ona"]
        let minScore = ["score", "7"]

        // 1. Онгоинги по вашим жанрам
        let topIDs = genres.prefix(3).compactMap(\.genreID).map(String.init).joined(separator: ",")
        let ongoingFilters = [["genre_v2", topIDs]]
        if let list = try? await AuthManager.shared.media(kind: .anime, order: "popularity", status: "ongoing",
                                                          filters: ongoingFilters.map { URLQueryItem(name: $0[0], value: $0[1]) }, limit: 50) {
            let items = fresh(list)
            if !items.isEmpty {
                result.append(Section(id: "ongoing", title: "Сейчас выходит для вас", subtitle: "Онгоинги в ваших любимых жанрах",
                                      items: items, link: link(order: "popularity", status: "ongoing", ongoingFilters)))
            }
        }

        // 2. «Похоже на …»: по тайтлам, которым вы поставили высокие оценки
        for fav in gm.favourites.prefix(12).shuffled().prefix(3) {
            let sim = await AuthManager.shared.similar(MediaRef(id: fav.id, kind: .anime))
            let items = fresh(sim)
            if items.count >= 4 {
                result.append(Section(id: "sim\(fav.id)", title: "Похоже на «\(fav.title)»",
                                      subtitle: "Вы поставили высокую оценку", items: items, link: nil))
            }
        }

        // 3. По каждому из любимых жанров
        for g in genres.prefix(5) {
            guard let gid = g.genreID else { continue }
            let filters = [titleKinds, minScore, ["genre_v2", String(gid)]]
            if let list = try? await AuthManager.shared.media(kind: .anime, order: "ranked", status: "released",
                                                              filters: filters.map { URLQueryItem(name: $0[0], value: $0[1]) }, limit: 50) {
                let items = fresh(list)
                if !items.isEmpty {
                    var sub = "\(g.count) в ваших списках"
                    if let avg = g.average { sub += String(format: " · средняя оценка %.1f", avg) }
                    result.append(Section(id: "g\(gid)", title: "Потому что вы любите «\(g.name)»", subtitle: sub,
                                          items: items, link: link(order: "ranked", status: "released", filters)))
                }
            }
        }

        // 4. По любимым темам
        for t in themes.prefix(2) {
            guard let tid = t.genreID else { continue }
            let filters = [titleKinds, minScore, ["genre_v2", String(tid)]]
            if let list = try? await AuthManager.shared.media(kind: .anime, order: "ranked", status: "released",
                                                              filters: filters.map { URLQueryItem(name: $0[0], value: $0[1]) }, limit: 50) {
                let items = fresh(list)
                if !items.isEmpty {
                    result.append(Section(id: "t\(tid)", title: "Тема «\(t.name)»", subtitle: "\(t.count) в ваших списках",
                                          items: items, link: link(order: "ranked", status: "released", filters)))
                }
            }
        }

        // 5. Лучшее на сайте, чего у вас ещё нет
        let bestFilters = [["kind", "tv,movie"]]
        if let list = try? await AuthManager.shared.media(kind: .anime, order: "ranked", status: "released",
                                                          filters: bestFilters.map { URLQueryItem(name: $0[0], value: $0[1]) }, limit: 50) {
            let items = fresh(list)
            if !items.isEmpty {
                result.append(Section(id: "best", title: "Лучшее на сайте", subtitle: "Высшие оценки, которых нет в ваших списках",
                                      items: items, link: link(order: "ranked", status: "released", bestFilters)))
            }
        }

        if result.isEmpty {
            if sections.isEmpty { phase = .failed }
            return
        }
        sections = result
        phase = .ready
        DiskCache.save(result, key: cacheKey)
    }
}

struct RecommendView: View {
    @StateObject private var model = RecommendModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                switch model.phase {
                case .idle, .loading:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(model.progress.isEmpty ? "Загрузка…" : model.progress)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20).padding(.top, 10)
                case .guest:
                    GuestPrompt(icon: "sparkles", title: "Рекомендации для вас",
                                text: "Войдите в аккаунт Shikimori: рекомендации строятся по вашим спискам и оценкам.")
                case .empty:
                    ContentUnavailableView("Пока нечего советовать", systemImage: "sparkles",
                                           description: Text("Добавьте в списки просмотренные аниме с оценками, и рекомендации появятся."))
                        .padding(.top, 40)
                case .failed:
                    ContentUnavailableView("Не удалось собрать рекомендации", systemImage: "wifi.slash",
                                           description: Text("Проверьте интернет и потяните вниз, чтобы обновить."))
                        .padding(.top, 40)
                case .ready:
                    ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                        sectionView(section).appearTransition(index)
                    }
                }
                Color.clear.frame(height: 100)
            }
            .padding(.top, 8)
        }
        .refreshable { await model.load(force: true) }
        .background(AppBackground())
        .navigationTitle("Рекомендации")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.title3).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Подобрано по вашим спискам").font(.subheadline.weight(.bold))
                Text("Жанры, любимые тайтлы и оценки. Потяните вниз, чтобы обновить.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if model.refreshing && model.phase == .ready { ProgressView() }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func sectionHeader(_ s: RecommendModel.Section) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.title3.weight(.bold)).multilineTextAlignment(.leading)
                if let sub = s.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary) }
            }
            if s.link != nil {
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
    }

    private func sectionView(_ s: RecommendModel.Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let link = s.link {
                NavigationLink { MediaListScreen(title: s.title, spec: link.spec) } label: { sectionHeader(s) }
                    .buttonStyle(.plain)
            } else {
                sectionHeader(s)
            }
            HScroll {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(s.items) { item in
                        NavigationLink {
                            TitleView(ref: MediaRef(id: item.id, kind: .anime))
                        } label: {
                            TitleCard(media: item, kind: .anime, width: 124)
                        }
                        .buttonStyle(.pressable)
                        .ribbonScrollEffect()
                    }
                }
                .padding(.horizontal, 20)
                .frame(height: 252, alignment: .top)
            }
        }
    }
}
