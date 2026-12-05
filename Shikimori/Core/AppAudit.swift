import Foundation
import UIKit

/// Полная проверка приложения: каждый запрос к сайту и внешним источникам, который использует приложение,
/// выполняется на самом телефоне, ответы разбираются так же, как в приложении. Результат это текстовый отчёт.
/// Всё только на чтение: ничего не записывается и не меняется в аккаунте.
@MainActor
enum AppAudit {
    private struct Counter { var ok = 0, warn = 0, fail = 0 }

    static func run(progress: @escaping (String) -> Void) async -> String {
        let api = AuthManager.shared
        var lines: [String] = []
        var count = Counter()

        func add(_ status: Int, _ name: String, _ detail: String) {
            // 0 = ок, 1 = предупреждение, 2 = ошибка
            let icon = status == 0 ? "✅" : (status == 1 ? "⚠️" : "❌")
            switch status { case 0: count.ok += 1; case 1: count.warn += 1; default: count.fail += 1 }
            lines.append("\(icon) \(name): \(detail)")
        }
        func section(_ title: String) {
            lines.append("")
            lines.append("— \(title) —")
            progress(title)
        }
        func ms(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }
        func errText(_ e: Error) -> String { String(describing: e).replacingOccurrences(of: "\n", with: " ").prefix(240).description }

        /// Запрос с разбором в модель приложения.
        func check<T: Decodable>(_ name: String, _ path: String, _ type: T.Type, query: [URLQueryItem] = [],
                                 info: ((T) -> (Int, String))? = nil) async -> T? {
            let t = Date()
            do {
                let value: T = try await api.get(path, query: query)
                let (st, text) = info?(value) ?? (0, "")
                add(st, name, "\(ms(t)) мс\(text.isEmpty ? "" : ", " + text)")
                return value
            } catch {
                add(2, name, "\(ms(t)) мс, \(errText(error))")
                return nil
            }
        }
        func coverage(_ have: Int, _ total: Int) -> (Int, String) {
            if total == 0 { return (1, "список пуст") }
            return (have == total ? 0 : (have == 0 ? 2 : 1), "с картинкой \(have) из \(total)")
        }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let started = Date()

        // MARK: Аккаунт
        section("Аккаунт")
        guard let me: ShikiUser = await check("whoami", "/api/users/whoami", ShikiUser.self) else {
            return "Версия \(version)\nНет входа или сайт не отвечает.\n" + lines.joined(separator: "\n")
        }
        let uid = me.id
        _ = await check("Профиль /users/ID", "/api/users/\(uid)", UserProfileInfo.self) { p in
            (p.stats == nil ? (1, "нет статистики") : (0, "статистика есть"))
        }
        _ = await check("Избранное", "/api/users/\(uid)/favourites", FavouritesResponse.self) { f in
            (0, "аниме \(f.animes?.count ?? 0), манга \(f.mangas?.count ?? 0), перс. \(f.characters?.count ?? 0), люди \((f.people?.count ?? 0) + (f.seyu?.count ?? 0) + (f.mangakas?.count ?? 0) + (f.producers?.count ?? 0))")
        }
        _ = await check("Друзья", "/api/users/\(uid)/friends", [ShikiUser].self, query: [URLQueryItem(name: "limit", value: "100")]) { (0, "\($0.count)") }
        _ = await check("История", "/api/users/\(uid)/history", [HistoryItem].self, query: [URLQueryItem(name: "limit", value: "20")]) { (0, "\($0.count)") }
        _ = await check("Клубы пользователя", "/api/users/\(uid)/clubs", [Club].self) { (0, "\($0.count)") }
        _ = await check("Список аниме", "/api/users/\(uid)/anime_rates", [RateEntry].self,
                        query: [URLQueryItem(name: "limit", value: "5")]) { (0, "первые \($0.count)") }
        _ = await check("Список манги", "/api/users/\(uid)/manga_rates", [RateEntry].self,
                        query: [URLQueryItem(name: "limit", value: "5")]) { (0, "первые \($0.count)") }

        // MARK: Главная и каталог
        section("Главная и каталог")
        var sampleAnime: Media?
        var sampleManga: Media?
        var sampleRanobe: Media?
        for (title, kind, order, status) in [
            ("Аниме: популярное", MediaKind.anime, "popularity", nil as String?),
            ("Аниме: онгоинги", .anime, "popularity", "ongoing"),
            ("Аниме: анонсы", .anime, "popularity", "anons"),
            ("Манга: популярное", .manga, "popularity", nil),
            ("Ранобэ: популярное", .ranobe, "popularity", nil)
        ] {
            let t = Date()
            do {
                let list = try await api.media(kind: kind, order: order, status: status, limit: 12)
                let have = list.filter { $0.posterURLs != nil }.count
                let (st, text) = coverage(have, list.count)
                add(st, title, "\(ms(t)) мс, \(list.count) шт., \(text)")
                if status == nil {
                    if kind == .anime { sampleAnime = list.first }
                    else if kind == .manga { sampleManga = list.first }
                    else { sampleRanobe = list.first }
                }
            } catch { add(2, title, "\(ms(t)) мс, \(errText(error))") }
        }
        _ = await check("Календарь", "/api/calendar", [CalendarItem].self) { (0, "\($0.count) серий") }
        _ = await check("Жанры", "/api/genres", [Genre].self) { (0, "\($0.count)") }
        let studios = Date()
        if let data = try? await api.send("GET", "/api/studios"), let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            add(0, "Студии", "\(ms(studios)) мс, \(arr.count)")
        } else { add(2, "Студии", "не получены") }

