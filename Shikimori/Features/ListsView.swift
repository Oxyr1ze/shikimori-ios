import SwiftUI

enum ListSort: String, CaseIterable, Identifiable {
    case site, added, updated, name, myScore, siteScore, progress
    var id: String { rawValue }
    var title: String {
        switch self {
        case .site: return "Как на сайте"
        case .added: return "По дате добавления"
        case .updated: return "По дате обновления"
        case .name: return "По названию"
        case .myScore: return "По моей оценке"
        case .siteScore: return "По оценке на сайте"
        case .progress: return "По прогрессу"
        }
    }
    /// Короткая подпись для кнопки сортировки над списком.
    var shortTitle: String {
        switch self {
        case .site: return "Как на сайте"
        case .added: return "Добавлено"
        case .updated: return "Обновлено"
        case .name: return "Название"
        case .myScore: return "Моя оценка"
        case .siteScore: return "Рейтинг"
        case .progress: return "Прогресс"
        }
    }
}

@MainActor
final class ListsModel: ObservableObject {
    @Published var kind: MediaKind = .anime
    @Published var status: RateStatus = .watching
    /// Загруженные списки по ключу «раздел-статус»: переключение между статусами мгновенное.
    @Published private(set) var lists: [String: [RateEntry]] = [:]
    @Published var loading = false
    @Published var error: String?
    private var prefetched = Set<MediaKind>()

    private func key(_ k: MediaKind, _ s: RateStatus) -> String { "\(k.rawValue)-\(s.rawValue)" }

    var entries: [RateEntry] { lists[key(kind, status)] ?? [] }
    func count(_ s: RateStatus) -> Int? { lists[key(kind, s)]?.count }
    var total: Int? {
        let counts = RateStatus.allCases.compactMap { count($0) }
        return counts.count == RateStatus.allCases.count ? counts.reduce(0, +) : nil
    }

    private func fetch(_ k: MediaKind, _ s: RateStatus) async throws -> [RateEntry] {
        k == .anime
            ? try await AuthManager.shared.animeRates(status: s.rawValue)
            : try await AuthManager.shared.mangaRates(kind: k, status: s.rawValue)
    }

    private func restore(_ k: MediaKind, _ s: RateStatus) {
        let id = key(k, s)
        if lists[id] == nil, let cached = DiskCache.load([RateEntry].self, key: DiskCache.userKey("lists-\(id)")) {
            lists[id] = cached
        }
    }

    func load() async {
        let k = kind, s = status
        RateStatus.allCases.forEach { restore(k, $0) }
        loading = true
        error = nil
        do {
            let result = try await fetch(k, s)
            lists[key(k, s)] = result
            DiskCache.save(result, key: DiskCache.userKey("lists-\(key(k, s))"))
        } catch is CancellationError {
            loading = false
            return
        } catch {
            self.error = entries.isEmpty ? error.localizedDescription : offlineMessage
        }
        loading = false
        await prefetchOthers(k, except: s)
    }

    /// Остальные статусы того же раздела подгружаются тихо: появляются числа на вкладках, переключение мгновенное.
    private func prefetchOthers(_ k: MediaKind, except loaded: RateStatus) async {
        guard !prefetched.contains(k) else { return }
        prefetched.insert(k)
        for s in RateStatus.allCases where s != loaded {
            if Task.isCancelled { prefetched.remove(k); return }
            do {
                let result = try await fetch(k, s)
                lists[key(k, s)] = result
                DiskCache.save(result, key: DiskCache.userKey("lists-\(key(k, s))"))
            } catch {
                prefetched.remove(k)
                return
            }
        }
    }

    func forceReload() async {
        prefetched.remove(kind)
        await load()
    }

    func bump(_ entry: RateEntry) async {
        let id = key(kind, status)
        guard var list = lists[id], let idx = list.firstIndex(where: { $0.id == entry.id }) else { return }
        if kind == .anime {
            var next = (entry.episodes ?? 0) + 1
            if let total = entry.anime?.episodes, total > 0 { next = min(next, total) }
            list[idx].episodes = next
            lists[id] = list
            do {
                _ = try await AuthManager.shared.updateRate(id: entry.id, episodes: next)
            } catch {
                list[idx].episodes = entry.episodes
                lists[id] = list
                self.error = error.localizedDescription
            }
        } else {
            var next = (entry.chapters ?? 0) + 1
            if let total = entry.manga?.chapters, total > 0 { next = min(next, total) }
            list[idx].chapters = next
            lists[id] = list
            do {
                _ = try await AuthManager.shared.updateRate(id: entry.id, chapters: next)
            } catch {
                list[idx].chapters = entry.chapters
                lists[id] = list
                self.error = error.localizedDescription
            }
        }
    }


