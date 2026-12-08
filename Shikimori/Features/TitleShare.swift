import SwiftUI

/// Красивая карточка тайтла для «Поделиться»: постер, название, тип · год, оценка, жанры.
struct TitleShareCard: View {
    var title: String
    var meta: String
    var score: String?
    var genres: [String]
    var poster: UIImage?

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.08, blue: 0.11)
            if let poster {
                Image(uiImage: poster).resizable().scaledToFill()
                    .frame(width: 360, height: 560).scaleEffect(1.4).blur(radius: 40).saturation(1.3).opacity(0.75)
                    .clipped()
            }
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)

            VStack(spacing: 14) {
                Group {
                    if let poster {
                        Image(uiImage: poster).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.white.opacity(0.12))
                            .overlay(Image(systemName: "film").font(.largeTitle).foregroundStyle(.white.opacity(0.6)))
                    }
                }
                .frame(width: 180, height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)

                Text(title)
                    .font(.system(size: 22, weight: .heavy)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8)

                HStack(spacing: 8) {
                    if let score {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill").font(.system(size: 12))
                            Text(score).font(.system(size: 14, weight: .heavy))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.orange.opacity(0.9), in: Capsule())
                        .foregroundStyle(.white)
                    }
                    Text(meta).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                }

                HStack(spacing: 6) {
                    ForEach(genres.prefix(3), id: \.self) { g in
                        Text(g).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                }

                Spacer(minLength: 0)
                Text("shikimori.io").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.top, 28).padding(.bottom, 18).padding(.horizontal, 20)
        }
        .frame(width: 360, height: 560)
        .clipped()
    }
}

/// Кнопка «Поделиться» на странице тайтла: картинка-карточка и ссылка на сайт.
struct TitleShareButton: View {
    let detail: MediaDetail
    let ref: MediaRef
    @State private var card: Image?

    private var link: URL {
        URL(string: "\(ShikiConfig.host)/\(ref.kind.path)/\(ref.id)")!
    }

    private var meta: String {
        var parts: [String] = []
        if let k = detail.kind { parts.append(kindTitle(k)) }
        if let y = detail.airedOn ?? detail.releasedOn, y.count >= 4 { parts.append(String(y.prefix(4))) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Group {
            if let card {
                ShareLink(item: card, subject: Text(detail.title), message: Text(link.absoluteString),
                          preview: SharePreview(detail.title, image: card)) {
                    Image(systemName: "square.and.arrow.up")
                }
            } else {
                ShareLink(item: link) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task(id: detail.id) { await build() }
    }

    @MainActor
    private func build() async {
        var poster: UIImage?
        for url in detail.posterCandidates {
            if let img = await ImageCache.fetch(url, maxPixel: 900) { poster = img; break }
        }
        let view = TitleShareCard(title: detail.title, meta: meta, score: detail.scoreText,
                                  genres: (detail.genres ?? []).map(\.display).filter { !$0.isEmpty }, poster: poster)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        if let ui = renderer.uiImage { card = Image(uiImage: ui) }
    }
}
