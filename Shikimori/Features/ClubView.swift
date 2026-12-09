import SwiftUI
import UIKit
import Foundation

@MainActor
final class ClubModel: ObservableObject {
    @Published var profile: ClubProfile?
    @Published var descriptionPreview = ""
    @Published var topics: [Topic] = []
    @Published var pages: [ClubPageLink] = []
    @Published var membersCount: Int?
    @Published var descriptionLoading = true
    @Published var descriptionError: String?
    private var started = false

    /// Каждый раздел клуба загружается отдельным запросом и появляется, как только готов:
    /// «профиль» клуба у сайта тяжёлый (особенно у больших клубов) и не должен задерживать остальное.
    func load(_ club: Club) async {
        guard !started else { return }
        started = true
        profile = ClubProfile(club: club)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadDescription(club) }
            group.addTask { await self.loadMembers(club) }
            group.addTask { await self.loadMedia(club, .anime) }
            group.addTask { await self.loadMedia(club, .manga) }
            group.addTask { await self.loadMedia(club, .ranobe) }
            group.addTask { await self.loadCharacters(club) }
            group.addTask { await self.loadImages(club) }
            group.addTask { await self.loadTopics(club) }
            group.addTask { await self.loadPages(club) }
        }
    }

    var ranobe: [Media] = []

    func retry(_ club: Club) async {
        started = false
        descriptionError = nil
        descriptionLoading = true
        await load(club)
    }

    private func loadDescription(_ club: Club) async {
        do {
            let p = try await AuthManager.shared.clubProfile(id: club.id)
            profile?.descriptionHtml = p.descriptionHtml
            profile?.topicId = p.topicId
            // описания клубов оформлены своими стилями и сетками: в приложении короткая выдержка, остальное на сайте
            let html = String(p.descriptionHtml?.prefix(12000) ?? "")
            descriptionPreview = await Task.detached(priority: .userInitiated) { Self.preview(html) }.value
            descriptionError = nil
        } catch is CancellationError {
        } catch {
            descriptionError = "Описание не загрузилось: \(error.localizedDescription)"
        }
        descriptionLoading = false
    }

    nonisolated static func preview(_ html: String) -> String {
        var t = html
        for pattern in ["<style[^>]*>.*?</style>", "<script[^>]*>.*?</script>", "<[^>]+>"] {
            t = t.replacingOccurrences(of: pattern, with: pattern == "<[^>]+>" ? " " : "", options: [.regularExpression, .caseInsensitive])
        }
        for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count > 320 {
            var cut = String(t.prefix(320))
            if let sp = cut.lastIndex(of: " ") { cut = String(cut[..<sp]) }
            return cut + "…"
        }
        return t
    }

    private func loadTopics(_ club: Club) async {
        topics = (try? await AuthManager.shared.clubTopics(id: club.id, page: 1, limit: 10)) ?? []
    }

    private func loadPages(_ club: Club) async {
        let info = await AuthManager.shared.clubSiteInfo(id: club.id)
        pages = info.pages
        membersCount = info.members
    }

    private func loadMembers(_ club: Club) async {
        if let list = try? await AuthManager.shared.clubMembers(id: club.id, page: 1, limit: 12) { profile?.members = list }
    }

    private func loadMedia(_ club: Club, _ kind: MediaKind) async {
        guard let list = try? await AuthManager.shared.clubMedia(id: club.id, kind: kind, page: 1, limit: 12) else { return }
        switch kind {
        case .anime: profile?.animes = list
        case .manga: profile?.mangas = list
        case .ranobe: ranobe = list; objectWillChange.send()
        }
    }

    private func loadCharacters(_ club: Club) async {
        if let list = try? await AuthManager.shared.clubCharacters(id: club.id, page: 1, limit: 12) { profile?.characters = list }
    }

    private func loadImages(_ club: Club) async {
        if let list = try? await AuthManager.shared.clubImages(id: club.id, page: 1, limit: 12) { profile?.images = list }
    }
}

struct ClubView: View {
    let club: Club
    @StateObject private var model = ClubModel()
    @State private var siteURL: URL?
    @State private var sitePage: ClubPageLink?
    @State private var viewer: ViewerState?
    @State private var scrollY: CGFloat = 0
    private let previewCount = 12

