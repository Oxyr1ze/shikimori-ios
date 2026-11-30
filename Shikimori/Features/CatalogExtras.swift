import SwiftUI

/// Размер карточек в каталоге.
enum CardSize: Int, CaseIterable, Identifiable {
    case small, medium, large
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .small: return "Мелкие"
        case .medium: return "Средние"
        case .large: return "Крупные"
        }
    }
    var icon: String {
        switch self {
        case .small: return "square.grid.3x3"
        case .medium: return "square.grid.2x2"
        case .large: return "rectangle.grid.1x2"
        }
    }
    /// Минимальная ширина карточки: в вертикальном положении получается 3, 2 и 1–2 колонки.
    var minWidth: CGFloat {
        switch self {
        case .small: return 105
        case .medium: return 150
        case .large: return 220
        }
    }
}

/// Сохранённый набор фильтров каталога (отдельно для аниме, манги и ранобэ).
struct SavedFilterSet: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var kind: String
    var filters: CatalogFilters
}

@MainActor
final class SavedFilterStore: ObservableObject {
    @Published private(set) var sets: [SavedFilterSet] = []
    private let key = "catalog.savedSets.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([SavedFilterSet].self, from: data) {
            sets = list
        }
    }

    func sets(for kind: MediaKind) -> [SavedFilterSet] { sets.filter { $0.kind == kind.rawValue } }

    func add(name: String, kind: MediaKind, filters: CatalogFilters) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        sets.append(SavedFilterSet(name: clean.isEmpty ? "Набор \(sets(for: kind).count + 1)" : clean,
                                   kind: kind.rawValue, filters: filters))
        save()
    }

    func remove(_ set: SavedFilterSet) {
        sets.removeAll { $0.id == set.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sets) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Окно «Наборы фильтров»: применить сохранённый набор, сохранить текущий, удалить ненужный.
struct SavedFiltersView: View {
    let kind: MediaKind
    @Binding var filters: CatalogFilters
    @ObservedObject var store: SavedFilterStore
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newName = ""
                        naming = true
                    } label: {
                        Label("Сохранить текущие фильтры", systemImage: "plus.circle.fill")
                    }
                    .disabled(filters.isEmpty)
                } footer: {
                    if filters.isEmpty { Text("Сначала выберите фильтры или сортировку в каталоге.") }
                }

                let list = store.sets(for: kind)
                Section("Мои наборы · \(kind.title)") {
                    if list.isEmpty {
                        Text("Пока нет сохранённых наборов").foregroundStyle(.secondary)
                    }
                    ForEach(list) { set in
                        Button {
                            filters = set.filters
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(set.name).foregroundStyle(.primary)
                                    Text("Пунктов: \(set.filters.count)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if set.filters == filters {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { store.remove(set) } label: { Label("Удалить", systemImage: "trash") }
                        }
                    }
                }
            }
            .navigationTitle("Наборы фильтров")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
            .alert("Название набора", isPresented: $naming) {
                TextField("Например, Романтика 2020-х", text: $newName)
                Button("Сохранить") { store.add(name: newName, kind: kind, filters: filters) }
                Button("Отмена", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }
}
