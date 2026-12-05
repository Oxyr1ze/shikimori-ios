import SwiftUI

/// Карточка человека или персонажа: круглое фото, имя и необязательная подпись.
struct PersonRow: View {
    let person: CastPerson
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Color(UIColor.tertiarySystemFill)
                .frame(width: 48, height: 48)
                .overlay { RemoteImage(urls: person.imageURLs, placeholder: "person.fill") }
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(person.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
    }
}

extension Array where Element == Role {
    /// Персонажи: сначала главные, потом второстепенные (порядок внутри как на сайте).
    var mainCharacters: [Role] { filter { $0.character != nil && $0.isMain } }
    var otherCharacters: [Role] { filter { $0.character != nil && !$0.isMain } }
    var allCharactersSorted: [Role] { mainCharacters + otherCharacters }
    /// Создатели по важности роли.
    var staffSorted: [Role] {
        filter { $0.person != nil }
            .enumerated()
            .sorted { ($0.element.staffRank, $0.offset) < ($1.element.staffRank, $1.offset) }
            .map(\.element)
    }
}

private let twoColumns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

/// Экран «Персонажи»: главные и второстепенные герои.
struct TitleCharactersScreen: View {
    let roles: [Role]

    private let cols = [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)]

    private func grid(_ list: [Role]) -> some View {
        LazyVGrid(columns: cols, spacing: 16) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, role in
                if let c = role.character {
                    NavigationLink { CharacterView(id: c.id) } label: { CastAvatar(person: c, size: 88) }
                        .buttonStyle(.pressable)
                        .appearTransition(i % 12)
                }
            }
        }
    }

    var body: some View {
        let main = roles.mainCharacters
        let other = roles.otherCharacters
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !main.isEmpty {
                    Text(other.isEmpty ? "Персонажи" : "Главные герои").font(.title3.weight(.bold))
                    grid(main)
                }
                if !other.isEmpty {
                    Text(main.isEmpty ? "Персонажи" : "Второстепенные герои").font(.title3.weight(.bold))
                    grid(other)
                }
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Персонажи")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Экран «Создатели».
struct TitleStaffScreen: View {
    let roles: [Role]

    var body: some View {
        ScrollView {
            let staff = roles.staffSorted
            LazyVStack(spacing: 0) {
                ForEach(Array(staff.enumerated()), id: \.offset) { i, role in
                    if let p = role.person {
                        NavigationLink { PersonView(id: p.id) } label: {
                            PersonRow(person: p, subtitle: role.staffRolesText)
                        }
                        .buttonStyle(.plain)
                        if i < staff.count - 1 { Divider().padding(.leading, 72) }
                    }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(20)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Создатели")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Экран «Похожее»: сетка как в каталоге, оценка справа сверху.
struct SimilarScreen: View {
    let items: [Media]
    let kind: MediaKind
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue

    var body: some View {
        let cols = [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 12)]
        ScrollView {
            LazyVGrid(columns: cols, alignment: .leading, spacing: 16) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink { TitleView(ref: MediaRef(id: item.id, kind: kind)) } label: {
                        TitleCard(media: item, kind: kind)
                    }
                    .buttonStyle(.pressable)
                    .appearTransition(index % 12)
                }
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .background(AppBackground())
        .navigationTitle("Похожее")
        .navigationBarTitleDisplayMode(.inline)
    }
}
