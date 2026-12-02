import Foundation

enum ProxyMode: String, Codable, CaseIterable, Identifiable {
    case rule
    case global
    case direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rule: return "规则"
        case .global: return "全局"
        case .direct: return "直连"
        }
    }

    var systemImage: String {
        switch self {
        case .rule: return "arrow.triangle.branch"
        case .global: return "globe"
        case .direct: return "arrow.right.circle"
        }
    }

    var summary: String {
        switch self {
        case .rule: return "按配置规则分流，国内直连、海外走代理"
        case .global: return "所有流量强制经过 GLOBAL 选定节点"
        case .direct: return "所有流量直接连接，不经过代理节点"
        }
    }
}

struct YAMLProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var sourceURL: String?
    var updatedAt: Date
    var fileName: String
    var nodeCount: Int
    var ruleCount: Int
}

struct TrafficSnapshot: Codable, Equatable {
    var up: Int64 = 0
    var down: Int64 = 0
    var upTotal: Int64 = 0
    var downTotal: Int64 = 0
    var connections: Int = 0
    var memory: UInt64 = 0
    var mode: String = ProxyMode.rule.rawValue

    static let empty = TrafficSnapshot()
}

struct SpeedSample: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let up: Int64
    let down: Int64
}

struct ProxyNodeInfo: Codable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let type: String
    var delay: Int
}

struct ProxyGroupInfo: Codable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let type: String
    var now: String
    let selectable: Bool
    var all: [ProxyNodeInfo]
}

struct ProxiesPayload: Codable, Equatable {
    let mode: String
    let groups: [ProxyGroupInfo]
    let allNodes: [ProxyNodeInfo]
}

struct DelayResult: Codable, Equatable {
    let name: String
    let delay: Int
    let error: String?
}

struct GroupDelayResponse: Codable, Equatable {
    let results: [String: Int]
}

struct TunnelRequest: Codable {
    let action: String
    var mode: String?
    var group: String?
    var proxy: String?
    var testURL: String?
    var timeoutMs: Int?
}

struct TunnelResponse: Codable {
    let ok: Bool
    var data: String?
    var error: String?
}
