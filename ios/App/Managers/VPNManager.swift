import Foundation
import Combine
import NetworkExtension

@MainActor
final class VPNManager: ObservableObject {
    @Published private(set) var status: NEVPNStatus = .disconnected
    @Published var mode: ProxyMode = ProfileStorage.loadMode()
    @Published private(set) var traffic: TrafficSnapshot = .empty
    @Published private(set) var speedHistory: [SpeedSample] = []
    @Published private(set) var groups: [ProxyGroupInfo] = []
    @Published private(set) var delays: [String: Int] = [:]
    @Published private(set) var testingNodes: Set<String> = []
    @Published private(set) var isTestingGroup = false
    @Published var errorMessage: String?

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var trafficTimer: Timer?
    private let maxHistoryPoints = 30

    init() {
        observeStatusChanges()
        Task {
            await loadManager()
        }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        trafficTimer?.invalidate()
    }

    var isConnected: Bool {
        status == .connected
    }

    var isTransitioning: Bool {
        status == .connecting || status == .disconnecting || status == .reasserting
    }

    var statusText: String {
        switch status {
        case .connected: return "已连接"
        case .connecting: return "正在连接..."
        case .disconnecting: return "正在断开..."
        case .reasserting: return "正在重连..."
        case .invalid: return "未配置"
        case .disconnected: return "未连接"
        @unknown default: return "未知状态"
        }
    }

    var activeNodeName: String {
        if mode == .direct {
            return "DIRECT (直连)"
        }
        if mode == .global {
            if let global = groups.first(where: { $0.name == "GLOBAL" }), !global.now.isEmpty {
                return global.now
            }
        }
        if let primary = groups.first(where: { $0.name != "GLOBAL" && $0.selectable }), !primary.now.isEmpty {
            return primary.now
        }
        if let anyGroup = groups.first, !anyGroup.now.isEmpty {
            return anyGroup.now
        }
        return "--"
    }

    var activeNodeDelay: Int? {
        let name = activeNodeName
        guard name != "--", !name.hasPrefix("DIRECT") else { return nil }
        return delays[name]
    }

