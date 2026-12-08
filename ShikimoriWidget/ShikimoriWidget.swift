import SwiftUI
import WidgetKit
import UIKit

// MARK: - Данные

private struct CalImage: Decodable { var preview: String?; var original: String? }
private struct CalAnime: Decodable {
    var id: Int
    var name: String
    var russian: String?
    var image: CalImage?
}
private struct CalItem: Decodable {
    var nextEpisode: Int?
    var nextEpisodeAt: String?
    var anime: CalAnime
}

struct EpisodeInfo: Identifiable {
    var id: String
    var animeID: Int = 0
    var title: String
    var episode: Int
    var date: Date
    var poster: UIImage?
}

struct EpisodesEntry: TimelineEntry {
    var date: Date
    var items: [EpisodeInfo]
    var personal: Bool = false
    var failed: Bool
}

// MARK: - Загрузка

private enum Loader {
    static let host = "https://shikimori.io"

    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue("ShikiApp", forHTTPHeaderField: "User-Agent")
        return r
    }

    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    static func poster(_ path: String?) async -> UIImage? {
        guard let path else { return nil }
        let s = path.hasPrefix("http") ? path : host + path
        guard let url = URL(string: s),
              let (data, resp) = try? await URLSession.shared.data(for: request(url)),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let img = UIImage(data: data) else { return nil }
        return img.preparingThumbnail(of: CGSize(width: 180, height: 260)) ?? img
    }

    /// Актуальные постеры с сайта (в календаре адреса картинок у новых тайтлов устарели и ведут на заглушку «404»).
    static func posterURLs(ids: [Int]) async -> [Int: String] {
        guard !ids.isEmpty, let url = URL(string: host + "/api/graphql") else { return [:] }
        let list = ids.map(String.init).joined(separator: ",")
        let query = "{ animes(ids: \"\(list)\", limit: \(ids.count)) { id poster { mainUrl previewUrl } } }"
        var req = request(url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query])
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let rows = d["animes"] as? [[String: Any]] else { return [:] }
        var out: [Int: String] = [:]
        for row in rows {
            guard let id = (row["id"] as? Int) ?? Int((row["id"] as? String) ?? ""),
                  let p = row["poster"] as? [String: Any],
                  let u = (p["mainUrl"] as? String) ?? (p["previewUrl"] as? String) else { continue }
            out[id] = u
        }
        return out
    }

    static func load() async -> EpisodesEntry {
        let now = Date()
        guard let url = URL(string: host + "/api/calendar"),
              let (data, _) = try? await URLSession.shared.data(for: request(url)) else {
            return EpisodesEntry(date: now, items: [], failed: true)
        }
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        guard let all = try? dec.decode([CalItem].self, from: data) else {
            return EpisodesEntry(date: now, items: [], failed: true)
        }
        let upcoming = all.compactMap { item -> (CalItem, Date)? in
            guard let d = parse(item.nextEpisodeAt), d > now.addingTimeInterval(-1800) else { return nil }
            return (item, d)
        }.sorted { $0.1 < $1.1 }
        // Ваши тайтлы (если общая группа работает и они есть в расписании), иначе все онгоинги
        let ids = Set((UserDefaults(suiteName: "group.app.panda1248.maroon8441")?.array(forKey: "widget.anime.ids") as? [Int]) ?? [])
        let mine = upcoming.filter { ids.contains($0.0.anime.id) }
        let personal = !mine.isEmpty
        let chosen = Array((personal ? mine : upcoming).prefix(6))
        let posters = await posterURLs(ids: chosen.map { $0.0.anime.id })

        var items: [EpisodeInfo] = []
        for (item, d) in chosen {
            let t = (item.anime.russian?.isEmpty == false ? item.anime.russian : nil) ?? item.anime.name
            var img: UIImage?
            for path in [posters[item.anime.id], item.anime.image?.preview, item.anime.image?.original] {
                if let i = await poster(path) { img = i; break }
            }
            items.append(EpisodeInfo(id: "\(item.anime.id)-\(item.nextEpisode ?? 0)", animeID: item.anime.id, title: t,
                                     episode: item.nextEpisode ?? 0, date: d, poster: img))
        }
        return EpisodesEntry(date: now, items: items, personal: personal, failed: false)
    }
}

