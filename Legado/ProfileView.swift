import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var statsStore: StatsStore

    @AppStorage("themeColorName") private var themeColorName = MD3ThemeColor.teal.rawValue
    @AppStorage("appearanceMode") private var appearanceMode = MD3Appearance.system.rawValue

    private var todaySeconds: Double {
        statsStore.records
            .filter { Calendar.current.isDateInToday($0.date) }
            .reduce(0) { $0 + $1.seconds }
    }

    private var weekSeconds: Double {
        let start = Calendar.current.date(byAdding: .day, value: -6,
                                          to: Calendar.current.startOfDay(for: Date())) ?? Date()
        return statsStore.records
            .filter { $0.date >= start }
            .reduce(0) { $0 + $1.seconds }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    headerCard
                    statsCard
                    entriesCard
                    settingsCard
                    aboutCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(MD3Color.surface)
            .navigationTitle("我的")
        }
    }

    private var headerCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(MD3Color.primaryContainer)
                    .frame(width: 64, height: 64)
                Image(systemName: "book.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(MD3Color.primary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("阅读")
                    .font(.title3.weight(.bold))
                Text("书架 \(libraryStore.shelf.count) 本 · 书源 \(sourceStore.sources.filter { $0.enabled }.count) / \(sourceStore.sources.count) 已启用")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .md3Card(padding: 18, cornerRadius: MD3Radius.extraLarge)
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("阅读时长", systemImage: "clock")
                .font(.headline)
            HStack(spacing: 0) {
                statItem(title: "今天", seconds: todaySeconds)
                statItem(title: "近 7 天", seconds: weekSeconds)
                statItem(title: "累计", seconds: statsStore.totalSeconds)
            }
        }
        .md3Card()
    }

    private func statItem(title: String, seconds: Double) -> some View {
        VStack(spacing: 4) {
            Text(MD3Format.duration(seconds: seconds))
                .font(.title3.weight(.bold))
                .foregroundStyle(MD3Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption)
                .foregroundStyle(MD3Color.onSurfaceVariant)
        }
        .frame(maxWidth: .infinity)
    }

    private var entriesCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                SourceManageView()
            } label: {
                entryRow(systemImage: "server.rack",
                         title: "书源管理",
                         subtitle: "\(sourceStore.sources.count) 个书源，\(sourceStore.sources.filter { $0.enabled }.count) 个已启用")
            }
            .buttonStyle(.plain)
            Divider().padding(.leading, 56)
            NavigationLink {
                ReadingRecordsView()
            } label: {
                entryRow(systemImage: "list.bullet.rectangle",
                         title: "阅读记录",
                         subtitle: statsStore.records.isEmpty
                            ? "还没有阅读记录"
                            : "共 \(statsStore.records.count) 条")
            }
            .buttonStyle(.plain)
        }
        .md3Card(padding: 8)
    }

    private func entryRow(systemImage: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: MD3Radius.medium, style: .continuous)
                    .fill(MD3Color.primaryContainer)
                    .frame(width: 44, height: 44)
                Image(systemName: systemImage)
                    .foregroundStyle(MD3Color.primary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(MD3Color.onSurface)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(MD3Color.onSurfaceVariant)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("外观", systemImage: "paintpalette")
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                Text("主题色")
                    .font(.subheadline.weight(.medium))
                MD3FlowLayout(spacing: 14) {
                    ForEach(MD3ThemeColor.allCases) { theme in
                        Button {
                            themeColorName = theme.rawValue
                        } label: {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(theme.color)
                                    .frame(width: 38, height: 38)
                                    .overlay {
                                        if themeColorName == theme.rawValue {
                                            Image(systemName: "checkmark")
                                                .font(.footnote.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                Text(theme.label)
                                    .font(.caption2)
                                    .foregroundStyle(MD3Color.onSurfaceVariant)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("深色模式")
                    .font(.subheadline.weight(.medium))
                Picker("深色模式", selection: $appearanceMode) {
                    ForEach(MD3Appearance.allCases) { mode in
                        Text(mode.label).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .md3Card()
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("关于", systemImage: "info.circle")
                .font(.headline)
            Text("阅读 Legado（iOS）\(appVersion)")
                .font(.subheadline)
                .foregroundStyle(MD3Color.onSurfaceVariant)
            Text("书源、书架和阅读记录都保存在本机。带 Token 的书源不要分享给别人。")
                .font(.footnote)
                .foregroundStyle(MD3Color.onSurfaceVariant)
        }
        .md3Card()
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        if version.isEmpty { return "" }
        return build.isEmpty ? "v\(version)" : "v\(version) (\(build))"
    }
}

// MARK: - 阅读记录

struct ReadingRecordsView: View {
    @EnvironmentObject private var statsStore: StatsStore

    private var sortedRecords: [ReadRecord] {
        statsStore.records.sorted { $0.date > $1.date }
    }

    var body: some View {
        Group {
            if sortedRecords.isEmpty {
                ScrollView {
                    MD3EmptyState(
                        systemImage: "list.bullet.rectangle",
                        title: "还没有阅读记录",
                        message: "读一会儿书，这里会记下每次阅读的时长。"
                    )
                }
            } else {
                List {
                    ForEach(sortedRecords) { record in
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: MD3Radius.medium,
                                                 style: .continuous)
                                    .fill(MD3Color.primaryContainer)
                                    .frame(width: 42, height: 42)
                                Image(systemName: "book")
                                    .foregroundStyle(MD3Color.primary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.bookName)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Text(MD3Format.dateTime(record.date))
                                    .font(.caption)
                                    .foregroundStyle(MD3Color.onSurfaceVariant)
                            }
                            Spacer(minLength: 0)
                            Text(MD3Format.duration(seconds: record.seconds))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(MD3Color.primary)
                        }
                        .md3Card(padding: 12)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(MD3Color.surface)
        .navigationTitle("阅读记录")
        .navigationBarTitleDisplayMode(.inline)
    }
}
