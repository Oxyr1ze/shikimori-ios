import Foundation
import SwiftUI
import AuthenticationServices
import CryptoKit

enum ShikiConfig {
    static let host = "https://shikimori.io"
    static let redirect = "urn:ietf:wg:oauth:2.0:oob"
    /// Адрес возврата для входа через браузер (PKCE): приложение само получает код.
    static let browserRedirect = "shikimori://oauth"
    static let scopes = "user_rates comments topics"
    static let userAgent = "ShikiApp"
}

enum ShikiError: LocalizedError {
    case http(Int, String)
    case unauthorized
    case network(String)
    case decoding(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .http(let code, let body):
            let short = body.count > 160 ? String(body.prefix(160)) + "…" : body
            return "Ошибка сервера \(code). \(short)"
        case .unauthorized: return "Нужно войти заново."
        case .network(let m): return "Нет соединения: \(m)"
        case .decoding(let m): return "Не удалось разобрать ответ: \(m)"
        case .cancelled: return "Вход отменён."
        }
    }
}

/// Не больше ~4,5 запросов в секунду: лимит Shikimori 5 в секунду.
actor RequestPacer {
    private var next = Date.distantPast
    func wait() async {
        let now = Date()
        let start = max(now, next)
        next = start.addingTimeInterval(0.22)
        let delay = start.timeIntervalSince(now)
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }
}

/// Вход через OAuth, хранение токенов в Keychain и все запросы к Shikimori.
@MainActor
final class AuthManager: ObservableObject {
    static let shared = AuthManager()

    @Published var user: ShikiUser?
    @Published var isReady = false
    /// Показать окно входа (гость нажал «Войти» или функцию, которой нужен аккаунт).
    @Published var showLogin = false

    private let pacer = RequestPacer()
    // Картинки людей и персонажей запоминаются на диске: при следующем открытии показываются сразу
    /// Адреса постеров с сайта (GraphQL) хранятся на телефоне; через 14 дней перепроверяются (постер на сайте могли заменить).
    private struct PosterEntry: Codable { var urls: PosterURLs; var at: Double }
    private static let posterTTL: Double = 14 * 86400
    private var posterStore: [String: PosterEntry] = DiskCache.load([String: PosterEntry].self, key: "poster-cache-v2") ?? [:]
    private func savePosterCache() { DiskCache.save(posterStore, key: "poster-cache-v2") }
    private func cachedPoster(_ key: String) -> PosterURLs? {
        guard let e = posterStore[key], Date().timeIntervalSince1970 - e.at < Self.posterTTL else { return nil }
        return e.urls
    }
    private var refreshing: Task<Bool, Never>?

    var clientID: String { Keychain.get("client_id") }
    var clientSecret: String { Keychain.get("client_secret") }
    var accessToken: String { Keychain.get("access_token") }
    var refreshToken: String { Keychain.get("refresh_token") }
    var isAuthorized: Bool { user != nil }

    private lazy var decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    // MARK: Вход

    func restore() async {
        defer { isReady = true }
        guard !accessToken.isEmpty || !refreshToken.isEmpty else { return }
        // Не заставляем ждать сеть: если профиль уже сохранён на телефоне, открываем приложение сразу,
        // а вход проверяем в фоне (на плохой связи это занимало секунды чёрного экрана).
        if user == nil, let cached = DiskCache.load(ShikiUser.self, key: "me") {
            user = cached
            isReady = true
        }
        do {
            let me: ShikiUser = try await get("/api/users/whoami")
            user = me
            DiskCache.save(me, key: "me")
        } catch ShikiError.unauthorized {
            user = nil
        } catch {
            // Нет интернета или сервер недоступен: входить заново не нужно, работаем с сохранёнными данными.
            if user == nil { user = DiskCache.load(ShikiUser.self, key: "me") }
        }
    }

