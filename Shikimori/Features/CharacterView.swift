import SwiftUI
import UIKit
import Foundation

@MainActor
final class CharacterModel: ObservableObject {
    @Published var detail: CharacterDetail?
    @Published var description: [CBlock] = []
    @Published var error: String?

    func load(id: Int) async {
        error = nil
        do {
            async let gT = AuthManager.shared.fetchPersonPosters(ids: [id], field: "characters")
            var d = try await AuthManager.shared.character(id: id)
            d.gqlPoster = await gT[id]
            detail = d
            if let html = d.descriptionHtml, !html.isEmpty {
                description = CommentRenderer.render(html: html)
            }
            async let paT = AuthManager.shared.fetchPosters(ids: (d.animes ?? []).map(\.id), kind: .anime)
            async let pmT = AuthManager.shared.fetchPosters(ids: (d.mangas ?? []).map(\.id), kind: .manga)
            let (pa, pm) = await (paT, pmT)
            d.animes = d.animes?.map { var m = $0; m.posterURLs = pa[m.id]; return m }
            d.mangas = d.mangas?.map { var m = $0; m.posterURLs = pm[m.id]; return m }
            detail = d
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CharacterView: View {
    let id: Int
    @StateObject private var model = CharacterModel()
    @State private var scrollY: CGFloat = 0

    private func chips(_ d: CharacterDetail) -> [String] {
        let manga = (d.mangas ?? []).filter { !$0.isRanobe }.count
        let ranobe = (d.mangas ?? []).filter { $0.isRanobe }.count
        var list: [String] = []
        if let n = d.animes?.count, n > 0 { list.append("\(n) аниме") }
        if manga > 0 { list.append("\(manga) манга") }
        if ranobe > 0 { list.append("\(ranobe) ранобэ") }
        return list
    }

    var body: some View {
        ScrollView {
            if let d = model.detail {
                VStack(alignment: .leading, spacing: 22) {
                    PersonHeader(
                        posters: d.posterURLs,
                        title: d.title,
                        others: uniqueNames([d.name, d.japanese, d.altname], excluding: d.title),
                        chips: chips(d)
                    )

                    CommentsLink(topicID: d.topicId, title: d.title)

                    if !model.description.isEmpty {
                        CollapsibleBlocks(blocks: model.description)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }

                    if let seyu = d.seyu, !seyu.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionLink(title: "Сэйю (\(seyu.count))") { CastListScreen(title: "Сэйю", people: seyu) }
                            HScroll {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(seyu.prefix(10), id: \.id) { p in
                                        NavigationLink { PersonView(id: p.id) } label: { CastAvatar(person: p) }
                                            .buttonStyle(.pressable)
                                            .ribbonScrollEffect()
                                    }
                                }
                            }
                        }
                    }

                    MediaRow(title: "Аниме", items: d.animes ?? [], kind: .anime)
                        .padding(.horizontal, -20)
                    MediaRow(title: "Манга", items: (d.mangas ?? []).filter { !$0.isRanobe }, kind: .manga)
                        .padding(.horizontal, -20)
                    MediaRow(title: "Ранобэ", items: (d.mangas ?? []).filter { $0.isRanobe }, kind: .ranobe)
                        .padding(.horizontal, -20)
                }
                .padding(20)
                .padding(.top, 50)
                .padding(.bottom, 100)
            } else if let message = model.error {
                ErrorBanner(message: message) { Task { await model.load(id: id) } }.padding(.top, 40)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, new in
            scrollY = max(0, new)
        }
        .appAnimation(.smooth(duration: 0.4), value: model.detail != nil)
        .background(alignment: .top) {
            if let d = model.detail { PosterBackdrop(urls: d.posterURLs, scrollY: scrollY) }
        }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let d = model.detail, AuthManager.shared.isAuthorized {
                ToolbarItem(placement: .topBarTrailing) {
                    FavouriteButton(linkedType: "Character", id: id, initial: d.favoured?.value)
                }
            }
        }
        .task { if model.detail == nil { await model.load(id: id) } }
    }
}

// MARK: Человек (сэйю, режиссёр, автор)
