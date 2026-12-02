import SwiftUI

struct ProxiesView: View {
    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var vpnManager: VPNManager

    @State private var selectedGroupName: String = ""

    private var currentGroup: ProxyGroupInfo? {
        if let match = vpnManager.groups.first(where: { $0.name == selectedGroupName }) {
            return match
        }
        return vpnManager.groups.first
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if vpnManager.groups.isEmpty {
                    emptyState
                } else {
                    groupTabs
                    Divider()
                    if let group = currentGroup {
                        nodeList(for: group)
                    }
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("节点")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if let group = currentGroup {
                        Button {
                            Task {
                                await vpnManager.testGroupDelays(group)
                            }
                        } label: {
                            if vpnManager.isTestingGroup {
                                ProgressView()
                            } else {
                                Label("一键测速", systemImage: "bolt.horizontal.fill")
                            }
                        }
                        .disabled(!vpnManager.isConnected || vpnManager.isTestingGroup)
                    }
                }
            }
            .onAppear {
                if vpnManager.isConnected {
                    Task { await vpnManager.refreshProxies() }
                } else {
                    vpnManager.syncOfflineSummary(from: profileStore)
                }
                if selectedGroupName.isEmpty, let first = vpnManager.groups.first {
                    selectedGroupName = first.name
                }
            }
            .onChange(of: vpnManager.groups) { newGroups in
                if !newGroups.contains(where: { $0.name == selectedGroupName }) {
                    selectedGroupName = newGroups.first?.name ?? ""
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "server.rack")
                .font(.system(size: 44))
                .foregroundColor(.secondary)
            Text("暂无节点信息")
                .font(.headline)
            Text("请先在「配置」页面导入 Clash YAML 配置文件。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var groupTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(vpnManager.groups) { group in
                    let isSelected = group.name == currentGroup?.name
                    Button {
                        selectedGroupName = group.name
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                                .font(.subheadline.weight(.semibold))
                            Text(group.now.isEmpty ? group.type : group.now)
                                .font(.caption2)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundColor(isSelected ? .white : .primary)
                        .background(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                        .cornerRadius(10)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func nodeList(for group: ProxyGroupInfo) -> some View {
        List {
            Section {
                ForEach(group.all) { node in
                    nodeRow(node: node, group: group)
                }
            } header: {
                HStack {
                    Text("\(group.name) (\(group.type))")
                    Spacer()
                    Text("\(group.all.count) 个节点")
                }
            } footer: {
                if !vpnManager.isConnected {
                    Text("提示：未连接时可预先切换默认节点；连接代理后可点击右侧延迟或右上角「一键测速」测量真机延迟。")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func nodeRow(node: ProxyNodeInfo, group: ProxyGroupInfo) -> some View {
        let isActive = group.now == node.name
        let delay = vpnManager.delays[node.name] ?? (node.delay != 0 ? node.delay : nil)
        let isTesting = vpnManager.testingNodes.contains(node.name)

        return HStack(spacing: 12) {
            Button {
                guard group.selectable else { return }
                Task {
                    await vpnManager.selectProxy(groupName: group.name, proxyName: node.name)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(isActive ? .accentColor : .secondary)
                        .font(.title3)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(node.name)
                            .font(.body)
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text(node.type)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Task {
                    await vpnManager.testNodeDelay(node.name)
                }
            } label: {
                Group {
                    if isTesting {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Text(SpeedFormatter.delayText(delay))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(SpeedFormatter.delayColor(delay))
                            .monospacedDigit()
                    }
                }
                .frame(minWidth: 54, alignment: .trailing)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(.tertiarySystemGroupedBackground))
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .disabled(isTesting || node.name == "DIRECT" || node.name == "REJECT")
        }
        .padding(.vertical, 2)
    }
}
