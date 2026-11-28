import SwiftUI

/// Настройка напоминаний о выходе серий.
struct NotificationSettingsView: View {
    @ObservedObject private var notif = EpisodeNotifications.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var testSent = false

    private static let leadOptions: [(minutes: Int, title: String)] = [
        (0, "Когда выйдет"), (15, "За 15 минут"), (60, "За час")
    ]
    private static let statusOptions = ["watching", "planned", "rewatching"]
    private static let rowTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let rowDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EE, d MMM"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerCard
                if notif.permission == .denied { deniedCard }
                if notif.enabled && notif.isAuthorized {
                    listsCard
                    leadCard
                    upcomingCard
                    testButton
                }
                footnote
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Уведомления")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await notif.refreshPermission()
            if notif.enabled { await notif.reschedule() }
        }
        .onChange(of: scenePhase) { _, phase in
            // вернулись из настроек iOS: перепроверяем разрешение
            if phase == .active { Task { await notif.refreshPermission() } }
        }
    }

    // MARK: Блоки

    private var headerCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.16)).frame(width: 76, height: 76)
                Image(systemName: notif.enabled ? "bell.badge.fill" : "bell.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.accent)
                    .symbolRenderingMode(.hierarchical)
            }
            Text("Напоминания о сериях")
                .font(.title3.weight(.bold))
            Text("Когда выйдет новая серия тайтла из вашего списка, на телефон придёт уведомление.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Toggle(isOn: Binding(
                get: { notif.enabled },
                set: { on in Task { _ = await notif.setEnabled(on) } }
            )) {
                Text("Включить").font(.body.weight(.semibold))
            }
            .tint(Theme.accent)
            .padding(.top, 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var deniedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Уведомления выключены в iOS", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Разрешите их для Shikimori в настройках телефона: Настройки → Уведомления → Shikimori.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Text("Открыть настройки").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var listsCard: some View {
        card(title: "Из каких списков") {
            VStack(spacing: 0) {
                ForEach(Array(Self.statusOptions.enumerated()), id: \.element) { idx, raw in
                    if idx > 0 { Divider().padding(.leading, 44) }
                    Button {
                        toggle(raw)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: rateGlyph(raw))
                                .font(.footnote.weight(.bold))
                                .frame(width: 28, height: 28)
                                .background(Theme.accent.opacity(0.14), in: Circle())
                                .foregroundStyle(Theme.accent)
                            Text(RateStatus.title(for: raw)).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: notif.statuses.contains(raw) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(notif.statuses.contains(raw) ? Theme.accent : Color.secondary.opacity(0.5))
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var leadCard: some View {
        card(title: "Когда напомнить") {
            Picker("Когда напомнить", selection: Binding(
                get: { notif.leadMinutes },
                set: { value in
                    notif.leadMinutes = value
                    Task { await notif.reschedule(force: true) }
                }
            )) {
                ForEach(Self.leadOptions, id: \.minutes) { Text($0.title).tag($0.minutes) }
            }
            .pickerStyle(.segmented)
        }
    }

    private var upcomingCard: some View {
        card(title: notif.planned.isEmpty ? "Ближайшие серии" : "Ближайшие серии · \(notif.planned.count)") {
            if notif.planned.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: notif.working ? "hourglass" : "moon.zzz")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(notif.working ? "Составляю расписание…" : "Пока ничего нет. На этой неделе у тайтлов из выбранных списков нет новых серий.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(notif.planned.prefix(12).enumerated()), id: \.element.id) { idx, p in
                        if idx > 0 { Divider().padding(.leading, 56) }
                        NavigationLink {
                            TitleView(ref: MediaRef(id: p.media.id, kind: .anime))
                        } label: {
                            row(p)
                        }
                        .buttonStyle(.plain)
                    }
                    if notif.planned.count > 12 {
                        Text("и ещё \(notif.planned.count - 12)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 10)
                    }
                }
            }
        }
    }

    private var testButton: some View {
        Button {
            testSent = true
            Task {
                await notif.sendTest()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                testSent = false
            }
        } label: {
            Label(testSent ? "Придёт через 5 секунд…" : "Отправить пробное уведомление", systemImage: "paperplane.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .disabled(testSent)
    }

    private var footnote: some View {
        Text("Время берётся из расписания сайта: это выход серии в эфир, субтитры и озвучка могут появиться позже. Расписание обновляется при открытии приложения и охватывает ближайшие дни, поэтому заходите в приложение хотя бы раз в несколько дней.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
    }

    // MARK: Детали

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)
            content()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func row(_ p: PlannedEpisode) -> some View {
        HStack(spacing: 12) {
            PosterView(urls: p.media.thumbCandidates, radius: 8)
                .frame(width: 40, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.media.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(whenText(p))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func whenText(_ p: PlannedEpisode) -> String {
        let cal = Calendar.current
        let day: String
        if cal.isDateInToday(p.air) { day = "сегодня" }
        else if cal.isDateInTomorrow(p.air) { day = "завтра" }
        else { day = Self.rowDay.string(from: p.air) }
        let ep = p.episode.map { "Эп \($0) · " } ?? ""
        return "\(ep)\(day), \(Self.rowTime.string(from: p.air))"
    }

    private func toggle(_ raw: String) {
        if notif.statuses.contains(raw) {
            // хотя бы один список должен остаться выбранным
            guard notif.statuses.count > 1 else { return }
            notif.statuses.remove(raw)
        } else {
            notif.statuses.insert(raw)
        }
        Task { await notif.reschedule(force: true) }
    }
}
