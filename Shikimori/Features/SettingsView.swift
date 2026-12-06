import SwiftUI

/// Настройки приложения: тема, размер карточек, уведомления, кэш, сведения о версии.
struct SettingsView: View {
    @AppStorage("app.theme") private var theme = 0
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    @ObservedObject private var notif = EpisodeNotifications.shared
    @State private var cacheBytes: Int?
    @State private var confirmClear = false
    @State private var cleared = false

    private static let cacheLimit = 500 * 1024 * 1024

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    private var cacheText: String {
        guard let cacheBytes else { return "считаю…" }
        if cacheBytes < 1024 * 1024 { return "меньше 1 МБ" }
        return ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file)
    }

    private var cacheFraction: Double {
        guard let cacheBytes else { return 0 }
        return min(1, max(0.02, Double(cacheBytes) / Double(Self.cacheLimit)))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                section("Внешний вид") {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Тема").font(.subheadline.weight(.bold))
                            HStack(spacing: 10) {
                                themeTile(0, "Как в системе", left: .light, right: .dark)
                                themeTile(1, "Светлая", left: .light, right: .light)
                                themeTile(2, "Тёмная", left: .dark, right: .dark)
                            }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Размер карточек тайтлов").font(.subheadline.weight(.bold))
                            HStack(spacing: 10) {
                                ForEach(CardSize.allCases) { sizeTile($0) }
                            }
                        }
                    }
                }

                section("Уведомления") {
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        row(icon: "bell.fill", colors: [Color(red: 1, green: 0.48, blue: 0.42), Color(red: 0.75, green: 0.22, blue: 0.17)],
                            title: "Напоминания о сериях",
                            detail: notif.enabled ? "Включены" : "Выключены",
                            detailColor: notif.enabled ? .green : .secondary)
                    }
                    .buttonStyle(.pressable)
                }

                section("Данные") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            icon("photo.stack.fill", colors: [Color(red: 0.69, green: 0.44, blue: 0.88), Color(red: 0.29, green: 0.16, blue: 0.5)])
                            Text("Сохранённые картинки").font(.subheadline.weight(.bold))
                            Spacer()
                            Text(cacheText).font(.subheadline.weight(.heavy)).contentTransition(.numericText())
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.1))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(red: 0.35, green: 0.66, blue: 0.9), Theme.accent], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: g.size.width * cacheFraction)
                            }
                        }
                        .frame(height: 8)
                        Text("Приложение хранит не больше 500 МБ: самые старые картинки удаляются при запуске.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Label(cleared ? "Кэш очищен" : "Очистить кэш картинок", systemImage: cleared ? "checkmark" : "trash")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .disabled(cleared)
                        Text("Списки, профиль и другие данные не удаляются. Картинки скачаются заново, когда понадобятся.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                section("О приложении") {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Text("シ")
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(LinearGradient(colors: [Color(red: 0.35, green: 0.66, blue: 0.9), Color(red: 0.16, green: 0.24, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                            Text("Версия").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(version).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                        Divider().padding(.leading, 44)
                        Link(destination: URL(string: "https://shikimori.io")!) {
                            row(icon: "safari.fill", colors: [Color(red: 0.3, green: 0.78, blue: 0.44), Color(red: 0.12, green: 0.42, blue: 0.23)],
                                title: "Открыть shikimori.io", detail: nil)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 44)
                        NavigationLink {
                            ImageDiagnosticsView()
                        } label: {
                            row(icon: "waveform.path.ecg", colors: [Color(red: 0.6, green: 0.63, blue: 0.69), Color(red: 0.29, green: 0.31, blue: 0.37)],
                                title: "Диагностика", detail: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Настройки")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshSize() }
        .confirmationDialog("Очистить кэш картинок?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) {
                Task {
                    await Task.detached(priority: .utility) { ImageCache.clearDisk() }.value
                    withAnimation(.smooth) { cleared = true }
                    await refreshSize()
                }
            }
        }
    }

    private func refreshSize() async {
        let bytes = await Task.detached(priority: .utility) { ImageCache.diskSize() }.value
        withAnimation(.smooth) { cacheBytes = bytes }
    }

    // MARK: Детали

    private enum Tone { case light, dark }

    private func themeTile(_ value: Int, _ title: String, left: Tone, right: Tone) -> some View {
        let selected = theme == value
        func half(_ tone: Tone) -> some View {
            let bg = tone == .light ? Color(red: 0.96, green: 0.96, blue: 0.97) : Color(red: 0.08, green: 0.09, blue: 0.11)
            let line = tone == .light ? Color(red: 0.78, green: 0.8, blue: 0.84) : Color(red: 0.23, green: 0.25, blue: 0.3)
            return VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(line).frame(height: 6)
                Capsule().fill(line).frame(width: 18, height: 6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5).padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(bg)
        }
        return Button {
            withAnimation(.smooth(duration: 0.25)) { theme = value }
        } label: {
            VStack(spacing: 8) {
                HStack(spacing: 0) { half(left); half(right) }
                    .frame(width: 56, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.18), lineWidth: 1))
                Text(title).font(.caption.weight(.bold)).foregroundStyle(.primary).multilineTextAlignment(.center)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(selected ? Theme.accent.opacity(0.16) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(selected ? Theme.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.pressable)
        .sensoryFeedback(.selection, trigger: theme)
    }

    private func sizeTile(_ size: CardSize) -> some View {
        let selected = cardSizeRaw == size.rawValue
        let cols = size == .small ? 3 : (size == .medium ? 2 : 1)
        let count = size == .small ? 9 : (size == .medium ? 4 : 2)
        return Button {
            withAnimation(.smooth(duration: 0.25)) { cardSizeRaw = size.rawValue }
        } label: {
            VStack(spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: cols), spacing: 3) {
                    ForEach(0..<count, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.primary.opacity(0.35))
                            .frame(height: size == .large ? 26 : (size == .medium ? 26 : 15))
                    }
                }
                .frame(width: 56, height: 56)
                Text(size.title).font(.caption.weight(.bold)).foregroundStyle(.primary)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(selected ? Theme.accent.opacity(0.16) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(selected ? Theme.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.pressable)
        .sensoryFeedback(.selection, trigger: cardSizeRaw)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)
            content()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private func icon(_ name: String, colors: [Color]) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
    }

    private func row(icon name: String, colors: [Color], title: String, detail: String?, detailColor: Color = .secondary) -> some View {
        HStack(spacing: 12) {
            icon(name, colors: colors)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if let detail { Text(detail).font(.caption.weight(.bold)).foregroundStyle(detailColor) }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}


/// Служебный экран: показывает, что отвечает сайт (для разработчика). Отчёт можно скопировать или отправить.
struct ImageDiagnosticsView: View {
    @State private var text = "Нажмите кнопку ниже."
    @State private var running = false
    @State private var progress = ""
    @State private var hasReport = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    start { await AppAudit.run { p in progress = p } }
                } label: {
                    Text(running ? "Идёт проверка… \(progress)" : "Полная проверка приложения")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(running)

                Button {
                    start { await AuthManager.shared.imageDiagnostics() }
                } label: {
                    Text("Только картинки избранного").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(running)

                if hasReport {
                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = text
                        } label: {
                            Label("Скопировать", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        ShareLink(item: text) {
                            Label("Отправить", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                }
                Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
            .padding(.bottom, 80)
        }
        .background(AppBackground())
        .navigationTitle("Диагностика")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func start(_ work: @escaping () async -> String) {
        running = true
        hasReport = false
        text = "Проверяю… Не закрывайте экран, это займёт до минуты."
        Task {
            let result = await work()
            text = result
            hasReport = true
            running = false
            progress = ""
        }
    }
}
