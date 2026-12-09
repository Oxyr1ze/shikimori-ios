import SwiftUI
import UIKit
import Foundation
import ImageIO
import WebKit
import SafariServices

/// Запоминает размеры уже загруженных картинок: пока картинка грузится заново (прокрутка вверх, картинку вытеснило из памяти),
/// на её месте стоит рамка точно того же размера, и страница не «прыгает».
enum CommentImageSizes {
    private static var sizes: [String: CGSize] = [:]
    static func get(_ url: URL) -> CGSize? { sizes[url.absoluteString] }
    static func set(_ url: URL, _ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        sizes[url.absoluteString] = size
    }
}

/// Раскладка картинки: ширина не больше своей и не больше экрана, высота не больше 420, пропорции сохраняются.
/// Размер считается точно (без «рамок» шире картинки), поэтому скругляются настоящие края, а все картинки стоят одинаково.
struct FitImageLayout: Layout {
    let size: CGSize

    private func fitted(_ proposal: ProposedViewSize) -> CGSize {
        let ratio = max(size.width, 1) / max(size.height, 1)
        let w = min(proposal.width ?? size.width, size.width, 420 * ratio)
        return CGSize(width: max(w, 1), height: max(w, 1) / ratio)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { fitted(proposal) }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews { v.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

struct CommentImage: View {
    let url: URL
    var original: URL? = nil
    @State private var open = false
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        Group {
            if let shown = image ?? ImageCache.inMemory(url, maxPixel: 1400) {
                FitImageLayout(size: shown.size) {
                    Image(uiImage: shown).resizable()
                }
                .clipShape(shape)
                .contentShape(shape)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onTapGesture { open = true }
            } else if failed {
                VStack(alignment: .leading, spacing: 8) {
                    Button { failed = false; attempt += 1 } label: {
                        Label("Не загрузилось. Нажмите, чтобы повторить", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    Link(destination: original ?? url) {
                        Label("Открыть в браузере (\((original ?? url).host ?? "сайт"))", systemImage: "safari")
                            .font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.12), in: shape)
            } else if let known = CommentImageSizes.get(url) {
                // известный размер: рамка той же величины, что и у готовой картинки
                FitImageLayout(size: known) {
                    Color(UIColor.tertiarySystemFill).overlay { ProgressView() }
                }
                .clipShape(shape)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 90)
            }
        }
        // Кэш на диске, уменьшенная копия, повтор при сбое; если лёгкая картинка не открылась, пробуем оригинал
        .task(id: "\(url.absoluteString)#\(attempt)") {
            if image == nil { image = await ImageCache.fetch(url, maxPixel: 1400) }
            if image == nil, let original { image = await ImageCache.fetch(original, maxPixel: 1400) }
            if let image { CommentImageSizes.set(url, image.size) }
            failed = image == nil && !Task.isCancelled
        }
        .fullScreenCover(isPresented: $open) {
            ImageViewer(images: [[original, url].compactMap { $0 }], index: 0)
        }
    }
}
