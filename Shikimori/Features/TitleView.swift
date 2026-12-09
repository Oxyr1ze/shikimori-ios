import SwiftUI
import UIKit
import Foundation

struct TitleView: View {
    let ref: MediaRef
    @ObservedObject var auth = AuthManager.shared
    @StateObject var model = TitleModel()
    @State var tab: TitleTab = .info
    @Namespace var tabPill
    @State var descOpen = false
    @State var allRelated = false
    @State var relatedMode = 0
    @State var allLinks = false
    @State var viewer: ViewerState?
    @State var playing: VideoItem?
    @State var scrollY: CGFloat = 0
    @State var editingNote = false
    @State var noteDraft = ""

    var body: some View {
        // Размытый фон — подложка: он не влияет на размер страницы (раньше в горизонтальном положении,
        // где экран ниже 480 pt, весь контент сдвигался вверх)
        ScrollView {
            if let d = model.detail {
                content(d).transition(.opacity)
            } else if let message = model.error {
                ErrorBanner(message: message) { Task { await model.load(ref) } }
                    .padding(.top, 40)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            }
        }
        .appAnimation(.smooth(duration: 0.4), value: model.detail != nil)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, new in
            scrollY = max(0, new)
        }
        .background(alignment: .top) {
            if let d = model.detail { backdrop(d) }
        }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let d = model.detail, auth.isAuthorized {
                ToolbarItem(placement: .topBarTrailing) {
                    FavouriteButton(
                        linkedType: ref.kind == .anime ? "Anime" : (ref.kind == .manga ? "Manga" : "Ranobe"),
                        id: ref.id, initial: d.favoured?.value)
                }
            }
        }
        .task { await model.load(ref) }
        .sheet(isPresented: $editingNote) {
            NoteEditor(text: $noteDraft) { text in Task { await model.setNote(text) } }
        }
        .fullScreenCover(item: $viewer) { ImageViewer(images: $0.images, index: $0.index) }
        .fullScreenCover(item: $playing) { v in
            if let player = v.playerURL, let link = v.pageURL ?? v.playerURL {
                VideoPlayerScreen(player: player, link: link)
            }
        }
    }

    /// Размытый постер: часть страницы, уходит вместе с прокруткой.
    func backdrop(_ d: MediaDetail) -> some View {
        Color.clear
            .frame(height: 620)
            .overlay { RemoteImage(urls: d.thumbCandidates).scaleEffect(1.3).saturation(1.3).blur(radius: 44).opacity(0.85) }
            .clipped()
            .mask(Backdrop.mask)
            .ignoresSafeArea(edges: [.top, .horizontal])
            .offset(y: -scrollY)
            .allowsHitTesting(false)
    }

    // MARK: Каркас страницы

    @ViewBuilder
    func content(_ d: MediaDetail) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header(d)
                statsRow(d)
                nextEpisodeRow(d)
                genreStrip(d)
                actions(d)
                descriptionBlock(d)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)

            tabBar
            VStack(alignment: .leading, spacing: 16) {
                switch tab {
                case .info: infoTab(d)
                case .people: peopleTab
                case .links: linksTab
                case .ratings: ratingsTab(d)
                }
                if tab != .ratings {
                    similarBlock
                }
                if let message = model.error {
                    Text(message).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 100)
            .appAnimation(.smooth(duration: 0.3), value: tab)
    }
    }

    // MARK: Шапка

    func statusTint(_ raw: String?) -> Color {
        switch raw {
        case "ongoing": return .green
        case "anons": return .orange
        default: return .blue
        }
    }

    func factsLine(_ d: MediaDetail) -> String {
        var parts: [String] = []
        if let k = d.kind, !k.isEmpty { parts.append(kindTitle(k)) }
        if let y = d.airedOn?.prefix(4), y.count == 4 { parts.append(String(y)) }
        if ref.kind == .anime, let dur = d.duration, dur > 0 { parts.append("\(dur) мин.") }
        if ref.kind == .anime, let rt = model.extras?.rating ?? d.rating, let label = SiteLabels.ageRating(rt) {
            parts.append(label)
        }
        return parts.joined(separator: " · ")
    }

    func header(_ d: MediaDetail) -> some View {
        VStack(spacing: 16) {
            Button {
                viewer = ViewerState(images: [d.posterCandidates], index: 0)
            } label: {
                PosterView(urls: d.posterCandidates, radius: 24, preview: d.thumbCandidates)
                    .frame(width: 180)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
            }
            .buttonStyle(.plain)
            VStack(spacing: 6) {
                Text(d.title)
                    .font(.system(size: 30, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if d.name != d.title {
                    Text(d.name).font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Text(releaseStatusTitle(d.status))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(statusTint(d.status))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(statusTint(d.status).opacity(0.18), in: Capsule())
                    Text(factsLine(d))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: Показатели

    func statsRow(_ d: MediaDetail) -> some View {
        let votes = (model.extras?.scoresStats ?? []).reduce(0) { $0 + $1.count }
        var cells: [(value: String, caption: String, star: Bool)] = []
        var hasCounts = false
        if ref.kind == .anime {
            let total = d.episodes ?? 0
            let aired = d.episodesAired ?? 0
            if total > 0 && d.status == "ongoing" && aired > 0 {
                cells.append(("\(aired) из \(total)", "Эпизоды", false)); hasCounts = true
            } else if total > 0 {
                cells.append(("\(total)", "Эпизоды", false)); hasCounts = true
            } else if aired > 0 {
                cells.append(("\(aired)", "Эпизоды", false)); hasCounts = true
            } else {
                cells.append(("—", "Эпизоды", false))
            }
        } else {
            let c = d.chapters ?? 0
            let v = d.volumes ?? 0
            hasCounts = c > 0 || v > 0
            cells.append((c > 0 ? "\(c)" : "—", "Главы", false))
            cells.append((v > 0 ? "\(v)" : "—", "Тома", false))
        }
        if let score = d.scoreText {
            cells.insert((score, votes > 0 ? "\(shortCount(votes)) оценок" : "Оценка", true), at: 0)
        }
        // Нечего показывать (например, анонс без оценки и без числа серий): строку не рисуем
        let show = d.scoreText != nil || hasCounts
        return Group {
            if show {
                HStack(spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                        if i > 0 {
                            Rectangle().fill(Color.primary.opacity(0.14)).frame(width: 1).padding(.vertical, 2)
                        }
                        VStack(spacing: 1) {
                            HStack(spacing: 4) {
                                if c.star { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.footnote) }
                                Text(c.value)
                                    .font(.system(size: 19, weight: .heavy))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            Text(c.caption).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 9)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    func nextEpisodeShort(_ iso: String) -> String? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let g = ISO8601DateFormatter()
        guard let date = f.date(from: iso) ?? g.date(from: iso) else { return nil }
        let out = DateFormatter()
        out.locale = Locale(identifier: "ru_RU")
        out.dateFormat = "d MMM, HH:mm"
        return out.string(from: date)
    }

    @ViewBuilder
    func nextEpisodeRow(_ d: MediaDetail) -> some View {
        if ref.kind == .anime, d.status == "ongoing",
           let iso = model.extras?.nextEpisodeAt, let text = nextEpisodeShort(iso) {
            HStack {
                Label("Следующая серия", systemImage: "clock")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .labelStyle(WarmIconLabel())
                Spacer()
                Text(text).font(.subheadline.weight(.bold))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Theme.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    @ViewBuilder
    func genreStrip(_ d: MediaDetail) -> some View {
        let fromExtras = (model.extras?.genres ?? []).filter { $0.kind == "genre" }.map(\.display)
        let names = model.extras == nil ? (d.genres ?? []).map(\.display) : fromExtras
        if !names.isEmpty {
            HScroll {
                HStack(spacing: 8) {
                    ForEach(Array(names.enumerated()), id: \.offset) { _, t in
                        Text(t)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    // MARK: Мой список и обсуждение

    func actions(_ d: MediaDetail) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if auth.isAuthorized {
                Menu {
                    ForEach(RateStatus.listOrder) { st in
                        Button { Task { await model.setStatus(st) } } label: {
                            Label(st.title(for: ref.kind), systemImage: st.icon)
                        }
                    }
                    if d.userRate != nil {
                        Divider()
                        Button("Убрать из списка", role: .destructive) { Task { await model.remove() } }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: RateStatus.icon(for: d.userRate?.status)).font(.headline)
                        Text(d.userRate == nil ? "Добавить в список" : RateStatus.title(for: d.userRate?.status, kind: ref.kind))
                            .font(.system(size: 17, weight: .bold))
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
                } else {
                    Button { auth.showLogin = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.plus").font(.headline)
                            Text("Войти, чтобы вести списки")
                                .font(.system(size: 17, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.glassProminent)
                }

                if let topic = d.topicId {
                    NavigationLink {
                        CommentsView(topicID: topic, title: d.title)
                    } label: {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 54, height: 54)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Комментарии")
                }
            }

            if let rate = d.userRate {
                let total = (ref.kind == .anime ? d.episodes : d.chapters) ?? 0
                let done = (ref.kind == .anime ? rate.episodes : rate.chapters) ?? 0
                VStack(spacing: 10) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Мой прогресс").font(.caption).foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text("\(done)").font(.system(size: 24, weight: .heavy))
                                    .contentTransition(.numericText())
                                    .appAnimation(.smooth, value: done)
                                if total > 0 {
                                    Text("из \(total)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                }
                            }
                            if total > 0 {
                                ProgressView(value: Double(min(done, total)), total: Double(total))
                                    .tint(Theme.accent)
                                    .frame(maxWidth: 150)
                                    .appAnimation(.smooth(duration: 0.5), value: done)
                            }
                        }
                        Spacer()
                        stepButton("minus", label: "Меньше") { await model.changeEpisodes(by: -1) }
                        stepButton("plus", label: "Больше", prominent: true) { await model.changeEpisodes(by: 1) }
                    }
                    HStack {
                        Text("Моя оценка").font(.subheadline.weight(.semibold))
                        Spacer()
                        Menu {
                            ForEach((1...10).reversed(), id: \.self) { n in
                                Button("\(n)") { Task { await model.setScore(n) } }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                                Text((rate.score ?? 0) > 0 ? "\(rate.score ?? 0) / 10" : "Не оценено")
                                    .font(.subheadline.weight(.bold))
                                    .contentTransition(.numericText())
                                    .appAnimation(.smooth, value: rate.score)
                            }
                        }
                        .buttonStyle(.glass)
                    }
                    HStack {
                        Text(ref.kind == .anime ? "Пересмотры" : "Перечитывания").font(.subheadline.weight(.semibold))
                        Spacer()
                        stepButton("minus", label: "Меньше") { await model.changeRewatches(by: -1) }
                        Text("\(rate.rewatches ?? 0)")
                            .font(.headline.weight(.heavy))
                            .frame(minWidth: 64)
                            .contentTransition(.numericText())
                            .appAnimation(.smooth, value: rate.rewatches)
                        stepButton("plus", label: "Больше") { await model.changeRewatches(by: 1) }
                    }
                    Button {
                        noteDraft = rate.text ?? ""
                        editingNote = true
                    } label: {
                        let note = (rate.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "note.text").foregroundStyle(Theme.accent)
                            Text(note.isEmpty ? "Добавить заметку" : note)
                                .font(.subheadline)
                                .foregroundStyle(note.isEmpty ? .secondary : .primary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .disabled(model.busy)
    }

    func stepButton(_ icon: String, label: String, prominent: Bool = false, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(prominent ? Theme.accent : Color.primary)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    // MARK: Описание

    @ViewBuilder
    func descriptionBlock(_ d: MediaDetail) -> some View {
        if let text = d.plainDescription, !text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.subheadline)
                    .lineSpacing(3)
                    .lineLimit(descOpen ? nil : 5)
                if text.count > 260 {
                    Button(descOpen ? "Свернуть" : "Показать больше") {
                        withAppAnimation(.easeInOut(duration: 0.2)) { descOpen.toggle() }
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
    }

    // MARK: Вкладки

    var tabBar: some View {
        GlassTabBar(items: TitleTab.allCases, selection: $tab, stretch: true) { $0.title }
            .padding(.horizontal, 20)
    }

    @ViewBuilder
    var similarBlock: some View {
        if !model.similar.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionLink(title: "Похожее (\(model.similar.count))") {
                    SimilarScreen(items: model.similar, kind: ref.kind)
                }
                HScroll {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(model.similar.prefix(12)) { item in
                            NavigationLink { TitleView(ref: MediaRef(id: item.id, kind: ref.kind)) } label: {
                                MediaCard(media: item)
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

    func sectionTitle(_ t: String) -> some View {
        Text(t).font(.title3.weight(.bold))
    }

}


/// Подпись с тёплой иконкой слева.
struct WarmIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(Theme.accent)
            configuration.title
        }
    }
}

/// Раскрывающаяся строка внутри общей карточки.
struct FoldRow<Content: View>: View {
    let title: String
    var trailing: String?
    @ViewBuilder var content: () -> Content
    @State private var open = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAppAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    if let t = trailing {
                        Text(t).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 14)
            }
        }
    }
}