    private func saveList(_ id: String) {
        if let list = lists[id] { DiskCache.save(list, key: DiskCache.userKey("lists-\(id)")) }
    }

    /// Переносит запись в другой статус: сначала на экране, потом на сайте; при сбое возвращает как было.
    func move(_ entry: RateEntry, to newStatus: RateStatus) async {
        let from = key(kind, status), to = key(kind, newStatus)
        guard from != to, var source = lists[from], let idx = source.firstIndex(where: { $0.id == entry.id }) else { return }
        source.remove(at: idx)
        lists[from] = source
        var moved = entry
        moved.status = newStatus.rawValue
        if var target = lists[to] {
            target.insert(moved, at: 0)
            lists[to] = target
        }
        if let m = entry.media { RateStore.shared.set(RateStore.key(kind, m.id), status: newStatus.rawValue) }
        do {
            try await AuthManager.shared.updateRate(id: entry.id, status: newStatus.rawValue)
            saveList(from); saveList(to)
        } catch {
            if var back = lists[from] { back.insert(entry, at: min(idx, back.count)); lists[from] = back }
            if var target = lists[to] { target.removeAll { $0.id == entry.id }; lists[to] = target }
            if let m = entry.media { RateStore.shared.set(RateStore.key(kind, m.id), status: entry.status) }
            self.error = error.localizedDescription
        }
    }

    /// Убирает запись из списка (на сайте она удаляется целиком, вместе с оценкой и заметкой).
    func remove(_ entry: RateEntry) async {
        let id = key(kind, status)
        guard var list = lists[id], let idx = list.firstIndex(where: { $0.id == entry.id }) else { return }
        list.remove(at: idx)
        lists[id] = list
        if let m = entry.media { RateStore.shared.set(RateStore.key(kind, m.id), status: nil) }
        do {
            try await AuthManager.shared.deleteRate(id: entry.id)
            saveList(id)
        } catch {
            if var back = lists[id] { back.insert(entry, at: min(idx, back.count)); lists[id] = back }
            if let m = entry.media { RateStore.shared.set(RateStore.key(kind, m.id), status: entry.status) }
            self.error = error.localizedDescription
        }
    }
}

