import SwiftUI
import CryptoKit

/// Хранение картинок на телефоне: однажды загруженный постер потом открывается и без интернета.
enum ImageCache {
    private static let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 400
        // Ограничение по размеру в памяти (≈4 байта на пиксель): иначе сотни крупных картинок занимают сотни мегабайт
        c.totalCostLimit = 150 * 1024 * 1024
        return c
    }()

    /// Отдельная сессия без собственного кэша: картинки уже хранятся в ImageCache, второй копии в URLCache не нужно.
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 10
        return URLSession(configuration: cfg)
    }()

    private static func store(_ img: UIImage, _ key: NSString) {
        let cost = Int(img.size.width * img.scale * img.size.height * img.scale * 4)
        memory.setObject(img, forKey: key, cost: cost)
    }

    /// Картинка из памяти без обращения к диску (чтобы показать сразу, без мигания).
    static func inMemory(_ url: URL, maxPixel: CGFloat?) -> UIImage? {
        memory.object(forKey: memKey(url, maxPixel))
    }

    /// Размер папки картинок на диске (байты).
    static func diskSize() -> Int {
        let keys: [URLResourceKey] = [.fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: Set(keys)).fileSize) ?? 0) }
    }

    /// Удаляет все сохранённые картинки (они скачаются заново при просмотре).
    static func clearDisk() {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: url)
        }
        memory.removeAllObjects()
    }

    /// Старые файлы удаляются, если папка картинок выросла больше лимита (вызывается при запуске в фоне).
    static func trimDisk(maxBytes: Int = 500 * 1024 * 1024) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, size: Int, date: Date)] = files.compactMap { u -> (url: URL, size: Int, date: Date)? in
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard let size = v?.fileSize else { return nil }
            return (u, size, v?.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > maxBytes else { return }
        entries.sort { $0.date < $1.date }
        for e in entries {
            if total <= maxBytes * 3 / 4 { break }
            try? fm.removeItem(at: e.url)
            total -= e.size
        }
    }

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func file(_ url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(hash)
    }

    /// Уменьшенная копия: декодируется сразу (не на главном потоке при прокрутке), занимает мало памяти.
    private static func decode(_ data: Data, maxPixel: CGFloat?) -> UIImage? {
        guard let maxPixel else { return UIImage(data: data) }
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else { return UIImage(data: data) }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }

    private static func memKey(_ url: URL, _ maxPixel: CGFloat?) -> NSString {
        "\(url.absoluteString)|\(Int(maxPixel ?? 0))" as NSString
    }

    static func cached(_ url: URL, maxPixel: CGFloat? = nil) -> UIImage? {
        let key = memKey(url, maxPixel)
        if let m = memory.object(forKey: key) { return m }
        guard let data = try? Data(contentsOf: file(url)), let img = decode(data, maxPixel: maxPixel) else { return nil }
        store(img, key)
        return img
    }

    private static let inflight = InflightTable()
    private actor InflightTable {
        var tasks: [String: Task<UIImage?, Never>] = [:]
        func task(_ key: String, make: @escaping @Sendable () -> Task<UIImage?, Never>) -> Task<UIImage?, Never> {
            if let t = tasks[key] { return t }
            let t = make()
            tasks[key] = t
            return t
        }
        func finish(_ key: String) { tasks[key] = nil }
    }

    /// Одинаковые запросы (одна картинка в нескольких местах экрана) скачиваются один раз.
    static func fetch(_ original: URL, maxPixel: CGFloat? = nil) async -> UIImage? {
        let key = memKey(original, maxPixel) as String
        let t = await inflight.task(key) { Task { await load(original, maxPixel: maxPixel) } }
        let img = await t.value
        await inflight.finish(key)
        return img
    }

    /// Прогрев: скачать картинки заранее, чтобы при прокрутке они появлялись сразу.
    static func prefetch(_ urls: [URL], maxPixel: CGFloat? = 720) {
        Task.detached(priority: .utility) {
            for u in urls where inMemory(u, maxPixel: maxPixel) == nil {
                if Task.isCancelled { return }
                _ = await fetch(u, maxPixel: maxPixel)
            }
        }
    }

    private static func load(_ original: URL, maxPixel: CGFloat? = nil) async -> UIImage? {
        // запасной адрес (shikifb://…) сначала превращаем в настоящий
        var url = original
        if ExternalImages.isFallback(original) {
            guard let real = await ExternalImages.resolve(original) else { return nil }
            url = real
        }
        if let c = await Task.detached(priority: .userInitiated, operation: { cached(url, maxPixel: maxPixel) }).value { return c }
        // http сайт-картинок заблокирован системой (ATS): переходим на https
        if url.scheme == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            if let u = c.url { url = u }
        }
        var loaded: Data?
        for attempt in 0..<2 {
            var req = URLRequest(url: url, timeoutInterval: attempt == 0 ? 12 : 25)
            if attempt == 0 {
                req.setValue(ShikiConfig.userAgent, forHTTPHeaderField: "User-Agent")
            } else {
                // Некоторые хосты картинок не отдают файл «чужому» клиенту: пробуем как обычный браузер
                req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
                req.setValue(ShikiConfig.host + "/", forHTTPHeaderField: "Referer")
            }
            if let (data, resp) = try? await session.data(for: req) {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { loaded = data; break }
                if code == 404 { break }
            }
            if Task.isCancelled { return nil }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
        }
        guard let data = loaded else { return nil }
        let img = await Task.detached(priority: .userInitiated) { decode(data, maxPixel: maxPixel) }.value
        guard let img else { return nil }
        try? data.write(to: file(url), options: .atomic)
        store(img, memKey(url, maxPixel))
        return img
    }
}

