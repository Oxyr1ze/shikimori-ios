import SwiftUI

/// Что показывать в календаре: всё расписание или только тайтлы из моих списков.
enum CalendarFilter: String, CaseIterable, Identifiable {
    case all, mine, watching, planned
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Все тайтлы"
        case .mine: return "В моём списке"
        case .watching: return "Смотрю"
        case .planned: return "Запланировано"
        }
    }
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .mine: return "bookmark"
        case .watching: return "play.circle"
        case .planned: return "calendar.badge.clock"
        }
    }

    func allows(_ status: String?) -> Bool {
        switch self {
        case .all: return true
        case .mine: return status != nil
        case .watching: return status == "watching" || status == "rewatching"
        case .planned: return status == "planned"
        }
    }
}

@MainActor
final class CalendarModel: ObservableObject {
    struct Day: Identifiable {
        let id: Date
        let items: [CalendarItem]
    }

    @Published var days: [Day] = []
    @Published var loading = false
    @Published var error: String?
    private let cacheKey = "calendar-items-v1"

    private func build(_ items: [CalendarItem]) {
        let cal = Calendar.current
        // Прошедшие дни не показываем
        let start = cal.startOfDay(for: Date())
        let sorted = items.filter { ($0.date ?? .distantPast) >= start }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        let grouped = Dictionary(grouping: sorted) { cal.startOfDay(for: $0.date!) }
        days = grouped.keys.sorted().map { Day(id: $0, items: grouped[$0] ?? []) }
    }

    func restore() {
        if days.isEmpty, let saved = DiskCache.load([CalendarItem].self, key: cacheKey) { build(saved) }
    }

    func load() async {
        loading = true
        error = nil
        do {
            var items = try await AuthManager.shared.calendar()
            // Сайт убирает серию из расписания сразу после выхода. Серии, вышедшие сегодня, берём из сохранённого
            // расписания и оставляем до конца дня; на следующий день они исчезают.
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            let now = Date()
            func key(_ i: CalendarItem) -> String { "\(i.anime.id)-\(cal.startOfDay(for: i.date ?? .distantPast).timeIntervalSince1970)" }
            let fresh = Set(items.map(key))
            var kept = Set<String>()
            for old in DiskCache.load([CalendarItem].self, key: cacheKey) ?? [] {
                guard let d = old.date, d >= today, d < now else { continue }
                let k = key(old)
                guard !fresh.contains(k), kept.insert(k).inserted else { continue }
                items.append(old)
            }
            build(items)
            DiskCache.save(items, key: cacheKey)
        } catch is CancellationError {
        } catch {
            self.error = days.isEmpty ? error.localizedDescription : offlineMessage
        }
        loading = false
    }
}

struct CalendarView: View {
    @StateObject private var model = CalendarModel()
    @ObservedObject private var rates = RateStore.shared
    @ObservedObject private var notif = EpisodeNotifications.shared
    @AppStorage("calendar.filter") private var filterRaw = CalendarFilter.all.rawValue
    @State private var selected = Calendar.current.startOfDay(for: Date())

