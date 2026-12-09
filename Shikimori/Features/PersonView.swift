import SwiftUI
import UIKit
import Foundation

@MainActor
final class PersonModel: ObservableObject {
    @Published var detail: PersonDetail?
    @Published var error: String?

    func load(id: Int) async {
        error = nil
        do {
            async let gT = AuthManager.shared.fetchPersonPosters(ids: [id], field: "people")
            var d = try await AuthManager.shared.person(id: id)
            d.gqlPoster = await gT[id]
            let animeIDs = (d.works ?? []).compactMap { $0.anime?.id }
            let mangaIDs = (d.works ?? []).compactMap { $0.manga?.id }
            detail = d
            async let paT = AuthManager.shared.fetchPosters(ids: animeIDs, kind: .anime)
            async let pmT = AuthManager.shared.fetchPosters(ids: mangaIDs, kind: .manga)
            let (pa, pm) = await (paT, pmT)
            d.works = d.works?.map { w in
                var w = w
                if let a = w.anime { var m = a; m.posterURLs = pa[a.id]; w.anime = m }
                if let g = w.manga { var m = g; m.posterURLs = pm[g.id]; w.manga = m }
                return w
            }
            detail = d
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Одна работа человека: произведение, его раздел и роль.
struct WorkItem: Identifiable {
    let media: Media
    let kind: MediaKind
    let role: String?
    var id: String { "\(kind.rawValue)-\(media.id)" }
}

enum WorkFilter: Hashable, Identifiable {
    case all, anime, manga, ranobe
    var id: WorkFilter { self }
    var title: String {
        switch self {
        case .all: return "Все"
        case .anime: return "Аниме"
        case .manga: return "Манга"
        case .ranobe: return "Ранобэ"
        }
    }
}

/// Оценка для сортировки «по рейтингу» (как на сайте: нет оценки или 9.9 и выше уходят в конец).
private func ratingKey(_ m: Media) -> Double {
    guard let s = m.score, let v = Double(s), v > 0, v < 9.9 else { return -999 }
    return v
}

extension PersonDetail {
    var workItems: [WorkItem] {
        (works ?? []).compactMap { w in
            if let a = w.anime { return WorkItem(media: a, kind: .anime, role: w.role) }
            if let m = w.manga { return WorkItem(media: m, kind: m.isRanobe ? .ranobe : .manga, role: w.role) }
            return nil
        }
    }

    /// Группы ролей сэйю (персонажи и аниме), по рейтингу или по дате выхода.
    func sortedRoleGroups(byDate: Bool) -> [PersonRoleGroup] {
        let groups = (roles ?? []).filter { !($0.characters ?? []).isEmpty || !($0.animes ?? []).isEmpty }
        func rating(_ g: PersonRoleGroup) -> Double { (g.animes ?? []).map(ratingKey).max() ?? -999 }
        func date(_ g: PersonRoleGroup) -> String { (g.animes ?? []).map(\.sortDate).max() ?? "" }
        return groups.sorted { a, b in byDate ? date(a) > date(b) : rating(a) > rating(b) }
    }
}

func sortWorks(_ items: [WorkItem], byDate: Bool) -> [WorkItem] {
    items.sorted { a, b in
        if byDate {
            if a.media.sortDate != b.media.sortDate { return a.media.sortDate > b.media.sortDate }
        } else if ratingKey(a.media) != ratingKey(b.media) {
            return ratingKey(a.media) > ratingKey(b.media)
        }
        return a.media.title < b.media.title
    }
}

/// Заголовок раздела со стрелкой: нажатие открывает отдельный экран.
struct SectionLink<Destination: View>: View {
    let title: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 6) {
                Text(title).font(.title3.weight(.bold))
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Карточка работы: постер с оценкой справа сверху (как в каталоге), название, роль, тип и год.
struct WorkCard: View {
    let item: WorkItem
    var width: CGFloat? = nil

    var body: some View {
        TitleCard(media: item.media, kind: item.kind, width: width, role: item.role)
    }
}

/// Одна группа ролей сэйю: персонажи слева, аниме справа.
struct RoleGroupCard: View {
    let group: PersonRoleGroup

    var body: some View {
        let chars = group.characters ?? []
        let animes = group.animes ?? []
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(chars.prefix(3), id: \.id) { c in
                    NavigationLink { CharacterView(id: c.id) } label: {
                        HStack(spacing: 10) {
                            Color(UIColor.tertiarySystemFill)
                                .frame(width: 48, height: 48)
                                .overlay { RemoteImage(urls: c.imageURLs, placeholder: "person.fill") }
                                .clipShape(Circle())
                            Text(c.title).font(.subheadline.weight(.semibold))
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if chars.count > 3 {
                    Text("и ещё \(chars.count - 3)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                ForEach(animes.prefix(3), id: \.id) { a in
                    NavigationLink { TitleView(ref: MediaRef(id: a.id, kind: .anime)) } label: {
                        HStack(spacing: 10) {
                            PosterView(urls: a.thumbCandidates, radius: 8, rateKey: RateStore.key(.anime, a.id)).frame(width: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).font(.footnote.weight(.semibold))
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                Text([a.kind.map(kindTitle), a.yearText].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if animes.count > 3 {
                    Text("и ещё \(animes.count - 3)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct SortPicker: View {
    @Binding var byDate: Bool

    private enum Mode: String, CaseIterable, Identifiable {
        case rating, date
        var id: String { rawValue }
        var title: String { self == .rating ? "По рейтингу" : "По дате выхода" }
    }

    var body: some View {
        GlassTabBar(
            items: Mode.allCases,
            selection: Binding(get: { byDate ? .date : .rating }, set: { byDate = ($0 == .date) }),
            stretch: true
        ) { $0.title }
    }
}

/// Экран со списком людей или персонажей сеткой.
struct CastListScreen: View {
    let title: String
    let people: [CastPerson]
    private let cols = [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, alignment: .center, spacing: 18) {
                ForEach(Array(people.enumerated()), id: \.element.id) { index, p in
                    NavigationLink { PersonView(id: p.id) } label: { CastAvatar(person: p) }
                        .buttonStyle(.pressable)
                        .appearTransition(index)
                }
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("\(title) (\(people.count))")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Экран «Участие в проектах»

struct PersonWorksScreen: View {
    @ObservedObject var model: PersonModel

    private struct WorkRow: Identifiable {
        let id: String
        let index: Int
        let item: WorkItem
    }
    @State private var byDate = false
    @State private var filter: WorkFilter = .all

    private func count(_ items: [WorkItem], _ f: WorkFilter) -> Int {
        switch f {
        case .all: return items.count
        case .anime: return items.filter { $0.kind == .anime }.count
        case .manga: return items.filter { $0.kind == .manga }.count
        case .ranobe: return items.filter { $0.kind == .ranobe }.count
        }
    }

    private func visible(_ items: [WorkItem]) -> [WorkItem] {
        let list = items.filter { item in
            switch filter {
            case .all: return true
            case .anime: return item.kind == .anime
            case .manga: return item.kind == .manga
            case .ranobe: return item.kind == .ranobe
            }
        }
        return sortWorks(list, byDate: byDate)
    }

    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue

    var body: some View {
        let items = model.detail?.workItems ?? []
        let options: [WorkFilter] = [.all, .anime, .manga, .ranobe].filter { $0 == .all || count(items, $0) > 0 }
        let cols = [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 12)]
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SortPicker(byDate: $byDate)
                if options.count > 2 {
                    GlassTabBar(items: options, selection: $filter) { "\($0.title) \(count(items, $0))" }
                }
                let shown = visible(items)
                LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                    ForEach(Array(shown.enumerated()).map { WorkRow(id: "\(filter)|\(byDate)|\($0.element.id)", index: $0.offset, item: $0.element) }) { row in
                        NavigationLink { TitleView(ref: MediaRef(id: row.item.media.id, kind: row.item.kind)) } label: {
                            WorkCard(item: row.item)
                        }
                        .buttonStyle(.pressable)
                        .appearTransition(row.index)
                    }
                }
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Участие в проектах")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Экран «Роли» сэйю

struct PersonRolesScreen: View {
    @ObservedObject var model: PersonModel
    @State private var byDate = false

    private struct Row: Identifiable {
        let id: String
        let index: Int
        let group: PersonRoleGroup
    }

    var body: some View {
        let groups = model.detail?.sortedRoleGroups(byDate: byDate) ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                SortPicker(byDate: $byDate)
                ForEach(Array(groups.enumerated()).map { Row(id: "\(byDate)-\($0.offset)", index: $0.offset, group: $0.element) }) { row in
                    RoleGroupCard(group: row.group)
                        .appearTransition(row.index)
                }
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Роли")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Страница человека

struct PersonView: View {
    let id: Int
    @StateObject private var model = PersonModel()
    @State private var allGrouped = false
    @State private var scrollY: CGFloat = 0

    private let previewWorks = 10
    private let previewRoles = 20

    private func infoRows(_ d: PersonDetail) -> [InfoRowsCard.Row] {
        var rows: [InfoRowsCard.Row] = []
        if let b = d.birthOn?.text { rows.append(.init(label: "Дата рождения", value: b)) }
        if let b = d.deceasedOn?.text { rows.append(.init(label: "Дата смерти", value: b)) }
        if let w = d.website, !w.isEmpty {
            let full = w.hasPrefix("http") ? w : "https://" + w
            let host = URL(string: full)?.host ?? w
            rows.append(.init(label: "Сайт", value: host.replacingOccurrences(of: "www.", with: ""), link: URL(string: full)))
        }
        return rows
    }

    /// Персонажи, которых озвучил человек (без повторов), лучшие по оценке — первыми.
    private func voiced(_ d: PersonDetail) -> [CastPerson] {
        var seen = Set<Int>()
        var result: [CastPerson] = []
        let groups = d.sortedRoleGroups(byDate: false)
        for group in groups {
            for c in group.characters ?? [] where seen.insert(c.id).inserted { result.append(c) }
        }
        return result
    }

    var body: some View {
        ScrollView {
            if let d = model.detail {
                content(d)
                    .padding(20)
                    .padding(.top, 50)
                    .padding(.bottom, 100)
                    .transition(.opacity)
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
            if AuthManager.shared.isAuthorized {
                ToolbarItem(placement: .topBarTrailing) {
                    PersonFavouriteMenu(id: id, detail: model.detail)
                }
            }
        }
        .task { if model.detail == nil { await model.load(id: id) } }
    }

    @ViewBuilder
    private func content(_ d: PersonDetail) -> some View {
        let works = sortWorks(d.workItems, byDate: false)
        let chars = voiced(d)
        let rows = infoRows(d)
        let grouped = d.groupedRoles?.items ?? []
        VStack(alignment: .leading, spacing: 22) {
            PersonHeader(
                posters: d.posterURLs,
                title: d.title,
                others: uniqueNames([d.name, d.japanese], excluding: d.title),
                badge: d.jobTitle
            )

            statTiles(roles: chars.count, projects: works.count)

            CommentsLink(topicID: d.topicId, title: d.title)

            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Информация").font(.title3.weight(.bold))
                    InfoRowsCard(rows: rows)
                }
            }

            if !chars.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLink(title: "Роли (\(chars.count))") { PersonRolesScreen(model: model) }
                    HScroll {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(chars.prefix(previewRoles), id: \.id) { c in
                                NavigationLink { CharacterView(id: c.id) } label: { CastAvatar(person: c) }
                                    .buttonStyle(.pressable)
                                    .ribbonScrollEffect()
                            }
                        }
                    }
                }
            }

            if !works.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLink(title: "Участие в проектах (\(works.count))") { PersonWorksScreen(model: model) }
                    HScroll {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(works.prefix(previewWorks)) { w in
                                NavigationLink { TitleView(ref: MediaRef(id: w.media.id, kind: w.kind)) } label: {
                                    WorkCard(item: w, width: 124)
                                }
                                .buttonStyle(.pressable)
                                .ribbonScrollEffect()
                            }
                        }
                    }
                }
            }

            if !grouped.isEmpty { groupedCard(grouped) }
        }
    }

    /// Плитки с числами под шапкой: сколько ролей и проектов.
    @ViewBuilder
    private func statTiles(roles: Int, projects: Int) -> some View {
        if roles > 0 || projects > 0 {
            HStack(spacing: 10) {
                if roles > 0 { statTile(roles, "ролей") }
                if projects > 0 { statTile(projects, "проектов") }
            }
        }
    }

    private func statTile(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title2.weight(.heavy))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func groupedCard(_ grouped: [RoleCount]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Роли в аниме и манге").font(.title3.weight(.bold))
            VStack(spacing: 0) {
                let shown = allGrouped ? grouped : Array(grouped.prefix(6))
                let top = max(1, grouped.map(\.count).max() ?? 1)
                ForEach(Array(shown.enumerated()), id: \.offset) { i, r in
                    VStack(spacing: 7) {
                        HStack {
                            Text(r.name).font(.subheadline)
                            Spacer(minLength: 8)
                            Text("\(r.count)").font(.subheadline.weight(.bold))
                        }
                        GrowBar { progress in
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.10))
                                    Capsule().fill(Theme.accentGradient)
                                        .frame(width: max(4, g.size.width * CGFloat(r.count) / CGFloat(top)) * progress)
                                }
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.vertical, 10)
                    if i < shown.count - 1 { Divider() }
                }
            }
            .padding(.horizontal, 14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if grouped.count > 6 {
                Button(allGrouped ? "Свернуть" : "Показать все (\(grouped.count))") {
                    withAnimation { allGrouped.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
        }
    }
}