/// Картинка с запасными адресами: если первый не загрузился, пробуем следующий.
struct RemoteImage: View {
    let urls: [URL]
    /// Значок, если картинки нет нигде (постер, человек).
    var placeholder: String? = nil
    /// Наибольшая сторона в пикселях (для лент и сеток хватает 720; полноэкранные просмотрщики грузят оригинал отдельно).
    var maxPixel: CGFloat? = 720
    /// Лёгкие адреса, которые могут уже лежать на телефоне: показываются сразу, пока грузится основная картинка.
    var preview: [URL] = []
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let shown = image ?? urls.first.flatMap({ ImageCache.inMemory($0, maxPixel: maxPixel) }) {
                Image(uiImage: shown).resizable().scaledToFill().transition(.opacity)
            } else if failed, let placeholder {
                ImagePlaceholder(symbol: placeholder)
            } else {
                ShimmerView()
            }
        }
        .task(id: urls) {
            failed = false
            if image == nil, urls.first.flatMap({ ImageCache.inMemory($0, maxPixel: maxPixel) }) == nil {
                for u in preview where u != urls.first {
                    let m = maxPixel
                    if let c = await Task.detached(priority: .userInitiated, operation: { ImageCache.cached(u, maxPixel: m) }).value {
                        withAnimation(.easeOut(duration: 0.25)) { image = c }
                        break
                    }
                }
            }
            for u in urls {
                let real: URL?
                if ExternalImages.isFallback(u) { real = await ExternalImages.resolve(u) } else { real = u }
                guard let real else { continue }
                if let img = await ImageCache.fetch(real, maxPixel: maxPixel) {
                    withAnimation(.easeOut(duration: 0.25)) { image = img }
                    return
                }
            }
            // Одна автоматическая повторная попытка (сеть могла моргнуть); адреса-пустышки не повторяем
            if !urls.isEmpty, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                for u in urls where !ExternalImages.isFallback(u) {
                    if Task.isCancelled { return }
                    if let img = await ImageCache.fetch(u, maxPixel: maxPixel) { withAnimation(.easeOut(duration: 0.25)) { image = img }; return }
                }
            }
            failed = true
        }
    }
}

/// Красивая заглушка, когда постера нет ни на Shikimori, ни на MyAnimeList.
struct ImagePlaceholder: View {
    let symbol: String
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Theme.accent.opacity(0.35), Color(UIColor.tertiarySystemFill)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: symbol)
                    .font(.system(size: min(g.size.width, g.size.height) * 0.34, weight: .light))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

/// Постер: серая подложка, поверх загружается настоящая картинка.
struct PosterView: View {
    let urls: [URL]
    var radius: CGFloat = 20
    var placeholder: String = "film"
    /// Ключ для отметки «в моём списке» (RateStore.key / Media.rateKey).
    var rateKey: String? = nil
    var preview: [URL] = []

