import SwiftUI

/// Что ищем: три раздела каталога, персонажей и людей.
private enum SearchMode: String, CaseIterable, Identifiable {
    case anime, manga, ranobe, characters, people
    var id: String { rawValue }
    var title: String {
        switch self {
        case .anime: return "Аниме"
        case .manga: return "Манга"
        case .ranobe: return "Ранобэ"
        case .characters: return "Персонажи"
        case .people: return "Люди"
        }
    }
    var mediaKind: MediaKind? {
        switch self {
        case .anime: return .anime
        case .manga: return .manga
        case .ranobe: return .ranobe
        default: return nil
        }
    }
    var prompt: String {
        switch self {
        case .characters: return "Имя персонажа"
        case .people: return "Сэйю, режиссёр, автор"
        default: return "Аниме, манга, ранобэ"
        }
    }
}

struct SearchView: View {
    @Namespace private var zoom
    @State private var text = ""
    @State private var mode: SearchMode = .anime
    @State private var results: [Media] = []
    @State private var persons: [CastPerson] = []
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?
    @AppStorage("search.recent") private var recentRaw = ""

    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var count: Int { mode.mediaKind == nil ? persons.count : results.count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                modePicker
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if query.count < 2 {
                            idle
                        } else {
                            found
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 100)
                    .animation(.smooth(duration: 0.35), value: "\(mode.rawValue)|\(results.first?.id ?? 0)|\(persons.first?.id ?? 0)|\(count)|\(query.count < 2)")
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .background(AppBackground())
            .navigationTitle("Поиск")
            .navigationDestination(for: MediaRef.self) { TitleView(ref: $0).navigationTransition(.zoom(sourceID: $0, in: zoom)) }
            .searchable(text: $text, prompt: mode.prompt)
            .onSubmit(of: .search) { saveRecent(query) }
            .task(id: "\(text)|\(mode.rawValue)") { await search() }
        }
    }

    /// Всегда на виду над результатами (не прячется вместе с клавиатурой).
    private var modePicker: some View {
        GlassTabBar(items: SearchMode.allCases, selection: $mode) { m, selected in
            Text(m.title)
                .font(.subheadline.weight(selected ? .bold : .semibold))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
        }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
    }

    // MARK: Результаты

    @ViewBuilder private var found: some View {
        if count > 0 {
            Text("Найдено: \(count)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
        }
        if let kind = mode.mediaKind {
            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                NavigationLink(value: MediaRef(id: item.id, kind: kind)) {
                    row(item, kind: kind)
                }
                .buttonStyle(.pressable)
                .matchedTransitionSource(id: MediaRef(id: item.id, kind: kind), in: zoom)
                .appearTransition(index)
                .simultaneousGesture(TapGesture().onEnded { saveRecent(query) })
            }
        } else {
            ForEach(Array(persons.enumerated()), id: \.element.id) { index, p in
                NavigationLink {
                    if mode == .characters { CharacterView(id: p.id) } else { PersonView(id: p.id) }
                } label: {
                    personRow(p)
                }
                .buttonStyle(.pressable)
                .appearTransition(index)
                .simultaneousGesture(TapGesture().onEnded { saveRecent(query) })
            }
        }
        if loading { ProgressView().frame(maxWidth: .infinity).padding() }
        if let error {
            ErrorBanner(message: error) { Task { await search(immediately: true) } }
        }
        if searched && !loading && error == nil && count == 0 {
            ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass",
                                   description: Text("Попробуйте другое название или другой раздел"))
                .padding(.top, 20)
        }
    }

    // MARK: Пустой экран: недавние запросы и подсказка

    @ViewBuilder private var idle: some View {
        if !recent.isEmpty {
            HStack {
                Text("Недавние запросы").font(.title3.weight(.bold))
                Spacer()
                Button("Очистить") { recentRaw = "" }
                    .font(.subheadline.weight(.bold))
            }
            .padding(.top, 6)
            FlowLayout(spacing: 8) {
                ForEach(recent, id: \.self) { q in
                    Button { text = q } label: {
                        Label(q, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 64, height: 64)
                .background(Theme.card, in: Circle())
            Text("Что будем искать?").font(.headline)
            Text("Введите название или имя на русском, английском или японском (от двух букв).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, recent.isEmpty ? 80 : 60)
    }

    // MARK: Строки

    private func row(_ item: Media, kind: MediaKind) -> some View {
        HStack(spacing: 14) {
            PosterView(urls: item.thumbCandidates, radius: 12, rateKey: RateStore.key(kind, item.id))
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if item.title != item.name {
                    Text(item.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let sub = item.subtitleText {
                        Text(sub).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    if let sc = item.score, !sc.isEmpty, sc != "0.0" {
                        Label(sc, systemImage: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func personRow(_ p: CastPerson) -> some View {
        HStack(spacing: 14) {
            Color(UIColor.tertiarySystemFill)
                .frame(width: 62, height: 62)
                .overlay { RemoteImage(urls: p.imageURLs, placeholder: "person.fill") }
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let n = p.name, !n.isEmpty, n != p.title {
                    Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let c = p.caption, !c.isEmpty {
                    Text(c)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Недавние запросы

    private func saveRecent(_ q: String) {
        let clean = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        var list = recent.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        list.insert(clean, at: 0)
        recentRaw = list.prefix(8).joined(separator: "\n")
    }

    // MARK: Запрос

    private func search(immediately: Bool = false) async {
        let q = query
        guard q.count >= 2 else {
            results = []; persons = []; error = nil; searched = false; loading = false
            return
        }
        if !immediately { try? await Task.sleep(nanoseconds: 450_000_000) }
        if Task.isCancelled { return }
        loading = true
        error = nil
        results = []; persons = []
        do {
            switch mode {
            case .characters: persons = try await AuthManager.shared.searchCharacters(q)
            case .people: persons = try await AuthManager.shared.searchPeople(q)
            default:
                results = try await AuthManager.shared.media(kind: mode.mediaKind ?? .anime, order: "popularity", search: q, limit: 20)
            }
            searched = true
            if mode == .people {
                loading = false
                await fillCaptions()
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    /// Подписи людей подгружаются по четыре за раз (сайт ограничивает частоту запросов).
    private func fillCaptions() async {
        let ids = persons.filter { $0.caption == nil }.map(\.id)
        var start = 0
        while start < ids.count {
            if Task.isCancelled { return }
            let part = Array(ids[start..<min(start + 4, ids.count)])
            start += 4
            await withTaskGroup(of: (Int, String?).self) { group in
                for id in part {
                    group.addTask { (id, await AuthManager.shared.personCaption(id: id)) }
                }
                for await (id, caption) in group {
                    if let caption, let i = persons.firstIndex(where: { $0.id == id }) {
                        persons[i].caption = caption
                    }
                }
            }
        }
    }
}
