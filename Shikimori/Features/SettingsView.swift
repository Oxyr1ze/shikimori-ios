import SwiftUI

/// Настройки приложения: тема, уведомления, кэш, сведения о версии.
struct SettingsView: View {
    @AppStorage("app.theme") private var theme = 0
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue
    @EnvironmentObject private var auth: AuthManager
    @State private var confirmLogout = false
    @ObservedObject private var notif = EpisodeNotifications.shared
    @State private var cacheBytes: Int?
    @State private var confirmClear = false
    @State private var cleared = false
    @State private var showDiagnostics = false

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

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                section("Внешний вид") {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("Тема", selection: $theme) {
                            Text("Как в системе").tag(0)
                            Text("Светлая").tag(1)
                            Text("Тёмная").tag(2)
                        }
                        .pickerStyle(.segmented)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Размер карточек в списках тайтлов").font(.subheadline)
                            Picker("Размер карточек", selection: $cardSizeRaw) {
                                ForEach(CardSize.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                }

                section("Уведомления") {
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        row(icon: notif.enabled ? "bell.badge.fill" : "bell.fill",
                            title: "Напоминания о сериях",
                            detail: notif.enabled ? "Включены" : "Выключены")
                    }
                    .buttonStyle(.plain)
                }

                section("Данные") {
                    VStack(spacing: 12) {
                        HStack {
                            Label("Сохранённые картинки", systemImage: "photo.stack").font(.subheadline)
                            Spacer()
                            Text(cacheText).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Label(cleared ? "Кэш очищен" : "Очистить кэш картинок", systemImage: cleared ? "checkmark" : "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .disabled(cleared)
                        Text("Списки, профиль и другие данные не удаляются. Картинки скачаются заново, когда понадобятся.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                section("Аккаунт") {
                    Button(role: .destructive) { confirmLogout = true } label: {
                        Label("Выйти из аккаунта", systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }

                section("О приложении") {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Версия").font(.subheadline)
                            Spacer()
                            Text(version).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                        Divider()
                        Button { showDiagnostics = true } label: {
                            row(icon: "stethoscope", title: "Диагностика API", detail: nil)
                        }
                        .buttonStyle(.plain)
                        Divider()
                        Link(destination: URL(string: "https://shikimori.io")!) {
                            row(icon: "safari", title: "Открыть shikimori.io", detail: nil)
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
                    cleared = true
                    await refreshSize()
                }
            }
        }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) { auth.logout() }
        }
        .sheet(isPresented: $showDiagnostics) { ApiCheckView() }
    }

    private func refreshSize() async {
        cacheBytes = await Task.detached(priority: .utility) { ImageCache.diskSize() }.value
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)
            content()
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func row(icon: String, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .frame(width: 28, height: 28)
                .background(Theme.accent.opacity(0.14), in: Circle())
                .foregroundStyle(Theme.accent)
            Text(title).font(.subheadline).foregroundStyle(.primary)
            Spacer()
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}
