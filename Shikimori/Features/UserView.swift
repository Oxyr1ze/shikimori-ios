import SwiftUI

@MainActor
final class UserModel: ObservableObject {
    let user: ShikiUser
    @Published var info: UserProfileInfo?
    @Published var favourites: Favourites?
    @Published var friends: [ShikiUser] = []
    @Published var clubs: [Club] = []
    @Published var history: [HistoryItem] = []
    @Published var aboutBlocks: [CBlock] = []
    @Published var comments: [Comment] = []
    @Published var commentBlocks: [Int: [CBlock]] = [:]
    @Published var loaded = false

    init(user: ShikiUser) { self.user = user }

    private func key(_ name: String) -> String { DiskCache.userKey("user-\(user.id)-\(name)") }

    func load() async {
        let api = AuthManager.shared
        if info == nil, let c = DiskCache.load(UserProfileInfo.self, key: key("info")) { apply(c) }
        if favourites == nil { favourites = DiskCache.load(Favourites.self, key: key("fav")) }
        if friends.isEmpty { friends = DiskCache.load([ShikiUser].self, key: key("friends")) ?? [] }
        if clubs.isEmpty { clubs = DiskCache.load([Club].self, key: key("clubs")) ?? [] }
        if history.isEmpty { history = DiskCache.load([HistoryItem].self, key: key("history")) ?? [] }

        if let i = await api.userProfile(id: user.id) {
            apply(i)
            DiskCache.save(i, key: key("info"))
        }
        loaded = true
        // Всё остальное грузится одновременно, комментарии появляются сразу
        let uid = user.id
        async let favTask = api.favourites(id: uid)
        async let friendsTask = api.friends(id: uid)
        async let historyTask = api.history(id: uid)
        async let clubsTask: [Club]? = try? await api.userClubs(id: uid)
        if let f = await favTask {
            favourites = f
            DiskCache.save(f, key: key("fav"))
        }
        let fr = await friendsTask
        if !fr.isEmpty { friends = fr; DiskCache.save(fr, key: key("friends")) }
        if let cl = await clubsTask, !cl.isEmpty { clubs = cl; DiskCache.save(cl, key: key("clubs")) }
        let h = await historyTask
        if !h.isEmpty { history = h; DiskCache.save(h, key: key("history")) }
    }

    private func apply(_ i: UserProfileInfo) {
        info = i
        if let html = i.aboutHtml, !html.isEmpty {
            aboutBlocks = CommentRenderer.render(html: html)
        } else {
            aboutBlocks = []
        }
    }
}

enum ProfileTab: String, CaseIterable {
    case overview, stats, favourites, friends
    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .stats: return "Статистика"
        case .favourites: return "Избранное"
        case .friends: return "Друзья"
        }
    }
}

/// Содержимое профиля. Одинаково для своего профиля и чужих.
struct UserContent: View {
    @ObservedObject var model: UserModel
    @State private var tab: ProfileTab = .overview
    @Namespace private var tabPill

