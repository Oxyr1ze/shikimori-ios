import SwiftUI
import UIKit
import Foundation

/// Круглый аватар персонажа или человека с подписью.
struct CastAvatar: View {
    let person: CastPerson
    var size: CGFloat = 76
    var subtitle: String?

    var body: some View {
        VStack(spacing: 6) {
            Color(UIColor.tertiarySystemFill)
                .frame(width: size, height: size)
                .overlay { RemoteImage(urls: person.imageURLs, placeholder: "person.fill") }
                .clipShape(Circle())
            Text(person.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: size + 8)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: size + 8)
            }
        }
        .foregroundStyle(.primary)
    }
}

// MARK: Общие элементы экранов персонажа и человека

/// Кнопка «Комментарии» (открывает комментарии темы персонажа или человека).
struct CommentsLink: View {
    let topicID: Int?
    let title: String

    var body: some View {
        if let id = topicID, id > 0 {
            NavigationLink { CommentsView(topicID: id, title: title) } label: {
                CountedCommentsLabel(topicID: id)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Названия без повторов: то, что совпадает с главным заголовком или уже показано, пропускается.
func uniqueNames(_ candidates: [String?], excluding title: String) -> [String] {
    var seen: Set<String> = [title.lowercased()]
    var result: [String] = []
    for c in candidates {
        guard let c = c?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty else { continue }
        if seen.insert(c.lowercased()).inserted { result.append(c) }
    }
    return result
}

/// Описание, которое сворачивается, если оно длинное.
struct CollapsibleBlocks: View {
    let blocks: [CBlock]
    @State private var open = false

    var body: some View {
        let long = blocks.isLongComment
        VStack(alignment: .leading, spacing: 8) {
            let content = CommentBlocksView(blocks: blocks)
                .environment(\.commentFont, .body)
                .environment(\.commentLineSpacing, 4)
            if long && !open {
                content
                    .frame(maxWidth: .infinity, maxHeight: 220, alignment: .topLeading)
                    .clipped()
                    .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
            } else {
                content
            }
            if long {
                Button(open ? "Свернуть" : "Читать полностью") {
                    withAppAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// Карточка с подписанными строками («Дата рождения — 29 августа 1986»).
struct InfoRowsCard: View {
    struct Row: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        var link: URL? = nil
    }
    let rows: [Row]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.label).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if let link = row.link {
                        Link(row.value, destination: link)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .multilineTextAlignment(.trailing)
                    } else {
                        Text(row.value).font(.subheadline.weight(.semibold)).multilineTextAlignment(.trailing)
                    }
                }
                .padding(.vertical, 10)
                if i < rows.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Размытая картинка за шапкой: растворяется в фон без видимой границы и уезжает вместе с прокруткой.
struct PosterBackdrop: View {
    let urls: [URL]
    let scrollY: CGFloat

    var body: some View {
        Color.clear
            .frame(height: 620)
            .overlay {
                if !urls.isEmpty { RemoteImage(urls: urls).scaleEffect(1.3).saturation(1.3).blur(radius: 44).opacity(0.85) }
            }
            .clipped()
            .mask(Backdrop.mask)
            .ignoresSafeArea(edges: [.top, .horizontal])
            .offset(y: -scrollY)
            .allowsHitTesting(false)
    }
}

/// Шапка: крупное фото по центру, под ним названия, плашки и (по желанию) профессия.
struct PersonHeader: View {
    let posters: [URL]
    let title: String
    let others: [String]
    var badge: String? = nil
    var chips: [String] = []
    @State private var viewer: ViewerState?

    var body: some View {
        VStack(spacing: 6) {
            Button {
                if !posters.isEmpty { viewer = ViewerState(images: [posters], index: 0) }
            } label: {
                PosterView(urls: posters, radius: 26, placeholder: "person.fill")
                    .frame(width: 164)
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
            }
            .buttonStyle(.pressable)
            .padding(.bottom, 12)

            Text(title)
                .font(.system(size: 30, weight: .heavy))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(others, id: \.self) { n in
                Text(n).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background(Theme.accent.opacity(0.18), in: Capsule())
                    .padding(.top, 6)
            }
            if !chips.isEmpty {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { c in
                        Text(c)
                            .font(.footnote.weight(.bold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .fullScreenCover(item: $viewer) { ImageViewer(images: $0.images, index: $0.index) }
    }
}

// MARK: Персонаж
