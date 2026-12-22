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
    @State private var pageOpened = false

    private var haveClient: Bool { !clientID.isEmpty && !secret.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                stepCard(1, "Данные приложения", done: haveClient) {
                    field("Client ID", text: $clientID, secure: false)
                    field("Client Secret", text: $secret, secure: true)
                    helpBlock
                }

                stepCard(2, "Страница входа", done: pageOpened) {
                    Text("Откроется сайт Shikimori. Войдите и разрешите доступ, затем скопируйте показанный код.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        auth.saveClient(id: clientID, secret: secret)
                        if let url = auth.authorizeURL() { pageOpened = true; openURL(url) }
                    } label: {
                        Label("Открыть страницу входа", systemImage: "safari").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .disabled(!haveClient)
                }

                stepCard(3, "Код и вход", done: false) {
                    field("Код со страницы Shikimori", text: $code, secure: false)
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text("Войти").font(.headline).frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(code.isEmpty || busy)
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.red)
                        .padding(.horizontal, 4)
                }
            }
            .padding(20)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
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
                Text("1. Откройте страницу приложений Shikimori и войдите.\n2. Создайте приложение. В поле Redirect URI вставьте: urn:ietf:wg:oauth:2.0:oob\n3. Отметьте права: user_rates, comments, topics.\n4. Сохраните и скопируйте Client ID и Client Secret сюда (копируйте и вставляйте, не печатайте вручную).")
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
            Label("Где взять Client ID и Secret?", systemImage: "questionmark.circle")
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
