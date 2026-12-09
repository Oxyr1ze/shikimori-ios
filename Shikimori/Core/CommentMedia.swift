import SwiftUI
import UIKit
import Foundation
import ImageIO
import WebKit
import SafariServices

/// Видео из комментария или темы: превью с кнопкой, по нажатию открывается плеер.
struct CommentVideo: View {
    let thumb: URL?
    let link: URL
    let player: URL?
    let hosting: String
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Color.black
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let thumb {
                        AsyncImage(url: thumb) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                        }
                    }
                }
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.title)
                        .foregroundStyle(.white)
                        .padding(20)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .overlay(alignment: .bottomTrailing) {
                    Label(hosting.isEmpty ? "видео" : hosting, systemImage: "play.rectangle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .fullScreenCover(isPresented: $open) {
            VideoPlayerScreen(player: player ?? link, link: link)
        }
    }
}

struct VideoPlayerScreen: View {
    let player: URL
    let link: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            EmbeddedVideoView(url: player)
                .padding(.top, 56)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 17, weight: .semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .tint(.white)
                .accessibilityLabel("Закрыть")
                Spacer()
                Link(destination: link) {
                    Image(systemName: "safari")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .tint(.white)
                .accessibilityLabel("Открыть в браузере")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }
}

import WebKit

/// Встроенный плеер: страница видео открывается в веб-окне прямо в приложении.
struct EmbeddedVideoView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        let host = url.host ?? ""
        if host.contains("youtube.com") || host.contains("youtube-nocookie.com") {
            // Встроенный плеер YouTube требует, чтобы его открывали со страницы сайта
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            var items = comps?.queryItems ?? []
            items.append(URLQueryItem(name: "playsinline", value: "1"))
            items.append(URLQueryItem(name: "autoplay", value: "1"))
            comps?.queryItems = items
            let src = comps?.url?.absoluteString ?? url.absoluteString
            let html = """
            <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
            <style>html,body{margin:0;height:100%;background:#000}iframe{border:0;width:100%;height:100%}</style>
            </head><body><iframe src="\(src)" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe></body></html>
            """
            web.loadHTMLString(html, baseURL: URL(string: ShikiConfig.host))
        } else {
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}


/// Раскрывающийся блок, как на сайте: плашка с названием и кнопкой «показать» / «скрыть».
struct SpoilerBlockView: View {
    let title: String
    let blocks: [CBlock]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAppAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(open ? "скрыть" : "показать")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(open ? Color(UIColor.label) : Color(UIColor.quaternarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .foregroundStyle(open ? Color(UIColor.systemBackground) : Color.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                CommentBlocksView(blocks: blocks)
                    .transition(.opacity)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}


/// Сетка колонок из разметки сайта (cc-2, cc-3…): на узком экране не больше трёх колонок.
struct CommentGridView: View {
    let columns: Int
    let cells: [[CBlock]]

    var body: some View {
        let count = max(2, min(columns, 3))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: count),
                  alignment: .leading, spacing: 14) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                CommentBlocksView(blocks: cell)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}