struct ListsView: View {
    @StateObject private var model = ListsModel()
    @State private var search = ""
    @State private var filter = ListFilter()
    @State private var statusTarget: RateEntry?
    @State private var removeTarget: RateEntry?
    // Выбор сортировки сохраняется и после закрытия приложения
    @AppStorage("lists.sort") private var sortRaw = ListSort.added.rawValue
    @AppStorage("lists.descending") private var descending = true
    // Вид списка: строки или плитки (запоминается); размер плиток берётся из Настроек
    @AppStorage("lists.grid") private var gridMode = false
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 12, alignment: .top)]
    }
    private var sort: ListSort { ListSort(rawValue: sortRaw) ?? .added }

    private var shown: [RateEntry] {
        var list = model.entries.filter { $0.media != nil }
        list = list.filter { filter.matches($0) }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                guard let m = $0.media else { return false }
                return m.title.localizedCaseInsensitiveContains(q) || m.name.localizedCaseInsensitiveContains(q)
            }
        }
        // сначала считаем «по убыванию» (новые, высокие, Я→А), для «по возрастанию» переворачиваем
        switch sort {
        case .site: break
        case .added, .updated:
            // сначала новые; даты разбираем один раз, а не при каждом сравнении
            let pick: (RateEntry) -> String? = { sort == .added ? $0.createdAt : $0.updatedAt }
            let keyed = list.map { ($0, pick($0).flatMap(SharedDates.parse) ?? .distantPast) }
            list = keyed.sorted { $0.1 > $1.1 }.map(\.0)
        case .name: list.sort { ($0.media?.title ?? "").localizedCompare($1.media?.title ?? "") == .orderedDescending }
        case .myScore: list.sort { ($0.score ?? 0) > ($1.score ?? 0) }
        case .siteScore: list.sort { (Double($0.media?.score ?? "") ?? 0) > (Double($1.media?.score ?? "") ?? 0) }
        case .progress:
            let isAnime = model.kind == .anime
            list.sort { (isAnime ? $0.episodes : $0.chapters) ?? 0 > (isAnime ? $1.episodes : $1.chapters) ?? 0 }
        }
        if sort != .site && !descending { list.reverse() }
        return list
    }

    private var canBump: Bool { model.status == .watching || model.status == .rewatching }

    var body: some View {
        NavigationStack {
            content
                .background(AppBackground())
                .navigationTitle("Мои списки")
                .searchable(text: $search, prompt: "Поиск по списку")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { gridMode.toggle() } label: {
                            Image(systemName: gridMode ? "list.bullet" : "square.grid.2x2")
                        }
                        .tint(.primary)
                        .accessibilityLabel(gridMode ? "Показать списком" : "Показать плитками")
                    }
                }
                .navigationDestination(for: MediaRef.self) { TitleView(ref: $0) }
                .task(id: "\(model.kind.rawValue)-\(model.status.rawValue)") { await model.load() }
                .onChange(of: model.kind) { _, _ in filter = ListFilter() }
                .refreshable { await model.forceReload() }
                .confirmationDialog(
                    "Сменить статус",
                    isPresented: Binding(get: { statusTarget != nil }, set: { if !$0 { statusTarget = nil } }),
                    titleVisibility: .visible,
                    presenting: statusTarget
                ) { entry in
                    ForEach(RateStatus.listOrder.filter { $0 != model.status }) { s in
                        Button(s.title(for: model.kind)) { Task { await model.move(entry, to: s) } }
                    }
                } message: { entry in
                    Text(entry.media?.title ?? "")
                }
                .confirmationDialog(
                    "Убрать из списка?",
                    isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
                    titleVisibility: .visible,
                    presenting: removeTarget
                ) { entry in
                    Button("Убрать", role: .destructive) { Task { await model.remove(entry) } }
                } message: { entry in
                    Text("«\(entry.media?.title ?? "")» исчезнет из списка вместе с оценкой и заметкой.")
                }
        }
    }

    private var showFooter: Bool {
        (model.loading && model.entries.isEmpty) || (!model.loading && model.error == nil && shown.isEmpty) || model.error != nil
    }

    @ViewBuilder
    private var content: some View {
        if gridMode {
            ScrollView {
                LazyVStack(spacing: 12) {
                    header
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(shown) { entry in
                            if let media = entry.media { tile(entry, media) }
                        }
                    }
                    if showFooter { footer }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
        } else {
            List {
                header
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 6, trailing: 20))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                ForEach(shown) { entry in
                    if let media = entry.media {
                        row(entry, media)
                            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                if canBump {
                                    Button { Task { await model.bump(entry) } } label: {
                                        Label(model.kind == .anime ? "+1 серия" : "+1 глава", systemImage: "plus")
                                    }
                                    .tint(.blue)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { removeTarget = entry } label: {
                                    Label("Убрать", systemImage: "trash")
                                }
                                Button { statusTarget = entry } label: {
                                    Label("Статус", systemImage: "arrow.left.arrow.right")
                                }
                                .tint(.indigo)
                            }
                    }
                }
                if showFooter {
                    footer
                        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, 100, for: .scrollContent)
        }
    }

    // MARK: Шапка: раздел, статусы, сортировка, фильтры

    private var header: some View {
        VStack(spacing: 12) {
            Picker("Раздел", selection: $model.kind) {
                ForEach(MediaKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            statusTabs
            controlsBar

            if filter.isActive {
                HScroll {
                    HStack(spacing: 8) {
                        ForEach(activeChips) { chip in
                            Button { chip.clear() } label: {
                                HStack(spacing: 5) {
                                    Text(chip.title)
                                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                                }
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Убрать фильтр: \(chip.title)")
                        }
                        Text("Показано \(shown.count) из \(model.entries.count)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let total = model.total, search.isEmpty {
                HStack {
                    Text("Всего в разделе: \(total)").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
    }

    private struct FilterChip: Identifiable {
        let id: String
        let title: String
        let clear: () -> Void
    }

    private var activeChips: [FilterChip] {
        var r: [FilterChip] = []
        if let k = filter.kind { r.append(FilterChip(id: "kind", title: kindTitle(k), clear: { filter.kind = nil })) }
        if let y = filter.year { r.append(FilterChip(id: "year", title: y, clear: { filter.year = nil })) }
        if filter.scored == 1 { r.append(FilterChip(id: "scored", title: "С оценкой", clear: { filter.scored = 0 })) }
        if filter.scored == 2 { r.append(FilterChip(id: "unscored", title: "Без оценки", clear: { filter.scored = 0 })) }
        if filter.notesOnly { r.append(FilterChip(id: "notes", title: "С заметкой", clear: { filter.notesOnly = false })) }
        return r
    }

    private var controlsBar: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Сортировка", selection: $sortRaw) {
                    ForEach(ListSort.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Divider()
                Picker("Порядок", selection: $descending) {
                    Text("По возрастанию").tag(false)
                    Text("По убыванию").tag(true)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: sort == .site ? "arrow.up.arrow.down" : (descending ? "arrow.down" : "arrow.up"))
                        .font(.caption.weight(.bold))
                    Text(sort.shortTitle).font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassEffect(.regular, in: Capsule())
            }
            .accessibilityLabel("Сортировка: \(sort.title)")

            filterMenu
            Spacer(minLength: 0)
        }
    }

    private var filterMenu: some View {
        let kinds = Array(Set(model.entries.compactMap { $0.media?.kind })).sorted { kindTitle($0) < kindTitle($1) }
        let years = Array(Set(model.entries.compactMap { $0.media?.yearText })).sorted(by: >)
        return Menu {
            Menu("Тип") {
                Picker("Тип", selection: $filter.kind) {
                    Text("Все").tag(String?.none)
                    ForEach(kinds, id: \.self) { Text(kindTitle($0)).tag(String?.some($0)) }
                }
            }
            Menu("Год выхода") {
                Picker("Год выхода", selection: $filter.year) {
                    Text("Все").tag(String?.none)
                    ForEach(years, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
            Menu("Моя оценка") {
                Picker("Моя оценка", selection: $filter.scored) {
                    Text("Любая").tag(0)
                    Text("Есть оценка").tag(1)
                    Text("Без оценки").tag(2)
                }
            }
            Toggle("Только с заметкой", isOn: $filter.notesOnly)
            if filter.isActive {
                Divider()
                Button("Сбросить фильтр", role: .destructive) { filter = ListFilter() }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(filter.isActive ? Color.white : Color.primary)
                .frame(width: 40, height: 40)
                .glassEffect(filter.isActive ? .regular.tint(Color.accentColor.opacity(0.9)) : .regular, in: Circle())
        }
        .accessibilityLabel("Фильтры")
    }

    // MARK: Вкладки статусов (названия как на сайте, у манги свои)

    private var statusTabs: some View {
        HScroll {
            HStack(spacing: 8) {
                ForEach(RateStatus.listOrder) { s in
                    let selected = s == model.status
                    Button { model.status = s } label: {
                        HStack(spacing: 6) {
                            Image(systemName: rateGlyph(s.rawValue))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(selected ? Color.white : listStatusColor(s.rawValue))
                            Text(s.title(for: model.kind)).font(.subheadline.weight(selected ? .bold : .medium))
                            if let n = model.count(s) {
                                Text("\(n)")
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(selected ? Color.white.opacity(0.28) : Color.secondary.opacity(0.2), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .glassEffect(selected ? .regular.tint(listStatusColor(s.rawValue).opacity(0.85)) : .regular, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }

    // MARK: Низ списка: загрузка, пусто, ошибка

    private var footer: some View {
        VStack(spacing: 12) {
            if model.loading && model.entries.isEmpty { ProgressView().padding() }
            if !model.loading && model.error == nil && shown.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "Здесь пока пусто" : "Ничего не найдено",
                    systemImage: search.isEmpty ? RateStatus.icon(for: model.status.rawValue) : "magnifyingglass",
                    description: Text(search.isEmpty ? "В списке «\(model.status.title(for: model.kind))» нет записей" : "Попробуйте изменить запрос")
                )
                .padding(.top, 30)
            }
            if let message = model.error {
                ErrorBanner(message: message) { Task { await model.forceReload() } }
            }
        }
    }

    // MARK: Действия по долгому нажатию

    @ViewBuilder
    private func actions(_ entry: RateEntry) -> some View {
        if canBump {
            Button { Task { await model.bump(entry) } } label: {
                Label(model.kind == .anime ? "Отметить серию" : "Отметить главу", systemImage: "plus")
            }
        }
        Menu {
            ForEach(RateStatus.listOrder.filter { $0 != model.status }) { s in
                Button { Task { await model.move(entry, to: s) } } label: {
                    Label(s.title(for: model.kind), systemImage: rateGlyph(s.rawValue))
                }
            }
        } label: {
            Label("Сменить статус", systemImage: "arrow.left.arrow.right")
        }
        Button(role: .destructive) { removeTarget = entry } label: {
            Label("Убрать из списка", systemImage: "trash")
        }
    }

    // MARK: Плитка

    @ViewBuilder
    private func tile(_ entry: RateEntry, _ media: Media) -> some View {
        let isAnime = model.kind == .anime
        let total = (isAnime ? media.episodes : media.chapters) ?? 0
        let done = (isAnime ? entry.episodes : entry.chapters) ?? 0
        let unit = isAnime ? "эп." : "гл."
        let color = listStatusColor(model.status.rawValue)

        VStack(alignment: .leading, spacing: 6) {
            NavigationLink(value: MediaRef(id: media.id, kind: model.kind)) {
                VStack(alignment: .leading, spacing: 6) {
                    PosterView(urls: media.thumbCandidates, radius: 18)
                        .overlay(alignment: .bottom) {
                            if total > 0 { RateBar(value: Double(done), total: Double(total), color: color, height: 5, onPoster: true) }
                        }
                        .overlay(alignment: .topTrailing) {
                            if let sc = entry.score, sc > 0 {
                                ScoreBadge(text: "\(sc)").padding(6)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Text(media.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(total > 0 ? "\(done) / \(total) \(unit)" : "\(done) \(unit)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            if canBump {
                Button { Task { await model.bump(entry) } } label: {
                    Label(isAnime ? "Серия" : "Глава", systemImage: "plus").font(.caption.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .accessibilityLabel("Отметить прогресс")
            }
        }
        .contextMenu { actions(entry) }
    }

    // MARK: Строка списка

    @ViewBuilder
    private func row(_ entry: RateEntry, _ media: Media) -> some View {
        let isAnime = model.kind == .anime
        let total = (isAnime ? media.episodes : media.chapters) ?? 0
        let done = (isAnime ? entry.episodes : entry.chapters) ?? 0
        let unit = isAnime ? "эп." : "гл."
        let color = listStatusColor(model.status.rawValue)
        let left = max(total - done, 0)

        ZStack {
            NavigationLink(value: MediaRef(id: media.id, kind: model.kind)) { EmptyView() }
                .opacity(0)

            HStack(spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    PosterView(urls: media.thumbCandidates, radius: 16)
                        .frame(width: 76)
                    VStack(alignment: .leading, spacing: 6) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(media.title)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if let sub = media.subtitleText {
                                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 2)
                        if total > 0 {
                            RateBar(value: Double(done), total: Double(total), color: color, height: 6, onPoster: false)
                        }
                        HStack(spacing: 8) {
                            Text(total > 0 ? "\(done) / \(total) \(unit)" : "\(done) \(unit)")
                                .font(.caption.weight(.bold))
                            if total > 0 && left > 0 {
                                Text("ещё \(left)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if let r = entry.rewatches, r > 0 {
                                Label("\(r)", systemImage: "arrow.2.circlepath")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            if let t = entry.text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Image(systemName: "note.text")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let sc = entry.score, sc > 0 {
                                Label("\(sc)", systemImage: "star.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.yellow)
                                    .labelStyle(.titleAndIcon)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
                }

                if canBump {
                    Button { Task { await model.bump(entry) } } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Отметить прогресс")
                }
            }
            .padding(10)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .contextMenu { actions(entry) }
    }
}

/// Полоска прогресса в цвете статуса (на постере тоньше и на тёмной подложке).
private struct RateBar: View {
    let value: Double
    let total: Double
    let color: Color
    let height: CGFloat
    let onPoster: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(onPoster ? Color.black.opacity(0.4) : Color.secondary.opacity(0.25))
                Rectangle()
                    .fill(LinearGradient(colors: [color, color.opacity(0.75)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: g.size.width * CGFloat(total > 0 ? min(value / total, 1) : 0))
            }
            .clipShape(RoundedRectangle(cornerRadius: onPoster ? 0 : height / 2, style: .continuous))
        }
        .frame(height: height)
    }
}
