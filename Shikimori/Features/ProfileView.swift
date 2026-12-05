import SwiftUI

/// Свой профиль выглядит так же, как чужие, шестерёнка настроек в правом верхнем углу.
struct ProfileView: View {
    @EnvironmentObject var auth: AuthManager
    @State private var confirmLogout = false

    var body: some View {
        if !auth.isAuthorized {
            GuestPrompt(icon: "person.fill", title: "Профиль",
                        text: "Войдите в аккаунт Shikimori, чтобы увидеть свой профиль, статистику, историю и избранное.",
                        showSettings: true)
        } else {
            profile
        }
    }

    private var profile: some View {
        NavigationStack {
            Group {
                if let user = auth.user {
                    OwnProfileBody(user: user)
                } else {
                    ProgressView()
                }
            }
            .background(AppBackground())
            .navigationTitle("Профиль")
            .toolbar {
                // Обе кнопки в одной стеклянной капсуле справа
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { confirmLogout = true } label: {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                    }
                    .tint(.primary)
                    .accessibilityLabel("Выйти из аккаунта")
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .tint(.primary)
                    .accessibilityLabel("Настройки")
                }
            }
            .navigationDestination(for: MediaRef.self) { TitleView(ref: $0) }
            .alert("Выйти из аккаунта?", isPresented: $confirmLogout) {
                Button("Отмена", role: .cancel) {}
                Button("Выйти", role: .destructive) { auth.logout() }
            }
        }
    }
}

private struct OwnProfileBody: View {
    @StateObject private var model: UserModel

    @State private var scrollY: CGFloat = 0

    init(user: ShikiUser) {
        _model = StateObject(wrappedValue: UserModel(user: user))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                UserContent(model: model)
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, new in
            scrollY = max(0, new)
        }
        .background(alignment: .top) { ProfileBackdrop(avatarURL: model.user.avatarURL, scrollY: scrollY) }
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}
