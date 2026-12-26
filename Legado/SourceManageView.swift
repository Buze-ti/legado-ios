import SwiftUI
import UniformTypeIdentifiers

/// 书源管理：导入（文件 / 粘贴 / 链接）、启用禁用、设为当前、删除、登录信息。
/// 复用自书阁 ProfileView 的书源管理部分。
struct SourceListView: View {
    @EnvironmentObject var sourceStore: SourceStore
    @State private var showImporter = false
    @State private var showPaste = false
    @State private var showUrlImport = false
    @State private var message = ""

    var body: some View {
        List {
            if sourceStore.sources.isEmpty {
                EmptyStateView(
                    icon: "tray.and.arrow.down",
                    title: "还没有书源",
                    message: "点右上角 + 导入书源 JSON 文件，\n或粘贴内容、输入链接导入。"
                )
            }
            ForEach(sourceStore.sources) { source in
                NavigationLink(destination: SourceDetailView(source: source)) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(source.bookSourceName)
                                .foregroundColor(.primary)
                            if source.bookSourceUrl == sourceStore.currentSource?.bookSourceUrl {
                                Text("使用中")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Theme.accent.opacity(0.15))
                                    .foregroundColor(Theme.accent)
                                    .cornerRadius(4)
                            }
                            Spacer()
                            if !source.enabled {
                                Text("已禁用")
                                    .font(.caption)
                                    .foregroundColor(Theme.secondaryText)
                            }
                        }
                        Text(source.bookSourceUrl)
                            .font(.caption)
                            .foregroundColor(Theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        sourceStore.removeSource(url: source.bookSourceUrl)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    Button {
                        sourceStore.currentSourceUrl = source.bookSourceUrl
                    } label: {
                        Label("设为当前", systemImage: "checkmark.circle")
                    }
                    .tint(Theme.accent)
                }
            }
        }
        .navigationTitle("书源管理")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showImporter = true
                    } label: {
                        Label("从文件导入", systemImage: "doc")
                    }
                    Button {
                        showPaste = true
                    } label: {
                        Label("粘贴 JSON 导入", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showUrlImport = true
                    } label: {
                        Label("输入链接导入", systemImage: "link")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .text, .data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                var total = 0
                for url in urls {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let count = try? sourceStore.importSources(from: data) {
                        total += count
                    }
                }
                message = total > 0 ? "成功导入 \(total) 个书源" : "导入失败：文件不是有效的书源 JSON"
            case .failure(let error):
                message = "导入失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showPaste) {
            PasteImportView(message: $message)
                .environmentObject(sourceStore)
        }
        .sheet(isPresented: $showUrlImport) {
            UrlImportView(message: $message)
                .environmentObject(sourceStore)
        }
        .alert("书源导入", isPresented: Binding(
            get: { !message.isEmpty },
            set: { if !$0 { message = "" } }
        )) {
            Button("好", role: .cancel) { message = "" }
        } message: {
            Text(message)
        }
    }
}

struct PasteImportView: View {
    @EnvironmentObject var sourceStore: SourceStore
    @Environment(\.dismiss) var dismiss
    @Binding var message: String
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(8)
                    .background(Color.gray.opacity(0.08))
                    .cornerRadius(10)
                    .padding()
                Spacer()
            }
            .navigationTitle("粘贴书源 JSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        do {
                            let count = try sourceStore.importSources(
                                from: Data(text.utf8)
                            )
                            message = count > 0
                                ? "成功导入 \(count) 个书源"
                                : "导入失败：内容不是有效的书源 JSON"
                        } catch {
                            message = "导入失败：\(error.localizedDescription)"
                        }
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct UrlImportView: View {
    @EnvironmentObject var sourceStore: SourceStore
    @Environment(\.dismiss) var dismiss
    @Binding var message: String
    @State private var urlText = ""
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            Form {
                Section("书源链接") {
                    TextField("https://…/source.json", text: $urlText)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                }
                if isLoading {
                    HStack {
                        ProgressView()
                        Text("下载中…")
                    }
                }
            }
            .navigationTitle("链接导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { Task { await importFromUrl() } }
                        .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isLoading)
                }
            }
        }
    }

    private func importFromUrl() async {
        var trimmed = urlText.trimmingCharacters(in: .whitespaces)
        // legado://import/bookSource?src=<url> 形式
        if trimmed.hasPrefix("legado://"),
           let components = URLComponents(string: trimmed),
           let src = components.queryItems?.first(where: { $0.name == "src" })?.value {
            trimmed = src
        }
        guard let url = URL(string: trimmed) else {
            message = "链接无效"
            dismiss()
            return
        }
        isLoading = true
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            var count = (try? sourceStore.importSources(from: data)) ?? 0
            if count == 0, let html = String(data: data, encoding: .utf8) {
                // yck2027 等书源站的网页链接：从页面里找 JSON 书源链接再下载
                let patterns = [
                    #"https?://[^\s"'<>]+/yuedu/shuyuan/json/id/\d+\.json"#,
                    #"https?://[^\s"'<>]+\.json(?:\?[^\s"'<>]*)?"#
                ]
                var candidates: [String] = []
                for pattern in patterns {
                    if let regex = try? NSRegularExpression(pattern: pattern) {
                        for match in regex.matches(
                            in: html, range: NSRange(html.startIndex..., in: html)) {
                            if let range = Range(match.range, in: html) {
                                candidates.append(String(html[range]))
                            }
                        }
                    }
                    if !candidates.isEmpty { break }
                }
                for candidate in Array(Set(candidates)).prefix(20) {
                    guard let candidateUrl = URL(string: candidate) else { continue }
                    if let (jsonData, _) = try? await URLSession.shared.data(from: candidateUrl),
                       let imported = try? sourceStore.importSources(from: jsonData) {
                        count += imported
                    }
                }
            }
            message = count > 0 ? "成功导入 \(count) 个书源" : "导入失败：链接内容不是书源 JSON"
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
        isLoading = false
        dismiss()
    }
}

