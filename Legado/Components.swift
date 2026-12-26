import SwiftUI

// MARK: - MD3 主题

/// 可选的种子主题色。界面里统一用 Color.accentColor 取色，
/// 由 LegadoApp 根据 @AppStorage("themeColorName") 设置 tint。
enum MD3ThemeColor: String, CaseIterable, Identifiable {
    case teal
    case indigo
    case violet
    case rose
    case amber
    case green
    case blue
    case brown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .teal: return "青碧"
        case .indigo: return "靛蓝"
        case .violet: return "紫罗兰"
        case .rose: return "玫红"
        case .amber: return "琥珀"
        case .green: return "松绿"
        case .blue: return "湖蓝"
        case .brown: return "暖棕"
        }
    }

    var color: Color {
        switch self {
        case .teal: return Color(red: 0.00, green: 0.42, blue: 0.40)
        case .indigo: return Color(red: 0.25, green: 0.32, blue: 0.71)
        case .violet: return Color(red: 0.44, green: 0.31, blue: 0.78)
        case .rose: return Color(red: 0.75, green: 0.22, blue: 0.38)
        case .amber: return Color(red: 0.72, green: 0.45, blue: 0.05)
        case .green: return Color(red: 0.16, green: 0.50, blue: 0.25)
        case .blue: return Color(red: 0.05, green: 0.44, blue: 0.72)
        case .brown: return Color(red: 0.48, green: 0.33, blue: 0.20)
        }
    }
}

/// 深色模式设置，存 @AppStorage("appearanceMode")。
enum MD3Appearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// MD3 语义色：用系统动态色打底，深浅模式自动适配；
/// primaryContainer 一类容器色用主题色低透明度模拟动态取色。
enum MD3Color {
    static var surface: Color { Color(uiColor: .systemBackground) }
    static var surfaceContainerLow: Color { Color(uiColor: .secondarySystemBackground) }
    static var surfaceContainer: Color { Color(uiColor: .secondarySystemBackground) }
    static var surfaceContainerHigh: Color { Color(uiColor: .tertiarySystemBackground) }
    static var onSurface: Color { Color.primary }
    static var onSurfaceVariant: Color { Color.secondary }
    static var outlineVariant: Color { Color(uiColor: .separator) }
    static var primary: Color { Color.accentColor }
    static var primaryContainer: Color { Color.accentColor.opacity(0.16) }
    static var secondaryContainer: Color { Color.accentColor.opacity(0.10) }
    static var error: Color { Color.red }
    static var errorContainer: Color { Color.red.opacity(0.12) }
}

enum MD3Radius {
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let extraLarge: CGFloat = 28
}

// MARK: - 卡片

struct MD3CardModifier: ViewModifier {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = MD3Radius.large
    var fill: Color = MD3Color.surfaceContainerLow

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func md3Card(padding: CGFloat = 16,
                 cornerRadius: CGFloat = MD3Radius.large,
                 fill: Color = MD3Color.surfaceContainerLow) -> some View {
        modifier(MD3CardModifier(padding: padding, cornerRadius: cornerRadius, fill: fill))
    }
}

// MARK: - 按钮（MD3 全圆角）

struct MD3ButtonStyle: ButtonStyle {
    enum Kind {
        case filled
        case tonal
        case outlined
    }

    var kind: Kind = .filled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .overlay {
                if kind == .outlined {
                    Capsule().strokeBorder(MD3Color.outlineVariant, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    private var foreground: Color {
        switch kind {
        case .filled: return .white
        case .tonal, .outlined: return MD3Color.primary
        }
    }

    private var background: Color {
        switch kind {
        case .filled: return MD3Color.primary
        case .tonal: return MD3Color.primaryContainer
        case .outlined: return Color.clear
        }
    }
}

// MARK: - 封面图

/// 书籍封面：有 URL 用 AsyncImage，加载中/失败/无 URL 时显示
/// 按书名哈希取色的占位封面（书名首字），不放假图。
struct CoverImage: View {
    let urlString: String
    let title: String
    var width: CGFloat = 56
    var height: CGFloat = 78

    var body: some View {
        Group {
            if let url = URL(string: urlString.trimmingCharacters(in: .whitespaces)),
               !urlString.trimmingCharacters(in: .whitespaces).isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        placeholder
                    case .empty:
                        placeholder
                            .overlay { ProgressView().controlSize(.small) }
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: MD3Radius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MD3Radius.medium, style: .continuous)
                .strokeBorder(MD3Color.outlineVariant.opacity(0.5), lineWidth: 0.5)
        }
    }

    private var placeholder: some View {
        let hue = Self.hue(for: title)
        return ZStack {
            LinearGradient(
                colors: [
                    Color(hue: hue, saturation: 0.45, brightness: 0.72),
                    Color(hue: hue, saturation: 0.60, brightness: 0.52)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(String(title.prefix(2)))
                .font(.system(size: max(13, width * 0.30), weight: .bold, design: .serif))
                .foregroundStyle(.white.opacity(0.95))
                .multilineTextAlignment(.center)
                .padding(4)
        }
    }

    private static func hue(for text: String) -> Double {
        var hash = 0
        for scalar in text.unicodeScalars {
            hash = (hash &* 31) &+ Int(scalar.value)
        }
        return Double(abs(hash) % 360) / 360.0
    }
}

// MARK: - 徽标 / 芯片

/// 未读章节数徽标，0 时不显示。
struct UnreadBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count > 999 ? "999+" : "\(count)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(MD3Color.error, in: Capsule())
        }
    }
}

/// MD3 filter chip。
struct MD3Chip: View {
    let title: String
    var systemImage: String? = nil
    var selected: Bool = false
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption)
                }
                Text(title)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .foregroundStyle(selected ? MD3Color.primary : MD3Color.onSurfaceVariant)
            .background(
                selected ? MD3Color.primaryContainer : MD3Color.surfaceContainer,
                in: RoundedRectangle(cornerRadius: MD3Radius.small, style: .continuous)
            )
            .overlay {
                if !selected {
                    RoundedRectangle(cornerRadius: MD3Radius.small, style: .continuous)
                        .strokeBorder(MD3Color.outlineVariant, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// 只展示信息的 assist chip（分类、字数等）。
struct MD3InfoChip: View {
    let title: String
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption2)
            }
            Text(title).font(.caption).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(MD3Color.onSurfaceVariant)
        .background(MD3Color.secondaryContainer,
                    in: RoundedRectangle(cornerRadius: MD3Radius.small, style: .continuous))
    }
}

