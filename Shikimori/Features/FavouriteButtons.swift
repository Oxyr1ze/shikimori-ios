import SwiftUI

/// Сердечко «в избранное» для тайтла и персонажа: значок в панели сверху, меняется сразу, при ошибке возвращается назад.
struct FavouriteButton: View {
    let linkedType: String
    let id: Int
    let initial: Bool?

    @State private var on = false
    @State private var busy = false
    @State private var taps = 0
    @State private var message: String?

    var body: some View {
        Button {
            Task { await toggle() }
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .foregroundStyle(on ? Theme.accent : Color.primary)
                .symbolEffect(.bounce, value: on)
        }
        .disabled(busy)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(on ? "Убрать из избранного" : "Добавить в избранное")
        .onChange(of: initial, initial: true) { _, value in
            if !busy { on = value ?? false }
        }
        .alert("Избранное", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func toggle() async {
        let target = !on
        on = target
        taps += 1
        busy = true
        let error = await AuthManager.shared.setFavourite(target, linkedType: linkedType, id: id)
        if let error {
            on = !target
            message = error
        }
        busy = false
    }
}

/// Избранное для человека: у людей на сайте несколько видов (сэйю, мангака, режиссёр), поэтому это меню с отметками.
struct PersonFavouriteMenu: View {
    let id: Int
    let detail: PersonDetail?

    @State private var flags: [String: Bool] = [:]
    @State private var busy = false
    @State private var taps = 0
    @State private var message: String?

    private struct Option: Identifiable {
        let kind: String
        let title: String
        var id: String { kind }
    }

    private var options: [Option] {
        var list: [Option] = []
        if detail?.seyu?.value == true { list.append(Option(kind: "seyu", title: "Сэйю")) }
        if detail?.mangaka?.value == true { list.append(Option(kind: "mangaka", title: "Мангака")) }
        if detail?.producer?.value == true { list.append(Option(kind: "producer", title: "Режиссёр")) }
        if list.isEmpty { list.append(Option(kind: "person", title: "Человек")) }
        return list
    }

    private var anyOn: Bool { options.contains { flags[$0.kind] == true } }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    Task { await toggle(option) }
                } label: {
                    if flags[option.kind] == true {
                        Label("Убрать: \(option.title)", systemImage: "heart.slash")
                    } else {
                        Label("В избранное: \(option.title)", systemImage: "heart")
                    }
                }
            }
        } label: {
            Image(systemName: anyOn ? "heart.fill" : "heart")
                .foregroundStyle(anyOn ? Theme.accent : Color.primary)
        }
        .disabled(busy || detail == nil)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .onChange(of: detail?.id, initial: true) { _, _ in read(detail) }
        .alert("Избранное", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func read(_ d: PersonDetail?) {
        guard let d else { return }
        flags = [
            "seyu": d.seyuFavoured?.value ?? false,
            "mangaka": d.mangakaFavoured?.value ?? false,
            "producer": d.producerFavoured?.value ?? false,
            "person": d.personFavoured?.value ?? false
        ]
    }

    private func toggle(_ option: PersonFavouriteMenu.Option) async {
        let target = !(flags[option.kind] ?? false)
        taps += 1
        busy = true
        let error = await AuthManager.shared.setFavourite(target, linkedType: "Person", id: id, kind: option.kind)
        if let error {
            message = error
        } else {
            flags[option.kind] = target
            // сайт мог убрать сразу все виды: перечитываем отметки
            if !target, let fresh = try? await AuthManager.shared.person(id: id) { read(fresh) }
        }
        busy = false
    }
}
