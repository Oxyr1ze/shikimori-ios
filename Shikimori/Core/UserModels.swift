import Foundation

struct RateEntry: Codable, Identifiable, Hashable {
    var id: Int
    var score: Int?
    var status: String?
    var episodes: Int?
    var chapters: Int?
    var anime: Media?
    var manga: Media?
    var rewatches: Int?
    var text: String?
    var createdAt: String?
    var updatedAt: String?
    /// Произведение из записи списка (аниме или манга/ранобэ).
    var media: Media? { anime ?? manga }
}

struct UserImage: Codable, Hashable {
    var x160: String?
    var x148: String?
}

struct ShikiUser: Codable, Hashable {
    var id: Int
    var nickname: String
    var avatar: String?
    var image: UserImage?
    var avatarURL: URL? { absoluteURL(image?.x160 ?? image?.x148 ?? avatar) }
}

enum RateStatus: String, CaseIterable, Identifiable {
    // Порядок как на сайте: запланировано, смотрю, просмотрено, пересматриваю, отложено, брошено
    case planned, watching, completed, rewatching, onHold = "on_hold", dropped
    var id: String { rawValue }
    /// Порядок вкладок в «Списках»: смотрю, запланировано, просмотрено, отложено, брошено, пересматриваю
    static let listOrder: [RateStatus] = [.watching, .planned, .completed, .onHold, .dropped, .rewatching]

    /// Названия как на сайте (config/locales/ru.yml): у аниме «Смотрю», у манги и ранобэ «Читаю».
    func title(for kind: MediaKind) -> String {
        let reading = kind != .anime
        switch self {
        case .planned: return "Запланировано"
        case .watching: return reading ? "Читаю" : "Смотрю"
        case .completed: return reading ? "Прочитано" : "Просмотрено"
        case .rewatching: return reading ? "Перечитываю" : "Пересматриваю"
        case .onHold: return "Отложено"
        case .dropped: return "Брошено"
        }
    }
    var title: String { title(for: .anime) }

    static func title(for raw: String?, kind: MediaKind = .anime) -> String {
        guard let raw, let s = RateStatus(rawValue: raw) else { return "Не в списке" }
        return s.title(for: kind)
    }
    var icon: String {
        switch self {
        case .watching: return "play.circle.fill"
        case .planned: return "bookmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .onHold: return "pause.circle.fill"
        case .dropped: return "xmark.circle.fill"
        case .rewatching: return "arrow.triangle.2.circlepath.circle.fill"
        }
    }
    static func icon(for raw: String?) -> String {
        guard let raw, let s = RateStatus(rawValue: raw) else { return "plus.circle.fill" }
        return s.icon
    }
}

func releaseStatusTitle(_ raw: String?) -> String {
    switch raw {
    case "anons": return "Анонс"
    case "ongoing": return "Выходит"
    case "released": return "Вышло"
    default: return "—"
    }
}


func kindTitle(_ k: String) -> String {
    switch k {
    case "tv": return "TV Сериал"
    case "movie": return "Фильм"
    case "ova": return "OVA"
    case "ona": return "ONA"
    case "special": return "Спецвыпуск"
    case "tv_special": return "TV Спецвыпуск"
    case "music": return "Клип"
    case "pv": return "Проморолик"
    case "cm": return "Реклама"
    case "manga": return "Манга"
    case "manhwa": return "Манхва"
    case "manhua": return "Маньхуа"
    case "light_novel": return "Ранобэ"
    case "novel": return "Новелла"
    case "one_shot": return "Ваншот"
    case "doujin": return "Додзинси"
    default: return k
    }
}

extension Media {
    var isRanobe: Bool { kind == "light_novel" || kind == "novel" }
}


struct Comment: Codable, Identifiable, Hashable {
    var id: Int
    var body: String?
    var htmlBody: String?
    var createdAt: String?
    var isOfftopic: Bool?
    var user: ShikiUser?

    /// Текст без разметки Shikimori ([b], [quote], ссылки и т.д.).
    var plainBody: String {
        var t = body ?? ""
        t = t.replacingOccurrences(of: "\\[spoiler[^\\]]*\\][\\s\\S]*?\\[/spoiler\\]", with: "[спойлер]", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\[img[^\\]]*\\][\\s\\S]*?\\[/img\\]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var dateText: String {
        guard let s = createdAt, let d = SharedDates.parse(s) else { return "" }
        return SharedDates.relative.localizedString(for: d, relativeTo: Date())
    }
}


struct CalendarItem: Codable, Identifiable, Hashable {
    var nextEpisode: Int?
    var nextEpisodeAt: String?
    var anime: Media
    var id: String { "\(anime.id)-\(nextEpisode ?? 0)" }

    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso = ISO8601DateFormatter()

