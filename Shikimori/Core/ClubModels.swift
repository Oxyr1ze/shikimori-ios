import Foundation

/// Клубы Shikimori (только чтение): список, страница клуба, участники, аниме, манга, ранобэ, персонажи, картинки.
/// Метод API: GET /api/clubs, /api/clubs/:id и вложенные списки (clubs_controller.rb, ClubSerializer, ClubProfileSerializer).

private func clubURL(_ path: String?) -> URL? {
    guard let path, !path.isEmpty else { return nil }
    if path.hasPrefix("http") { return URL(string: path) }
    return URL(string: ShikiConfig.host + path)
}

struct ClubLogo: Codable, Hashable {
    var original: String?
    var main: String?
    var x96: String?
    var x73: String?
    var x48: String?
}

struct Club: Codable, Identifiable, Hashable {
    var id: Int
    var name: String
    var logo: ClubLogo?
    var isCensored: Bool?
    var joinPolicy: String?
    var commentPolicy: String?

    /// Логотип: сначала средний размер, затем оригинал.
    var logoURLs: [URL] {
        var seen = Set<String>()
        return [logo?.x96, logo?.main, logo?.original].compactMap { $0 }
            .filter { !$0.contains("missing_") && seen.insert($0).inserted }
            .compactMap { clubURL($0) }
    }

    var pageURL: URL? { URL(string: "\(ShikiConfig.host)/clubs/\(id)") }

    /// Как вступить (названия как на сайте, config/locales/ru.yml).
    var joinText: String? {
        switch joinPolicy {
        case "free": return "Вступление свободное"
        case "member_invite": return "Вступление по приглашению участника"
        case "admin_invite": return "Вступление по приглашению администрации"
        case "owner_invite": return "Вступление по приглашению создателя"
        default: return nil
        }
    }

    /// Кто может комментировать (для свободных клубов подпись не нужна).
    var commentText: String? {
        switch commentPolicy {
        case "members": return "Комментируют только участники"
        case "admins": return "Комментирует только администрация"
        default: return nil
        }
    }
}

struct ClubImage: Codable, Hashable {
    var id: Int
    var originalUrl: String?
    var mainUrl: String?
    var previewUrl: String?

    var thumbURLs: [URL] { [previewUrl, mainUrl, originalUrl].compactMap { clubURL($0) } }
    var fullURLs: [URL] { [originalUrl, mainUrl, previewUrl].compactMap { clubURL($0) } }
}

/// Страница клуба. Каждое поле разбирается отдельно: если сайт прислал что-то неожиданное, остальное всё равно покажется.
struct ClubProfile {
    var club: Club
    var descriptionHtml: String?
    var topicId: Int?
    var members: [ShikiUser] = []
    var animes: [Media] = []
    var mangas: [Media] = []
    var characters: [CastPerson] = []
    var images: [ClubImage] = []
}

extension ClubProfile: Decodable {
    enum CodingKeys: String, CodingKey {
        case descriptionHtml, topicId, members, animes, mangas, characters, images
    }

    init(from decoder: Decoder) throws {
        club = try Club(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        descriptionHtml = try? c.decodeIfPresent(String.self, forKey: .descriptionHtml)
        topicId = try? c.decodeIfPresent(Int.self, forKey: .topicId)
        members = (try? c.decodeIfPresent([ShikiUser].self, forKey: .members)) ?? []
        animes = (try? c.decodeIfPresent([Media].self, forKey: .animes)) ?? []
        mangas = (try? c.decodeIfPresent([Media].self, forKey: .mangas)) ?? []
        characters = (try? c.decodeIfPresent([CastPerson].self, forKey: .characters)) ?? []
        images = (try? c.decodeIfPresent([ClubImage].self, forKey: .images)) ?? []
    }
}

extension AuthManager {
    func clubs(search: String?, page: Int, limit: Int = 30) async throws -> [Club] {
        var q = [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "limit", value: String(limit))]
        if let s = search?.trimmingCharacters(in: .whitespaces), !s.isEmpty { q.append(URLQueryItem(name: "search", value: s)) }
        return try await get("/api/clubs", query: q)
    }

    func clubProfile(id: Int) async throws -> ClubProfile {
        try await get("/api/clubs/\(id)")
    }

    /// kind: .anime, .manga или .ranobe. Постеры дополняются запросом GraphQL (как везде в приложении).
    func clubMedia(id: Int, kind: MediaKind, page: Int, limit: Int = 20) async throws -> [Media] {
        let path = kind == .anime ? "animes" : (kind == .manga ? "mangas" : "ranobe")
        var list: [Media] = try await get("/api/clubs/\(id)/\(path)",
                                          query: [URLQueryItem(name: "page", value: String(page)),
                                                  URLQueryItem(name: "limit", value: String(limit))])
        await withPosters(&list, kind: kind)
        return list
    }

    func withPosters(_ list: inout [Media], kind: MediaKind) async {
        let ids = list.filter { $0.posterURLs == nil }.map(\.id)
        guard !ids.isEmpty else { return }
        let posters = await fetchPosters(ids: ids, kind: kind)
        for i in list.indices where list[i].posterURLs == nil { list[i].posterURLs = posters[list[i].id] }
    }

