import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var profileStore: ProfileStore
    @EnvironmentObject private var vpnManager: VPNManager

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    connectionCard
                    modeCard
                    speedCard
                    currentNodeCard
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("FlClash iOS")
            .alert("提示", isPresented: Binding(
                get: { vpnManager.errorMessage != nil },
                set: { if !$0 { vpnManager.errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) {
                    vpnManager.errorMessage = nil
                }
            } message: {
                Text(vpnManager.errorMessage ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var connectionCard: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 10, height: 10)
                        Text(vpnManager.statusText)
                            .font(.headline)
                    }

                    Text(profileStore.activeProfile?.name ?? "尚未导入 YAML 配置")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    Task {
                        await vpnManager.toggleConnection(using: profileStore)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if vpnManager.isTransitioning {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        } else {
                            Image(systemName: vpnManager.isConnected ? "stop.fill" : "play.fill")
                        }
                        Text(vpnManager.isConnected ? "断开" : "启动")
                            .fontWeight(.semibold)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(vpnManager.isConnected ? Color.red : Color.accentColor)
                    .clipShape(Capsule())
                }
                .disabled(vpnManager.isTransitioning)
            }

            if let profile = profileStore.activeProfile {
                HStack {
                    Label("\(profile.nodeCount) 个节点", systemImage: "server.rack")
                    Spacer()
                    Label("\(profile.ruleCount) 条规则", systemImage: "list.bullet.rectangle")
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("代理模式")
                .font(.headline)

            Picker("代理模式", selection: Binding(
                get: { vpnManager.mode },
                set: { newMode in
                    Task {
                        await vpnManager.setMode(newMode)
                    }
                }
            )) {
                ForEach(ProxyMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 6) {
                Image(systemName: vpnManager.mode.systemImage)
                    .foregroundColor(.accentColor)
                Text(vpnManager.mode.summary)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("实时网速")
                    .font(.headline)
                Spacer()
                if vpnManager.isConnected {
                    Text("内存 \(SpeedFormatter.formatMemoryMB(vpnManager.traffic.memory)) / 50 MB")
                        .font(.caption)
                        .foregroundColor(vpnManager.traffic.memory > 42 * 1024 * 1024 ? .orange : .secondary)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 12) {
                speedMetricBox(
                    title: "下载速度",
                    value: SpeedFormatter.formatSpeed(vpnManager.traffic.down),
                    subValue: "总计 \(SpeedFormatter.formatBytes(vpnManager.traffic.downTotal))",
                    icon: "arrow.down.circle.fill",
                    color: .blue
                )
                speedMetricBox(
                    title: "上传速度",
                    value: SpeedFormatter.formatSpeed(vpnManager.traffic.up),
                    subValue: "总计 \(SpeedFormatter.formatBytes(vpnManager.traffic.upTotal))",
                    icon: "arrow.up.circle.fill",
                    color: .green
                )
            }

            SpeedSparklineView(samples: vpnManager.speedHistory)
                .frame(height: 68)

            HStack {
                Label("活跃连接: \(vpnManager.traffic.connections)", systemImage: "network")
                Spacer()
                Text(vpnManager.isConnected ? "每秒实时刷新" : "未连接")
            }
            .font(.caption)
            .foregroundColor(.secondary)
            .monospacedDigit()
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private var currentNodeCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("当前节点")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(vpnManager.activeNodeName)
                    .font(.headline)
                    .lineLimit(1)
            }

            Spacer()

            let currentDelay = vpnManager.activeNodeDelay
            Text(SpeedFormatter.delayText(currentDelay))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(SpeedFormatter.delayColor(currentDelay))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(.tertiarySystemGroupedBackground))
                .cornerRadius(8)

            Button {
                let target = vpnManager.activeNodeName
                Task {
                    await vpnManager.testNodeDelay(target)
                }
            } label: {
                if vpnManager.testingNodes.contains(vpnManager.activeNodeName) {
                    ProgressView()
                } else {
                    Image(systemName: "speedometer")
                        .font(.title3)
                }
            }
            .disabled(!vpnManager.isConnected || vpnManager.activeNodeName == "--" || vpnManager.mode == .direct)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func speedMetricBox(
        title: String,
        value: String,
        subValue: String,
        icon: String,
        color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .foregroundColor(color)
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subValue)
                .font(.caption2)
                .foregroundColor(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var statusColor: Color {
        switch vpnManager.status {
        case .connected: return .green
        case .connecting, .reasserting: return .orange
        case .disconnecting: return .yellow
        default: return .gray
        }
    }
}

private struct SpeedSparklineView: View {
    let samples: [SpeedSample]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.tertiarySystemGroupedBackground))

                if samples.count >= 2 {
                    let maxBytes = max(1024.0, Double(samples.map { max($0.down, $0.up) }.max() ?? 1024))
                    linePath(in: geo.size, values: samples.map { Double($0.down) }, maxVal: maxBytes)
                        .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    linePath(in: geo.size, values: samples.map { Double($0.up) }, maxVal: maxBytes)
                        .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else {
                    Text("连接后显示实时网速曲线（蓝: 下载 / 绿: 上传）")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func linePath(in size: CGSize, values: [Double], maxVal: Double) -> Path {
        Path { path in
            let insetY: CGFloat = 8
            let usableHeight = max(1, size.height - insetY * 2)
            let stepX = size.width / CGFloat(max(1, values.count - 1))

            for (index, val) in values.enumerated() {
                let x = CGFloat(index) * stepX
                let normalized = CGFloat(min(1.0, max(0.0, val / maxVal)))
                let y = size.height - insetY - normalized * usableHeight
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }
}
