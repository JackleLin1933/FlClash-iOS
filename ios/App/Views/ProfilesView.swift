import SwiftUI
import UniformTypeIdentifiers

struct ProfilesView: View {
    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var vpnManager: VPNManager

    @State private var showingFileImporter = false
    @State private var showingURLSheet = false
    @State private var showingPasteSheet = false
    @State private var editingProfile: YAMLProfile?
    @State private var alertMessage: String?

    private var yamlContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .data]
        if let yaml = UTType(filenameExtension: "yaml") {
            types.insert(yaml, at: 0)
        }
        if let yml = UTType(filenameExtension: "yml") {
            types.insert(yml, at: 0)
        }
        return types
    }

    var body: some View {
        NavigationView {
            Group {
                if profileStore.profiles.isEmpty {
                    emptyState
                } else {
                    profileList
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("配置")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showingFileImporter = true
                        } label: {
                            Label("导入本地 YAML 文件", systemImage: "doc.badge.plus")
                        }

                        Button {
                            showingURLSheet = true
                        } label: {
                            Label("从订阅链接导入", systemImage: "link.badge.plus")
                        }

                        Button {
                            showingPasteSheet = true
                        } label: {
                            Label("粘贴 YAML 内容", systemImage: "doc.on.clipboard")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.headline)
                    }
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: yamlContentTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
            .sheet(isPresented: $showingURLSheet) {
                ImportURLSheet { name, url in
                    try await profileStore.importFromURL(url, name: name)
                    await syncAfterProfileChange()
                }
            }
            .sheet(isPresented: $showingPasteSheet) {
                ImportPasteSheet { name, yaml in
                    try profileStore.importYAML(name: name, content: yaml)
                    await syncAfterProfileChange()
                }
            }
            .sheet(item: $editingProfile) { profile in
                EditProfileSheet(
                    profile: profile,
                    initialContent: profileStore.readContent(id: profile.id)
                ) { newName, newContent in
                    try profileStore.updateProfileContent(id: profile.id, name: newName, content: newContent)
                    await syncAfterProfileChange()
                }
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("确定", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 46))
                .foregroundColor(.secondary)
            Text("还没有 YAML 配置")
                .font(.headline)
            Text("点击右上角 + 导入本地 .yaml/.yml 文件、订阅链接或直接粘贴配置内容。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            HStack(spacing: 12) {
                Button("导入文件") {
                    showingFileImporter = true
                }
                .buttonStyle(.borderedProminent)

                Button("订阅链接") {
                    showingURLSheet = true
                }
                .buttonStyle(.bordered)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var profileList: some View {
        List {
            ForEach(profileStore.profiles) { profile in
                let isActive = profile.id == profileStore.activeProfile?.id
                Button {
                    profileStore.selectProfile(id: profile.id)
                    Task {
                        await syncAfterProfileChange()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isActive ? .accentColor : .secondary)
                            .font(.title3)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.name)
                                .font(.headline)
                                .foregroundColor(.primary)

                            HStack(spacing: 10) {
                                Text("\(profile.nodeCount) 节点")
                                Text("\(profile.ruleCount) 规则")
                                Text(profile.updatedAt, style: .relative)
                            }
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }

                        Spacer()

                        Button {
                            editingProfile = profile
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .foregroundColor(.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        editingProfile = profile
                    } label: {
                        Label("查看 / 编辑 YAML", systemImage: "square.and.pencil")
                    }

                    if profile.sourceURL != nil {
                        Button {
                            Task {
                                await refreshSubscription(profile.id)
                            }
                        } label: {
                            Label("更新订阅", systemImage: "arrow.clockwise")
                        }
                    }

                    Button(role: .destructive) {
                        profileStore.deleteProfile(id: profile.id)
                        Task { await syncAfterProfileChange() }
                    } label: {
                        Label("删除配置", systemImage: "trash")
                    }
                }
            }
            .onDelete { offsets in
                for index in offsets {
                    let item = profileStore.profiles[index]
                    profileStore.deleteProfile(id: item.id)
                }
                Task { await syncAfterProfileChange() }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let needsStop = url.startAccessingSecurityScopedResource()
            defer {
                if needsStop {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let data = try Data(contentsOf: url)
                guard let content = String(data: data, encoding: .utf8) else {
                    alertMessage = "文件编码不是有效的 UTF-8 文本"
                    return
                }
                let name = url.deletingPathExtension().lastPathComponent
                try profileStore.importYAML(name: name, content: content)
                Task { await syncAfterProfileChange() }
            } catch {
                alertMessage = "导入失败: \(error.localizedDescription)"
            }

        case .failure(let error):
            alertMessage = "选择文件失败: \(error.localizedDescription)"
        }
    }

    private func refreshSubscription(_ id: UUID) async {
        do {
            try await profileStore.refreshProfileFromSource(id: id)
            await syncAfterProfileChange()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func syncAfterProfileChange() async {
        if vpnManager.isConnected {
            await vpnManager.reloadTunnelConfig()
        } else {
            vpnManager.syncOfflineSummary(from: profileStore)
        }
    }
}

private struct ImportURLSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onImport: (String, String) async throws -> Void

    @State private var name = ""
    @State private var urlString = ""
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("订阅信息")) {
                    TextField("配置名称（可选）", text: $name)
                    TextField("https://example.com/subscribe.yaml", text: $urlString)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("从订阅导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit()
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Text("导入")
                        }
                    }
                    .disabled(urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                }
            }
        }
    }

    private func submit() {
        isLoading = true
        errorText = nil
        Task {
            do {
                try await onImport(name, urlString)
                await MainActor.run {
                    isLoading = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isLoading = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

private struct ImportPasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onImport: (String, String) async throws -> Void

    @State private var name = ""
    @State private var yamlText = ""
    @State private var errorText: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("名称")) {
                    TextField("例如：我的节点配置", text: $name)
                }
                Section(header: Text("YAML 内容")) {
                    TextEditor(text: $yamlText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 240)
                }
                if let errorText {
                    Section {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("粘贴 YAML")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            do {
                                try await onImport(name, yamlText)
                                await MainActor.run { dismiss() }
                            } catch {
                                await MainActor.run { errorText = error.localizedDescription }
                            }
                        }
                    }
                    .disabled(yamlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct EditProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: YAMLProfile
    let onSave: (String, String) async throws -> Void

    @State private var name: String
    @State private var content: String
    @State private var errorText: String?

    init(profile: YAMLProfile, initialContent: String, onSave: @escaping (String, String) async throws -> Void) {
        self.profile = profile
        self.onSave = onSave
        _name = State(initialValue: profile.name)
        _content = State(initialValue: initialContent)
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("配置名称")) {
                    TextField("名称", text: $name)
                }
                Section(header: Text("YAML 内容")) {
                    TextEditor(text: $content)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 320)
                }
                if let errorText {
                    Section {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("编辑配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            do {
                                try await onSave(name, content)
                                await MainActor.run { dismiss() }
                            } catch {
                                await MainActor.run { errorText = error.localizedDescription }
                            }
                        }
                    }
                }
            }
        }
    }
}
