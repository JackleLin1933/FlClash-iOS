import Foundation
import NetworkExtension
import Darwin

#if canImport(MihomoCore)
import MihomoCore
#endif

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let ipcQueue = DispatchQueue(label: "com.flclash.ios.packettunnel.ipc", qos: .userInitiated)
    private let delayQueue = DispatchQueue(label: "com.flclash.ios.packettunnel.delay", qos: .utility, attributes: .concurrent)
    private var currentTunFD: Int32 = -1

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let yamlContent = ProfileStorage.activeYAMLContent(), !yamlContent.isEmpty else {
            completionHandler(makeError("未找到可用的 YAML 配置文件，请先在配置页导入"))
            return
        }

        let mode = ProfileStorage.loadMode()
        let settings = buildNetworkSettings()

        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else {
                completionHandler(error)
                return
            }
            if let error {
                completionHandler(error)
                return
            }

            guard let rawFD = self.resolveTunFileDescriptor() else {
                completionHandler(self.makeError("无法获取系统 utun 文件描述符"))
                return
            }

            let duplicatedFD = dup(rawFD)
            guard duplicatedFD > 0 else {
                completionHandler(self.makeError("复制 utun 文件描述符失败"))
                return
            }
            self.currentTunFD = duplicatedFD

            do {
                try self.startCore(yamlContent: yamlContent, tunFD: duplicatedFD, mode: mode)
                completionHandler(nil)
            } catch {
                close(duplicatedFD)
                self.currentTunFD = -1
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        stopCore()
        currentTunFD = -1
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let completionHandler else { return }

        guard let request = try? JSONDecoder().decode(TunnelRequest.self, from: messageData) else {
            completionHandler(encodeResponse(TunnelResponse(ok: false, error: "无效的 IPC 请求")))
            return
        }

        switch request.action {
        case "delay", "delayAll":
            delayQueue.async { [weak self] in
                guard let self else {
                    completionHandler(nil)
                    return
                }
                let resp = self.handleDelayAction(request)
                completionHandler(self.encodeResponse(resp))
            }

        default:
            ipcQueue.async { [weak self] in
                guard let self else {
                    completionHandler(nil)
                    return
                }
                let resp = self.handleSyncAction(request)
                completionHandler(self.encodeResponse(resp))
            }
        }
    }

    private func buildNetworkSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.18.0.1")

        let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.0.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = ipv4

        let dns = NEDNSSettings(servers: ["198.18.0.2"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        settings.mtu = 4096
        return settings
    }

    private func startCore(yamlContent: String, tunFD: Int32, mode: ProxyMode) throws {
        #if canImport(MihomoCore)
        let homeDir = AppConstants.coreHomeDirectoryURL().path
        var startError: NSError?
        let started = MihomocoreStartWithYAML(homeDir, yamlContent, Int(tunFD), mode.rawValue, &startError)
        if !started {
            throw startError ?? makeError("启动 Mihomo 内核失败")
        }

        let savedSelections = ProfileStorage.loadSelectedNodes()
        for (group, proxy) in savedSelections where !group.isEmpty && !proxy.isEmpty {
            var selectError: NSError?
            _ = MihomocoreSelectProxy(group, proxy, &selectError)
        }
        #else
        throw makeError("当前工程尚未编译 MihomoCore.xcframework，请先运行 scripts/build-core.sh 或使用 GitHub Actions 构建")
        #endif
    }

    private func stopCore() {
        #if canImport(MihomoCore)
        MihomocoreStop()
        #endif
    }

    private func handleSyncAction(_ request: TunnelRequest) -> TunnelResponse {
        #if canImport(MihomoCore)
        switch request.action {
        case "traffic":
            let json = MihomocoreGetTrafficJSON()
            return TunnelResponse(ok: true, data: json)

        case "setMode":
            let mode = ProxyMode(rawValue: request.mode ?? "") ?? .rule
            var modeError: NSError?
            if MihomocoreSetMode(mode.rawValue, &modeError) {
                ProfileStorage.saveMode(mode)
                return TunnelResponse(ok: true, data: mode.rawValue)
            } else {
                return TunnelResponse(ok: false, error: modeError?.localizedDescription ?? "切换代理模式失败")
            }

        case "proxies":
            let json = MihomocoreGetProxiesJSON()
            return TunnelResponse(ok: true, data: json)

        case "selectProxy":
            guard let group = request.group, let proxy = request.proxy else {
                return TunnelResponse(ok: false, error: "缺少策略组或节点参数")
            }
            var selectError: NSError?
            if MihomocoreSelectProxy(group, proxy, &selectError) {
                ProfileStorage.saveSelectedNode(group: group, proxy: proxy)
                return TunnelResponse(ok: true)
            } else {
                return TunnelResponse(ok: false, error: selectError?.localizedDescription ?? "切换节点失败")
            }

        case "reload":
            guard let yaml = ProfileStorage.activeYAMLContent(), !yaml.isEmpty else {
                return TunnelResponse(ok: false, error: "未找到可用 YAML 配置")
            }
            guard currentTunFD > 0 else {
                return TunnelResponse(ok: false, error: "TUN 设备尚未就绪")
            }
            let mode = ProfileStorage.loadMode()
            do {
                try startCore(yamlContent: yaml, tunFD: currentTunFD, mode: mode)
                return TunnelResponse(ok: true)
            } catch {
                return TunnelResponse(ok: false, error: error.localizedDescription)
            }

        default:
            return TunnelResponse(ok: false, error: "未知操作: \(request.action)")
        }
        #else
        return TunnelResponse(ok: false, error: "MihomoCore.xcframework 未链接")
        #endif
    }

    private func handleDelayAction(_ request: TunnelRequest) -> TunnelResponse {
        #if canImport(MihomoCore)
        let testURL = request.testURL ?? AppConstants.defaultTestURL
        let timeoutMs = request.timeoutMs ?? AppConstants.defaultTestTimeoutMs

        if request.action == "delay" {
            guard let proxy = request.proxy, !proxy.isEmpty else {
                return TunnelResponse(ok: false, error: "缺少节点名称")
            }
            var delayError: NSError?
            let json = MihomocoreTestDelayJSON(proxy, testURL, timeoutMs, &delayError)
            if let delayError {
                return TunnelResponse(ok: false, error: delayError.localizedDescription)
            }
            return TunnelResponse(ok: true, data: json)
        } else {
            guard let group = request.group, !group.isEmpty else {
                return TunnelResponse(ok: false, error: "缺少策略组名称")
            }
            var delayError: NSError?
            let json = MihomocoreTestGroupDelayJSON(group, testURL, timeoutMs, &delayError)
            if let delayError {
                return TunnelResponse(ok: false, error: delayError.localizedDescription)
            }
            return TunnelResponse(ok: true, data: json)
        }
        #else
        return TunnelResponse(ok: false, error: "MihomoCore.xcframework 未链接")
        #endif
    }

    private func resolveTunFileDescriptor() -> Int32? {
        if let fd = packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32, fd > 0 {
            return fd
        }

        // Fallback: scan open descriptors for a utun kernel control socket.
        let sysprotoControl: Int32 = 2
        let utunOptIfname: Int32 = 2
        var nameBuf = [CChar](repeating: 0, count: Int(IFNAMSIZ))

        for fd: Int32 in 0..<1024 {
            var len = socklen_t(nameBuf.count)
            let rc = getsockopt(fd, sysprotoControl, utunOptIfname, &nameBuf, &len)
            if rc == 0 {
                let ifName = String(cString: nameBuf)
                if ifName.hasPrefix("utun") {
                    return fd
                }
            }
        }
        return nil
    }

    private func encodeResponse(_ response: TunnelResponse) -> Data? {
        try? JSONEncoder().encode(response)
    }

    private func makeError(_ message: String) -> NSError {
        NSError(domain: "PacketTunnelProvider", code: -1, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
    }
}
