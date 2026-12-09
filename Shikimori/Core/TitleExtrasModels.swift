import Foundation

/// Видео тайтла (трейлеры, опенинги, эндинги).
struct VideoItem: Codable, Identifiable, Hashable {
    var id: Int
    var url: String?
    var imageUrl: String?
    var playerUrl: String?
    var name: String?
    var kind: String?
    var hosting: String?

    var thumb: URL? { absoluteURL(imageUrl) }
    var pageURL: URL? { url.flatMap { absoluteURL($0.replacingOccurrences(of: "http://", with: "https://")) } }
    var playerURL: URL? {
        guard let p = playerUrl else { return pageURL }
        return absoluteURL(p.replacingOccurrences(of: "http://", with: "https://")) ?? pageURL
    }
    var kindTitle: String {
        switch kind {
        case "pv": return "Проморолик"
        case "character_trailer": return "Трейлер персонажа"
        case "cm": return "Реклама"
        case "op": return "Опенинг"
        case "ed": return "Эндинг"
        case "op_ed_clip": return "Клип OP/ED"
        case "clip": return "Клип"
        case "episode_preview": return "Анонс серии"
        default: return "Видео"
        }
    }
}

/// Группа видео для вкладок на экране «Видео» (по важности).
enum VideoGroup: Int, CaseIterable, Identifiable {
    case promo, music, episodes, clips, ads, other
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .promo: return "Трейлеры"
        case .music: return "Опенинги и эндинги"
        case .episodes: return "Анонсы серий"
        case .clips: return "Клипы"
        case .ads: return "Реклама"
        case .other: return "Другое"
        }
    }
}

extension VideoItem {
    var group: VideoGroup {
        switch kind {
        case "pv", "character_trailer": return .promo
        case "op", "ed", "op_ed_clip": return .music
        case "episode_preview": return .episodes
        case "clip": return .clips
        case "cm": return .ads
        default: return .other
        }
    }
}

extension Array where Element == VideoItem {
    /// Видео по порядку важности групп (внутри группы порядок сайта).
    var byImportance: [VideoItem] {
        enumerated().sorted { a, b in
            a.element.group.rawValue != b.element.group.rawValue
                ? a.element.group.rawValue < b.element.group.rawValue : a.offset < b.offset
        }.map(\.element)
    }
}

extension AuthManager {
    func videos(_ ref: MediaRef) async -> [VideoItem] {
        guard ref.kind == .anime else { return [] }
        return (try? await get("/api/animes/\(ref.id)/videos")) ?? []
    }
}


/// Узел франшизы: тайтл, связанный цепочкой связей (из /franchise).
struct FranchiseNode: Codable, Identifiable, Hashable {
    var id: Int
    var date: Int?
    var name: String?
    var imageUrl: String?
    var url: String?
    var year: Int?
    var kind: String?

    var imageURL: URL? {
        guard let s = imageUrl, !s.isEmpty else { return nil }
        if s.hasPrefix("//") { return URL(string: "https:" + s) }
        if s.hasPrefix("/") { return URL(string: ShikiConfig.host + s) }
        return URL(string: s)
    }
    var mediaKind: MediaKind {
        let u = url ?? ""
        if u.contains("/ranobe/") { return .ranobe }
        if u.contains("/mangas/") { return .manga }
        return .anime
    }
}

struct FranchiseResponse: Codable {
    var nodes: [FranchiseNode]?
}

extension AuthManager {
    /// Все кадры тайтла (в профиле тайтла API отдаёт только два).
    func screenshots(_ ref: MediaRef) async -> [Screenshot] {
        guard ref.kind == .anime else { return [] }
        return (try? await get("/api/animes/\(ref.id)/screenshots")) ?? []
    }

    func franchise(_ ref: MediaRef) async -> [FranchiseNode] {
        let r: FranchiseResponse? = try? await get("/api/\(ref.kind.path)/\(ref.id)/franchise")
        return r?.nodes ?? []
    }
}


/// Общие форматтеры дат: создавать их заново для каждой строки списка очень дорого (списки лагали).
enum SharedDates {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()
    static let relative: RelativeDateTimeFormatter = {
        let r = RelativeDateTimeFormatter()
        r.locale = Locale(identifier: "ru_RU")
        r.unitsStyle = .short
        return r
    }()
    static let monthYear: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLLL yyyy"
        return f
    }()
    static func parse(_ s: String) -> Date? { withFraction.date(from: s) ?? plain.date(from: s) }
}
