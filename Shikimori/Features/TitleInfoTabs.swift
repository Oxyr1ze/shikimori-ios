import SwiftUI
import UIKit
import Foundation

// Вкладки страницы тайтла (Инфо, Люди, Связанное, Оценки)
extension TitleView {
    // MARK: Вкладка «Инфо»

    /// Крупная плитка факта (студия, первоисточник).
    func factTile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Одна карточка со строками «название — значение».
    func rowsCard(_ rows: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                HStack(alignment: .firstTextBaseline) {
                    Text(r.0).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(r.1).fontWeight(.semibold).multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .padding(.vertical, 12)
                if i < rows.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    func chipFlow(_ names: [String], tinted: Bool) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(names.enumerated()), id: \.offset) { _, n in
                Text(n)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tinted ? Theme.accent : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(tinted ? Theme.accent.opacity(0.14) : Color(UIColor.tertiarySystemFill), in: Capsule())
            }
        }
    }

    @ViewBuilder
    func chipsCard(_ label: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                chipFlow(names, tinted: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    /// Крупные плитки: студия или издатель, первоисточник.
    func headlineFacts(_ d: MediaDetail) -> [(String, String)] {
        let e = model.extras
        var r: [(String, String)] = []
        if ref.kind == .anime {
            let fromExtras = (e?.studios ?? []).compactMap(\.name)
            let names = fromExtras.isEmpty ? (d.studios ?? []).compactMap(\.name) : fromExtras
            if !names.isEmpty { r.append(("Студия", names.joined(separator: ", "))) }
            if let o = e?.origin { r.append(("Первоисточник", SiteLabels.origin(o))) }
        } else if let p = e?.publishers?.compactMap(\.name), !p.isEmpty {
            r.append(("Издатель", p.joined(separator: ", ")))
        }
        return r
    }

    /// Остальные факты. Возраст, статус, эпизоды и оценка уже есть в шапке.
    func detailRows(_ d: MediaDetail) -> [(String, String)] {
        var r: [(String, String)] = []
        if let k = d.kind, !k.isEmpty { r.append(("Тип", kindTitle(k))) }
        if ref.kind == .anime, let dur = d.duration, dur > 0 { r.append(("Длительность", "\(dur) мин.")) }
        r.append(("Дата начала", (d.airedOn ?? "").isEmpty ? "—" : ruDate(d.airedOn ?? "")))
        r.append(("Дата завершения", (d.releasedOn ?? "").isEmpty ? "—" : ruDate(d.releasedOn ?? "")))
        return r
    }

    func alternativeList(_ d: MediaDetail) -> [String] {
        let e = model.extras
        var names: [String] = [d.name]
        names += [e?.english].compactMap { $0 }
        names += (d.english ?? []).compactMap { $0 }
        names += [e?.japanese].compactMap { $0 }
        names += (d.japanese ?? []).compactMap { $0 }
        names += e?.synonyms ?? []
        var unique: [String] = []
        for n in names where !n.isEmpty && !unique.contains(n) { unique.append(n) }
        return unique
    }

    @ViewBuilder
    func infoTab(_ d: MediaDetail) -> some View {
        let heads = headlineFacts(d)
        VStack(alignment: .leading, spacing: 12) {
            if !heads.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(heads.enumerated()), id: \.offset) { _, f in factTile(f.0, f.1) }
                }
            }
            rowsCard(detailRows(d))
            chipsCard("Темы", (model.extras?.genres ?? []).filter { $0.kind == "theme" }.map(\.display))
            chipsCard("Аудитория", (model.extras?.genres ?? []).filter { $0.kind == "demographic" }.map(\.display))
            foldCard(d)
            screenshotsRow(d)
            videosRow(d)
            externalLinks
        }
    }

    /// Свёрнутые строки: озвучка и субтитры, лицензии, другие названия.
    func foldItems(_ d: MediaDetail) -> [(title: String, trailing: String?, body: AnyView)] {
        let e = model.extras
        let subs = e?.fansubbers ?? []
        let dubs = e?.fandubbers ?? []
        let lic = e?.licensors ?? []
        let alts = alternativeList(d)
        var items: [(title: String, trailing: String?, body: AnyView)] = []
        if ref.kind == .anime && !subs.isEmpty {
            items.append(("Субтитры", "\(subs.count)", AnyView(chipFlow(subs, tinted: false))))
        }
        if ref.kind == .anime && !dubs.isEmpty {
            items.append(("Озвучка", "\(dubs.count)", AnyView(chipFlow(dubs, tinted: false))))
        }
        if !lic.isEmpty {
            items.append(("Лицензировано", lic.count == 1 ? lic[0] : "\(lic.count)", AnyView(chipFlow(lic, tinted: false))))
        }
        if !alts.isEmpty {
            items.append(("Альтернативные названия", nil, AnyView(
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(alts, id: \.self) { Text($0).font(.subheadline).textSelection(.enabled) }
                })))
        }
        return items
    }

    @ViewBuilder
    func foldCard(_ d: MediaDetail) -> some View {
        let items = foldItems(d)
        if !items.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    if i > 0 { Divider() }
                    FoldRow(title: item.title, trailing: item.trailing) { item.body }
                }
            }
            .padding(.horizontal, 16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    func linkIcon(_ kind: String) -> String {
        switch kind {
        case "official_site": return "globe"
        case "wikipedia": return "text.book.closed"
        case "anime_news_network": return "newspaper"
        case "twitter": return "bubble.left"
        case "kinopoisk", "kinopoisk_hd": return "film"
        case "myanimelist", "anime_db", "world_art", "mangaupdates", "novelupdates": return "list.bullet.rectangle"
        case "smotret_anime": return "play.rectangle"
        default: return "link"
        }
    }

    @ViewBuilder
    var externalLinks: some View {
        let links = (model.extras?.externalLinks ?? []).compactMap { l -> (kind: String, url: URL)? in
            guard let k = l.kind, let u = l.url, let url = URL(string: u) else { return nil }
            return (k, url)
        }
        if !links.isEmpty {
            let shown = allLinks ? links : Array(links.prefix(5))
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("Ссылки")
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, link in
                        Link(destination: link.url) {
                            HStack(spacing: 12) {
                                Image(systemName: linkIcon(link.kind))
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 34, height: 34)
                                    .background(Theme.accent.opacity(0.14), in: Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(SiteLabels.linkTitle(link.kind))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text((link.url.host ?? "").replacingOccurrences(of: "www.", with: ""))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i < shown.count - 1 {
                            Divider().padding(.leading, 58)
                        }
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                if links.count > 5 {
                    Button(allLinks ? "Свернуть" : "Показать все (\(links.count))") {
                        withAnimation { allLinks.toggle() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    func screenshotsRow(_ d: MediaDetail) -> some View {
        let shots = (model.screenshots.isEmpty ? (d.screenshots ?? []) : model.screenshots).filter { $0.previewURL != nil }
        if !shots.isEmpty {
            let all = shots.map { [$0.originalURL, $0.previewURL].compactMap { $0 } }
            VStack(alignment: .leading, spacing: 10) {
                SectionLink(title: "Кадры (\(shots.count))") {
                    ScreenshotsPage(title: d.title, shots: shots)
                }
                HScroll {
                    LazyHStack(spacing: 8) {
                        ForEach(Array(shots.prefix(10).enumerated()), id: \.offset) { i, shot in
                            Button {
                                viewer = ViewerState(images: all, index: i)
                            } label: {
                                Color(UIColor.tertiarySystemFill)
                                    .frame(width: 170, height: 96)
                                    .overlay { RemoteImage(urls: [shot.previewURL, shot.originalURL].compactMap { $0 }).allowsHitTesting(false) }
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
            }
        }
    }

    @ViewBuilder
    func videosRow(_ d: MediaDetail) -> some View {
        let list = model.videos.filter { $0.playerURL != nil }.byImportance
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLink(title: "Видео (\(list.count))") {
                    VideosPage(title: d.title, videos: list)
                }
                HScroll {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(list.prefix(5)) { v in
                            Button { playing = v } label: { VideoCard(video: v, width: 190) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
            }
        }
    }

    // MARK: Вкладка «Люди»

    func characterBubble(_ c: CastPerson, main: Bool) -> some View {
        VStack(spacing: 6) {
            Color(UIColor.tertiarySystemFill)
                .frame(width: 84, height: 84)
                .overlay { RemoteImage(urls: c.imageURLs, placeholder: "person.fill") }
                .clipShape(Circle())
                .overlay { Circle().stroke(main ? Theme.accent : Color.clear, lineWidth: 2.5) }
            Text(c.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 92)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    var peopleTab: some View {
        let chars = model.roles.allCharactersSorted
        let staff = model.roles.staffSorted
        let cols = [GridItem(.adaptive(minimum: 150), spacing: 10)]
        VStack(alignment: .leading, spacing: 18) {
            if chars.isEmpty && staff.isEmpty {
                Text("Данных о персонажах и создателях пока нет").font(.footnote).foregroundStyle(.secondary)
            }
            if !chars.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLink(title: "Персонажи (\(chars.count))") { TitleCharactersScreen(roles: model.roles) }
                    HScroll {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(chars.prefix(12)) { role in
                                if let c = role.character {
                                    NavigationLink { CharacterView(id: c.id) } label: { characterBubble(c, main: role.isMain) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 5)
                    }
                    .padding(.horizontal, -20)
                }
            }
            if !staff.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLink(title: "Создатели (\(staff.count))") { TitleStaffScreen(roles: model.roles) }
                    let shownStaff = Array(staff.prefix(6))
                    VStack(spacing: 0) {
                        ForEach(Array(shownStaff.enumerated()), id: \.offset) { i, role in
                            if let p = role.person {
                                NavigationLink { PersonView(id: p.id) } label: {
                                    PersonRow(person: p, subtitle: role.staffRolesText)
                                }
                                .buttonStyle(.plain)
                                if i < shownStaff.count - 1 { Divider().padding(.leading, 72) }
                            }
                        }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
        }
    }

    // MARK: Вкладка «Связи»

    func nodePoster(_ node: FranchiseNode) -> [URL] {
        var urls: [URL] = []
        if let p = model.nodePosters[node.id] {
            var m = Media(id: node.id, name: node.name ?? "")
            m.posterURLs = p
            urls = m.thumbCandidates
        }
        if let u = node.imageURL { urls.append(u) }
        return urls
    }

    var chronology: [FranchiseNode] {
        model.franchise.sorted { ($0.date ?? 0, $0.id) < ($1.date ?? 0, $1.id) }
    }

    func relatedRow(poster: [URL], badge: String?, title: String, subtitle: String?, current: Bool = false, rateKey: String? = nil) -> some View {
        HStack(spacing: 12) {
            PosterView(urls: poster, radius: 10, rateKey: rateKey)
                .frame(width: 46, height: 66)
            VStack(alignment: .leading, spacing: 3) {
                if let badge { Text(badge).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
                Text(title).font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading).lineLimit(2)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if !current { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(current ? Theme.accent.opacity(0.14) : Color.clear)
        .contentShape(Rectangle())
    }

    /// Строки списка в одной карточке, между ними тонкие линии.
    func relatedCard<Row: View>(count: Int, @ViewBuilder row: @escaping (Int) -> Row) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                row(i)
                if i < count - 1 { Divider().padding(.leading, 70) }
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    var linksTab: some View {
        let hasChronology = model.franchise.count > 1
        VStack(alignment: .leading, spacing: 14) {
            if hasChronology {
                GlassTabBar(
                    items: [TabOption(id: 0, title: "Напрямую"), TabOption(id: 1, title: "Хронология")],
                    selection: Binding(
                        get: { TabOption(id: relatedMode, title: relatedMode == 0 ? "Напрямую" : "Хронология") },
                        set: { relatedMode = $0.id }
                    ),
                    stretch: true
                ) { $0.title }
                .onChange(of: relatedMode) { _, _ in allRelated = false }
            }
            if relatedMode == 1 && hasChronology {
                let nodes = chronology
                let shown = allRelated ? nodes : Array(nodes.prefix(8))
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("Хронология")
                    relatedCard(count: shown.count) { i in
                        let node = shown[i]
                        let current = node.id == ref.id
                        let sub = [node.kind, node.year.map { String($0) }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if current {
                            relatedRow(poster: nodePoster(node), badge: "Вы здесь",
                                       title: node.name ?? "", subtitle: sub, current: true)
                        } else {
                            NavigationLink {
                                TitleView(ref: MediaRef(id: node.id, kind: node.mediaKind))
                            } label: {
                                relatedRow(poster: nodePoster(node), badge: nil,
                                           title: node.name ?? "", subtitle: sub,
                                           rateKey: RateStore.key(node.mediaKind, node.id))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if nodes.count > 8 {
                        Button(allRelated ? "Свернуть" : "Показать все (\(nodes.count))") {
                            withAnimation { allRelated.toggle() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                if model.related.isEmpty {
                    Text("Связанных тайтлов пока нет").font(.footnote).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("Связанное")
                        let items = allRelated ? Array(model.related) : Array(model.related.prefix(5))
                        relatedCard(count: items.count) { i in
                            let item = items[i]
                            NavigationLink {
                                TitleView(ref: item.ref)
                            } label: {
                                relatedRow(poster: item.media.thumbCandidates, badge: item.relation,
                                           title: item.media.title,
                                           subtitle: [item.media.kind.map { kindTitle($0) }, item.year.map { String($0) }]
                                               .compactMap { $0 }.joined(separator: " · "),
                                           rateKey: RateStore.key(item.ref.kind, item.media.id))
                            }
                            .buttonStyle(.plain)
                        }
                        if model.related.count > 5 {
                            Button(allRelated ? "Свернуть" : "Показать все (\(model.related.count))") {
                                withAnimation { allRelated.toggle() }
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    // MARK: Вкладка «Оценки»

    @ViewBuilder
    func ratingsTab(_ d: MediaDetail) -> some View {
        let scores = model.extras?.scoresStats ?? []
        let statuses = (model.extras?.statusesStats ?? []).filter { $0.count > 0 }
        let votes = scores.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: 16) {
            if scores.isEmpty && statuses.isEmpty {
                Text("Статистики пока нет").font(.footnote).foregroundStyle(.secondary)
            }
            if !scores.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(d.scoreText ?? "—").font(.system(size: 40, weight: .heavy))
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                        Spacer()
                        Text("\(votes) оценок").font(.subheadline).foregroundStyle(.secondary)
                    }
                    scoreHistogram(scores)
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if !statuses.isEmpty {
                let total = statuses.reduce(0) { $0 + $1.count }
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        sectionTitle("В списках")
                        Spacer()
                        Text("\(total)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    SegmentedBar(segments: statuses.map { (color: listStatusColor($0.status), count: $0.count) })
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                              alignment: .leading, spacing: 10) {
                        ForEach(statuses, id: \.status) { s in
                            HStack(spacing: 8) {
                                Circle().fill(listStatusColor(s.status)).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(SiteLabels.listStatus(s.status, kind: ref.kind)).font(.caption).foregroundStyle(.secondary)
                                    Text("\(s.count)").font(.subheadline.weight(.bold))
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
        }
    }

    func scoreHistogram(_ scores: [ExtraScore]) -> some View {
        let byScore = Dictionary(scores.map { ($0.score, $0.count) }, uniquingKeysWith: +)
        let maxCount = max(1, byScore.values.max() ?? 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(1...10, id: \.self) { n in
                let v = byScore[n] ?? 0
                VStack(spacing: 4) {
                    Text(v > 0 ? shortCount(v) : "").font(.system(size: 9)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.accent.opacity(0.35 + 0.65 * Double(v) / Double(maxCount)))
                        .frame(height: max(3, 90 * CGFloat(v) / CGFloat(maxCount)))
                    Text("\(n)").font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
        .frame(height: 130, alignment: .bottom)
    }
}
