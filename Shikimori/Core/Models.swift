import Foundation

enum MediaKind: String, CaseIterable, Identifiable, Hashable {
    case anime, manga, ranobe

    var id: String { rawValue }
    var title: String {
        switch self {
        case .anime: return "Аниме"
        case .manga: return "Манга"
        case .ranobe: return "Ранобэ"
        }
    }
    /// Путь в REST API: /api/animes, /api/mangas, /api/ranobe
    var path: String {
        switch self {
        case .anime: return "animes"
        case .manga: return "mangas"
        case .ranobe: return "ranobe"
        }
    }
}

struct MediaRef: Hashable {
    let id: Int
    let kind: MediaKind
}

struct ImageSet: Codable, Hashable {
    var original: String?
    var preview: String?
    var x96: String?
    var x48: String?
}

func absoluteURL(_ path: String?) -> URL? {
    guard let path, !path.isEmpty else { return nil }
    if path.hasPrefix("http") { return URL(string: path) }
    return URL(string: ShikiConfig.host + path)
}

/// Адреса постеров из GraphQL (у новых релизов старые адреса из REST дают заглушку).
struct PosterURLs: Codable, Hashable {
    var original: String?
    var main: String?
    var preview: String?
    /// Лёгкая картинка для списков (её же просят карточки), используется для предзагрузки.
    var listURL: URL? { (main ?? preview).flatMap(absoluteURL) }
    var anyURL: URL? { (main ?? original ?? preview).flatMap(absoluteURL) }
}

func urlList(_ paths: [String?]) -> [URL] {
    var seen = Set<String>()
    var result: [URL] = []
    for p in paths {
        guard let p, !p.isEmpty, !p.contains("missing_"), seen.insert(p).inserted,
              let u = absoluteURL(p) else { continue }
        result.append(u)
    }
    return result
}

struct Media: Codable, Identifiable, Hashable {
    let id: Int
    var name: String
    var russian: String?
    var image: ImageSet?
    var kind: String?
    var score: String?
    var status: String?
    var episodes: Int?
    var episodesAired: Int?
    var chapters: Int?
    var volumes: Int?
    var posterURLs: PosterURLs?
    var role: String?
    var airedOn: String?
    var releasedOn: String?

    var title: String {
        return AppPrefs.pickTitle(russian: russian, name: name, english: nil, japanese: nil)
    }
    /// Дата выхода для сортировки (строка вида 2013-04-07).
    var sortDate: String { airedOn ?? releasedOn ?? "" }
    var yearText: String? {
        let d = sortDate
        return d.count >= 4 ? String(d.prefix(4)) : nil
    }
    /// Крупный постер: варианты по порядку, пока один не загрузится.
    var posterCandidates: [URL] {
        urlList([posterURLs?.original, posterURLs?.main]) + siteURLs + urlList([image?.original]) + fallbackURLs
    }
    var thumbCandidates: [URL] {
        urlList([posterURLs?.main, posterURLs?.preview]) + siteURLs + urlList([image?.original, image?.preview]) + fallbackURLs
    }
    /// Постер сайта, если его адрес ещё не известен (запрашивается пачками).
    var siteURLs: [URL] {
        guard posterURLs == nil else { return [] }
        let mangaKinds: Set<String> = ["manga", "manhwa", "manhua", "one_shot", "doujin", "light_novel", "novel"]
        let isManga = (kind.map { mangaKinds.contains($0) } ?? false) || (episodes == nil && (chapters != nil || volumes != nil))
        return ExternalImages.sitePoster(isManga ? "manga" : "anime", id).map { [$0] } ?? []
    }
    /// Запасная картинка с MyAnimeList (номера совпадают).
    var fallbackURLs: [URL] {
        let mangaKinds: Set<String> = ["manga", "manhwa", "manhua", "one_shot", "doujin", "light_novel", "novel"]
        let isManga = (kind.map { mangaKinds.contains($0) } ?? false) || (episodes == nil && (chapters != nil || volumes != nil))
        return ExternalImages.url(isManga ? "manga" : "anime", id).map { [$0] } ?? []
    }
    var scoreText: String? {
        guard let s = score, let v = Double(s), v > 0 else { return nil }
        return String(format: "%.2f", v)
    }
}

struct Genre: Codable, Hashable {
    var id: Int?
    var name: String?
    var russian: String?
    var entryType: String?
    var display: String { (russian?.isEmpty == false ? russian : name) ?? "" }
}

struct UserRate: Codable, Hashable {
    var id: Int
    var status: String?
    var score: Int?
    var episodes: Int?
    var chapters: Int?
    var volumes: Int?
    var rewatches: Int?
    var text: String?
}