// MARK: - 书籍行

/// 列表式书籍行（封面 + 书名 + 作者 + 附加行 + 未读徽标），
/// 书架 / 发现 / 搜索共用。附加行由调用方按真实数据拼。
struct MD3BookRow: View {
    let book: Book
    var lines: [String] = []
    var badge: Int = 0

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverImage(urlString: book.coverUrl, title: book.name)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(book.name.isEmpty ? "未命名" : book.name)
                        .font(.headline)
                        .foregroundStyle(MD3Color.onSurface)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    UnreadBadge(count: badge)
                }
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.subheadline)
                        .foregroundStyle(MD3Color.onSurfaceVariant)
                        .lineLimit(1)
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    if !line.isEmpty {
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(MD3Color.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 进度条

struct MD3ProgressBar: View {
    /// 0...1
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(MD3Color.primaryContainer)
                Capsule()
                    .fill(MD3Color.primary)
                    .frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: 4)
    }
}

// MARK: - 空状态 / 加载 / 错误

struct MD3EmptyState: View {
    let systemImage: String
    let title: String
    var message: String = ""
    var primaryTitle: String? = nil
    var primaryAction: () -> Void = {}
    var secondaryTitle: String? = nil
    var secondaryAction: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(MD3Color.primaryContainer)
                    .frame(width: 88, height: 88)
                Image(systemName: systemImage)
                    .font(.system(size: 36))
                    .foregroundStyle(MD3Color.primary)
            }
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(MD3Color.onSurface)
            if !message.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }
            if let primaryTitle {
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(MD3ButtonStyle(kind: .filled))
            }
            if let secondaryTitle {
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(MD3ButtonStyle(kind: .tonal))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 48)
    }
}

struct MD3LoadingView: View {
    var text: String = "加载中…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(MD3Color.onSurfaceVariant)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

struct MD3ErrorView: View {
    let message: String
    var retryTitle: String = "重试"
    var retry: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30))
                .foregroundStyle(MD3Color.error)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(MD3Color.onSurfaceVariant)
                .multilineTextAlignment(.center)
            Button(retryTitle, action: retry)
                .buttonStyle(MD3ButtonStyle(kind: .tonal))
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
    }
}

// MARK: - 流式布局（chips 换行）

struct MD3FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widest = max(widest, x - spacing)
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        widest = max(widest, x - spacing)
        let width = proposal.width ?? max(widest, 0)
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 格式化

enum MD3Format {
    /// 秒 → “1 小时 20 分” / “35 分” / “40 秒”
    static func duration(seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) 秒" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
        }
        return "\(minutes) 分"
    }

    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "今天 HH:mm"
        } else if Calendar.current.isDateInYesterday(date) {
            formatter.dateFormat = "昨天 HH:mm"
        } else {
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
        }
        return formatter.string(from: date)
    }

    /// 把 HTML 片段转成纯文本（RSS 摘要、正文兜底清理共用）。
    static func plainText(fromHTML html: String) -> String {
        var text = html
        let replacements: [(String, String)] = [
            ("(?i)<br\\s*/?>", "\n"),
            ("(?i)</p\\s*>", "\n\n"),
            ("(?i)</div\\s*>", "\n"),
            ("(?i)<[^>]+>", "")
        ]
        for (pattern, replacement) in replacements {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: .regularExpression)
        }
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")
        ]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