// MARK: - Provider

struct EpisodesProvider: TimelineProvider {
    func placeholder(in context: Context) -> EpisodesEntry {
        EpisodesEntry(date: .now, items: [
            EpisodeInfo(id: "1", title: "Название тайтла", episode: 5, date: .now.addingTimeInterval(3600), poster: nil),
            EpisodeInfo(id: "2", title: "Ещё один тайтл", episode: 12, date: .now.addingTimeInterval(7200), poster: nil),
            EpisodeInfo(id: "3", title: "Третий тайтл", episode: 3, date: .now.addingTimeInterval(10800), poster: nil)
        ], failed: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (EpisodesEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        Task { completion(await Loader.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EpisodesEntry>) -> Void) {
        Task {
            let entry = await Loader.load()
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30 * 60))))
        }
    }
}

// MARK: - Вид

private func dayWord(_ d: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(d) { return "сегодня" }
    if cal.isDateInTomorrow(d) { return "завтра" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = "E, d MMM"
    return f.string(from: d)
}

private struct Poster: View {
    var image: UIImage?
    var width: CGFloat
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary).overlay(Image(systemName: "film").foregroundStyle(.secondary))
            }
        }
        .frame(width: width, height: width * 1.45)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct EpisodeRow: View {
    var item: EpisodeInfo
    var body: some View {
        HStack(spacing: 10) {
            Poster(image: item.poster, width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.footnote.weight(.bold)).lineLimit(2)
                Text("Серия \(item.episode)").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.date, style: .time).font(.footnote.weight(.bold)).foregroundStyle(.blue)
                Text(dayWord(item.date)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct EpisodesView: View {
    @Environment(\.widgetFamily) private var family
    var entry: EpisodesEntry

    private func link(_ id: Int) -> URL { URL(string: "shikimori://anime/\(id)")! }

    private var header: String { entry.personal ? "Ваши ближайшие серии" : "Ближайшие серии" }

    var body: some View {
        Group {
            if family == .accessoryInline || family == .accessoryRectangular || family == .accessoryCircular {
                lock
            } else if entry.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: entry.failed ? "wifi.slash" : "calendar")
                        .font(.title2).foregroundStyle(.secondary)
                    Text(entry.failed ? "Нет данных" : "Скоро серий нет")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
            } else if family == .systemSmall {
                small.widgetURL(link(entry.items[0].animeID))
            } else {
                list(count: family == .systemLarge ? 5 : 2)
            }
        }
    }

    @ViewBuilder private var lock: some View {
        if let item = entry.items.first {
            switch family {
            case .accessoryInline:
                Text("\(item.date, style: .time) · серия \(item.episode) · \(item.title)")
            case .accessoryCircular:
                VStack(spacing: 0) {
                    Image(systemName: "play.tv").font(.caption)
                    Text(item.date, style: .time).font(.caption2.weight(.bold)).minimumScaleFactor(0.6)
                }
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.footnote.weight(.bold)).lineLimit(2)
                    Text("Серия \(item.episode) · \(dayWord(item.date)), \(item.date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text(entry.failed ? "Нет данных" : "Скоро серий нет")
        }
    }

    private var small: some View {
        let item = entry.items[0]
        return VStack(alignment: .leading, spacing: 6) {
            Text(header).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                Poster(image: item.poster, width: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.footnote.weight(.bold)).lineLimit(4)
                    Text("Серия \(item.episode)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text(item.date, style: .time).font(.callout.weight(.heavy)).foregroundStyle(.blue)
                Text(dayWord(item.date)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(header).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            ForEach(entry.items.prefix(count)) { item in
                Link(destination: link(item.animeID)) { EpisodeRow(item: item) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@main
struct ShikimoriWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "EpisodesWidget", provider: EpisodesProvider()) { entry in
            EpisodesView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Ближайшие серии")
        .description("Когда выйдут новые серии аниме.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}