        // MARK: Страница тайтла
        var charIDs: [Int] = []
        var peopleIDs: [Int] = []
        var peopleList: [CastPerson] = []
        var charList: [CastPerson] = []
        for (label, media) in [("Аниме", sampleAnime), ("Манга", sampleManga), ("Ранобэ", sampleRanobe)] {
            guard let media else { continue }
            let kind: MediaKind = label == "Аниме" ? .anime : (label == "Манга" ? .manga : .ranobe)
            let ref = MediaRef(id: media.id, kind: kind)
            section("Страница тайтла: \(label) (id \(media.id))")
            let t = Date()
            do {
                let d = try await api.detail(ref)
                add(d.posterURLs == nil ? 1 : 0, "Данные тайтла", "\(ms(t)) мс, постер сайта \(d.posterURLs == nil ? "НЕТ" : "есть")")
            } catch { add(2, "Данные тайтла", "\(ms(t)) мс, \(errText(error))") }
            if let roles = await check("Роли (персонажи и создатели)", "/api/\(kind.path)/\(media.id)/roles", [Role].self, info: { r in
                (r.isEmpty ? 1 : 0, "\(r.count)")
            }) {
                charIDs += roles.compactMap { $0.character?.id }.prefix(20)
                peopleIDs += roles.compactMap { $0.person?.id }.prefix(20)
                peopleList += roles.compactMap { $0.person }.prefix(20)
                charList += roles.compactMap { $0.character }.prefix(20)
            }
            _ = await check("Похожее", "/api/\(kind.path)/\(media.id)/similar", [Media].self) { (0, "\($0.count)") }
            _ = await check("Франшиза", "/api/\(kind.path)/\(media.id)/franchise", FranchiseResponse.self)
            if kind == .anime {
                _ = await check("Кадры", "/api/animes/\(media.id)/screenshots", [Screenshot].self) { (0, "\($0.count)") }
                _ = await check("Видео", "/api/animes/\(media.id)/videos", [VideoItem].self) { (0, "\($0.count)") }
            }
        }

