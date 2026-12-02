import SwiftUI
import WebKit

/// Раздел сайта «Почта»: новости (анонсы, онгоинги, релизы), уведомления и личные сообщения.
/// У приложения нет права `messages` в API, поэтому показываются настоящие страницы сайта
/// во встроенном окне. Вход на сайте выполняется один раз и запоминается.
enum MailTab: String, CaseIterable, Identifiable {
    case news, notifications, mail
    var id: String { rawValue }
    var title: String {
        switch self {
        case .news: return "Новости"
        case .notifications: return "Уведомления"
        case .mail: return "Почта"
        }
    }
    func path(nickname: String) -> String {
        let name = nickname.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? nickname
        switch self {
        case .news: return "/\(name)/messages/news"
        case .notifications: return "/\(name)/messages/notifications"
        case .mail: return "/\(name)/dialogs"
        }
    }
}

struct MailView: View {
    @EnvironmentObject var auth: AuthManager
    @AppStorage("mail.tab") private var tabRaw = MailTab.news.rawValue
    @State private var openRef: MediaRef?
    @State private var reloadToken = 0
    @State private var loading = true
    @State private var problem: String?
    @State private var browser: IdentifiedURL?

    private var tab: MailTab { MailTab(rawValue: tabRaw) ?? .news }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Раздел", selection: $tabRaw) {
                ForEach(MailTab.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            if let user = auth.user, let url = URL(string: ShikiConfig.host + tab.path(nickname: user.nickname)) {
                ZStack {
                    SiteWebView(url: url, reloadToken: reloadToken, loading: $loading, problem: $problem) { ref in openRef = ref }
                    if loading && problem == nil { ProgressView().controlSize(.large) }
                    if let problem {
                        VStack(spacing: 14) {
                            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                            Text("Страница не открылась").font(.headline)
                            Text(problem).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Повторить") { self.problem = nil; reloadToken += 1 }
                                .buttonStyle(.glass)
                            Button("Открыть в браузере") { browser = IdentifiedURL(url: url) }
                                .buttonStyle(.glass)
                        }
                        .padding(24)
                    }
                }
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .background(AppBackground())
        .navigationTitle("Почта")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { reloadToken += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .tint(.primary)
                    .accessibilityLabel("Обновить")
            }
        }
        .navigationDestination(item: $openRef) { TitleView(ref: $0) }
        .sheet(item: $browser) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }
}

/// Окно сайта с постоянным входом (cookie хранит система). Ссылки на аниме, мангу и ранобэ открываются
/// в самом приложении, остальные внешние ссылки в браузере.
struct SiteWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int
    @Binding var loading: Bool
    @Binding var problem: String?
    let onTitle: (MediaRef) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        // Как у Safari: некоторые сайты отказывают окнам без этой подписи
        config.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .automatic
        web.scrollView.contentInset.bottom = 90
        web.scrollView.verticalScrollIndicatorInsets.bottom = 90
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pulled(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh
        context.coordinator.web = web
        context.coordinator.loadedURL = url
        context.coordinator.reload = reloadToken
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.loadedURL != url {
            c.loadedURL = url
            c.reload = reloadToken
            web.load(URLRequest(url: url))
        } else if c.reload != reloadToken {
            c.reload = reloadToken
            web.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: SiteWebView
        weak var web: WKWebView?
        var loadedURL: URL?
        var reload = 0
        init(_ parent: SiteWebView) { self.parent = parent }

        @objc func pulled(_ sender: UIRefreshControl) {
            if let url = loadedURL { web?.load(URLRequest(url: url)) }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loading = true
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.loading = false
            webView.scrollView.refreshControl?.endRefreshing()
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(error, webView)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error, webView)
        }
        private func fail(_ error: Error, _ webView: WKWebView) {
            parent.loading = false
            webView.scrollView.refreshControl?.endRefreshing()
            let ns = error as NSError
            if ns.code == NSURLErrorCancelled { return }
            parent.problem = error.localizedDescription
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                parent.problem = "Сайт ответил: ошибка \(http.statusCode)"
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                decisionHandler(.allow); return
            }
            if let ref = Self.mediaRef(url) {
                decisionHandler(.cancel)
                parent.onTitle(ref)
                return
            }
            let siteHost = URL(string: ShikiConfig.host)?.host
            if let host = url.host, host != siteHost, !(host.hasSuffix("." + (siteHost ?? "?"))) {
                decisionHandler(.cancel)
                UIApplication.shared.open(url)
                return
            }
            decisionHandler(.allow)
        }

        /// /animes/z12345-name, /mangas/12345-name, /ranobe/12345-name
        static func mediaRef(_ url: URL) -> MediaRef? {
            guard let host = url.host, host.contains("shikimori") else { return nil }
            let parts = url.path.split(separator: "/").map(String.init)
            guard parts.count == 2 else { return nil }
            let kind: MediaKind
            switch parts[0] {
            case "animes": kind = .anime
            case "mangas": kind = .manga
            case "ranobe": kind = .ranobe
            default: return nil
            }
            let digits = parts[1].drop(while: { !$0.isNumber }).prefix(while: { $0.isNumber })
            guard let id = Int(digits) else { return nil }
            return MediaRef(id: id, kind: kind)
        }
    }
}