struct Studio: Codable, Hashable {
    var name: String?
}

struct Screenshot: Codable, Hashable {
    var original: String?
    var preview: String?
    var originalURL: URL? { absoluteURL(original) }
    var previewURL: URL? { absoluteURL(preview ?? original) }
}

struct CastPerson: Codable, Hashable {
    var id: Int
    var name: String?
    var russian: String?
    var image: ImageSet?
    /// characters или people: нужен, чтобы искать запасную картинку (не хранится, определяется по месту в ответе).
    var fbKind: String? = nil
    /// true, если картинка взята из GraphQL (та же, что на сайте): тогда запасные картинки не нужны.
    var gqlFixed: Bool? = nil
    /// Подпись как на сайте в поиске: «Сэйю», «Персонаж аниме» (заполняется только в поиске).
    var caption: String? = nil

    enum CodingKeys: String, CodingKey { case id, name, russian, image, gqlFixed }

    init(id: Int, name: String?, russian: String?, image: ImageSet?, fbKind: String? = nil) {
        self.id = id; self.name = name; self.russian = russian; self.image = image; self.fbKind = fbKind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        russian = try? c.decodeIfPresent(String.self, forKey: .russian)
        image = try? c.decodeIfPresent(ImageSet.self, forKey: .image)
        gqlFixed = try? c.decodeIfPresent(Bool.self, forKey: .gqlFixed)
        let path = decoder.codingPath.map(\.stringValue)
        if path.contains("character") || path.contains("characters") { fbKind = "characters" }
        else if path.contains("person") || path.contains("seyu") || path.contains("people") { fbKind = "people" }
    }

    var title: String {
        return AppPrefs.pickTitle(russian: russian, name: name, english: nil, japanese: nil)
    }
    /// Копия с постером, как на сайте (GraphQL): запасные картинки после него нужны только при сбое загрузки.
    func withPoster(_ p: PosterURLs) -> CastPerson {
        var c = self
        c.image = ImageSet(original: p.original ?? p.main, preview: p.main ?? p.original, x96: p.preview ?? p.main, x48: p.preview ?? p.main)
        c.gqlFixed = true
        return c
    }
    var imageURLs: [URL] {
        let mal = fbKind.flatMap { ExternalImages.url($0, id) }.map { [$0] } ?? []
        // Картинка с сайта известна: сначала лёгкий размер (быстро), затем оригинал
        if gqlFixed == true {
            let site = urlList([image?.preview, image?.original, image?.x96])
            if !site.isEmpty { return site + mal }
        }
        // Порядок: постер сайта (как на страницах), старая картинка из API, затем MyAnimeList
        let site = fbKind.flatMap { ExternalImages.sitePoster($0, id) }.map { [$0] } ?? []
        return site + urlList([image?.original, image?.preview, image?.x96]) + mal
    }
}

struct Role: Codable, Identifiable, Hashable {
    var roles: [String]?
    var rolesRussian: [String]?
    var character: CastPerson?
    var person: CastPerson?
    var id: String { "\(character?.id ?? 0)-\(person?.id ?? 0)" }

    /// Главный герой (на сайте «Main»); старый кэш хранит только русские подписи.
    var isMain: Bool {
        (roles ?? []).contains("Main") || (rolesRussian ?? []).contains("Main")
    }
    /// Подписи для создателя: роли по-русски, самые важные первыми.
    var staffRolesText: String {
        let eng = roles ?? []
        let rus = rolesRussian ?? []
        guard eng.count == rus.count, !eng.isEmpty else { return rus.joined(separator: ", ") }
        return zip(eng, rus).sorted { staffPriority($0.0) < staffPriority($1.0) }.map(\.1).joined(separator: ", ")
    }
    var staffRank: Int { (roles ?? []).map(staffPriority).min() ?? 999 }
}

/// Порядок важности ролей создателей (как принято: автор, режиссёр, сценарий, дизайн, музыка…).
private let staffOrder: [String] = [
    "Original Creator", "Story & Art", "Story", "Art", "Creator",
    "Director", "Co-Director", "Series Composition", "Script", "Screenplay",
    "Original Character Design", "Character Design", "Music",
    "Theme Song Composition", "Theme Song Arrangement", "Theme Song Lyrics", "Theme Song Performance",
    "Inserted Song Performance", "Art Director", "Chief Animation Director", "Animation Director",
    "Assistant Animation Director", "Sound Director", "Director of Photography", "Color Design",
    "Mechanical Design", "Storyboard", "Episode Director", "Assistant Director",
    "Chief Producer", "Executive Producer", "Producer", "Planning Producer", "Associate Producer",
    "Co-Producer", "Assistant Producer", "Planning", "Series Production Director"
]
func staffPriority(_ role: String) -> Int {
    staffOrder.firstIndex(of: role) ?? (staffOrder.count + 1)
}

