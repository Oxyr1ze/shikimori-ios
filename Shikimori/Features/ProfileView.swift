import SwiftUI

/// Свой профиль выглядит так же, как чужие, шестерёнка настроек в правом верхнем углу.
struct ProfileView: View {
    @EnvironmentObject var auth: AuthManager
    @State private var confirmLogout = false

    var body: some View {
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
            // Окно привязано к невидимой подложке с обычным цветом: так «Отмена» не синяя
            .background {
                Color.clear
                    .tint(.primary)
                    .alert("Выйти из аккаунта?", isPresented: $confirmLogout) {
                        Button("Отмена", role: .cancel) {}
                            .tint(.primary)
                        Button("Выйти", role: .destructive) { auth.logout() }
                    }
            }
        }
    }
}

private struct OwnProfileBody: View {
    @StateObject private var model: UserModel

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
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}
