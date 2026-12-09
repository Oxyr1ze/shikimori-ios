import SwiftUI
import UIKit
import Foundation
import SafariServices

struct ClubMembersPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<ShikiUser>
    @State private var search = ""

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 100) { page in
            try await AuthManager.shared.clubMembers(id: club.id, page: page)
        })
    }

    private var shown: [ShikiUser] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? loader.items : loader.items.filter { $0.nickname.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(shown.enumerated()), id: \.element) { index, u in
                    NavigationLink { UserView(user: u) } label: {
                        HStack(spacing: 14) {
                            ClubAvatar(user: u, size: 48)
                            Text(u.nickname).font(.body.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .appearTransition(index)
                    .onAppear { Task { await loader.loadMore(after: u) } }
                }
                PageFooter(loading: loader.loading, error: loader.error, empty: shown.isEmpty,
                           emptyText: "Участников не найдено") { Task { await loader.reload() } }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Участники")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Поиск среди загруженных")
        .task { await loader.start() }
    }
}

struct ClubMediaPage: View {
    let club: Club
    let kind: MediaKind
    let title: String
    @StateObject private var loader: PagedLoader<Media>
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 14, alignment: .top)] }

    init(club: Club, kind: MediaKind, title: String) {
        self.club = club
        self.kind = kind
        self.title = title
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 20) { page in
            try await AuthManager.shared.clubMedia(id: club.id, kind: kind, page: page, limit: 20)
        })
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { index, item in
                    NavigationLink { TitleView(ref: MediaRef(id: item.id, kind: kind)) } label: {
                        TitleCard(media: item, kind: kind)
                    }
                    .buttonStyle(.pressable)
                    .appearTransition(index)
                    .onAppear { Task { await loader.loadMore(after: item) } }
                }
            }
            .padding(.horizontal, 20)
            PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                       emptyText: "Ничего не найдено") { Task { await loader.reload() } }
                .padding(.horizontal, 20)
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
    }
}

struct ClubCharactersPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<CastPerson>
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)]

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 20) { page in
            try await AuthManager.shared.clubCharacters(id: club.id, page: page, limit: 20)
        })
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { index, c in
                    NavigationLink { CharacterView(id: c.id) } label: { CastAvatar(person: c) }
                        .buttonStyle(.pressable)
                        .appearTransition(index)
                        .onAppear { Task { await loader.loadMore(after: c) } }
                }
            }
            .padding(.horizontal, 20)
            PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                       emptyText: "Персонажей нет") { Task { await loader.reload() } }
                .padding(.horizontal, 20)
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle("Персонажи")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
    }
}

struct ClubImagesPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<ClubImage>
    @State private var viewer: ViewerState?
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 100) { page in
            try await AuthManager.shared.clubImages(id: club.id, page: page)
        })
    }

    var body: some View {
        let all = loader.items.map(\.fullURLs)
        ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { i, img in
                    Button { viewer = ViewerState(images: all, index: i) } label: {
                        Color(UIColor.tertiarySystemFill)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay { RemoteImage(urls: img.thumbURLs).allowsHitTesting(false) }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .appearTransition(i)
                    .onAppear { Task { await loader.loadMore(after: img) } }
                }
            }
            .padding(.horizontal, 20)
            PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                       emptyText: "Картинок нет") { Task { await loader.reload() } }
                .padding(.horizontal, 20)
            Color.clear.frame(height: 100)
        }
        .background(AppBackground())
        .navigationTitle("Картинки")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
        .fullScreenCover(item: $viewer) { ImageViewer(images: $0.images, index: $0.index) }
    }
}

/// Низ списка: индикатор загрузки, ошибка с кнопкой повтора или сообщение «ничего нет».
struct PageFooter: View {
    let loading: Bool
    let error: String?
    let empty: Bool
    let emptyText: String
    let retry: () -> Void

    var body: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if let error {
            ErrorBanner(message: error, retry: retry)
        } else if empty {
            ContentUnavailableView(emptyText, systemImage: "tray").padding(.top, 30)
        }
    }
}


// MARK: Топики клуба

struct ClubTopicRow: View {
    let topic: Topic

    var body: some View {
        NavigationLink { TopicView(topic: topic) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(topic.title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                let author = HStack(spacing: 10) {
                    if let n = topic.user?.nickname { Text(n).fontWeight(.bold).lineLimit(1) }
                    if !topic.dateText.isEmpty { Text(topic.dateText).foregroundStyle(.secondary).lineLimit(1) }
                }
                let count = Label("\(topic.commentsCount ?? 0)", systemImage: "bubble.left")
                    .fontWeight(.bold)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.1), in: Capsule())
                // если число не помещается рядом с автором, оно целиком уходит на свою строку справа
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { author.fixedSize(); Spacer(minLength: 4); if topic.commentsCount != nil { count } }
                    VStack(alignment: .leading, spacing: 6) {
                        author
                        if topic.commentsCount != nil { count.frame(maxWidth: .infinity, alignment: .trailing) }
                    }
                }
                .font(.caption)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ClubTopicsPage: View {
    let club: Club
    @StateObject private var loader: PagedLoader<Topic>

    init(club: Club) {
        self.club = club
        _loader = StateObject(wrappedValue: PagedLoader(pageSize: 20) { page in
            try await AuthManager.shared.clubTopics(id: club.id, page: page, limit: 20)
        })
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(loader.items.enumerated()), id: \.element) { index, t in
                    ClubTopicRow(topic: t)
                        .appearTransition(index)
                        .onAppear { Task { await loader.loadMore(after: t) } }
                }
                PageFooter(loading: loader.loading, error: loader.error, empty: loader.items.isEmpty,
                           emptyText: "Топиков нет") { Task { await loader.reload() } }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Топики")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.start() }
    }
}

// MARK: Страницы клуба на сайте открываются во встроенном браузере

import SafariServices

struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}


struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

// MARK: Клубы пользователя в профиле

struct UserClubsSection: View {
    let clubs: [Club]

    var body: some View {
        if !clubs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink { UserClubsPage(clubs: clubs) } label: {
                    HStack(spacing: 6) {
                        Text("Клубы (\(clubs.count))").font(.title3.weight(.bold))
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(clubs.prefix(12)) { club in
                            NavigationLink { ClubView(club: club) } label: {
                                VStack(spacing: 8) {
                                    ClubLogoView(club: club, size: 64)
                                    Text(club.name).font(.caption.weight(.semibold)).lineLimit(2)
                                        .multilineTextAlignment(.center).frame(width: 84)
                                }
                                .padding(.vertical, 12)
                                .padding(.horizontal, 6)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct UserClubsPage: View {
    let clubs: [Club]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array(clubs.enumerated()), id: \.element.id) { index, club in
                    NavigationLink { ClubView(club: club) } label: { ClubRow(club: club) }
                        .buttonStyle(.plain)
                        .appearTransition(index)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Клубы (\(clubs.count))")
        .navigationBarTitleDisplayMode(.inline)
    }
}
