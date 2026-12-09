import SwiftUI

struct GenreStat: Codable, Identifiable, Hashable {
    var name: String
    var kind: String        // "genre" или "theme"
    var count: Int
    var scored: Int
    var scoreSum: Int
    var genreID: Int? = nil   // номер жанра на сайте (для подборок)
    var id: String { kind + "|" + name }
    var average: Double? { scored > 0 ? Double(scoreSum) / Double(scored) : nil }
}

private struct GenreRef: Codable, Hashable {
    var name: String
    var kind: String
    var id: Int? = nil
}

/// Считает, какие жанры и темы аниме пользователь смотрит чаще всего: берёт его список (кроме «Запланировано»),
/// запрашивает жанры тайтлов у GraphQL сайта пачками по 50 и запоминает их на телефоне.
@MainActor
final class GenreStatsModel: ObservableObject {
    enum Phase { case idle, loading, ready, failed }
    @Published var stats: [GenreStat] = []
    @Published var phase: Phase = .idle
    @Published var done = 0
    @Published var total = 0
    @Published var counted = 0
    /// Тайтлы с самыми высокими вашими оценками (для рекомендаций «Похоже на…»)
    @Published var favourites: [Media] = []

    private var started = false
    /// false: аниме, true: манга и ранобэ
    let manga: Bool
    init(manga: Bool = false) { self.manga = manga }