    func saveClient(id: String, secret: String) {
        Keychain.set(id.trimmingCharacters(in: .whitespacesAndNewlines), for: "client_id")
        Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: "client_secret")
    }

    func authorizeURL() -> URL? {
        var c = URLComponents(string: ShikiConfig.host + "/oauth/authorize")
        c?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: ShikiConfig.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: ShikiConfig.scopes)
        ]
        return c?.url
    }

    func login(code: String) async throws {
        let ok = try await tokenRequest([
            "grant_type": "authorization_code",
            "client_id": clientID,
            "client_secret": clientSecret,
            "code": code.trimmingCharacters(in: .whitespacesAndNewlines),
            "redirect_uri": ShikiConfig.redirect
        ])
        guard ok else { throw ShikiError.unauthorized }
        user = try await get("/api/users/whoami")
    }

    // MARK: Вход через браузер (PKCE, без секрета)

    private var webSession: ASWebAuthenticationSession?
    private let webAnchor = WebAuthAnchor()

    /// Вход через окно браузера: приложение само получает код после «Разрешить». Нужно «публичное» приложение на сайте
    /// с адресом возврата shikimori://oauth; секрет не используется (защита PKCE S256).
    func browserLogin(clientID rawID: String) async throws {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw ShikiError.network("введите Client ID") }
        saveClient(id: id, secret: "")

        let verifier = Self.randomURLSafe(bytes: 48)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomURLSafe(bytes: 18)

        var c = URLComponents(string: ShikiConfig.host + "/oauth/authorize")
        c?.queryItems = [
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "redirect_uri", value: ShikiConfig.browserRedirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: ShikiConfig.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = c?.url else { throw ShikiError.network("неверный адрес") }

        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "shikimori") { url, error in
                if let url {
                    cont.resume(returning: url)
                } else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    cont.resume(throwing: ShikiError.cancelled)
                } else {
                    cont.resume(throwing: ShikiError.network(error?.localizedDescription ?? "вход не удался"))
                }
            }
            session.presentationContextProvider = webAnchor
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            if !session.start() { cont.resume(throwing: ShikiError.network("не удалось открыть окно входа")) }
        }
        webSession = nil

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let err = value("error") {
            if err == "access_denied" { throw ShikiError.cancelled }
            throw ShikiError.http(0, value("error_description") ?? err)
        }
        guard value("state") == state, let code = value("code") else {
            throw ShikiError.network("ответ сайта не совпал с запросом, попробуйте ещё раз")
        }
        let ok = try await tokenRequest([
            "grant_type": "authorization_code",
            "client_id": id,
            "code": code,
            "redirect_uri": ShikiConfig.browserRedirect,
            "code_verifier": verifier
        ])
        guard ok else { throw ShikiError.unauthorized }
        user = try await get("/api/users/whoami")
    }

    /// Вариант пробного запроса на страницу входа (только для диагностики).
    enum LoginProbe: Int, CaseIterable, Identifiable {
        case current, noState, noPKCE, oobNoPKCE, oobPKCE
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .current: return "1. Как при обычном входе (PKCE, shikimori://oauth)"
            case .noState: return "2. То же, без параметра state"
            case .noPKCE: return "3. Без PKCE, адрес shikimori://oauth"
            case .oobNoPKCE: return "4. Без PKCE, адрес для ручного кода"
            case .oobPKCE: return "5. С PKCE, адрес для ручного кода"
            }
        }
    }

    /// Открывает страницу входа в одном из вариантов и сообщает, что вернулось (без кода и токенов).
    func probeLogin(clientID rawID: String, _ variant: LoginProbe) async -> String {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return "Введите Client ID." }
        let usePKCE = variant == .current || variant == .noState || variant == .oobPKCE
        let useState = variant != .noState
        let redirect = (variant == .oobNoPKCE || variant == .oobPKCE) ? ShikiConfig.redirect : ShikiConfig.browserRedirect
        var items = [
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: ShikiConfig.scopes)
        ]
        if useState { items.append(URLQueryItem(name: "state", value: Self.randomURLSafe(bytes: 18))) }
        if usePKCE {
            let verifier = Self.randomURLSafe(bytes: 48)
            items.append(URLQueryItem(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))))
            items.append(URLQueryItem(name: "code_challenge_method", value: "S256"))
        }
        var c = URLComponents(string: ShikiConfig.host + "/oauth/authorize")
        c?.queryItems = items
        guard let url = c?.url else { return "Неверный адрес." }
        do {
            let callback: URL = try await withCheckedThrowingContinuation { cont in
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "shikimori") { url, error in
                    if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? ShikiError.cancelled) }
                }
                session.presentationContextProvider = webAnchor
                session.prefersEphemeralWebBrowserSession = false
                webSession = session
                if !session.start() { cont.resume(throwing: ShikiError.network("окно не открылось")) }
            }
            webSession = nil
            let q = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let names = q.map(\.name).joined(separator: ", ")
            if let err = q.first(where: { $0.name == "error" })?.value {
                return "Сайт вернул ошибку: \(err). Параметры: \(names)"
            }
            return "Успех: сайт вернул код (параметры: \(names))."
        } catch {
            webSession = nil
            return "Окно закрыто без ответа. Если на странице был текст ошибки, запишите его."
        }
    }

    private static func randomURLSafe(bytes: Int) -> String {
        var data = Data(count: bytes)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        if status != errSecSuccess { data = Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }) }
        return base64URL(data)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func logout() {
        Keychain.set("", for: "access_token")
        Keychain.set("", for: "refresh_token")
        user = nil
        DiskCache.clear()
        EpisodeNotifications.shared.clearAll()
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> Bool {
        guard let url = URL(string: ShikiConfig.host + "/oauth/token") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue(ShikiConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = Data((c.percentEncodedQuery ?? "").utf8)
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw ShikiError.network(error.localizedDescription)
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String else {
            if fields["grant_type"] == "authorization_code" {
                throw ShikiError.http(code, String(decoding: data, as: UTF8.self))
            }
            return false
        }
        Keychain.set(access, for: "access_token")
        if let refresh = json["refresh_token"] as? String {
            Keychain.set(refresh, for: "refresh_token")
        }
        return true
    }

    private func refreshTokens() async -> Bool {
        if let running = refreshing { return await running.value }
        let task = Task<Bool, Never> { [self] in
            guard !refreshToken.isEmpty else { return false }
            var fields = [
                "grant_type": "refresh_token",
                "client_id": clientID,
                "refresh_token": refreshToken
            ]
            // Публичное приложение (вход через браузер) работает без секрета
            if !clientSecret.isEmpty { fields["client_secret"] = clientSecret }
            let result = try? await tokenRequest(fields)
            return result ?? false
        }
        refreshing = task
        let ok = await task.value
        refreshing = nil
        return ok
    }

    // MARK: Сетевой слой

    func send(_ method: String, _ path: String, query: [URLQueryItem] = [],
              json: Any? = nil, attempt: Int = 0) async throws -> Data {
        guard var comps = URLComponents(string: ShikiConfig.host + path) else {
            throw ShikiError.network("неверный адрес")
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw ShikiError.network("неверный адрес") }

        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = method
        req.setValue(ShikiConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let token = accessToken
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        await pacer.wait()
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw ShikiError.network(error.localizedDescription)
        }

        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        switch code {
        case 200...299:
            return data
        case 401:
            if attempt == 0, await refreshTokens() {
                return try await send(method, path, query: query, json: json, attempt: 1)
            }
            user = nil
            throw ShikiError.unauthorized
        case 429 where attempt < 2:
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            return try await send(method, path, query: query, json: json, attempt: attempt + 1)
        default:
            throw ShikiError.http(code, String(decoding: data, as: UTF8.self))
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        let data = try await send("GET", path, query: query)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw ShikiError.decoding("\(error)")
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw ShikiError.decoding("\(error)")
        }
    }

    // MARK: Методы API

    func media(kind: MediaKind, order: String, status: String? = nil, search: String? = nil,
               filters: [URLQueryItem] = [], page: Int = 1, limit: Int = 24, withPosters: Bool = true) async throws -> [Media] {
        var q = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "order", value: order)
        ]
        if let status, !status.isEmpty { q.append(URLQueryItem(name: "status", value: status)) }
        if let search, !search.isEmpty { q.append(URLQueryItem(name: "search", value: search)) }
        q += filters
        // «Скрывать 18+»: параметр сайта censored=true прячет хентай, яой и юри
        if AppPrefs.hideAdult, !q.contains(where: { $0.name == "censored" }) { q.append(URLQueryItem(name: "censored", value: "true")) }
        var items: [Media] = try await get("/api/\(kind.path)", query: q)
        if !withPosters { return items }
        let posters = await fetchPosters(ids: items.map(\.id), kind: kind)
        for i in items.indices { items[i].posterURLs = posters[items[i].id] }
        return items
    }

    /// Все жанры сайта (аниме и манга). Сохраняются на телефоне, список меняется редко.
    func genres() async -> [Genre] {
        if let list: [Genre] = try? await get("/api/genres"), !list.isEmpty {
            DiskCache.save(list, key: "genres")
            return list
        }
        return DiskCache.load([Genre].self, key: "genres") ?? []
    }

    func detail(_ ref: MediaRef) async throws -> MediaDetail {
        var d: MediaDetail = try await get("/api/\(ref.kind.path)/\(ref.id)")
        d.posterURLs = await fetchPosters(ids: [ref.id], kind: ref.kind)[ref.id]
        return d
    }

    /// Расписание выхода серий. Сначала обычный /api/calendar, при сбое запасной путь через GraphQL.
    func calendar() async throws -> [CalendarItem] {
        if let items: [CalendarItem] = try? await get("/api/calendar"), !items.isEmpty {
            var result = items
            let posters = await fetchPosters(ids: result.map { $0.anime.id }, kind: .anime)
            for i in result.indices { result[i].anime.posterURLs = posters[result[i].anime.id] }
            return result
        }
        var result: [CalendarItem] = []
        for page in 1...4 {
            let query = "{ animes(status: \"ongoing\", limit: 50, page: \(page)) { id name russian score episodes episodesAired nextEpisodeAt poster { originalUrl mainUrl previewUrl } } }"
            let data = try await send("POST", "/api/graphql", json: ["query": query])
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ShikiError.decoding("graphql") }
            if let errs = root["errors"] as? [[String: Any]], let m = errs.first?["message"] as? String {
                throw ShikiError.network(m)
            }
            guard let rows = (root["data"] as? [String: Any])?["animes"] as? [[String: Any]] else { break }
            for row in rows {
                guard let at = row["nextEpisodeAt"] as? String else { continue }
                let rawID = row["id"]
                guard let id = (rawID as? Int) ?? Int((rawID as? String) ?? "") else { continue }
                var m = Media(id: id, name: (row["name"] as? String) ?? "")
                m.russian = row["russian"] as? String
                m.score = (row["score"] as? Double).map { String($0) }
                m.episodes = row["episodes"] as? Int
                m.episodesAired = row["episodesAired"] as? Int
                if let p = row["poster"] as? [String: Any] {
                    m.posterURLs = PosterURLs(original: p["originalUrl"] as? String,
                                              main: p["mainUrl"] as? String,
                                              preview: p["previewUrl"] as? String)
                }
                result.append(CalendarItem(nextEpisode: (m.episodesAired ?? 0) + 1, nextEpisodeAt: at, anime: m))
            }
            if rows.count < 50 { break }
        }
        return result
    }

    func character(id: Int) async throws -> CharacterDetail {
        try await get("/api/characters/\(id)")
    }

    /// Добавить или убрать избранное (linkedType: Anime, Manga, Ranobe, Character, Person; kind только для людей).
    /// Возвращает понятный текст ошибки или nil, если всё прошло.
    func setFavourite(_ on: Bool, linkedType: String, id: Int, kind: String? = nil) async -> String? {
        var path = "/api/favorites/\(linkedType)/\(id)"
        var query: [URLQueryItem] = []
        if let kind {
            if on { path += "/\(kind)" } else { query = [URLQueryItem(name: "kind", value: kind)] }
        }
        do {
            _ = try await send(on ? "POST" : "DELETE", path, query: query)
            return nil
        } catch ShikiError.http(let code, let body) {
            if code == 401 || code == 403 {
                return "Сайт не разрешил приложению менять избранное. Если это повторится, напишите разработчику."
            }
            if code == 422 {
                if let data = body.data(using: .utf8),
                   let list = try? JSONSerialization.jsonObject(with: data) as? [String], let first = list.first {
                    return first
                }
                return "Достигнут предел избранного."
            }
            return "Не удалось изменить избранное (ошибка \(code))."
        } catch is CancellationError {
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Поиск персонажей (на сайте тот же запрос), картинки и подписи как на сайте.
    func searchCharacters(_ text: String) async throws -> [CastPerson] {
        var list: [CastPerson] = try await get("/api/characters/search", query: [URLQueryItem(name: "search", value: text)])
        for i in list.indices { list[i].fbKind = "characters" }
        async let captions = searchCaptions(ids: list.map(\.id), field: "characters")
        var out = await withPosters(list, field: "characters")
        let caps = await captions
        for i in out.indices { out[i].caption = caps[out[i].id] ?? "Персонаж" }
        return out
    }

    /// Поиск людей: сэйю, режиссёры, авторы манги.
    func searchPeople(_ text: String) async throws -> [CastPerson] {
        var list: [CastPerson] = try await get("/api/people/search", query: [URLQueryItem(name: "search", value: text)])
        for i in list.indices { list[i].fbKind = "people" }
        return await withPosters(list, field: "people")
    }

    private var personCaptionCache: [Int: String] = [:]

    /// Подпись человека, как в поиске на сайте. GraphQL знает не всех людей, поэтому берём страницу человека.
    func personCaption(id: Int) async -> String? {
        if let c = personCaptionCache[id] { return c }
        guard let d: PersonDetail = try? await get("/api/people/\(id)") else { return nil }
        var roles: [String] = []
        if d.seyu?.value == true { roles.append("Сэйю") }
        if d.producer?.value == true { roles.append("Режиссёр аниме") }
        if d.mangaka?.value == true { roles.append("Автор манги") }
        let text = roles.isEmpty ? "Участник аниме проектов" : roles.joined(separator: ", ")
        personCaptionCache[id] = text
        return text
    }

    /// Подписи, как в поиске на сайте. Если сайт не ответил, подписи просто не показываются.
    private func searchCaptions(ids: [Int], field: String) async -> [Int: String] {
        guard !ids.isEmpty else { return [:] }
        let isPeople = field == "people"
        let flags = isPeople ? "isSeyu isProducer isMangaka" : "isAnime isManga isRanobe"
        let list = ids.map(String.init).joined(separator: ",")
        let query = "{ \(field)(ids: \"\(list)\", limit: \(max(ids.count, 1))) { id \(flags) } }"
        guard let data = try? await send("POST", "/api/graphql", json: ["query": query]),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let rows = dataObj[field] as? [[String: Any]] else { return [:] }
        var out: [Int: String] = [:]
        for row in rows {
            guard let id = (row["id"] as? Int) ?? Int((row["id"] as? String) ?? "") else { continue }
            func on(_ k: String) -> Bool { (row[k] as? Bool) == true }
            if isPeople {
                var roles: [String] = []
                if on("isSeyu") { roles.append("Сэйю") }
                if on("isProducer") { roles.append("Режиссёр аниме") }
                if on("isMangaka") { roles.append("Автор манги") }
                out[id] = roles.isEmpty ? "Участник аниме проектов" : roles.joined(separator: ", ")
            } else {
                var kinds: [String] = []
                if on("isAnime") { kinds.append("аниме") }
                if on("isManga") { kinds.append("манги") }
                if on("isRanobe") { kinds.append("ранобэ") }
                switch kinds.count {
                case 0: out[id] = "Персонаж"
                case 1: out[id] = "Персонаж \(kinds[0])"
                default: out[id] = "Персонаж " + kinds.dropLast().joined(separator: ", ") + " и " + kinds.last!
                }
            }
        }
        return out
    }

    func person(id: Int) async throws -> PersonDetail {
        try await get("/api/people/\(id)")
    }

    /// Профиль пользователя (свой или чужой, если указан id).
    func userProfile(id: Int? = nil) async -> UserProfileInfo? {
        guard let uid = id ?? user?.id else { return nil }
        return try? await get("/api/users/\(uid)")
    }

    func favourites(id: Int? = nil) async -> Favourites? {
        guard let uid = id ?? user?.id else { return nil }
        var response: FavouritesResponse?
        for attempt in 0..<3 {
            response = try? await get("/api/users/\(uid)/favourites")
            if response != nil { break }
            try? await Task.sleep(nanoseconds: UInt64(500_000_000 * (attempt + 1)))
        }
        guard let r = response else { return nil }
        var fav = Favourites()
        fav.animes = (r.animes ?? []).map(\.media)
        fav.mangas = (r.mangas ?? []).map(\.media)
        fav.ranobe = (r.ranobe ?? []).map(\.media)
        fav.characters = (r.characters ?? []).map(\.person)
        fav.people = (r.people ?? []).map { $0.person(kind: "people") }
        fav.mangakas = (r.mangakas ?? []).map { $0.person(kind: "people") }
        fav.seyu = (r.seyu ?? []).map { $0.person(kind: "people") }
        fav.producers = (r.producers ?? []).map { $0.person(kind: "people") }
        // Настоящие картинки (а не миниатюры из списка избранного): персонажи отдельно, люди одним запросом
        fav.characters = await withPosters(fav.characters, field: "characters")
        let allPeople = fav.people + fav.mangakas + fav.seyu + fav.producers
        if !allPeople.isEmpty {
            let posters = await fetchPersonPosters(ids: allPeople.map(\.id), field: "people")
            func fix(_ list: [CastPerson]) -> [CastPerson] {
                list.map { person in
                    guard let p = posters[person.id] else { return person }
                    return person.withPoster(p)
                }
            }
            fav.people = fix(fav.people); fav.mangakas = fix(fav.mangakas)
            fav.seyu = fix(fav.seyu); fav.producers = fix(fav.producers)
        }
        let pa = await fetchPosters(ids: fav.animes.map(\.id), kind: .anime)
        for i in fav.animes.indices { fav.animes[i].posterURLs = pa[fav.animes[i].id] }
        let pm = await fetchPosters(ids: fav.mangas.map(\.id), kind: .manga)
        for i in fav.mangas.indices { fav.mangas[i].posterURLs = pm[fav.mangas[i].id] }
        let pr = await fetchPosters(ids: fav.ranobe.map(\.id), kind: .ranobe)
        for i in fav.ranobe.indices { fav.ranobe[i].posterURLs = pr[fav.ranobe[i].id] }
        return fav
    }

    func friends(id: Int? = nil) async -> [ShikiUser] {
        guard let uid = id ?? user?.id else { return [] }
        return (try? await get("/api/users/\(uid)/friends", query: [URLQueryItem(name: "limit", value: "100")])) ?? []
    }

    func history(id: Int? = nil) async -> [HistoryItem] {
        guard let uid = id ?? user?.id else { return [] }
        return (try? await get("/api/users/\(uid)/history", query: [URLQueryItem(name: "limit", value: "20")])) ?? []
    }

    /// Страница полной истории; targetType: nil (всё), "Anime" или "Manga".
    func historyPage(id: Int, page: Int, limit: Int = 50, targetType: String? = nil) async throws -> [HistoryItem] {
        var q = [URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "page", value: String(page))]
        if let targetType { q.append(URLQueryItem(name: "target_type", value: targetType)) }
        return try await get("/api/users/\(id)/history", query: q)
    }

    func comments(topicID: Int, type: String = "Topic", page: Int, limit: Int = 30) async throws -> [Comment] {
        let q = [
            URLQueryItem(name: "commentable_id", value: String(topicID)),
            URLQueryItem(name: "commentable_type", value: type),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "desc", value: "1")
        ]
        return try await get("/api/comments", query: q)
    }

    func postComment(topicID: Int, body: String) async throws -> Comment {
        let payload: [String: Any] = ["comment": [
            "body": body,
            "commentable_id": topicID,
            "commentable_type": "Topic"
        ] as [String: Any]]
        let data = try await send("POST", "/api/comments", json: payload)
        return try decode(data)
    }

    func roles(_ ref: MediaRef) async -> [Role] {
        (try? await get("/api/\(ref.kind.path)/\(ref.id)/roles")) ?? []
    }

    func similar(_ ref: MediaRef) async -> [Media] {
        var items: [Media] = (try? await get("/api/\(ref.kind.path)/\(ref.id)/similar")) ?? []
        let posters = await fetchPosters(ids: items.map(\.id), kind: ref.kind)
        for i in items.indices { items[i].posterURLs = posters[items[i].id] }
        return items
    }

    /// Постеры тайтлов (GraphQL animes / mangas; у них ids это строка «1,2,3»).
    func fetchPosters(ids: [Int], kind: MediaKind) async -> [Int: PosterURLs] {
        await fetchPosterBatch(ids: ids, field: kind == .anime ? "animes" : "mangas")
    }

    /// Настоящие картинки персонажей и людей (GraphQL characters / people). Проверено диагностикой на живом сайте: ids принимает строку «1,2,3», список [1, 2, 3] сайт отклоняет.
    func fetchPersonPosters(ids: [Int], field: String) async -> [Int: PosterURLs] {
        await fetchPosterBatch(ids: ids, field: field)
    }

    private var batchIDs: [String: Set<Int>] = [:]
    private var batchTasks: [String: Task<[Int: PosterURLs], Never>] = [:]

    /// Постер одного элемента: запросы за короткое время собираются в одну пачку (сайт ограничивает число запросов).
    func sitePoster(field: String, id: Int) async -> PosterURLs? {
        if let c = cachedPoster("\(field)-\(id)") { return c }
        batchIDs[field, default: []].insert(id)
        let task: Task<[Int: PosterURLs], Never>
        if let t = batchTasks[field] {
            task = t
        } else {
            task = Task { [self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                let ids = Array(batchIDs[field] ?? [])
                batchIDs[field] = nil
                batchTasks[field] = nil
                return await fetchPosterBatch(ids: ids, field: field)
            }
            batchTasks[field] = task
        }
        return await task.value[id]
    }

    /// Ключи, у которых сайт ответил «постера нет» (в этом запуске не спрашиваем снова).
    private var posterMisses = Set<String>()

    /// Единая загрузка постеров с сайта: кэш на телефоне, пачки по 50, при сбое повтор.
    private func fetchPosterBatch(ids: [Int], field: String) async -> [Int: PosterURLs] {
        var result: [Int: PosterURLs] = [:]
        var missing: [Int] = []
        var seen = Set<Int>()
        for id in ids where seen.insert(id).inserted {
            if let cached = cachedPoster("\(field)-\(id)") { result[id] = cached }
            else if !posterMisses.contains("\(field)-\(id)") { missing.append(id) }
        }
        var changed = false
        for size in [50] {
            guard !missing.isEmpty else { break }
            // по одному запрашиваем не больше 30 штук за раз
            let todo = size == 1 ? Array(missing.prefix(30)) : missing
            var start = 0
            while start < todo.count {
                let chunk = Array(todo[start..<min(start + size, todo.count)])
                start += size
                let (rows, answered) = await requestPosters(ids: chunk, field: field)
                for (id, urls) in rows {
                    posterStore["\(field)-\(id)"] = PosterEntry(urls: urls, at: Date().timeIntervalSince1970)
                    result[id] = urls
                    changed = true
                }
                if size == 1, answered {
                    for id in chunk where rows[id] == nil { posterMisses.insert("\(field)-\(id)") }
                }
            }
            missing = missing.filter { result[$0] == nil }
        }
        if changed { savePosterCache() }
        // Заранее скачиваем лёгкие картинки первых элементов: при прокрутке они появятся сразу
        let warm = ids.prefix(30).compactMap { result[$0] }.compactMap(\.listURL)
        if !warm.isEmpty { ImageCache.prefetch(warm) }
        return result
    }

    /// Один запрос к GraphQL (до трёх попыток). answered: сайт ответил (пусть и без картинок).
    private func requestPosters(ids: [Int], field: String) async -> (rows: [Int: PosterURLs], answered: Bool) {
        let argument = "\"" + ids.map(String.init).joined(separator: ",") + "\""
        let query = "{ \(field)(ids: \(argument), limit: \(max(ids.count, 1))) { id poster { originalUrl mainUrl previewUrl } } }"
        var raw: Data?
        for attempt in 0..<3 {
            raw = try? await send("POST", "/api/graphql", json: ["query": query])
            if raw != nil { break }
            if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(600_000_000 * (attempt + 1))) }
        }
        guard let data = raw,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let list = dataObj[field] as? [[String: Any]] else { return ([:], false) }
        var found: [Int: PosterURLs] = [:]
        for row in list {
            let rawID = row["id"]
            let id = (rawID as? Int) ?? Int((rawID as? String) ?? "")
            guard let id, let p = row["poster"] as? [String: Any] else { continue }
            let urls = PosterURLs(original: p["originalUrl"] as? String,
                                  main: p["mainUrl"] as? String,
                                  preview: p["previewUrl"] as? String)
            guard urls.original != nil || urls.main != nil || urls.preview != nil else { continue }
            found[id] = urls
        }
        return (found, true)
    }

    /// Диагностика картинок: что именно отвечает сайт по первым персонажам из избранного и как быстро грузятся файлы.
    func imageDiagnostics() async -> String {
        var out = "Версия: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")\n"
        func ms(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }
        guard let uid = user?.id else { return out + "Нет входа" }
        var t = Date()
        let favData = try? await send("GET", "/api/users/\(uid)/favourites")
        out += "Избранное: \(favData?.count ?? 0) байт, \(ms(t)) мс\n"
        guard let favData, let root = try? JSONSerialization.jsonObject(with: favData) as? [String: Any],
              let chars = root["characters"] as? [[String: Any]] else { return out + "Не удалось прочитать избранное\n" }
        out += "Персонажей в избранном: \(chars.count)\n\n"
        let first = Array(chars.prefix(4))
        let ids = first.compactMap { $0["id"] as? Int }
        // 1. пачка из 4
        let list = ids.map(String.init).joined(separator: ",")
        t = Date()
        let q = "{ characters(ids: \"\(list)\", limit: 4) { id name poster { originalUrl mainUrl previewUrl } } }"
        let raw = try? await send("POST", "/api/graphql", json: ["query": q])
        out += "GraphQL пачка из \(ids.count): \(ms(t)) мс\n\(String(data: raw ?? Data(), encoding: .utf8)?.prefix(900) ?? "нет ответа")\n\n"
        // 2. пачка из 50 (как в приложении)
        let all = chars.compactMap { $0["id"] as? Int }.prefix(50).map(String.init).joined(separator: ",")
        t = Date()
        let q2 = "{ characters(ids: \"\(all)\", limit: 50) { id poster { mainUrl } } }"
        let raw2 = try? await send("POST", "/api/graphql", json: ["query": q2])
        var withPoster = 0, total2 = 0
        if let raw2, let r = try? JSONSerialization.jsonObject(with: raw2) as? [String: Any] {
            if let errs = r["errors"] { out += "Ошибки пачки из 50: \(String(describing: errs).prefix(400))\n" }
            if let d = r["data"] as? [String: Any], let rows = d["characters"] as? [[String: Any]] {
                total2 = rows.count
                withPoster = rows.filter { $0["poster"] is [String: Any] }.count
            }
        }
        out += "GraphQL пачка из 50: \(ms(t)) мс, строк \(total2), с постером \(withPoster)\n\n"
        // 3. тот же путь, что у приложения (избранное с постерами)
        t = Date()
        if let fav = await favourites() {
            let fixed = fav.characters.filter { $0.gqlFixed == true }.count
            out += "Путь приложения: \(ms(t)) мс, персонажей \(fav.characters.count), с постером сайта \(fixed)\n"
            if let k = fav.characters.first {
                out += "Первый (\(k.title)): gqlFixed=\(String(describing: k.gqlFixed))\n"
                for u in k.imageURLs { out += "  \(u.absoluteString)\n" }
            }
            out += "\n"
        } else {
            out += "Путь приложения: избранное не загрузилось\n\n"
        }
        // 4. файлы
        for c in first {
            let name = (c["russian"] as? String) ?? (c["name"] as? String) ?? "?"
            out += "• \(name) (id \(c["id"] ?? "?"))\n  старая картинка: \(c["image"] ?? "нет")\n"
        }
        if let raw, let r = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
           let d = r["data"] as? [String: Any], let rows = d["characters"] as? [[String: Any]] {
            for row in rows.prefix(2) {
                guard let p = row["poster"] as? [String: Any], let s = p["mainUrl"] as? String, let u = URL(string: s) else { continue }
                t = Date()
                var req = URLRequest(url: u, timeoutInterval: 20)
                req.setValue(ShikiConfig.userAgent, forHTTPHeaderField: "User-Agent")
                if let (data, resp) = try? await URLSession.shared.data(for: req) {
                    out += "\nФайл \(s)\n  код \((resp as? HTTPURLResponse)?.statusCode ?? 0), \(data.count) байт, \(ms(t)) мс\n"
                } else {
                    out += "\nФайл \(s)\n  не загрузился (\(ms(t)) мс)\n"
                }
            }
        }
        return out
    }

    /// Персонажам и людям из ролей тайтла подставляет картинки с сайта (GraphQL poster), как на их страницах.
    func enrichRoles(_ roles: [Role]) async -> [Role] {
        func fixed(_ person: CastPerson, _ p: PosterURLs) -> CastPerson { person.withPoster(p) }
        let chars = await fetchPersonPosters(ids: Array(Set(roles.compactMap { $0.character?.id })), field: "characters")
        let people = await fetchPersonPosters(ids: Array(Set(roles.compactMap { $0.person?.id })), field: "people")
        return roles.map { role in
            var r = role
            func usable(_ p: PosterURLs) -> Bool { p.original != nil || p.main != nil || p.preview != nil }
            if let c = role.character, let p = chars[c.id], usable(p) { r.character = fixed(c, p) }
            if let c = role.person, let p = people[c.id], usable(p) { r.person = fixed(c, p) }
            return r
        }
    }

    private func withPosters(_ list: [CastPerson], field: String) async -> [CastPerson] {
        guard !list.isEmpty else { return list }
        let posters = await fetchPersonPosters(ids: list.map(\.id), field: field)
        return list.map { person in
            guard let p = posters[person.id] else { return person }
            return person.withPoster(p)
        }
    }

    /// Список манги (kind == .manga) или ранобэ (kind == .ranobe): оба лежат в manga_rates.
    func mangaRates(kind: MediaKind, status: String) async throws -> [RateEntry] {
        guard let user else { throw ShikiError.unauthorized }
        let q = [
            URLQueryItem(name: "status", value: status),
            URLQueryItem(name: "limit", value: "200")
        ]
        var entries: [RateEntry] = try await allPages("/api/users/\(user.id)/manga_rates", base: q)
        entries = entries.filter { e in
            guard let m = e.manga else { return false }
            return kind == .ranobe ? m.isRanobe : !m.isRanobe
        }
        let posters = await fetchPosters(ids: entries.compactMap { $0.manga?.id }, kind: kind)
        for i in entries.indices {
            if let id = entries[i].manga?.id { entries[i].manga?.posterURLs = posters[id] }
        }
        return entries
    }

    /// Весь список целиком. Сайт отдаёт до 5000 записей за запрос; за концом списка он возвращает null (это не ошибка).
    private func allPages(_ path: String, base: [URLQueryItem]) async throws -> [RateEntry] {
        let limit = 5000
        var all: [RateEntry] = []
        var seen = Set<Int>()
        for page in 1...10 {
            let q = base.filter { $0.name != "limit" } + [URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "page", value: String(page))]
            let chunk: [RateEntry]
            if page == 1 {
                chunk = try await get(path, query: q)
            } else {
                chunk = (try? await get(path, query: q) as [RateEntry]?) ?? []
            }
            let fresh = chunk.filter { seen.insert($0.id).inserted }
            all += fresh
            // сайт присылает limit+1 запись, если дальше есть ещё страница
            if fresh.isEmpty || chunk.count <= limit { break }
        }
        return all
    }

    func animeRates(status: String) async throws -> [RateEntry] {
        guard let user else { throw ShikiError.unauthorized }
        let q = [
            URLQueryItem(name: "status", value: status),
            URLQueryItem(name: "limit", value: "200")
        ]
        var entries: [RateEntry] = try await allPages("/api/users/\(user.id)/anime_rates", base: q)
        let posters = await fetchPosters(ids: entries.compactMap { $0.anime?.id }, kind: .anime)
        for i in entries.indices {
            if let id = entries[i].anime?.id { entries[i].anime?.posterURLs = posters[id] }
        }
        return entries
    }

    @discardableResult
    func updateRate(id: Int, episodes: Int? = nil, chapters: Int? = nil, status: String? = nil, score: Int? = nil, rewatches: Int? = nil, text: String? = nil) async throws -> UserRate {
        var fields: [String: Any] = [:]
        if let episodes { fields["episodes"] = episodes }
        if let chapters { fields["chapters"] = chapters }
        if let status { fields["status"] = status }
        if let score { fields["score"] = score }
        if let rewatches { fields["rewatches"] = rewatches }
        if let text { fields["text"] = text }
        let data = try await send("PATCH", "/api/v2/user_rates/\(id)", json: ["user_rate": fields])
        return try decode(data)
    }

    func createRate(animeID: Int, status: String, targetType: String = "Anime") async throws -> UserRate {
        guard let user else { throw ShikiError.unauthorized }
        let body: [String: Any] = ["user_rate": [
            "user_id": user.id,
            "target_id": animeID,
            "target_type": targetType,
            "status": status
        ] as [String: Any]]
        let data = try await send("POST", "/api/v2/user_rates", json: body)
        return try decode(data)
    }

    func deleteRate(id: Int) async throws {
        _ = try await send("DELETE", "/api/v2/user_rates/\(id)")
    }
}


/// Окно, поверх которого показывается страница входа.
final class WebAuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first { $0.isKeyWindow } ?? windows.first ?? ASPresentationAnchor()
    }
}
