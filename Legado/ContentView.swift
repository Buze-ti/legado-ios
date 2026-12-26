import SwiftUI
import WebKit

/// 底部四 tab，照安卓 Legado：书架 / 发现 / 订阅 / 我的。
struct ContentView: View {
    @State private var selectedTab = 0
    @State private var browserUrl: String?
    @State private var toastMessage: String?

    var body: some View {
        TabView(selection: $selectedTab) {
            BookshelfView()
                .tabItem { Label("书架", systemImage: "books.vertical") }
                .tag(0)
            ExploreView()
                .tabItem { Label("发现", systemImage: "safari") }
                .tag(1)
            RssView()
                .tabItem { Label("订阅", systemImage: "dot.radiowaves.up.forward") }
                .tag(2)
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.circle") }
                .tag(3)
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourceOpenBrowser)) { note in
            if let url = note.object as? String, !url.isEmpty {
                browserUrl = url
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourceToast)) { note in
            if let text = note.object as? String, !text.isEmpty {
                toastMessage = text
            }
        }
        .sheet(isPresented: Binding(
            get: { browserUrl != nil },
            set: { if !$0 { browserUrl = nil } }
        )) {
            if let url = browserUrl {
                SourceBrowserView(urlString: url)
            }
        }
        .alert("提示", isPresented: Binding(
            get: { toastMessage != nil },
            set: { if !$0 { toastMessage = nil } }
        )) {
            Button("好", role: .cancel) { toastMessage = nil }
        } message: {
            Text(toastMessage ?? "")
        }
    }
}

/// 书源网页登录浏览器：关闭时把 WebView cookie 同步进 URLSession 的 cookie jar，
/// 这样引擎后续请求能带上登录态。
struct SourceBrowserView: View {
    let urlString: String
    var title: String = "网页登录"
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            SourceWebView(urlString: urlString)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            syncCookies()
                            dismiss()
                        }
                    }
                }
        }
    }

    private func syncCookies() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            for cookie in cookies {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }
}

struct SourceWebView: UIViewRepresentable {
    let urlString: String

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        if let url = URL(string: urlString) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