    private func yearsWord(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1 && m100 != 11 { return "год" }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return "года" }
        return "лет"
    }

    var body: some View {
        VStack(spacing: 16) {
            hero
            statsBar
            actions
            tabBar
            Group {
                switch tab {
                case .overview: overview
                case .stats: statsTab
                case .favourites: favouritesTab
                case .friends: friendsTab
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.loaded && model.info == nil {
                Text("Не удалось загрузить профиль. Возможно, он закрыт или нет интернета.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Вкладки

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(ProfileTab.allCases, id: \.self) { t in
                Button {
                    withAnimation(.snappy(duration: 0.3)) { tab = t }
                } label: {
                    Text(t.title)
                        .font(.system(size: 13, weight: tab == t ? .heavy : .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .foregroundStyle(tab == t ? Color.white : Color.secondary)
                        .background {
                            if tab == t {
                                Capsule().fill(Theme.accent.opacity(0.85))
                                    .matchedGeometryEffect(id: "profileTabPill", in: tabPill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.1), in: Capsule())
        .sensoryFeedback(.selection, trigger: tab)
    }

    @ViewBuilder
    private var overview: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !model.aboutBlocks.isEmpty { AboutCard(blocks: model.aboutBlocks) }
            ActivitySection(userID: model.user.id, nickname: model.user.nickname, history: model.history)
            UserClubsSection(clubs: model.clubs)
            if model.aboutBlocks.isEmpty && model.history.isEmpty && model.clubs.isEmpty && model.loaded {
                empty("Пока ничего нет", "person.crop.circle")
            }
        }
    }

    @ViewBuilder
    private var statsTab: some View {
        if let stats = model.info?.stats { StatsView(stats: stats) }
        else if model.loaded { empty("Статистика недоступна", "chart.pie") }
    }

    @ViewBuilder
    private var favouritesTab: some View {
        if let fav = model.favourites, FavouritesSection.hasContent(fav) { FavouritesSection(fav: fav) }
        else if model.loaded { empty("Избранного пока нет", "heart") }
    }

    @ViewBuilder
    private var friendsTab: some View {
        if model.friends.isEmpty { if model.loaded { empty("Друзей пока нет", "person.2") } }
        else { FriendsList(friends: model.friends) }
    }

    private func empty(_ text: String, _ icon: String) -> some View {
        ContentUnavailableView(text, systemImage: icon).padding(.top, 20)
    }

    // MARK: Показатели и кнопки

    private func total(_ key: String) -> Int {
        (model.info?.stats?.fullStatuses?[key] ?? []).reduce(0) { $0 + $1.size }
    }

    private var averageText: String? {
        let all = (model.info?.stats?.scores?["anime"] ?? []).filter { (Int($0.name) ?? 0) > 0 }
        let votes = all.reduce(0) { $0 + $1.value }
        guard votes > 0 else { return nil }
        let sum = all.reduce(0) { $0 + (Int($1.name) ?? 0) * $1.value }
        return String(format: "%.2f", Double(sum) / Double(votes))
    }

    @ViewBuilder
    private var statsBar: some View {
        if model.info?.stats != nil {
            HStack(spacing: 0) {
                statCell("\(total("anime"))", "Аниме")
                statDivider
                statCell("\(total("manga"))", "Манга")
                statDivider
                statCell(averageText ?? "—", "Ср. оценка", star: averageText != nil)
                statDivider
                statCell("\(model.friends.count)", "Друзей")
            }
            .padding(.vertical, 12)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var statDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.14)).frame(width: 1, height: 32)
    }

    private func statCell(_ value: String, _ label: String, star: Bool = false) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                if star { Image(systemName: "star.fill").font(.system(size: 14)).foregroundStyle(.yellow) }
                Text(value).font(.system(size: 21, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            NavigationLink {
                HistoryScreen(userID: model.user.id, nickname: model.user.nickname)
            } label: {
                actionLabel("История", "clock.arrow.circlepath")
            }
            .buttonStyle(.plain)
            NavigationLink {
                CommentsView(topicID: model.user.id, title: "Комментарии: \(model.user.nickname)",
                             type: "User", canPost: false)
            } label: {
                actionLabel("Комментарии", "bubble.left.fill")
            }
            .buttonStyle(.plain)
        }
    }

    private func actionLabel(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.accent)
            Text(text).font(.subheadline.weight(.bold))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    // MARK: Шапка

    private var hero: some View {
        VStack(spacing: 10) {
            Color(UIColor.tertiarySystemFill)
                .frame(width: 112, height: 112)
                .overlay { if let u = model.user.avatarURL { RemoteImage(urls: [u]) } }
                .clipShape(Circle())
                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 3))
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
            Text(model.user.nickname)
                .font(.system(size: 30, weight: .heavy))
                .multilineTextAlignment(.center)
                .lineLimit(2)

            infoLine
            if let site = model.info?.website, !site.isEmpty, let url = URL(string: "https://" + site) {
                Link(destination: url) {
                    Label(site, systemImage: "link").font(.footnote.weight(.semibold)).lineLimit(1)
                }
                .buttonStyle(.glass)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
    }

    /// «24 года · Мужской · в сети 5 мин. назад» одной строкой (как на макете).
    @ViewBuilder
    private var infoLine: some View {
        let parts = infoParts
        if !parts.isEmpty {
            HStack(spacing: 6) {
                ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                    if i > 0 { Text("·").foregroundStyle(.secondary) }
                    Label(p.0, systemImage: p.1).labelStyle(CompactInfoLabel())
                }
            }
            .font(.footnote.weight(.semibold))
            .multilineTextAlignment(.center)
        }
    }

    private var infoParts: [(String, String)] {
        var list: [(String, String)] = []
        if let y = model.info?.fullYears, y > 0 { list.append(("\(y) \(yearsWord(y))", "birthday.cake")) }
        if let s = model.info?.sex {
            if s == "male" { list.append(("Мужской", "figure.stand")) }
            else if s == "female" { list.append(("Женский", "figure.stand.dress")) }
        }
        if let last = model.info?.lastOnlineAt, !last.isEmpty {
            list.append((relativeDateText(last), "clock"))
        }
        return list
    }

    private func chip(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: Capsule())
    }
}

/// Страница любого пользователя Shikimori.
struct UserView: View {
    @StateObject private var model: UserModel
    @State private var scrollY: CGFloat = 0

    init(user: ShikiUser) {
        _model = StateObject(wrappedValue: UserModel(user: user))
    }

    var body: some View {
        ScrollView {
            UserContent(model: model)
                .padding(20)
                .padding(.bottom, 100)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, new in
            scrollY = max(0, new)
        }
        .background(alignment: .top) { ProfileBackdrop(avatarURL: model.user.avatarURL, scrollY: scrollY) }
        .background(AppBackground())
        .navigationTitle(model.user.nickname)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}


/// Блок «О себе»: короткий показывается целиком, длинный обрезается с кнопкой «Показать полностью».
struct AboutCard: View {
    let blocks: [CBlock]
    @State private var open = false

    private var isLong: Bool {
        var chars = 0
        var media = 0
        for b in blocks {
            switch b.kind {
            case .text(let runs):
                for r in runs { if case .text(let a) = r { chars += a.characters.count } }
            case .quote(_, let inner):
                chars += inner.count * 200
            default:
                media += 1
            }
        }
        return chars > 450 || media > 1 || blocks.count > 6
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("О себе").font(.title3.weight(.bold))
            let content = CommentBlocksView(blocks: blocks)
                .environment(\.commentFont, .body)
                .environment(\.commentLineSpacing, 4)
            if isLong && !open {
                content
                    .frame(maxWidth: .infinity, maxHeight: 190, alignment: .topLeading)
                    .clipped()
                    .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
            } else {
                content
            }
            if isLong {
                Button(open ? "Свернуть" : "Показать полностью") {
                    withAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct CompactInfoLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title.lineLimit(1)
        }
    }
}


/// Размытый аватар как фон шапки, как у страниц тайтлов: доходит до самого верха экрана и уходит с прокруткой.
struct ProfileBackdrop: View {
    let avatarURL: URL?
    let scrollY: CGFloat

    var body: some View {
        Color.clear
            .frame(height: 620)
            .overlay {
                if let u = avatarURL { RemoteImage(urls: [u]).scaleEffect(1.3).saturation(1.3).blur(radius: 44).opacity(0.85) }
            }
            .clipped()
            .mask(Backdrop.mask)
            .ignoresSafeArea(edges: [.top, .horizontal])
            .offset(y: -scrollY)
            .allowsHitTesting(false)
    }
}