    var date: Date? {
        guard let s = nextEpisodeAt else { return nil }
        return Self.isoFrac.date(from: s) ?? Self.iso.date(from: s)
    }
}


/// "2013-04-07" -> "7 апреля 2013"
func ruDate(_ s: String) -> String {
    let inp = DateFormatter()
    inp.locale = Locale(identifier: "en_US_POSIX")
    inp.dateFormat = "yyyy-MM-dd"
    guard let d = inp.date(from: s) else { return s }
    let out = DateFormatter()
    out.locale = Locale(identifier: "ru_RU")
    out.dateFormat = "d MMMM yyyy"
    return out.string(from: d)
}


/// В избранном картинка приходит одной строкой (а не набором размеров, как в каталоге).
struct FavouriteItem: Codable, Hashable {
    var id: Int
    var name: String?
    var russian: String?
    var image: String?
    var url: String?

    var media: Media {
        var m = Media(id: id, name: name ?? "")
        m.russian = russian
        m.image = ImageSet(original: image, preview: image, x96: image, x48: image)
        return m
    }
    var person: CastPerson { person(kind: "characters") }
    func person(kind: String) -> CastPerson {
        CastPerson(id: id, name: name, russian: russian, image: ImageSet(original: image, preview: image, x96: image, x48: image), fbKind: kind)
    }
}

struct Favourites: Codable {
    var animes: [Media] = []
    var mangas: [Media] = []
    var ranobe: [Media] = []
    var characters: [CastPerson] = []
    /// Люди: просто люди, мангаки, сэйю, продюсеры (на сайте это отдельные группы).
    var people: [CastPerson] = []
    var mangakas: [CastPerson] = []
    var seyu: [CastPerson] = []
    var producers: [CastPerson] = []

    init() {}

    // Старый сохранённый кэш без новых групп читается без ошибок
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        animes = (try? c.decode([Media].self, forKey: .animes)) ?? []
        mangas = (try? c.decode([Media].self, forKey: .mangas)) ?? []
        ranobe = (try? c.decode([Media].self, forKey: .ranobe)) ?? []
        characters = (try? c.decode([CastPerson].self, forKey: .characters)) ?? []
        people = (try? c.decode([CastPerson].self, forKey: .people)) ?? []
        mangakas = (try? c.decode([CastPerson].self, forKey: .mangakas)) ?? []
        seyu = (try? c.decode([CastPerson].self, forKey: .seyu)) ?? []
        producers = (try? c.decode([CastPerson].self, forKey: .producers)) ?? []
    }

    var isEmpty: Bool {
        animes.isEmpty && mangas.isEmpty && ranobe.isEmpty && characters.isEmpty
            && people.isEmpty && mangakas.isEmpty && seyu.isEmpty && producers.isEmpty
    }
}

struct FavouritesResponse: Codable {
    var animes: [FavouriteItem]?
    var mangas: [FavouriteItem]?
    var ranobe: [FavouriteItem]?
    var characters: [FavouriteItem]?
    var people: [FavouriteItem]?
    var mangakas: [FavouriteItem]?
    var seyu: [FavouriteItem]?
    var producers: [FavouriteItem]?
}

struct HistoryTarget: Codable, Hashable {
    var id: Int
    var name: String?
    var russian: String?
    var url: String?
    var image: ImageSet?
    var score: String?
    var posterURLs: [URL] { urlList([image?.preview, image?.original, image?.x96]) }
    var title: String {
        return AppPrefs.pickTitle(russian: russian, name: name, english: nil, japanese: nil)
    }
    var kind: MediaKind {
        let u = url ?? ""
        if u.contains("/ranobe/") { return .ranobe }
        if u.contains("/mangas/") { return .manga }
        return .anime
    }
}

struct HistoryItem: Codable, Identifiable, Hashable {
    var id: Int
    var createdAt: String?
    var description: String?
    var target: HistoryTarget?

    var plainDescription: String {
        let t = (description ?? "")
            .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        return HTMLMini.decode(t).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var dateText: String {
        guard let s = createdAt, let d = SharedDates.parse(s) else { return "" }
        return SharedDates.relative.localizedString(for: d, relativeTo: Date())
    }
}


/// Элемент статистики: в оценках имя может быть числом, в типах строкой.
struct StatEntry: Codable {
    var name: String
    var value: Int

    enum CodingKeys: String, CodingKey { case name, value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .name) {
            name = s
        } else if let i = try? c.decode(Int.self, forKey: .name) {
            name = String(i)
        } else if let d = try? c.decode(Double.self, forKey: .name) {
            name = String(Int(d))
        } else {
            name = ""
        }
        value = (try? c.decode(Int.self, forKey: .value)) ?? 0
    }
}

struct StatusStat: Codable {
    var name: String
    var size: Int
}

struct UserStats: Codable {
    var fullStatuses: [String: [StatusStat]]?
    var scores: [String: [StatEntry]]?
}

struct UserProfileInfo: Codable {
    var stats: UserStats?
    var aboutHtml: String?
    var fullYears: Int?
    var lastOnlineAt: String?
    var website: String?
    var sex: String?
}