    func clubCharacters(id: Int, page: Int, limit: Int = 20) async throws -> [CastPerson] {
        var list: [CastPerson] = try await get("/api/clubs/\(id)/characters",
                                               query: [URLQueryItem(name: "page", value: String(page)),
                                                       URLQueryItem(name: "limit", value: String(limit))])
        for i in list.indices { list[i].fbKind = "characters" }
        return list
    }

    func clubMembers(id: Int, page: Int, limit: Int = 100) async throws -> [ShikiUser] {
        try await get("/api/clubs/\(id)/members",
                      query: [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "limit", value: String(limit))])
    }

    func clubImages(id: Int, page: Int, limit: Int = 100) async throws -> [ClubImage] {
        try await get("/api/clubs/\(id)/images",
                      query: [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "limit", value: String(limit))])
    }

    func userClubs(id: Int) async throws -> [Club] {
        try await get("/api/users/\(id)/clubs")
    }
}

/// Страница клуба (раздел «Страницы» на сайте). В API их нет, список берётся из HTML страницы клуба.
struct ClubPageLink: Identifiable, Hashable {
    let pageID: Int
    let title: String
    var id: Int { pageID }
    func url(clubID: Int) -> URL { URL(string: "\(ShikiConfig.host)/clubs/\(clubID)/pages/\(pageID)") ?? URL(string: ShikiConfig.host)! }
}

extension AuthManager {
    func club(id: Int, timeout: TimeInterval = 25) async throws -> Club {
        try await get("/api/clubs/\(id)", timeout: timeout)
    }

    /// Топики клуба (раздел «Топики»): темы форума, привязанные к клубу.
    func clubTopics(id: Int, page: Int, limit: Int) async throws -> [Topic] {
        let q = [URLQueryItem(name: "forum", value: "clubs"),
                 URLQueryItem(name: "linked_id", value: String(id)),
                 URLQueryItem(name: "linked_type", value: "Club"),
                 URLQueryItem(name: "page", value: String(page)),
                 URLQueryItem(name: "limit", value: String(limit))]
        return Array(try await (get("/api/topics", query: q) as [Topic]).prefix(limit))
    }

    private func siteHTML(_ path: String) async -> String? {
        guard let url = URL(string: ShikiConfig.host + path) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.setValue(ShikiConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Список страниц клуба и число участников. В API этого нет, берётся из HTML страницы клуба:
    /// сначала пункты меню «Страницы» (.b-menu-line), запасной вариант — любые ссылки на страницы клуба.
    func clubSiteInfo(id: Int) async -> (pages: [ClubPageLink], members: Int?) {
        guard let html = await siteHTML("/clubs/\(id)") else { return ([], nil) }
        let ns = html as NSString
        func collect(_ pattern: String) -> [ClubPageLink] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
            var seen = Set<Int>()
            var result: [ClubPageLink] = []
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                guard let pid = Int(ns.substring(with: m.range(at: 1))), seen.insert(pid).inserted else { continue }
                let title = Self.plainText(ns.substring(with: m.range(at: 2)))
                if !title.isEmpty { result.append(ClubPageLink(pageID: pid, title: title)) }
            }
            return result
        }
        var pages = collect("class=[\"']b-menu-line[\"'][^>]*>\\s*<a[^>]*href=[\"'][^\"']*/clubs/[^\"'/]+/pages/(\\d+)[^\"']*[\"'][^>]*>(.*?)</a>")
        if pages.isEmpty {
            pages = collect("<a[^>]*href=[\"'][^\"']*/clubs/[^\"'/]+/pages/(\\d+)[^\"']*[\"'][^>]*>(.*?)</a>")
        }
        var members: Int?
        if let re = try? NSRegularExpression(pattern: "(\\d[\\d\\s&nbsp;]*)\\s*(?:<[^>]+>\\s*)*участник", options: [.caseInsensitive]),
           let m = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
            let digits = ns.substring(with: m.range(at: 1)).filter(\.isNumber)
            members = Int(digits)
        }
        return (pages, members)
    }

    static func plainText(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Текст страницы клуба: фрагмент HTML между заголовком страницы и комментариями.
    /// nil, если разметка не распознана (тогда страница открывается во встроенном браузере).
    func clubPageHTML(clubID: Int, page: ClubPageLink) async -> (html: String, topicID: Int?)? {
        guard let html = await siteHTML("/clubs/\(clubID)/pages/\(page.pageID)") else { return nil }
        var topicID: Int?
        if let re = try? NSRegularExpression(pattern: "topic-(\\d+)|/topics/(\\d+)"),
           let m = re.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) {
            let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            topicID = Int((html as NSString).substring(with: r))
        }
        let ns = html as NSString
        guard let re = try? NSRegularExpression(pattern: "<div class=[\"']subheadline[\"'][^>]*>(.*?)</div>", options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return nil }
        let want = page.title.lowercased()
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let title = Self.plainText(ns.substring(with: m.range(at: 1))).lowercased()
            guard !title.isEmpty, title == want || title.hasPrefix(want) || want.hasPrefix(title) else { continue }
            let start = m.range.location + m.range.length
            var tail = ns.substring(from: start)
            for marker in ["class=\"b-comments", "class='b-comments", "data-comments", "class=\"comments", "class=\"b-options-floated", "<footer"] {
                if let r = tail.range(of: marker) { tail = String(tail[..<r.lowerBound]) }
            }
            return tail.count > 40 ? (tail, topicID) : nil
        }
        return nil
    }
}
