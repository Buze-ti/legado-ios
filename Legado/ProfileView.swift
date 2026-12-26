import SwiftUI

/// 我的：照安卓 Legado，书源管理 / 阅读记录 / 阅读统计 / 设置入口。
struct ProfileView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var sourceStore: SourceStore
    @EnvironmentObject var stats: ReadingStatsStore
    @AppStorage("appAppearance") private var appAppearance: String = "system"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(Theme.accent.opacity(0.15))
                                .frame(width: 56, height: 56)
                            Image(systemName: "book.closed.fill")
                                .font(.title2)
                                .foregroundColor(Theme.accent)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("阅读 Legado")
                                .font(.headline)
                            Text("书架 \(store.shelfBooks.count) 本 · 书源 \(sourceStore.sources.count) 个 · 累计阅读 \(formatDuration(stats.totalSeconds))")
                                .font(.caption)
                                .foregroundColor(Theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    NavigationLink(destination: SourceListView()) {
                        Label("书源管理", systemImage: "tray.and.arrow.down")
                    }
                    NavigationLink(destination: ReadingRecordView()) {
                        Label("阅读记录", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink(destination: StatsView()) {
                        Label("阅读统计", systemImage: "chart.bar.fill")
                    }
                }

                Section("设置") {
                    Picker(selection: $appAppearance) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色（夜间）").tag("dark")
                    } label: {
                        Label("外观", systemImage: "circle.lefthalf.filled")
                    }
                }

                Section {
                    NavigationLink(destination: AboutView()) {
                        Label("关于", systemImage: "info.circle")
                    }
                }
            }
            .navigationTitle("我的")
        }
    }
}

/// 阅读记录：按最近阅读时间排书架里的书，点开继续读。
struct ReadingRecordView: View {
    @EnvironmentObject var store: LibraryStore

    private var records: [Book] {
        store.shelfBooks
            .filter { $0.lastReadAt != nil }
            .sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
    }

    var body: some View {
        Group {
            if records.isEmpty {
                ScrollView {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: "还没有阅读记录",
                        message: "开始阅读后，这里会按时间列出你读过的书。"
                    )
                }
            } else {
                List(records) { book in
                    NavigationLink(destination: BookDetailView(book: book)) {
                        HStack(spacing: 12) {
                            BookCoverView(book: book, width: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(book.title)
                                    .font(.subheadline.bold())
                                    .lineLimit(1)
                                if book.chapters.indices.contains(book.lastReadChapterIndex) {
                                    Text("读到：\(book.chapters[book.lastReadChapterIndex].title)")
                                        .font(.caption)
                                        .foregroundColor(Theme.secondaryText)
                                        .lineLimit(1)
                                }
                                if let date = book.lastReadAt {
                                    Text(date, style: .relative)
                                        .font(.caption2)
                                        .foregroundColor(Theme.secondaryText)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(Theme.pageBackground)
        .navigationTitle("阅读记录")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 阅读统计：真实计时数据（今日/本周/本月/累计、连续天数、按书排行）。
struct StatsView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var stats: ReadingStatsStore

    private var topBooks: [(title: String, seconds: Int)] {
        stats.data.secondsByBook
            .map { (title: stats.data.bookTitles[$0.key] ?? "未知书籍", seconds: $0.value) }
            .sorted { $0.seconds > $1.seconds }
            .prefix(10)
            .map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if stats.totalSeconds == 0 {
                    EmptyStateView(
                        icon: "chart.bar",
                        title: "还没有阅读记录",
                        message: "加入书架开始阅读后，\n这里会统计你的阅读时长。"
                    )
                } else {
                    overviewCard
                    weekChart
                    if !topBooks.isEmpty {
                        ranking
                    }
                }
            }
            .padding()
        }
        .background(Theme.pageBackground)
        .navigationTitle("阅读统计")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var overviewCard: some View {
        VStack(spacing: 16) {
            HStack {
                statItem(title: "今日", value: formatDuration(stats.todaySeconds))
                statItem(title: "本周", value: formatDuration(stats.weekSeconds))
                statItem(title: "本月", value: formatDuration(stats.monthSeconds))
                statItem(title: "累计", value: formatDuration(stats.totalSeconds))
            }
            Divider()
            HStack {
                statItem(title: "连续阅读", value: "\(stats.streakDays) 天")
                statItem(title: "书架藏书", value: "\(store.shelfBooks.count) 本")
                statItem(title: "已读章节", value: "\(stats.data.chaptersRead) 章")
                statItem(
                    title: "读完",
                    value: "\(store.shelfBooks.filter { $0.progress >= 1 }.count) 本"
                )
            }
        }
        .padding()
        .background(Theme.cardBackground)
        .cornerRadius(14)
    }

    private func statItem(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline)
                .foregroundColor(.primary)
            Text(title)
                .font(.caption)
                .foregroundColor(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private var weekChart: some View {
        let days = (0..<7).reversed().map { offset -> (label: String, minutes: Int) in
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            let formatter = DateFormatter()
            formatter.dateFormat = "E"
            formatter.locale = Locale(identifier: "zh_CN")
            return (formatter.string(from: date), stats.seconds(daysAgo: offset) / 60)
        }
        let maxMinutes = max(days.map { $0.minutes }.max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "最近 7 天")
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(Array(days.enumerated()), id: \.offset) { pair in
                    VStack(spacing: 6) {
                        Text("\(pair.element.minutes)")
                            .font(.caption2)
                            .foregroundColor(Theme.secondaryText)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Theme.accent.opacity(pair.element.minutes > 0 ? 1 : 0.15))
                            .frame(height: max(CGFloat(pair.element.minutes) / CGFloat(maxMinutes) * 90, 4))
                        Text(pair.element.label)
                            .font(.caption2)
                            .foregroundColor(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding()
        .background(Theme.cardBackground)
        .cornerRadius(14)
    }

    private var ranking: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "阅读时长排行")
            ForEach(Array(topBooks.enumerated()), id: \.offset) { pair in
                HStack {
                    Text("\(pair.offset + 1)")
                        .font(.subheadline.bold())
                        .foregroundColor(Theme.accent)
                        .frame(width: 24)
                    Text(pair.element.title)
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer()
                    Text(formatDuration(pair.element.seconds))
                        .font(.caption)
                        .foregroundColor(Theme.secondaryText)
                }
                if pair.offset < topBooks.count - 1 {
                    Divider()
                }
            }
        }
        .padding()
        .background(Theme.cardBackground)
        .cornerRadius(14)
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("应用", value: "阅读 Legado")
                LabeledContent("版本", value: "1.0（第一版）")
                LabeledContent("系统要求", value: "iOS 16+")
            }
            Section("说明") {
                Text("照安卓 Legado（阅读）的界面布局在 iOS 上重写的阅读器，书源引擎与阅读器复用自书阁项目，未复制 Legado 安卓源码。")
                    .font(.subheadline)
                Text("书源由用户自行导入，应用本身不内置任何书源与书籍内容。")
                    .font(.subheadline)
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }
}