// MARK: - 书源详情（启用/当前/登录信息）

struct SourceDetailView: View {
    @EnvironmentObject var sourceStore: SourceStore
    let source: LegadoSource
    @State private var loginValues: [String: String] = [:]
    @State private var actionMessage = ""
    @State private var isRunningAction = false

    private var currentSource: LegadoSource {
        sourceStore.sources.first { $0.bookSourceUrl == source.bookSourceUrl } ?? source
    }

    var body: some View {
        Form {
            Section("书源") {
                LabeledContent("名称", value: currentSource.bookSourceName)
                LabeledContent("地址", value: currentSource.bookSourceUrl)
                if !currentSource.bookSourceGroup.isEmpty {
                    LabeledContent("分组", value: currentSource.bookSourceGroup)
                }
                Toggle("启用", isOn: Binding(
                    get: { currentSource.enabled },
                    set: { sourceStore.setEnabled($0, url: source.bookSourceUrl) }
                ))
                Button {
                    sourceStore.currentSourceUrl = source.bookSourceUrl
                } label: {
                    HStack {
                        Text("设为当前书源")
                        Spacer()
                        if sourceStore.currentSource?.bookSourceUrl == source.bookSourceUrl {
                            Image(systemName: "checkmark")
                                .foregroundColor(Theme.accent)
                        }
                    }
                }
                Button {
                    Task { await testSearch() }
                } label: {
                    HStack {
                        Text("测试搜索「斗罗大陆」")
                        if isRunningAction {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isRunningAction)
            }

            let fields = sourceStore.loginFields(for: currentSource)
            if !fields.isEmpty {
                Section("登录信息") {
                    ForEach(fields) { field in
                        if field.type == "button" {
                            Button {
                                Task { await runAction(field) }
                            } label: {
                                HStack {
                                    Text(field.name)
                                    if isRunningAction {
                                        Spacer()
                                        ProgressView()
                                    }
                                }
                            }
                            .disabled(isRunningAction)
                        } else if field.type == "password" {
                            SecureField(field.name, text: binding(for: field.name))
                        } else if field.type == "select" && !field.chars.isEmpty {
                            Picker(field.name, selection: binding(for: field.name)) {
                                ForEach(field.chars, id: \.self) { option in
                                    Text(option).tag(option)
                                }
                            }
                        } else {
                            TextField(field.name, text: binding(for: field.name))
                                .autocorrectionDisabled()
                        }
                    }
                    Button("保存登录信息") {
                        saveLoginInfo()
                        actionMessage = "已保存"
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    sourceStore.removeSource(url: source.bookSourceUrl)
                } label: {
                    Text("删除书源")
                }
            }
        }
        .navigationTitle(currentSource.bookSourceName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            loginValues = sourceStore.loginInfo[source.bookSourceUrl] ?? [:]
            // select 字段填默认值，保证保存后 getLoginInfo 能读到筛选值
            for field in sourceStore.loginFields(for: currentSource)
            where field.type == "select" && (loginValues[field.name] ?? "").isEmpty {
                loginValues[field.name] = field.defaultValue.isEmpty
                    ? (field.chars.first ?? "") : field.defaultValue
            }
        }
        .alert("提示", isPresented: Binding(
            get: { !actionMessage.isEmpty },
            set: { if !$0 { actionMessage = "" } }
        )) {
            Button("好", role: .cancel) { actionMessage = "" }
        } message: {
            Text(actionMessage)
        }
    }

    private func binding(for name: String) -> Binding<String> {
        Binding(
            get: { loginValues[name] ?? "" },
            set: { loginValues[name] = $0 }
        )
    }

    private func saveLoginInfo() {
        sourceStore.loginInfo[source.bookSourceUrl] = loginValues
        sourceStore.engine(for: currentSource).invalidateHeaders()
    }

    private func testSearch() async {
        isRunningAction = true
        do {
            let books = try await sourceStore.engine(for: currentSource)
                .search(keyword: "斗罗大陆")
            actionMessage = "搜索成功：\(books.count) 本，第一本《\(books.first?.title ?? "")》"
        } catch {
            actionMessage = "搜索失败：\(error.localizedDescription)"
        }
        isRunningAction = false
    }

    private func runAction(_ field: LoginField) async {
        saveLoginInfo()
        guard !field.action.isEmpty else { return }
        isRunningAction = true
        do {
            let result = try await sourceStore.engine(for: currentSource)
                .runLoginAction(field.action)
            actionMessage = result.isEmpty ? "已执行：\(field.name)" : result
        } catch {
            actionMessage = "执行失败：\(error.localizedDescription)"
        }
        isRunningAction = false
    }
}
