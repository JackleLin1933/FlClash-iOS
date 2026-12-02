import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var vpnManager: VPNManager

    @State private var selectedTab = 0
    @State private var importAlertMessage: String?

    var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView()
                .tabItem {
                    Label("仪表盘", systemImage: "gauge.medium")
                }
                .tag(0)

            ProxiesView()
                .tabItem {
                    Label("节点", systemImage: "server.rack")
                }
                .tag(1)

            ProfilesView()
                .tabItem {
                    Label("配置", systemImage: "doc.text")
                }
                .tag(2)
        }
        .onAppear {
            vpnManager.syncOfflineSummary(from: profileStore)
        }
        .onOpenURL { url in
            handleIncomingYAMLFile(url)
        }
        .alert("导入结果", isPresented: Binding(
            get: { importAlertMessage != nil },
            set: { if !$0 { importAlertMessage = nil } }
        )) {
            Button("确定", role: .cancel) { importAlertMessage = nil }
        } message: {
            Text(importAlertMessage ?? "")
        }
    }

    private func handleIncomingYAMLFile(_ url: URL) {
        let needsStop = url.startAccessingSecurityScopedResource()
        defer {
            if needsStop {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            guard let content = String(data: data, encoding: .utf8) else {
                importAlertMessage = "无法将文件解码为 UTF-8 YAML 文本。"
                return
            }
            let name = url.deletingPathExtension().lastPathComponent
            let imported = try profileStore.importYAML(name: name, content: content)
            selectedTab = 2
            if vpnManager.isConnected {
                Task { await vpnManager.reloadTunnelConfig() }
            } else {
                vpnManager.syncOfflineSummary(from: profileStore)
            }
            importAlertMessage = "已成功导入配置：\(imported.name)"
        } catch {
            importAlertMessage = "导入文件失败：\(error.localizedDescription)"
        }
    }
}