        // MARK: Картинки
        section("Картинки")
        let cp = await api.fetchPersonPosters(ids: Array(Set(charIDs)), field: "characters")
        let (cs, ct) = coverage(cp.count, Set(charIDs).count)
        add(cs, "Постеры персонажей (GraphQL)", ct)
        let pp = await api.fetchPersonPosters(ids: Array(Set(peopleIDs)), field: "people")
        let (ps, pt) = coverage(pp.count, Set(peopleIDs).count)
        add(ps, "Постеры людей (GraphQL)", pt)
        // Кому сайт не дал постер: есть ли у них хотя бы старая картинка из API
        func noOldImage(_ list: [CastPerson], _ posters: [Int: PosterURLs]) -> (Int, Int) {
            var seen = Set<Int>()
            let missing = list.filter { posters[$0.id] == nil && seen.insert($0.id).inserted }
            let none = missing.filter { p in
                [p.image?.original, p.image?.preview, p.image?.x96].allSatisfy { ($0 ?? "").isEmpty || ($0 ?? "").contains("missing_") }
            }
            return (missing.count, none.count)
        }
        let (cm, cn) = noOldImage(charList, cp)
        let (pm, pn) = noOldImage(peopleList, pp)
        add(0, "Персонажи без постера сайта", "\(cm), из них вообще без картинки в API \(cn)")
        add(0, "Люди без постера сайта", "\(pm), из них вообще без картинки в API \(pn)")
        if let a = sampleAnime {
            let posters = await api.fetchPosters(ids: [a.id], kind: .anime)
            add(posters[a.id] == nil ? 2 : 0, "Постер тайтла (GraphQL)", posters[a.id] == nil ? "нет" : "есть")
        }
        var urls: [(String, URL)] = []
        if let u = sampleAnime?.posterURLs?.listURL { urls.append(("постер тайтла", u)) }
        if let first = cp.values.first, let u = first.listURL { urls.append(("персонаж", u)) }
        if let first = pp.values.first, let u = first.listURL { urls.append(("человек", u)) }
        for (label, url) in urls {
            let t = Date()
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.setValue(ShikiConfig.userAgent, forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: req) {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let img = UIImage(data: data)
                let size = img.map { "\(Int($0.size.width * $0.scale))×\(Int($0.size.height * $0.scale))" } ?? "не картинка"
                add(code == 200 && img != nil ? 0 : 2, "Файл: \(label)", "код \(code), \(data.count / 1024) КБ, \(size), \(ms(t)) мс")
            } else { add(2, "Файл: \(label)", "не загрузился, \(ms(t)) мс") }
        }

        // MARK: Форум и комментарии
        section("Форум и клубы")
        let topics = await check("Темы форума (новости)", "/api/topics", [Topic].self,
                                 query: [URLQueryItem(name: "forum", value: "news"), URLQueryItem(name: "limit", value: "5")]) { (0, "\($0.count)") }
        if let id = topics?.first?.id {
            _ = await check("Тема", "/api/topics/\(id)", Topic.self)
            _ = await check("Комментарии темы", "/api/comments", [Comment].self,
                            query: [URLQueryItem(name: "commentable_id", value: "\(id)"), URLQueryItem(name: "commentable_type", value: "Topic"),
                                    URLQueryItem(name: "limit", value: "10")]) { (0, "\($0.count)") }
        }
        let clubs = await check("Клубы", "/api/clubs", [Club].self, query: [URLQueryItem(name: "limit", value: "5")]) { (0, "\($0.count)") }
        if let id = clubs?.first?.id {
            _ = await check("Клуб", "/api/clubs/\(id)", Club.self)
        }

        // MARK: Персонаж и человек
        section("Персонаж и человек")
        if let c = charIDs.first {
            _ = await check("Страница персонажа", "/api/characters/\(c)", CharacterDetail.self)
        }
        if let p = peopleIDs.first {
            _ = await check("Страница человека", "/api/people/\(p)", PersonDetail.self)
        }