    func load(userID: Int) async {
        guard !started else { return }
        started = true
        let cacheKey = DiskCache.userKey("genre-stats-\(manga ? "manga-" : "")\(userID)")
        if let c = DiskCache.load([GenreStat].self, key: cacheKey), !c.isEmpty {
            stats = c
            phase = .ready
        } else {
            phase = .loading
        }
        // 1. список пользователя
        var rows: [(id: Int, score: Int)] = []
        var rated: [(media: Media, score: Int)] = []
        var seen = Set<Int>()
        for page in 1...40 {
            let q = [URLQueryItem(name: "limit", value: "500"), URLQueryItem(name: "page", value: String(page))]
            guard let list: [RateEntry] = try? await AuthManager.shared.get("/api/users/\(userID)/\(manga ? "manga" : "anime")_rates", query: q) else {
                if page == 1 { if stats.isEmpty { phase = .failed }; return }
                break
            }
            let fresh = list.filter { seen.insert($0.id).inserted }
            if fresh.isEmpty { break }
            for e in fresh {
                guard let a = e.media, e.status != "planned" else { continue }
                rows.append((a.id, e.score ?? 0))
                if let sc = e.score, sc >= 8 { rated.append((a, sc)) }
            }
        }
        favourites = rated.sorted { $0.score > $1.score }.prefix(40).map(\.media)
        guard !rows.isEmpty else { stats = []; phase = .ready; return }
        counted = rows.count

        // 2. жанры тайтлов (с запоминанием)
        let genresKey = manga ? "manga-genres-v2" : "anime-genres-v2"
        var known = DiskCache.load([Int: [GenreRef]].self, key: genresKey) ?? [:]
        let missing = Array(Set(rows.map(\.id)).filter { known[$0] == nil })
        total = missing.count
        done = 0
        var failedChunks = 0
        for chunk in stride(from: 0, to: missing.count, by: 50).map({ Array(missing[$0..<min($0 + 50, missing.count)]) }) {
            let fields: [String] = manga ? ["mangas", "ranobes"] : ["animes"]
            var got = Set<Int>()
            var anyOK = false
            for field in fields {
                // ранобэ запрашиваем только для тех, кого не нашли среди манги
                let ids = chunk.filter { !got.contains($0) }
                if ids.isEmpty { break }
                let list = ids.map(String.init).joined(separator: ",")
                let query = "{ \(field)(ids: \"\(list)\", limit: \(ids.count)) { id genres { id name russian kind } } }"
                guard let data = try? await AuthManager.shared.send("POST", "/api/graphql", json: ["query": query]),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let d = root["data"] as? [String: Any],
                      let arr = d[field] as? [[String: Any]] else { continue }
                anyOK = true
                for row in arr {
                    guard let id = (row["id"] as? Int) ?? Int((row["id"] as? String) ?? "") else { continue }
                    let gs = (row["genres"] as? [[String: Any]] ?? []).compactMap { g -> GenreRef? in
                        let name = (g["russian"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (g["name"] as? String)
                        guard let name else { return nil }
                        return GenreRef(name: name, kind: (g["kind"] as? String) ?? "genre",
                                        id: (g["id"] as? Int) ?? Int((g["id"] as? String) ?? ""))
                    }
                    known[id] = gs
                    got.insert(id)
                }
            }
            if anyOK {
                for id in chunk where known[id] == nil { known[id] = [] }
            } else {
                failedChunks += 1
            }
            done += chunk.count
        }
        DiskCache.save(known, key: genresKey)

        // 3. подсчёт
        var acc: [String: GenreStat] = [:]
        for r in rows {
            for g in known[r.id] ?? [] where g.kind == "genre" || g.kind == "theme" {
                let k = g.kind + "|" + g.name
                var s = acc[k] ?? GenreStat(name: g.name, kind: g.kind, count: 0, scored: 0, scoreSum: 0, genreID: g.id)
                s.count += 1
                if r.score > 0 { s.scored += 1; s.scoreSum += r.score }
                acc[k] = s
            }
        }
        let result = acc.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        if result.isEmpty && failedChunks > 0 && stats.isEmpty { phase = .failed; return }
        stats = result
        phase = .ready
        if !result.isEmpty { DiskCache.save(result, key: cacheKey) }
    }
}

private enum GenreMode: String, Identifiable {
    case genre, theme
    var id: String { rawValue }
}

/// Блок «Жанры» в статистике профиля.
struct GenreStatsCard: View {
    let userID: Int
    var manga = false
    @StateObject private var model: GenreStatsModel
    @State private var mode = GenreMode.genre

    init(userID: Int, manga: Bool = false) {
        self.userID = userID
        self.manga = manga
        _model = StateObject(wrappedValue: GenreStatsModel(manga: manga))
    }

    private var rows: [GenreStat] { Array(model.stats.filter { $0.kind == mode.rawValue }.prefix(10)) }

    var body: some View {
        Group {
            switch model.phase {
            case .failed:
                EmptyView()
            default:
                VStack(alignment: .leading, spacing: 12) {
                    Text("Жанры").font(.headline.weight(.bold))
                    GlassTabBar(items: [GenreMode.genre, GenreMode.theme], selection: $mode, stretch: true) {
                        $0 == .genre ? "Жанры" : "Темы"
                    }
                    if model.phase == .loading && model.stats.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(model.total > 0 ? "Считаю: \(model.done) из \(model.total)" : "Загружаю список…")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if rows.isEmpty {
                        Text("Пока нечего показать").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        let maxCount = max(1, rows.first?.count ?? 1)
                        ForEach(rows) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(g.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer(minLength: 8)
                                    if let avg = g.average {
                                        Label(String(format: "%.1f", avg), systemImage: "star.fill")
                                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                            .labelStyle(.titleAndIcon)
                                    }
                                    Text("\(g.count)").font(.subheadline.weight(.bold)).frame(minWidth: 30, alignment: .trailing)
                                }
                                GrowBar { progress in
                                    GeometryReader { geo in
                                        Capsule().fill(Theme.accentGradient)
                                            .frame(width: max(4, geo.size.width * CGFloat(g.count) / CGFloat(maxCount)) * progress)
                                    }
                                }
                                .frame(height: 8)
                            }
                        }
                        Text("Считаются тайтлы из списка, кроме «Запланировано». Звезда — ваша средняя оценка жанра.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .id(mode)
        .task { await model.load(userID: userID) }
    }
}