    var body: some View {
        Color(UIColor.tertiarySystemFill)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { RemoteImage(urls: urls, placeholder: placeholder, preview: preview) }
            .overlay { RateBadge(key: rateKey) }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Маленькая плашка с оценкой поверх постера.
struct ScoreBadge: View {
    let text: String
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow)
            Text(text).font(.system(size: 11, weight: .bold))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        // Лёгкая «стеклянная» плашка без Liquid Glass: на десятках карточек настоящее стекло тормозит прокрутку
        .background(.ultraThinMaterial, in: Capsule())
        .background(Capsule().fill(.black.opacity(0.18)))
        .opacity(0.92)
        .environment(\.colorScheme, .dark)
    }
}

/// Карточка произведения для горизонтальных лент.
/// Единая карточка тайтла: постер, оценка справа сверху, статус списка справа снизу, название и «тип · год».
struct TitleCard: View {
    let media: Media
    var kind: MediaKind? = nil
    var width: CGFloat? = nil
    var role: String? = nil

    var body: some View {
        let key = kind.map { RateStore.key($0, media.id) } ?? media.rateKey
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let width {
                    PosterView(urls: media.thumbCandidates, radius: 20, rateKey: key)
                        .frame(width: width, height: width * 1.5)
                } else {
                    PosterView(urls: media.thumbCandidates, radius: 20, rateKey: key)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let s = media.scoreText { ScoreBadge(text: s).padding(6) }
            }
            Text(media.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let role, !role.isEmpty {
                Text(role).font(.caption).foregroundStyle(Theme.accent).lineLimit(2).multilineTextAlignment(.leading)
            }
            if let sub = media.subtitleText {
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: width == nil ? .infinity : nil, alignment: .topLeading)
    }
}

struct MediaCard: View {
    let media: Media
    var width: CGFloat = 124

