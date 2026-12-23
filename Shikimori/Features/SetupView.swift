import SwiftUI

/// Первый запуск: вводим данные своего OAuth-приложения и входим по коду. Три шага в карточках.
struct SetupView: View {
    @EnvironmentObject var auth: AuthManager
    @Environment(\.openURL) private var openURL
    @State private var clientID = Keychain.get("client_id")
    @State private var secret = Keychain.get("client_secret")
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var helpOpen = false
    @State private var legacyOpen = false
    @State private var diagOpen = false
    @State private var pageOpened = false

    private var haveClient: Bool { !clientID.isEmpty && !secret.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                // Основной способ: только Client ID и вход через браузер (без секрета и копирования кода)
                stepCard(1, "Приложение на сайте", done: !clientID.isEmpty) {
                    field("Client ID", text: $clientID, secure: false)
                    helpBlock
                }

                stepCard(2, "Вход", done: false) {
                    Text("Откроется страница Shikimori. Войдите и нажмите «Разрешить»: приложение само получит доступ.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        Task { await browserSignIn() }
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Label("Войти через Shikimori", systemImage: "person.badge.key.fill")
                                .font(.headline).frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.red)
                        .padding(.horizontal, 4)
                }

                Button {
                    diagOpen = true
                } label: {
                    Label("Не получается войти? Проверка входа", systemImage: "stethoscope")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                // Запасной способ: приложение с секретом и ручной ввод кода
                DisclosureGroup(isExpanded: $legacyOpen) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Если вход через браузер не работает: данные обычного (конфиденциального) приложения и код со страницы сайта.")
                            .font(.footnote).foregroundStyle(.secondary)
                        field("Client Secret", text: $secret, secure: true)
                        Button {
                            auth.saveClient(id: clientID, secret: secret)
                            if let url = auth.authorizeURL() { pageOpened = true; openURL(url) }
                        } label: {
                            Label(pageOpened ? "Страница открыта. Открыть ещё раз" : "Открыть страницу входа", systemImage: "safari")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .disabled(!haveClient)
                        field("Код со страницы Shikimori", text: $code, secure: false)
                        Button {
                            Task { await signIn() }
                        } label: {
                            Text("Войти с кодом").font(.headline).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .disabled(code.isEmpty || busy)
                    }
                    .padding(.top, 10)
                } label: {
                    Label("Запасной способ", systemImage: "key.horizontal")
                        .font(.subheadline.weight(.semibold))
                }
                .tint(.secondary)
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .padding(20)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .sheet(isPresented: $diagOpen) { LoginProbeView(clientID: clientID) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.6)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            Text("Вход").font(.system(size: 40, weight: .heavy))
            Text("Войдите в свой аккаунт Shikimori. Данные приложения хранятся только в защищённом хранилище вашего iPhone.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }

    /// Карточка шага: номер (галочка, когда шаг выполнен), заголовок и содержимое.
    private func stepCard<Content: View>(_ n: Int, _ title: String, done: Bool,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(done ? Color.green : Theme.accent.opacity(0.9))
                    if done {
                        Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                    } else {
                        Text("\(n)").font(.footnote.weight(.bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 26, height: 26)
                Text(title).font(.headline)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Подсказка: где взять Client ID и Client Secret.
    private var helpBlock: some View {
        DisclosureGroup(isExpanded: $helpOpen) {
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Откройте страницу приложений Shikimori и войдите.\n2. Создайте новое приложение. Если в форме есть пункт «Конфиденциальное» (Confidential), снимите галочку: приложение должно быть публичным.\n3. В поле Redirect URI впишите: shikimori://oauth\n4. Отметьте права: user_rates, comments, topics.\n5. Сохраните и скопируйте Client ID (копируйте и вставляйте, не печатайте вручную). Секрет для этого способа не нужен.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    if let url = URL(string: "\(ShikiConfig.host)/oauth/applications") { openURL(url) }
                } label: {
                    Label("Открыть страницу приложений", systemImage: "arrow.up.right.square")
                        .font(.footnote.weight(.semibold))
                }
            }
            .padding(.top, 6)
        } label: {
            Label("Где взять Client ID?", systemImage: "questionmark.circle")
                .font(.footnote.weight(.semibold))
        }
        .tint(.secondary)
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Group {
                    if secure { SecureField("Вставьте сюда", text: text) } else { TextField("Вставьте сюда", text: text) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.none)
                Button {
                    if let s = UIPasteboard.general.string { text.wrappedValue = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                } label: {
                    Label("Вставить", systemImage: "doc.on.clipboard")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .accessibilityLabel("Вставить из буфера")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func browserSignIn() async {
        busy = true
        error = nil
        do {
            try await auth.browserLogin(clientID: clientID)
        } catch ShikiError.cancelled {
            // закрыли окно или нажали «Запретить»: сообщение не нужно
        } catch {
            var text = error.localizedDescription
            if text.contains("invalid_client") {
                text += "\n\nПохоже, приложение на сайте создано как «конфиденциальное». Создайте публичное (без галочки «Конфиденциальное») с адресом возврата shikimori://oauth или воспользуйтесь запасным способом."
            } else if text.contains("redirect") {
                text += "\n\nПроверьте, что в приложении на сайте указан Redirect URI: shikimori://oauth"
            }
            self.error = text
        }
        busy = false
    }

    private func signIn() async {
        busy = true
        error = nil
        auth.saveClient(id: clientID, secret: secret)
        do {
            try await auth.login(code: code)
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}


/// Экран для гостя на вкладках, которым нужен аккаунт (Списки, Профиль).
struct GuestPrompt: View {
    let icon: String
    let title: String
    let text: String
    var showSettings = false
    @EnvironmentObject private var auth: AuthManager

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 84, height: 84)
                    .background(Theme.card, in: Circle())
                Text(title).font(.title2.weight(.bold))
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                    auth.showLogin = true
                } label: {
                    Text("Войти в аккаунт").font(.headline).frame(maxWidth: 260)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.top, 6)
                Spacer()
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .background(AppBackground())
            .navigationTitle(title)
            .toolbar {
                if showSettings {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                            .tint(.primary)
                            .accessibilityLabel("Настройки")
                    }
                }
            }
        }
    }
}


/// Проверка входа: открывает страницу входа в пяти вариантах и показывает, что ответил сайт.
struct LoginProbeView: View {
    let clientID: String
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var results: [Int: String] = [:]
    @State private var running: Int?

    private var report: String {
        AuthManager.LoginProbe.allCases.map { "\($0.title)\n  → \(results[$0.rawValue] ?? "не проверялось")" }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Нажимайте варианты по очереди. Откроется страница входа. Если там ошибка, просто закройте окно кнопкой «Отмена»; если там кнопка «Разрешить», нажмите её. Результат появится под вариантом. В конце нажмите «Отправить отчёт» и пришлите мне.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(AuthManager.LoginProbe.allCases) { v in
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                Task {
                                    running = v.rawValue
                                    results[v.rawValue] = await auth.probeLogin(clientID: clientID, v)
                                    running = nil
                                }
                            } label: {
                                HStack {
                                    if running == v.rawValue { ProgressView() }
                                    Text(v.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                            .disabled(running != nil)
                            if let r = results[v.rawValue] {
                                Text(r).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    ShareLink(item: "Проверка входа:\n" + report) {
                        Label("Отправить отчёт", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
                .padding(20)
            }
            .background(AppBackground())
            .navigationTitle("Проверка входа")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } } }
        }
    }
}