        // MARK: Внешние источники картинок
        section("Запасные источники картинок")
        func ping(_ name: String, _ request: URLRequest) async {
            let t = Date()
            var req = request
            req.timeoutInterval = 10
            if let (data, resp) = try? await URLSession.shared.data(for: req) {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                add(code == 200 ? 0 : 1, name, "код \(code), \(data.count / 1024) КБ, \(ms(t)) мс")
            } else { add(1, name, "не отвечает (\(ms(t)) мс)") }
        }
        var anilist = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        anilist.httpMethod = "POST"
        anilist.setValue("application/json", forHTTPHeaderField: "Content-Type")
        anilist.httpBody = try? JSONSerialization.data(withJSONObject: ["query": "{ Media(idMal: 1, type: ANIME) { coverImage { large } } }"])
        await ping("AniList", anilist)
        await ping("Kitsu", URLRequest(url: URL(string: "https://kitsu.io/api/edge/mappings?filter[externalSite]=myanimelist/anime&filter[externalId]=1")!))
        await ping("MyAnimeList (страница)", URLRequest(url: URL(string: "https://myanimelist.net/anime/1")!))
        // Kitsu для персонажей и людей: проверяем, что связь с MyAnimeList находится и в ней есть картинка
        func kitsuImage(_ name: String, _ site: String, _ id: Int) async {
            let t = Date()
            var req = URLRequest(url: URL(string: "https://kitsu.io/api/edge/mappings?filter[externalSite]=\(site)&filter[externalId]=\(id)&include=item")!)
            req.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 10
            guard let (data, resp) = try? await URLSession.shared.data(for: req) else {
                add(1, name, "не отвечает (\(ms(t)) мс)"); return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let inc = root?["included"] as? [[String: Any]]
            let image = (inc?.first?["attributes"] as? [String: Any])?["image"] as? [String: Any]
            let url = (image?["original"] as? String) ?? (image?["large"] as? String)
            add(url != nil ? 0 : 1, name, "код \(code), \(ms(t)) мс, картинка \(url != nil ? "есть" : "не найдена")")
        }
        await kitsuImage("Kitsu: персонаж (MAL 1)", "myanimelist/character", 1)
        await kitsuImage("Kitsu: человек (MAL 1)", "myanimelist/people", 1)

        // Поиск персонажей и людей (экран «Поиск»)
        _ = await check("Поиск персонажей (Luffy)", "/api/characters/search", [CastPerson].self,
                        query: [URLQueryItem(name: "search", value: "Luffy")]) { v in (v.isEmpty ? 1 : 0, "найдено \(v.count)") }
        _ = await check("Поиск людей (Miyazaki)", "/api/people/search", [CastPerson].self,
                        query: [URLQueryItem(name: "search", value: "Miyazaki")]) { v in (v.isEmpty ? 1 : 0, "найдено \(v.count)") }
        if let people = try? await api.searchPeople("Miyazaki"), !people.isEmpty {
            let t = Date()
            var got = 0
            var sample = "нет"
            for p in people.prefix(4) {
                if let c = await api.personCaption(id: p.id) { got += 1; sample = c }
            }
            add(got == min(4, people.count) ? 0 : (got == 0 ? 2 : 1), "Подписи людей в поиске", "\(ms(t)) мс, получено \(got) из \(min(4, people.count)), например «\(sample)»")
        }
        if let chars = try? await api.searchCharacters("Ken"), !chars.isEmpty {
            let withCaption = chars.filter { ($0.caption ?? "").isEmpty == false }.count
            add(withCaption == chars.count ? 0 : 1, "Подписи персонажей в поиске", "с подписью \(withCaption) из \(chars.count), например «\(chars.first?.caption ?? "нет")»")
        }

        let head = "Версия \(version)\nВсего проверок: \(count.ok + count.warn + count.fail). ✅ \(count.ok), ⚠️ \(count.warn), ❌ \(count.fail). Заняло \(Int(Date().timeIntervalSince(started))) с."
        return head + "\n" + lines.joined(separator: "\n")
    }
}
