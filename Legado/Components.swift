import SwiftUI
import UIKit

struct BookCoverView: View {
    let book: Book
    var width: CGFloat = 72

    var body: some View {
        let height = width * 1.4
        ZStack {
            LinearGradient(
                colors: [
                    Color(hue: book.coverHue, saturation: 0.55, brightness: 0.75),
                    Color(hue: book.coverHue, saturation: 0.7, brightness: 0.45)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(spacing: 4) {
                Text(book.title)
                    .font(.system(size: max(width * 0.18, 11), weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Text(book.author)
                    .font(.system(size: max(width * 0.11, 8)))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(6)

            CoverImageView(urlString: book.coverUrl, referer: book.sourceUrl)
        }
        .frame(width: width, height: height)
        .clipped()
        .cornerRadius(6)
        .shadow(color: .black.opacity(0.15), radius: 3, x: 0, y: 2)
    }
}

struct BookRowView: View {
    let book: Book

    var body: some View {
        HStack(spacing: 12) {
            BookCoverView(book: book, width: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.headline)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text([book.author, book.category, book.status]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundColor(Theme.secondaryText)
                    .lineLimit(1)
                if !book.intro.isEmpty {
                    Text(book.intro)
                        .font(.caption)
                        .foregroundColor(Theme.secondaryText)
                        .lineLimit(2)
                }
                if !book.lastChapterTitle.isEmpty {
                    Text("最新：\(book.lastChapterTitle)")
                        .font(.caption2)
                        .foregroundColor(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

struct SectionHeaderView: View {
    let title: String
    var body: some View {
        HStack {
            Rectangle()
                .fill(Theme.accent)
                .frame(width: 3, height: 16)
            Text(title).font(.headline)
            Spacer()
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String = ""

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundColor(Theme.secondaryText.opacity(0.6))
            Text(title)
                .font(.headline)
                .foregroundColor(.primary)
            if !message.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 24)
    }
}

func formatDuration(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds) 秒" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) 分钟" }
    let hours = minutes / 60
    let rest = minutes % 60
    return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
}

/// 封面加载：带 UA/Referer 头、http 升级 https（iOS ATS 拦明文图）、内存缓存。
/// AsyncImage 没法带头，番茄等源的封面是 http 链接，会被 ATS 直接拦掉不显示。
final class CoverImageLoader: ObservableObject {
    @Published var image: UIImage?
    private static let cache = NSCache<NSString, UIImage>()
    private var task: URLSessionDataTask?

    func load(urlString: String, referer: String) {
        var text = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return }
        if text.hasPrefix("//") { text = "https:" + text }
        // ATS 拦截 http 明文图，绝大多数图床 https 同址可用
        if text.lowercased().hasPrefix("http://") {
            text = "https://" + text.dropFirst(7)
        }
        text = text.replacingOccurrences(of: " ", with: "%20")
        guard let url = URL(string: text) else { return }
        if let cached = Self.cache.object(forKey: text as NSString) {
            image = cached
            return
        }
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent")
        if !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        request.cachePolicy = .returnCacheDataElseLoad
        task?.cancel()
        task = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let data = data, let loaded = UIImage(data: data) else { return }
            Self.cache.setObject(loaded, forKey: text as NSString)
            DispatchQueue.main.async { self?.image = loaded }
        }
        task?.resume()
    }

    deinit { task?.cancel() }
}

struct CoverImageView: View {
    let urlString: String
    var referer: String = ""
    @StateObject private var loader = CoverImageLoader()

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.clear
            }
        }
        .onAppear { loader.load(urlString: urlString, referer: referer) }
        .onChange(of: urlString) { newValue in
            loader.load(urlString: newValue, referer: referer)
        }
    }
}