    var body: some View {
        let p = model.profile
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                shortcuts
                description
                if let p {
                    topicsBlock
                    members(p)
                    mediaStrip("Аниме", p.animes, .anime)
                    mediaStrip("Манга", p.mangas, .manga)
                    mediaStrip("Ранобэ", model.ranobe, .ranobe)
                    characters(p)
                    images(p)
                    CommentsLink(topicID: p.topicId, title: club.name)
                }
            }
            .padding(20)
            .padding(.top, 40)
            .padding(.bottom, 100)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, new in
            scrollY = max(0, new)
        }
        .background(alignment: .top) { PosterBackdrop(urls: club.logoURLs, scrollY: scrollY) }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let url = club.pageURL {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .tint(.primary)
                }
            }
        }
        .task { await model.load(club) }
        .fullScreenCover(item: $viewer) { ImageViewer(images: $0.images, index: $0.index) }
        .sheet(item: $sitePage) { page in
            SafariSheet(url: page.url(clubID: club.id)).ignoresSafeArea()
        }
        .sheet(item: Binding(get: { siteURL.map { IdentifiedURL(url: $0) } }, set: { siteURL = $0?.url })) { item in
            SafariSheet(url: item.url).ignoresSafeArea()
        }
    }

    // MARK: Блоки

    private var header: some View {
        VStack(spacing: 8) {
            ClubLogoView(club: club, size: 140)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                .padding(.bottom, 8)
            Text(club.name)
                .font(.system(size: 28, weight: .heavy))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            let chips = [club.isCensored == true ? "18+" : nil,
                         model.membersCount.map { "\($0.formatted()) участников" },
                         club.joinText, club.commentText].compactMap { $0 }
            if !chips.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(chips, id: \.self) { c in
                        Text(c)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(c == "18+" ? Color.red : Color.primary)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(c == "18+" ? Color.red.opacity(0.16) : Color.primary.opacity(0.1), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func shortcutTile(_ title: String, _ icon: String, _ colors: [Color]) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            Text(title).font(.footnote.weight(.bold)).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
    }

    /// Быстрые плитки: участники, страницы клуба (меню), картинки.
    private var shortcuts: some View {
        HStack(spacing: 10) {
            NavigationLink { ClubMembersPage(club: club) } label: {
                shortcutTile("Участники", "person.2.fill", [Color(red: 0.35, green: 0.66, blue: 0.9), Color(red: 0.16, green: 0.24, blue: 0.4)])
            }
            .buttonStyle(.pressable)
            if !model.pages.isEmpty {
                Menu {
                    ForEach(model.pages) { page in
                        Button(page.title) { sitePage = page }
                    }
                } label: {
                    shortcutTile("Страницы", "doc.text.fill", [Color(red: 0.69, green: 0.44, blue: 0.88), Color(red: 0.12, green: 0.06, blue: 0.25)])
                }
                .buttonStyle(.pressable)
            }
            NavigationLink { ClubImagesPage(club: club) } label: {
                shortcutTile("Картинки", "photo.fill", [Color(red: 0.88, green: 0.69, blue: 0.31), Color(red: 0.29, green: 0.19, blue: 0.09)])
            }
            .buttonStyle(.pressable)
        }
    }

    @ViewBuilder private var topicsBlock: some View {
        if !model.topics.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLink(title: "Топики") { ClubTopicsPage(club: club) }
                ForEach(model.topics.prefix(5)) { t in ClubTopicRow(topic: t) }
            }
        }
    }

    @ViewBuilder private var description: some View {
        if model.descriptionLoading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
        } else if let message = model.descriptionError {
            ErrorBanner(message: message) { Task { await model.retry(club) } }
        } else if !model.descriptionPreview.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.descriptionPreview)
                    .font(.body)
                    .lineSpacing(3)
                Button("Читать на сайте") { siteURL = club.pageURL }
                    .font(.subheadline.weight(.bold))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    @ViewBuilder private func members(_ p: ClubProfile) -> some View {
        if !p.members.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Участники") { ClubMembersPage(club: club) }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(p.members.prefix(previewCount), id: \.id) { u in
                            NavigationLink { UserView(user: u) } label: {
                                VStack(spacing: 8) {
                                    ClubAvatar(user: u, size: 64)
                                    Text(u.nickname).font(.caption.weight(.semibold)).lineLimit(1).frame(width: 80)
                                }
                                .padding(.vertical, 12).padding(.horizontal, 6)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder private func mediaStrip(_ title: String, _ items: [Media], _ kind: MediaKind) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: title) { ClubMediaPage(club: club, kind: kind, title: title) }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(items.prefix(10)) { item in
                            NavigationLink { TitleView(ref: MediaRef(id: item.id, kind: kind)) } label: {
                                TitleCard(media: item, kind: kind, width: 112)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder private func characters(_ p: ClubProfile) -> some View {
        if !p.characters.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Персонажи") { ClubCharactersPage(club: club) }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(p.characters.prefix(previewCount), id: \.id) { c in
                            NavigationLink { CharacterView(id: c.id) } label: { CastAvatar(person: c) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder private func images(_ p: ClubProfile) -> some View {
        if !p.images.isEmpty {
            let all = p.images.map(\.fullURLs)
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Картинки") { ClubImagesPage(club: club) }
                HScroll {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(Array(p.images.prefix(12).enumerated()), id: \.offset) { i, img in
                            Button { viewer = ViewerState(images: all, index: i) } label: {
                                Color(UIColor.tertiarySystemFill)
                                    .frame(width: 170, height: 96)
                                    .overlay { RemoteImage(urls: img.thumbURLs).allowsHitTesting(false) }
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.leading, 20)
            }
        }
    }
}

struct ClubAvatar: View {
    let user: ShikiUser
    var size: CGFloat = 48

    var body: some View {
        Color(UIColor.tertiarySystemFill)
            .frame(width: size, height: size)
            .overlay { if let url = user.avatarURL { RemoteImage(urls: [url]) } }
            .clipShape(Circle())
    }
}

// MARK: Полные списки клуба