    private var filter: CalendarFilter { CalendarFilter(rawValue: filterRaw) ?? .all }

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let weekdayShort: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EE"
        return f
    }()
    private static let dayNumber: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d"
        return f
    }()
    private static let dayLong: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EEEE, d MMMM"
        return f
    }()

    private func dayTitle(_ date: Date) -> String {
        let cal = Calendar.current
        let base = Self.dayLong.string(from: date).capitalized
        if cal.isDateInToday(date) { return "Сегодня" }
        if cal.isDateInTomorrow(date) { return "Завтра" }
        return base
    }

    private func visible(_ day: CalendarModel.Day) -> [CalendarItem] {
        guard filter != .all else { return day.items }
        return day.items.filter { filter.allows(rates.status(RateStore.key(.anime, $0.anime.id))) }
    }

    private func countText(_ day: CalendarModel.Day, _ items: [CalendarItem]) -> String {
        let mine = items.filter { rates.status(RateStore.key(.anime, $0.anime.id)) != nil }.count
        return mine > 0 ? "\(titlesText(items.count)) · \(mine) из ваших списков" : titlesText(items.count)
    }

    private func titlesText(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        let word = (m10 == 1 && m100 != 11) ? "тайтл" : ((2...4).contains(m10) && !(12...14).contains(m100)) ? "тайтла" : "тайтлов"
        return "\(n) \(word)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.days.isEmpty { dayStrip }
            if model.days.isEmpty {
                placeholder
            } else {
                TabView(selection: $selected) {
                    ForEach(model.days) { day in
                        page(day).tag(day.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
        .background(AppBackground())
        .navigationTitle("Календарь")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    NotificationSettingsView()
                } label: {
                    Image(systemName: notif.enabled ? "bell.fill" : "bell")
                }
                .tint(.primary)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Показывать", selection: $filterRaw) {
                        ForEach(CalendarFilter.allCases) { f in
                            Label(f.title, systemImage: f.icon).tag(f.rawValue)
                        }
                    }
                } label: {
                    Image(systemName: filter == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
                .tint(.primary)
            }
        }
        .task {
            model.restore()
            pickInitialDay()
            await model.load()
            pickInitialDay()
        }
        .task { if rates.statuses.isEmpty { await rates.refresh() } }
    }

    /// Сегодняшний день, если он есть в расписании, иначе ближайший.
    private func pickInitialDay() {
        guard !model.days.contains(where: { $0.id == selected }) else { return }
        let today = Calendar.current.startOfDay(for: Date())
        selected = model.days.first(where: { $0.id >= today })?.id ?? model.days.first?.id ?? today
    }

    // MARK: Полоса дней

    private var dayStrip: some View {
        ScrollViewReader { proxy in
            HScroll {
                HStack(spacing: 8) {
                    ForEach(model.days) { day in
                        let on = day.id == selected
                        let isToday = Calendar.current.isDateInToday(day.id)
                        Button {
                            withAppAnimation(.snappy) { selected = day.id }
                        } label: {
                            VStack(spacing: 2) {
                                Text(Self.weekdayShort.string(from: day.id).capitalized)
                                    .font(.caption.weight(.semibold))
                                    .opacity(on ? 1 : 0.7)
                                Text(Self.dayNumber.string(from: day.id))
                                    .font(.title3.weight(.heavy))
                                Circle()
                                    .fill(hasMine(day) ? (on ? Color.white : Theme.accent) : Color.clear)
                                    .frame(width: 5, height: 5)
                            }
                            .frame(width: 52, height: 72)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(on ? Theme.accent : Theme.card, in: Capsule())
                            .overlay { if isToday && !on { Capsule().strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5) } }
                        }
                        .buttonStyle(.plain)
                        .id(day.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .onChange(of: selected) { _, new in
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
    }

    // MARK: Страница дня

    private let cols = [GridItem(.adaptive(minimum: 100), spacing: 12, alignment: .top)]

    private func page(_ day: CalendarModel.Day) -> some View {
        let items = visible(day)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(dayTitle(day.id)).font(.system(size: 28, weight: .heavy))
                    Spacer()
                    Text(countText(day, items)).font(.subheadline).foregroundStyle(.secondary)
                }
                if filter != .all {
                    Label(filter.title, systemImage: filter.icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                if items.isEmpty {
                    ContentUnavailableView(
                        filter == .all ? "В этот день ничего не выходит" : "Из ваших списков ничего не выходит",
                        systemImage: filter == .all ? "calendar" : "bookmark.slash",
                        description: filter == .all ? nil : Text("Выберите «Все тайтлы» в меню справа сверху, чтобы увидеть всё расписание.")
                    )
                    .padding(.top, 30)
                } else {
                    let nextID = Calendar.current.isDateInToday(day.id) ? slots(items).first(where: { ($0.date ?? .distantPast) > Date() })?.id : nil
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(slots(items).enumerated()), id: \.element.id) { index, slot in
                            slotRow(slot, isNext: slot.id == nextID)
                                .appearTransition(index)
                        }
                    }
                }
                if let message = model.error {
                    ErrorBanner(message: message) { Task { await model.load() } }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 110)
        }
        .refreshable { await model.load() }
    }

    private struct Slot: Identifiable {
        let id: String
        let time: String
        let date: Date?
        let items: [CalendarItem]
    }

    /// Серии одного дня по времени выхода: в одно время несколько тайтлов вместе.
    private func slots(_ items: [CalendarItem]) -> [Slot] {
        let sorted = items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        var result: [Slot] = []
        for item in sorted {
            let time = item.date.map { Self.timeFormat.string(from: $0) } ?? "—"
            if let i = result.firstIndex(where: { $0.time == time }) {
                result[i] = Slot(id: time, time: time, date: result[i].date, items: result[i].items + [item])
            } else {
                result.append(Slot(id: time, time: time, date: item.date, items: [item]))
            }
        }
        return result
    }

    private func hasMine(_ day: CalendarModel.Day) -> Bool {
        day.items.contains { rates.status(RateStore.key(.anime, $0.anime.id)) != nil }
    }

    private func slotRow(_ slot: Slot, isNext: Bool) -> some View {
        let aired = (slot.date ?? .distantFuture) < Date()
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(slot.time)
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(isNext ? Theme.accent : (aired ? Color.secondary : Color.primary))
                if isNext {
                    Text("СЛЕДУЮЩАЯ").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.accent)
                } else if aired {
                    Text("ВЫШЛА").font(.system(size: 9, weight: .heavy)).foregroundStyle(.green)
                }
            }
            .frame(width: 58, alignment: .trailing)
            .padding(.top, 8)
            VStack(spacing: 10) {
                ForEach(slot.items) { item in
                    NavigationLink {
                        TitleView(ref: MediaRef(id: item.anime.id, kind: .anime))
                    } label: {
                        card(item, aired: aired, isNext: isNext)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    private func card(_ item: CalendarItem, aired: Bool, isNext: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(urls: item.anime.thumbCandidates, radius: 14, rateKey: RateStore.key(.anime, item.anime.id))
                .frame(width: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.anime.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let sub = item.anime.subtitleText {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack {
                    if let n = item.nextEpisode {
                        Text(aired ? "Эп \(n) · вышла" : "Эп \(n)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(aired ? Color.green : Theme.accent)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background((aired ? Color.green : Theme.accent).opacity(0.16), in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if let score = item.anime.score, let v = Double(score), v > 0 {
                        Label(score, systemImage: "star.fill")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.yellow)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 96)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { if isNext { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.5) } }
        .opacity(aired ? 0.78 : 1)
    }

    @ViewBuilder
    private var placeholder: some View {
        if model.loading {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            Spacer()
        } else if let message = model.error {
            ErrorBanner(message: message) { Task { await model.load() } }.padding(20)
            Spacer()
        } else {
            ContentUnavailableView("Расписание пусто", systemImage: "calendar").padding(.top, 60)
            Spacer()
        }
    }
}