/// Дата, которую сайт может прислать строкой или объектом {year, month, day}; неполная тоже подходит.
/// Логическое значение, которое терпимо читается из true/false, 0/1 и строк.
struct LooseBool: Codable, Hashable {
    var value: Bool
    init(_ v: Bool) { value = v }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else if let s = try? c.decode(String.self) { value = (s == "true" || s == "1") }
        else { value = false }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

struct LooseDate: Codable, Hashable {
    var year: Int?
    var month: Int?
    var day: Int?

    enum CodingKeys: String, CodingKey { case year, month, day }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.singleValueContainer(), let str = try? c.decode(String.self) {
            let parts = str.prefix(10).split(separator: "-").compactMap { Int($0) }
            if parts.count > 0 { year = parts[0] }
            if parts.count > 1 { month = parts[1] }
            if parts.count > 2 { day = parts[2] }
        } else if let k = try? decoder.container(keyedBy: CodingKeys.self) {
            year = (try? k.decodeIfPresent(Int.self, forKey: .year)) ?? nil
            month = (try? k.decodeIfPresent(Int.self, forKey: .month)) ?? nil
            day = (try? k.decodeIfPresent(Int.self, forKey: .day)) ?? nil
        }
    }

    var text: String? {
        let gen = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа",
                   "сентября", "октября", "ноября", "декабря"]
        let nom = ["январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август",
                   "сентябрь", "октябрь", "ноябрь", "декабрь"]
        var parts: [String] = []
        if let m = month, (1...12).contains(m) {
            if let d = day { parts = ["\(d)", gen[m - 1]] } else { parts = [nom[m - 1]] }
        }
        if let y = year { parts.append("\(y)") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Пара «название роли — сколько раз» из поля grouped_roles.
struct RoleCount: Codable, Hashable {
    var name: String
    var count: Int
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        name = try c.decode(String.self)
        count = try c.decode(Int.self)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(name)
        try c.encode(count)
    }
}

private struct SkipValue: Decodable { init(from decoder: Decoder) throws {} }

/// Массив, в котором испорченные элементы пропускаются, а не ломают весь ответ.
struct LossyArray<T: Codable & Hashable>: Codable, Hashable {
    var items: [T] = []
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) { items.append(v) } else { _ = try? c.decode(SkipValue.self) }
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        for i in items { try c.encode(i) }
    }
}

struct MediaDetail: Codable, Identifiable {
    let id: Int
    var name: String
    var russian: String?
    var image: ImageSet?
    var kind: String?
    var score: String?
    var status: String?
    var episodes: Int?
    var episodesAired: Int?
    var chapters: Int?
    var volumes: Int?
    var english: [String?]?
    var japanese: [String?]?
    var topicId: Int?
    var rating: String?
    var duration: Int?
    var airedOn: String?
    var releasedOn: String?
    var studios: [Studio]?
    var screenshots: [Screenshot]?
    var description: String?
    var genres: [Genre]?
    var userRate: UserRate?
    var favoured: LooseBool?
    var posterURLs: PosterURLs?

    var title: String {
        return AppPrefs.pickTitle(russian: russian, name: name, english: english?.compactMap { $0 }.first, japanese: japanese?.compactMap { $0 }.first)
    }
    var posterCandidates: [URL] {
        let mangaKinds: Set<String> = ["manga", "manhwa", "manhua", "one_shot", "doujin", "light_novel", "novel"]
        let isManga = (kind.map { mangaKinds.contains($0) } ?? false) || (episodes == nil && (chapters != nil || volumes != nil))
        return urlList([posterURLs?.original, posterURLs?.main]) + siteURLs(isManga) + urlList([image?.original])
            + (ExternalImages.url(isManga ? "manga" : "anime", id).map { [$0] } ?? [])
    }
    private func siteURLs(_ isManga: Bool) -> [URL] {
        guard posterURLs == nil else { return [] }
        return ExternalImages.sitePoster(isManga ? "manga" : "anime", id).map { [$0] } ?? []
    }
    /// Лёгкие адреса (те же, что у карточек в списках): уже могут лежать на телефоне.
    var thumbCandidates: [URL] {
        urlList([posterURLs?.main, posterURLs?.preview, image?.original, image?.preview])
    }
    var scoreText: String? {
        guard let s = score, let v = Double(s), v > 0 else { return nil }
        return String(format: "%.2f", v)
    }
    var plainDescription: String? {
        guard let d = description, !d.isEmpty else { return nil }
        let cleaned = d.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
