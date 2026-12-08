import SwiftUI

/// Статистика списков пользователя: статусы и распределение оценок.
struct StatsView: View {
    let stats: UserStats
    var userID: Int? = nil
    @State private var kind: MediaKind = .anime
    @State private var selected: String?
    /// 0...1: кольцо «рисуется» по кругу при появлении и при смене раздела.
    @State private var sweep: CGFloat = 0
    @State private var shownTotal = 0

    private var key: String { kind == .anime ? "anime" : "manga" }

    private func title(_ status: String) -> String {
        RateStatus(rawValue: status)?.title(for: kind) ?? status
    }

    private func color(_ status: String) -> Color {
        listStatusColor(status)
    }

    /// Статусы в том же порядке, что на экране «Списки»: смотрю, запланировано, просмотрено, отложено, брошено, пересматриваю.
    private var statuses: [StatusStat] {
        let order = RateStatus.listOrder.map(\.rawValue)
        func rank(_ name: String) -> Int { order.firstIndex(of: name) ?? order.count }
        return (stats.fullStatuses?[key] ?? []).filter { $0.size > 0 }.sorted { rank($0.name) < rank($1.name) }
    }

    private var total: Int { statuses.reduce(0) { $0 + $1.size } }

    private var scores: [StatEntry] {
        (stats.scores?[key] ?? []).filter { (Int($0.name) ?? 0) > 0 }
    }

    private var averageScore: Double? {
        let votes = scores.reduce(0) { $0 + $1.value }
        guard votes > 0 else { return nil }
        let sum = scores.reduce(0) { $0 + (Int($1.name) ?? 0) * $1.value }
        return Double(sum) / Double(votes)
    }

    private var favouriteScore: Int? {
        scores.max { $0.value < $1.value }.flatMap { Int($0.name) }
    }

    var body: some View {
        let hasAnime = !(stats.fullStatuses?["anime"] ?? []).allSatisfy { $0.size == 0 }
        let hasManga = !(stats.fullStatuses?["manga"] ?? []).allSatisfy { $0.size == 0 }
        if hasAnime || hasManga {
            VStack(alignment: .leading, spacing: 16) {
                GlassTabBar(items: [MediaKind.anime, MediaKind.manga], selection: $kind, stretch: true) {
                    $0 == .anime ? "Аниме" : "Манга и ранобэ"
                }

                if total == 0 {
                    Text("В этом разделе пока пусто").font(.footnote).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 10) {
                        tile("\(total)", "в списках")
                        tile(averageScore.map { String(format: "%.2f", $0) } ?? "—", "средняя оценка")
                        tile(favouriteScore.map(String.init) ?? "—", "частая оценка")
                    }

                    VStack(spacing: 16) {
                        donut.frame(width: 190, height: 190)
                        VStack(spacing: 0) {
                            ForEach(Array(statuses.enumerated()), id: \.element.name) { i, s in
                                Button {
                                    withAppAnimation(.snappy(duration: 0.3)) { selected = selected == s.name ? nil : s.name }
                                } label: {
                                    HStack(spacing: 10) {
                                        Circle().fill(color(s.name)).frame(width: 10, height: 10)
                                        Text(title(s.name)).font(.subheadline)
                                        Spacer()
                                        Text("\(s.size)").font(.subheadline.weight(.bold))
                                    }
                                    .padding(.vertical, 11)
                                    .padding(.horizontal, 10)
                                    .background(selected == s.name ? color(s.name).opacity(0.18) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if i < statuses.count - 1 && selected != s.name && selected != statuses[i + 1].name {
                                    Divider().padding(.horizontal, 10)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    if !scores.isEmpty {
                        scoreBars
                            .id(kind)
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }

                    if let userID { GenreStatsCard(userID: userID, manga: kind != .anime).id(kind) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: kind) {
                sweep = 0
                shownTotal = 0
                try? await Task.sleep(nanoseconds: 80_000_000)
                withAppAnimation(.smooth(duration: 1.0)) { sweep = 1; shownTotal = total }
            }
        }
    }

    private func percent(_ n: Int) -> Int { total == 0 ? 0 : Int((Double(n) / Double(total) * 100).rounded()) }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.heavy)).minimumScaleFactor(0.7).lineLimit(1)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Кольцо по статусам с общим числом в центре.
    private var donut: some View {
        let sizes = statuses.map(\.size)
        let sum = Double(max(1, sizes.reduce(0, +)))
        var starts: [Double] = []
        var acc = 0.0
        for v in sizes { starts.append(acc); acc += Double(v) / sum }
        return ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 18)
            ForEach(Array(statuses.enumerated()), id: \.element.name) { i, s in
                let from = starts[i]
                let to = from + Double(s.size) / sum
                Circle()
                    .trim(from: from + 0.003, to: max(from + 0.003, to - 0.003))
                    .stroke(color(s.name), style: StrokeStyle(lineWidth: selected == s.name ? 24 : 18, lineCap: .butt))
                    .opacity(selected == nil || selected == s.name ? 1 : 0.28)
                    .rotationEffect(.degrees(-90))
            }
            .mask {
                Circle().trim(from: 0, to: sweep)
                    .stroke(style: StrokeStyle(lineWidth: 80, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 2) {
                if let sel = statuses.first(where: { $0.name == selected }) {
                    Text("\(sel.size)").font(.system(size: 34, weight: .heavy))
                        .contentTransition(.numericText())
                    Text("\(title(sel.name)) · \(percent(sel.size))%").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("\(shownTotal)").font(.system(size: 34, weight: .heavy))
                        .contentTransition(.numericText())
                    Text("тайтлов").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .appAnimation(.smooth(duration: 0.3), value: selected)
    }

    private func summary(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.heavy))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var scoreBars: some View {
        let byScore = Dictionary(uniqueKeysWithValues: scores.compactMap { e -> (Int, Int)? in
            guard let n = Int(e.name) else { return nil }
            return (n, e.value)
        })
        let maxValue = max(1, byScore.values.max() ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Оценки").font(.headline.weight(.bold))
            ForEach((1...10).reversed(), id: \.self) { n in
                let v = byScore[n] ?? 0
                HStack(spacing: 8) {
                    Text("\(n)").font(.caption.weight(.semibold)).frame(width: 18, alignment: .trailing)
                    GrowBar { progress in
                        GeometryReader { geo in
                            Capsule()
                                .fill(Theme.accentGradient)
                                .frame(width: v == 0 ? 0 : max(4, geo.size.width * CGFloat(v) / CGFloat(maxValue)) * progress)
                        }
                    }
                    .frame(height: 8)
                    Text("\(v)").font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                }
            }
        }
    }
}
