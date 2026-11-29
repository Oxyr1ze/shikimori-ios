import SwiftUI

/// Фильтр экрана «Списки»: действует только на этом экране и сбрасывается при смене раздела.
struct ListFilter: Equatable {
    var kind: String?
    var year: String?
    /// 0 — любая, 1 — есть оценка, 2 — без оценки
    var scored = 0
    var notesOnly = false

    var isActive: Bool { kind != nil || year != nil || scored != 0 || notesOnly }

    func matches(_ entry: RateEntry) -> Bool {
        guard let media = entry.media else { return false }
        if let kind, media.kind != kind { return false }
        if let year, media.yearText != year { return false }
        let score = entry.score ?? 0
        if scored == 1 && score <= 0 { return false }
        if scored == 2 && score > 0 { return false }
        if notesOnly && (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return true
    }
}

/// Окно редактирования заметки к записи списка.
struct NoteEditor: View {
    @Binding var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .focused($focused)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .scrollContentBackground(.hidden)
                .background(AppBackground())
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Ваша заметка: впечатления, где остановились, что понравилось…")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 17)
                            .padding(.top, 16)
                            .allowsHitTesting(false)
                    }
                }
                .navigationTitle("Заметка")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Отмена") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Сохранить") {
                            onSave(text.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}
