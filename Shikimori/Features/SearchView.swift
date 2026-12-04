import SwiftUI

struct SearchView: View {
    @State private var text = ""
    @State private var kind: MediaKind = .anime
    @State private var results: [Media] = []
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?
    @AppStorage("search.recent") private var recentRaw = ""

    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if query.count < 2 {
                        idle
                    } else {
                        if !results.isEmpty {
                            Text("Найдено: \(results.count)")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(results) { item in
                            NavigationLink(value: MediaRef(id: item.id, kind: kind)) {
                                row(item)
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(TapGesture().onEnded { saveRecent(query) })
                        }
                        if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                        if let error {
                            ErrorBanner(message: error) { Task { await search(immediately: true) } }
                        }
                        if searched && !loading && error == nil && results.isEmpty {
                            ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass",
                                                   description: Text("Попробуйте другое название или другой раздел"))
                                .padding(.top, 20)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(alignment: .top) { ScreenGlow() }
            .background(AppBackground())
            .navigationTitle("Поиск")
            .navigationDestination(for: MediaRef.self) { TitleView(ref: $0) }
            .searchable(text: $text, prompt: "Аниме, манга, ранобэ")
            .searchScopes($kind) {
                ForEach(MediaKind.allCases) { Text($0.title).tag($0) }
            }
            .onSubmit(of: .search) { saveRecent(query) }
            .task(id: "\(text)|\(kind.rawValue)") { await search() }
        }
    }

    // MARK: Пустой экран: недавние запросы и подсказка

    @ViewBuilder private var idle: some View {
        if !recent.isEmpty {
            HStack {
                Text("Недавние запросы").font(.title3.weight(.bold))
                Spacer()
                Button("Очистить") { recentRaw = "" }
                    .font(.subheadline.weight(.bold))
            }
            .padding(.top, 6)
            FlowLayout(spacing: 8) {
                ForEach(recent, id: \.self) { q in
                    Button { text = q } label: {
                        Label(q, systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 64, height: 64)
                .background(Theme.card, in: Circle())
            Text("Что будем искать?").font(.headline)
            Text("Введите название на русском, английском или японском (от двух букв).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, recent.isEmpty ? 80 : 60)
    }

    // MARK: Результат

    private func row(_ item: Media) -> some View {
        HStack(spacing: 14) {
            PosterView(urls: item.thumbCandidates, radius: 12, rateKey: RateStore.key(kind, item.id))
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if item.title != item.name {
                    Text(item.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let sub = item.subtitleText {
                        Text(sub).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    if let sc = item.score, !sc.isEmpty, sc != "0.0" {
                        Label(sc, systemImage: "star.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Недавние запросы

    private func saveRecent(_ q: String) {
        let clean = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        var list = recent.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        list.insert(clean, at: 0)
        recentRaw = list.prefix(8).joined(separator: "\n")
    }

    // MARK: Запрос

    private func search(immediately: Bool = false) async {
        let q = query
        guard q.count >= 2 else { results = []; error = nil; searched = false; loading = false; return }
        if !immediately { try? await Task.sleep(nanoseconds: 450_000_000) }
        if Task.isCancelled { return }
        loading = true
        error = nil
        do {
            results = try await AuthManager.shared.media(kind: kind, order: "popularity", search: q, limit: 20)
            searched = true
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// Плашки переносятся на следующую строку, если не помещаются.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
