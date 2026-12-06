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
        .navigationTitle("Напоминания")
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: notif.enabled ? "bell.badge.fill" : "bell.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [Color(red: 1, green: 0.48, blue: 0.42), Color(red: 0.75, green: 0.22, blue: 0.17)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                Text("Напоминания о сериях")
                    .font(.title3.weight(.heavy))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { notif.enabled },
                    set: { on in Task { _ = await notif.setEnabled(on) } }
                ))
                .labelsHidden()
                .tint(.green)
            }
            Text("Когда выйдет новая серия тайтла из вашего списка, на телефон придёт уведомление.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Из каких списков")
            FlowLayout(spacing: 8) {
                ForEach(Self.statusOptions, id: \.self) { raw in
                    let on = notif.statuses.contains(raw)
                    Button {
                        toggle(raw)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: on ? "checkmark" : "plus")
                                .font(.system(size: 13, weight: .heavy))
                            Text(RateStatus.title(for: raw)).font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(on ? Theme.accent : Color.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(on ? Theme.accent.opacity(0.2) : Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().stroke(on ? Theme.accent : Color.primary.opacity(0.1), lineWidth: 1))
                    }
                    .buttonStyle(.pressable)
                    .sensoryFeedback(.selection, trigger: on)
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

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.bold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 4)
    }

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(title)
            content()
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