    func loadManager() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let existing = managers.first {
                manager = existing
            } else {
                let created = NETunnelProviderManager()
                configureProtocol(for: created)
                try await created.saveToPreferences()
                try await created.loadFromPreferences()
                manager = created
            }
            updateStatus(manager?.connection.status ?? .disconnected)
        } catch {
            // Do not surface noisy error on Simulator where NetworkExtension entitlements may be absent.
            updateStatus(.disconnected)
        }
    }

    func toggleConnection(using profileStore: ProfileStore) async {
        errorMessage = nil

        if isConnected || status == .connecting {
            disconnect()
            return
        }

        guard profileStore.activeProfile != nil,
              let yaml = profileStore.activeYAMLContent(),
              !yaml.isEmpty else {
            errorMessage = "请先在「配置」页面导入至少一个有效的 YAML 配置文件。"
            return
        }

        do {
            try YAMLQuickParser.validate(yaml)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        do {
            if manager == nil {
                await loadManager()
            }
            guard let manager else {
                errorMessage = "无法初始化系统 VPN 配置（当前设备可能未签发 NetworkExtension 权限）。"
                return
            }

            configureProtocol(for: manager)
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()

            ProfileStorage.saveMode(mode)
            try manager.connection.startVPNTunnel()
        } catch {
            errorMessage = "启动代理失败: \(error.localizedDescription)"
        }
    }

    func disconnect() {
        manager?.connection.stopVPNTunnel()
    }

    func setMode(_ newMode: ProxyMode) async {
        mode = newMode
        ProfileStorage.saveMode(newMode)

        guard isConnected else { return }
        let resp = await sendIPC(TunnelRequest(action: "setMode", mode: newMode.rawValue))
        if let resp, !resp.ok {
            errorMessage = resp.error ?? "切换代理模式失败"
        } else {
            await refreshProxies()
        }
    }

    func syncOfflineSummary(from profileStore: ProfileStore) {
        guard !isConnected else { return }
        if let summary = profileStore.activeSummary() {
            let saved = ProfileStorage.loadSelectedNodes()
            groups = summary.groups.map { group in
                var copy = group
                if let picked = saved[group.name], copy.all.contains(where: { $0.name == picked }) {
                    copy.now = picked
                }
                return copy
            }
        } else {
            groups = []
        }
    }

    func reloadTunnelConfig() async {
        guard isConnected else { return }
        let resp = await sendIPC(TunnelRequest(action: "reload"))
        if let resp, !resp.ok {
            errorMessage = resp.error ?? "热重载配置失败"
        } else {
            await refreshProxies()
        }
    }

    func refreshProxies() async {
        guard isConnected else { return }
        guard let resp = await sendIPC(TunnelRequest(action: "proxies")),
              resp.ok,
              let jsonStr = resp.data,
              let data = jsonStr.data(using: .utf8),
              let payload = try? JSONDecoder().decode(ProxiesPayload.self, from: data) else {
            return
        }

        groups = payload.groups
        if let m = ProxyMode(rawValue: payload.mode.lowercased()) {
            mode = m
        }

        for group in payload.groups {
            for node in group.all where node.delay != 0 {
                delays[node.name] = node.delay
            }
        }
    }

    func selectProxy(groupName: String, proxyName: String) async {
        ProfileStorage.saveSelectedNode(group: groupName, proxy: proxyName)

        if let idx = groups.firstIndex(where: { $0.name == groupName }) {
            groups[idx].now = proxyName
        }

        guard isConnected else { return }
        let resp = await sendIPC(TunnelRequest(action: "selectProxy", group: groupName, proxy: proxyName))
        if let resp, !resp.ok {
            errorMessage = resp.error ?? "切换节点失败"
        }
    }

    func testNodeDelay(_ proxyName: String) async {
        guard !proxyName.isEmpty, proxyName != "--", !proxyName.hasPrefix("DIRECT") else { return }
        guard isConnected else {
            errorMessage = "请先连接代理后再进行真机延迟测速。"
            return
        }

        testingNodes.insert(proxyName)
        defer { testingNodes.remove(proxyName) }

        let req = TunnelRequest(
            action: "delay",
            proxy: proxyName,
            testURL: AppConstants.defaultTestURL,
            timeoutMs: AppConstants.defaultTestTimeoutMs
        )
        guard let resp = await sendIPC(req),
              resp.ok,
              let jsonStr = resp.data,
              let data = jsonStr.data(using: .utf8),
              let result = try? JSONDecoder().decode(DelayResult.self, from: data) else {
            delays[proxyName] = -1
            return
        }
        delays[proxyName] = result.delay
    }

    func testGroupDelays(_ group: ProxyGroupInfo) async {
        guard isConnected else {
            errorMessage = "请先连接代理后再批量测速。"
            return
        }

        isTestingGroup = true
        let targetNames = Set(group.all.map(\.name))
        testingNodes.formUnion(targetNames)

        defer {
            isTestingGroup = false
            testingNodes.subtract(targetNames)
        }

        let req = TunnelRequest(
            action: "delayAll",
            group: group.name,
            testURL: AppConstants.defaultTestURL,
            timeoutMs: AppConstants.defaultTestTimeoutMs
        )
        guard let resp = await sendIPC(req),
              resp.ok,
              let jsonStr = resp.data,
              let data = jsonStr.data(using: .utf8),
              let payload = try? JSONDecoder().decode(GroupDelayResponse.self, from: data) else {
            return
        }

        for (name, delay) in payload.results {
            delays[name] = delay
        }
    }

    private func configureProtocol(for manager: NETunnelProviderManager) {
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppConstants.tunnelBundleID
        proto.serverAddress = "FlClash"
        manager.protocolConfiguration = proto
        manager.localizedDescription = AppConstants.tunnelLocalizedDescription
        manager.isEnabled = true
    }

    private func observeStatusChanges() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let conn = notification.object as? NEVPNConnection else {
                return
            }
            Task { @MainActor in
                guard conn == self.manager?.connection else { return }
                self.updateStatus(conn.status)
            }
        }
    }

    private func updateStatus(_ newStatus: NEVPNStatus) {
        status = newStatus
        if newStatus == .connected {
            startTrafficPolling()
            Task {
                await refreshProxies()
            }
        } else {
            stopTrafficPolling()
            if newStatus == .disconnected {
                traffic = .empty
                speedHistory.removeAll()
            }
        }
    }

    private func startTrafficPolling() {
        stopTrafficPolling()
        trafficTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.pollTraffic()
            }
        }
        Task {
            await pollTraffic()
        }
    }

    private func stopTrafficPolling() {
        trafficTimer?.invalidate()
        trafficTimer = nil
    }

    private func pollTraffic() async {
        guard isConnected,
              let resp = await sendIPC(TunnelRequest(action: "traffic")),
              resp.ok,
              let jsonStr = resp.data,
              let data = jsonStr.data(using: .utf8),
              let snap = try? JSONDecoder().decode(TrafficSnapshot.self, from: data) else {
            return
        }

        traffic = snap
        speedHistory.append(SpeedSample(timestamp: Date(), up: snap.up, down: snap.down))
        if speedHistory.count > maxHistoryPoints {
            speedHistory.removeFirst(speedHistory.count - maxHistoryPoints)
        }
    }

    private func sendIPC(_ request: TunnelRequest) async -> TunnelResponse? {
        guard let session = manager?.connection as? NETunnelProviderSession,
              let encoded = try? JSONEncoder().encode(request) else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(encoded) { responseData in
                    guard let responseData,
                          let decoded = try? JSONDecoder().decode(TunnelResponse.self, from: responseData) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: decoded)
                }
            } catch {
                continuation.resume(returning: TunnelResponse(ok: false, error: error.localizedDescription))
            }
        }
    }
}