    var body: some View {
        TitleCard(media: media, width: width)
    }
}

/// Лента тайтлов: в ленте первые десять, заголовок со стрелкой открывает полный список.
struct MediaRow: View {
    let title: String
    let items: [Media]
    var kind: MediaKind = .anime
    private let preview = 10

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    MediaItemsScreen(title: title, items: items, kind: kind)
                } label: {
                    HStack(spacing: 6) {
                        Text("\(title) (\(items.count))").font(.title3.weight(.bold))
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HScroll {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items.prefix(preview)) { item in
                            NavigationLink {
                                TitleView(ref: MediaRef(id: item.id, kind: kind))
                            } label: {
                                MediaCard(media: item)
                            }
                            .buttonStyle(.pressable)
                            .ribbonScrollEffect()
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Полный список тайтлов сеткой (открывается стрелкой у ленты).
struct MediaItemsScreen: View {
    let title: String
    let items: [Media]
    var kind: MediaKind = .anime
    @AppStorage("catalog.cardSize") private var cardSizeRaw = CardSize.medium.rawValue

    var body: some View {
        let cols = [GridItem(.adaptive(minimum: (CardSize(rawValue: cardSizeRaw) ?? .medium).minWidth), spacing: 14, alignment: .top)]
        ScrollView {
            LazyVGrid(columns: cols, spacing: 16) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink {
                        TitleView(ref: MediaRef(id: item.id, kind: kind))
                    } label: {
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Text(message)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let retry {
                Button("Повторить", action: retry).buttonStyle(.glass)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }
}


/// Раскладка «в строку с переносом»: плашки жанров, ссылки.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing; x = 0; rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: min(width, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing; x = bounds.minX; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}


/// Цвет статуса в списке (одинаковый в профиле и на странице тайтла).
func listStatusColor(_ status: String) -> Color {
    // Цвета с сайта Shikimori (исходники стилей): смотрю — #176093 (чуть светлее для тёмной темы),
    // просмотрено — #419541, брошено — #ca4929, отложено — #7b8084, в планах — светлый с синим значком.
    switch status {
    case "watching", "reading": return Color(red: 0.13, green: 0.50, blue: 0.78)
    case "rewatching", "rereading": return Color(red: 0.13, green: 0.50, blue: 0.78)
    case "planned": return Color(red: 0.56, green: 0.71, blue: 0.84)
    case "completed": return Color(red: 0x41/255, green: 0x95/255, blue: 0x41/255)
    case "on_hold": return Color(red: 0x7b/255, green: 0x80/255, blue: 0x84/255)
    case "dropped": return Color(red: 0xca/255, green: 0x49/255, blue: 0x29/255)
    default: return .gray
    }
}

/// «1 234» → «1,2 тыс.»
func shortCount(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1f млн", Double(n) / 1_000_000).replacingOccurrences(of: ".", with: ",") }
    if n >= 10_000 { return "\(n / 1000) тыс." }
    if n >= 1000 { return String(format: "%.1f тыс.", Double(n) / 1000).replacingOccurrences(of: ".", with: ",") }
    return "\(n)"
}

/// Цветная полоса из частей. Ширины считаются с учётом промежутков, поэтому полоса не вылезает за края.
struct SegmentedBar: View {
    let segments: [(color: Color, count: Int)]
    var height: CGFloat = 10
    @State private var grown = false

    var body: some View {
        GeometryReader { geo in
            let items = segments.filter { $0.count > 0 }
            let total = max(1, items.reduce(0) { $0 + $1.count })
            let spacing: CGFloat = 2
            let avail = max(0, geo.size.width - spacing * CGFloat(max(0, items.count - 1)))
            let raw = items.map { max(3, avail * CGFloat($0.count) / CGFloat(total)) }
            let sum = max(1, raw.reduce(0, +))
            let scale = sum > avail ? avail / sum : 1
            HStack(spacing: spacing) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    item.color.frame(width: raw[i] * scale)
                }
            }
            .frame(width: geo.size.width, alignment: .leading)
            .clipShape(Capsule())
            .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * (grown ? 1 : 0)) }
        }
        .frame(height: height)
        .onAppear { withAnimation(.smooth(duration: 0.8).delay(0.1)) { grown = true } }
    }
}


/// Горизонтальная лента, которая не выходит за боковые поля экрана (в горизонтальном положении телефона
/// под вырезом и у края карточки не должны уезжать до самого края).
struct HScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { content() }
            .clipped()
    }
}

/// Переключатель разделов в стиле iOS 26: стеклянная капсула, внутри двигается тёмная «таблетка» выбранного пункта.
/// Если пункты не помещаются, ряд прокручивается, выбранный пункт сам становится на видное место.
struct GlassTabBar<Item: Hashable & Identifiable, Label: View>: View {
    let items: [Item]
    @Binding var selection: Item
    /// Содержимое пункта; второй параметр: выбран ли он сейчас.
    /// Растянуть пункты на всю ширину (для двух-трёх коротких пунктов). Иначе ряд прокручивается.
    var stretch = false
    @ViewBuilder let label: (Item, Bool) -> Label

    @Namespace private var pill
    @Environment(\.colorScheme) private var scheme

    @State private var width: CGFloat = 0
    @State private var dragX: CGFloat?

    private var pillColor: Color {
        scheme == .dark ? Color.black.opacity(0.35) : Color.black.opacity(0.08)
    }

    var body: some View {
        if stretch { stretchBody } else { scrollBody }
    }

    private func index(at x: CGFloat) -> Int {
        guard width > 0, !items.isEmpty else { return 0 }
        return min(max(Int(x / (width / CGFloat(items.count))), 0), items.count - 1)
    }

