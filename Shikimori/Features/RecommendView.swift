import SwiftUI

/// «Что посмотреть»: подборки аниме по вашим любимым жанрам. Берём жанры тайтлов из вашего списка
/// (кроме «Запланировано»), считаем вес жанра по числу тайтлов и вашим оценкам, затем ищем у сайта
/// лучшие тайтлы этих жанров, которых нет в ваших списках.
@MainActor
final class RecommendModel: ObservableObject {
    struct Section: Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        var items: [Media]
    }

    enum Phase { case idle, loading, ready, failed, guest, empty }
    @Published var phase: Phase = .idle
    @Published var sections: [Section] = []
    @Published var progress = ""

    private var started = false

    func load() async {
        guard !started else { return }
        started = true
        guard let userID = AuthManager.shared.user?.id else { phase = .guest; return }
        phase = .loading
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
        let genres = gm.stats.filter { $0.kind == "genre" && $0.genreID != nil }
        guard !genres.isEmpty else { phase = gm.phase == .failed ? .failed : .empty; return }
        let ranked = genres.sorted { weight($0) > weight($1) }
        let top = Array(ranked.prefix(4))

        progress = "Ищу, что вам понравится…"
        let owned = Set(RateStore.shared.statuses.keys)
        var seen = Set<Int>()
        var result: [Section] = []

        func fresh(_ items: [Media]) -> [Media] {
            var out: [Media] = []
            for m in items where !owned.contains("a-\(m.id)") && !seen.contains(m.id) {
                seen.insert(m.id)
                out.append(m)
                if out.count >= 12 { break }
            }
            return out
        }
        let common: [URLQueryItem] = [
            URLQueryItem(name: "kind", value: "tv,movie,ova,ona"),
            URLQueryItem(name: "score", value: "7")
        ]

        // 1. Онгоинги по вашим жанрам
        let topIDs = top.prefix(3).compactMap(\.genreID).map(String.init).joined(separator: ",")
        if let list = try? await AuthManager.shared.media(kind: .anime, order: "popularity", status: "ongoing",
                                                          filters: [URLQueryItem(name: "genre_v2", value: topIDs)], limit: 40) {
            let items = fresh(list)
            if !items.isEmpty {
                result.append(Section(id: "ongoing", title: "Сейчас выходит для вас",
                                      subtitle: "Онгоинги в ваших любимых жанрах", items: items))
            }
        }

        // 2. По каждому из любимых жанров
        for g in top {
            guard let gid = g.genreID else { continue }
            if let list = try? await AuthManager.shared.media(kind: .anime, order: "ranked", status: "released",
                                                              filters: common + [URLQueryItem(name: "genre_v2", value: String(gid))], limit: 50) {
                let items = fresh(list)
                if !items.isEmpty {
                    var sub = "\(g.count) в ваших списках"
                    if let avg = g.average { sub += String(format: " · средняя оценка %.1f", avg) }
                    result.append(Section(id: "g\(gid)", title: "Потому что вы любите «\(g.name)»", subtitle: sub, items: items))
                }
            }
        }

        // 3. Лучшее на сайте, чего у вас ещё нет
        if let list = try? await AuthManager.shared.media(kind: .anime, order: "ranked", status: "released",
                                                          filters: [URLQueryItem(name: "kind", value: "tv,movie")], limit: 50) {
            let items = fresh(list)
            if !items.isEmpty {
                result.append(Section(id: "best", title: "Лучшее на сайте", subtitle: "Высшие оценки, которых нет в ваших списках", items: items))
            }
        }

        sections = result
        phase = result.isEmpty ? .failed : .ready
    }

    private func weight(_ g: GenreStat) -> Double {
        let q = (g.average ?? 7.0) / 10.0
        return Double(g.count) * q * q
    }
}

struct RecommendView: View {
    @StateObject private var model = RecommendModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                switch model.phase {
                case .idle, .loading:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(model.progress.isEmpty ? "Загрузка…" : model.progress)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20).padding(.top, 30)
                case .guest:
                    GuestPrompt(icon: "sparkles", title: "Подборка для вас",
                                text: "Войдите в аккаунт Shikimori: подборка строится по вашим спискам и оценкам.")
                case .empty:
                    ContentUnavailableView("Пока нечего советовать", systemImage: "sparkles",
                                           description: Text("Добавьте в списки просмотренные аниме с оценками, и подборка появится."))
                        .padding(.top, 40)
                case .failed:
                    ContentUnavailableView("Не удалось собрать подборку", systemImage: "wifi.slash",
                                           description: Text("Проверьте интернет и откройте экран ещё раз."))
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
        .background(AppBackground())
        .navigationTitle("Что посмотреть")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    private func sectionView(_ s: RecommendModel.Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.title3.weight(.bold))
                if let sub = s.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 20)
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
