import SwiftUI
import UniformTypeIdentifiers

struct SourceTestResult: Identifiable {
    let id = UUID()
    let sourceName: String
    let text: String
}

/// 书源管理：列表 / 启用禁用 / 删除 / 导入（文件、粘贴、链接）/
/// 编辑 JSON / 测试搜索。
struct SourceManageView: View {
    @EnvironmentObject private var sourceStore: SourceStore

    @State private var filterText = ""
    @State private var showFileImporter = false
    @State private var showPasteSheet = false
    @State private var showLinkSheet = false
    @State private var editSource: BookSourceModel? = nil
    @State private var pendingDelete: BookSourceModel? = nil
    @State private var alertMessage: String? = nil
    @State private var isImporting = false
    @State private var testingSourceId: String? = nil
    @State private var testResult: SourceTestResult? = nil

    private var filteredSources: [BookSourceModel] {
        let keyword = filterText.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return sourceStore.sources }
        return sourceStore.sources.filter {
            $0.bookSourceName.localizedCaseInsensitiveContains(keyword)
                || ($0.bookSourceGroup ?? "").localizedCaseInsensitiveContains(keyword)
                || $0.bookSourceUrl.localizedCaseInsensitiveContains(keyword)
        }
    }

    private var groupedSources: [(group: String, sources: [BookSourceModel])] {
        let grouped = Dictionary(grouping: filteredSources) { source in
            let group = (source.bookSourceGroup ?? "").trimmingCharacters(in: .whitespaces)
            return group.isEmpty ? "未分组" : group
        }
        return grouped.keys.sorted().map { (group: $0, sources: grouped[$0] ?? []) }
    }

    private var enabledCount: Int {
        sourceStore.sources.filter { $0.enabled }.count
    }

    var body: some View {
        Group {
            if sourceStore.sources.isEmpty {
                ScrollView {
                    MD3EmptyState(
                        systemImage: "tray.and.arrow.down",
                        title: "还没有书源",
                        message: "从文件、粘贴文本或链接导入 Legado 书源 JSON。",
                        primaryTitle: "从文件导入",
                        primaryAction: { showFileImporter = true },
                        secondaryTitle: "从链接导入",
                        secondaryAction: { showLinkSheet = true }
                    )
                }
            } else {
                List {
                    Section {
                        summaryCard
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(groupedSources, id: \.group) { section in
                        Section(section.group) {
                            ForEach(section.sources) { source in
                                sourceRow(source)
                                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            pendingDelete = source
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .searchable(text: $filterText, prompt: "筛选书源")
            }
        }
        .background(MD3Color.surface)
        .navigationTitle("书源管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if isImporting {
                    ProgressView()
                } else {
                    Menu {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("从文件导入", systemImage: "doc")
                        }
                        Button {
                            showPasteSheet = true
                        } label: {
                            Label("粘贴文本导入", systemImage: "doc.on.clipboard")
                        }
                        Button {
                            showLinkSheet = true
                        } label: {
                            Label("从链接导入", systemImage: "link")
                        }
                        if !sourceStore.sources.isEmpty {
                            Divider()
                            Button {
                                setAllEnabled(true)
                            } label: {
                                Label("全部启用", systemImage: "checkmark.circle")
                            }
                            Button {
                                setAllEnabled(false)
                            } label: {
                                Label("全部禁用", systemImage: "xmark.circle")
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入书源")
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json, .plainText, .text],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .sheet(isPresented: $showPasteSheet) {
            SourcePasteImportSheet { text in
                importData(Data(text.utf8))
            }
        }
        .sheet(isPresented: $showLinkSheet) {
            SourceLinkImportSheet { link in
                importLink(link)
            }
        }
        .sheet(item: $editSource) { source in
            SourceEditSheet(source: source) { updated in
                sourceStore.update(updated)
                alertMessage = "已保存「\(updated.bookSourceName)」。"
            }
        }
        .sheet(item: $testResult) { result in
            SourceTestResultSheet(result: result)
        }
        .alert("删除书源", isPresented: deleteAlertBinding) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let pendingDelete {
                    sourceStore.delete(pendingDelete)
                }
                pendingDelete = nil
            }
        } message: {
            Text("确定删除「\(pendingDelete?.bookSourceName ?? "")」吗？书架里来自这个书源的书将无法更新和阅读。")
        }
        .alert("书源", isPresented: alertBinding) {
            Button("知道了", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } })
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } })
    }

    private var summaryCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "server.rack")
                .font(.title3)
                .foregroundStyle(MD3Color.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text("共 \(sourceStore.sources.count) 个书源")
                    .font(.headline)
                Text("已启用 \(enabledCount) 个")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .md3Card()
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func sourceRow(_ source: BookSourceModel) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(source.bookSourceName)
                    .font(.headline)
                    .foregroundStyle(source.enabled
                                     ? MD3Color.onSurface
                                     : MD3Color.onSurfaceVariant)
                    .lineLimit(1)
                Text(source.bookSourceUrl)
                    .font(.caption)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !(source.exploreUrl ?? "").isEmpty {
                        MD3InfoChip(title: "发现", systemImage: "safari")
                    }
                    if !(source.searchUrl ?? "").isEmpty {
                        MD3InfoChip(title: "搜索", systemImage: "magnifyingglass")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { editSource = source }

            if testingSourceId == source.bookSourceUrl {
                ProgressView()
            }

            Toggle("", isOn: Binding(
                get: { source.enabled },
                set: { sourceStore.setEnabled(source, $0) }
            ))
            .labelsHidden()

            Menu {
                Button {
                    editSource = source
                } label: {
                    Label("编辑 JSON", systemImage: "pencil")
                }
                Button {
                    testSearch(source)
                } label: {
                    Label("测试搜索", systemImage: "checkmark.magnifyingglass")
                }
                .disabled(testingSourceId != nil)
                Divider()
                Button(role: .destructive) {
                    pendingDelete = source
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .md3Card(padding: 14)
    }

    // MARK: - 操作

    private func setAllEnabled(_ enabled: Bool) {
        for source in sourceStore.sources where source.enabled != enabled {
            sourceStore.setEnabled(source, enabled)
        }
    }

    private func testSearch(_ source: BookSourceModel) {
        testingSourceId = source.bookSourceUrl
        Task { @MainActor in
            let text = await SourceEngine.shared.testSearch(source: source)
            testingSourceId = nil
            testResult = SourceTestResult(
                sourceName: source.bookSourceName,
                text: text.isEmpty ? "测试没有返回结果。" : text)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                importData(data)
            } catch {
                alertMessage = "读取文件失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }

    private func importData(_ data: Data) {
        do {
            let count = try sourceStore.importJSON(data)
            alertMessage = "导入成功，共 \(count) 个书源。"
        } catch {
            alertMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    /// 支持普通 http(s) 链接、yck2027 等书源站网页链接（交给引擎解析），
    /// 以及 legado://import/bookSource?src=... 形式。
    private func importLink(_ rawLink: String) {
        let link = Self.normalizedImportLink(rawLink)
        guard !link.isEmpty else {
            alertMessage = "链接为空。"
            return
        }
        isImporting = true
        Task { @MainActor in
            do {
                let count = try await sourceStore.importFromURL(link)
                alertMessage = "导入成功，共 \(count) 个书源。"
            } catch {
                alertMessage = "从链接导入失败：\(error.localizedDescription)"
            }
            isImporting = false
        }
    }

    static func normalizedImportLink(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("legado://") else {
            return trimmed
        }
        // legado://import/bookSource?src=<编码后的真实地址>
        if let components = URLComponents(string: trimmed),
           let src = components.queryItems?.first(where: { $0.name == "src" })?.value,
           !src.isEmpty {
            return src
        }
        return trimmed
    }
}

// MARK: - 粘贴导入

struct SourcePasteImportSheet: View {
    var onImport: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴书源 JSON（单个对象或数组都可以）。")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(8)
                    .background(MD3Color.surfaceContainer,
                                in: RoundedRectangle(cornerRadius: MD3Radius.medium,
                                                     style: .continuous))
                HStack(spacing: 10) {
                    Button("从剪贴板粘贴") {
                        if let paste = UIPasteboard.general.string {
                            text = paste
                        }
                    }
                    .buttonStyle(MD3ButtonStyle(kind: .tonal))
                    Spacer()
                    Button("导入") {
                        onImport(text)
                        dismiss()
                    }
                    .buttonStyle(MD3ButtonStyle(kind: .filled))
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(16)
            .navigationTitle("粘贴导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 链接导入

struct SourceLinkImportSheet: View {
    var onImport: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var link = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://… 或 legado://…", text: $link)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                } footer: {
                    Text("支持书源 JSON 直链、yck2027 等书源站的网页链接，以及 legado://import/bookSource?src=… 链接。")
                }
                Section {
                    Button("从剪贴板粘贴") {
                        if let paste = UIPasteboard.general.string {
                            link = paste.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                }
            }
            .navigationTitle("从链接导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("导入") {
                        onImport(link)
                        dismiss()
                    }
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 编辑书源 JSON

struct SourceEditSheet: View {
    let source: BookSourceModel
    var onSave: (BookSourceModel) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(source.bookSourceName)
                    .font(.headline)
                Text("直接编辑这个书源的 JSON。改 bookSourceUrl 等于换了一个书源，书架里旧书源的书会找不到来源，谨慎修改。")
                    .font(.footnote)
                    .foregroundStyle(MD3Color.onSurfaceVariant)
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(8)
                    .background(MD3Color.surfaceContainer,
                                in: RoundedRectangle(cornerRadius: MD3Radius.medium,
                                                     style: .continuous))
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(MD3Color.error)
                }
            }
            .padding(16)
            .navigationTitle("编辑书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }
                }
            }
            .onAppear {
                if text.isEmpty {
                    text = Self.encode(source)
                }
            }
        }
    }

    private func save() {
        guard let data = text.data(using: .utf8) else {
            errorMessage = "文本编码有问题，无法保存。"
            return
        }
        do {
            let updated = try JSONDecoder().decode(BookSourceModel.self, from: data)
            onSave(updated)
            dismiss()
        } catch {
            errorMessage = "JSON 解析失败：\(error.localizedDescription)"
        }
    }

    private static func encode(_ source: BookSourceModel) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(source),
              let string = String(data: data, encoding: .utf8) else {
            return ""
        }
        return string
    }
}

// MARK: - 测试结果

struct SourceTestResultSheet: View {
    let result: SourceTestResult

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(result.text)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .md3Card()
                    .padding(16)
            }
            .background(MD3Color.surface)
            .navigationTitle("测试搜索 · \(result.sourceName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