    /// Пункты на всю ширину. Если удерживать палец, таблетка «поднимается» стеклянной капсулой и идёт за пальцем;
    /// пункт переключается, когда палец отпущен (как в нижнем меню).
    private var stretchBody: some View {
        let count = max(items.count, 1)
        let seg = width / CGFloat(count)
        let dragging = dragX != nil
        let selectedIndex = items.firstIndex(of: selection) ?? 0
        let shownIndex = dragX.map { index(at: $0) } ?? selectedIndex
        let pillX = dragX.map { min(max($0 - seg / 2, 0), max(width - seg, 0)) } ?? CGFloat(selectedIndex) * seg

        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                label(item, i == shownIndex)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .accessibilityAddTraits(i == selectedIndex ? [.isButton, .isSelected] : .isButton)
            }
        }
        .background(alignment: .leading) {
            ZStack {
                Capsule().fill(pillColor).opacity(dragging ? 0 : 1)
                Capsule().fill(Color.clear).glassEffect(.regular, in: Capsule()).opacity(dragging ? 1 : 0)
            }
            .frame(width: seg)
            .scaleEffect(dragging ? 1.12 : 1)
            .offset(x: pillX)
            .animation(dragging ? nil : .snappy(duration: 0.3), value: pillX)
            .animation(.snappy(duration: 0.25), value: dragging)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    dragX = min(max(value.location.x, 0), width)
                }
                .onEnded { value in
                    let target = index(at: value.location.x)
                    withAnimation(.snappy(duration: 0.3)) {
                        if items.indices.contains(target) { selection = items[target] }
                        dragX = nil
                    }
                }
        )
        .padding(4)
        .glassEffect(.regular, in: Capsule())
        .sensoryFeedback(.selection, trigger: shownIndex)
    }

    private var scrollBody: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        let selected = item == selection
                        Button {
                            withAnimation(.snappy(duration: 0.3)) { selection = item }
                        } label: {
                            label(item, selected)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background {
                                    if selected {
                                        Capsule().fill(pillColor).matchedGeometryEffect(id: "pill", in: pill)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                    }
                }
                .padding(4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .glassEffect(.regular, in: Capsule())
            .sensoryFeedback(.selection, trigger: selection)
            .onChange(of: selection) { _, new in
                withAnimation(.snappy) { proxy.scrollTo(new.id, anchor: .center) }
            }
        }
    }
}

/// Простой пункт переключателя с числовым идентификатором.
struct TabOption: Hashable, Identifiable {
    let id: Int
    let title: String
}

/// Стандартная подпись пункта GlassTabBar.
struct GlassTabText: View {
    let text: String
    let selected: Bool
    var body: some View {
        Text(text)
            .font(.subheadline.weight(selected ? .bold : .semibold))
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .lineLimit(1)
    }
}

extension GlassTabBar where Label == GlassTabText {
    init(items: [Item], selection: Binding<Item>, stretch: Bool = false, title: @escaping (Item) -> String) {
        self.items = items
        self._selection = selection
        self.stretch = stretch
        self.label = { GlassTabText(text: title($0), selected: $1) }
    }
}

/// Единое появление карточек: мягко проявляются и чуть «вырастают» на своих местах, по очереди слева направо (первые десять).
/// Работает вместе с `.animation(.smooth, value: ...)` на контейнере. При включённом «Уменьшении движения» только проявляются.
private struct AppearTransition: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content.transition(.opacity)
        } else {
            content.transition(.asymmetric(
                insertion: .opacity
                    .combined(with: .scale(scale: 0.96))
                    .animation(.smooth(duration: 0.4).delay(Double(min(index, 9)) * 0.035)),
                removal: .opacity.animation(.easeOut(duration: 0.15))
            ))
        }
    }
}

/// Нажатие на карточку: пружинистое «вдавливание» (как на домашнем экране iOS).
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

extension View {
    func appearTransition(_ index: Int) -> some View { modifier(AppearTransition(index: index)) }

    /// Карточки в горизонтальных лентах чуть уменьшаются и бледнеют у краёв экрана.
    func ribbonScrollEffect() -> some View {
        scrollTransition(axis: .horizontal) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.55)
                .scaleEffect(phase.isIdentity ? 1 : 0.93)
        }
    }
}


/// Полоска, которая «вырастает» слева направо при первом появлении. Внутрь передаётся доля 0...1.
struct GrowBar<Content: View>: View {
    @ViewBuilder let content: (CGFloat) -> Content
    @State private var grown = false

    var body: some View {
        content(grown ? 1 : 0)
            .onAppear { withAnimation(.smooth(duration: 0.7).delay(0.05)) { grown = true } }
    }
}


/// Загрузка картинки: по тёмной подложке плавно пробегает мягкий блик (как «скелетон» в системных приложениях).
struct ShimmerView: View {
    @State private var t: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            LinearGradient(
                colors: [.clear, Color.primary.opacity(0.11), .clear],
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: w * 0.8)
            .rotationEffect(.degrees(12))
            .offset(x: -w * 0.8 + w * 1.8 * t)
        }
        .clipped()
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { t = 1 }
        }
    }
}
