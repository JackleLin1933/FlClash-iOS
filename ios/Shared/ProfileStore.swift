import Foundation
import Combine

/// Thread-safe, non-UI storage layer shared by both the main app and the PacketTunnel extension.
enum ProfileStorage {
    private static let indexFileName = "profiles.json"
    private static let activeProfileKey = "flclash_active_profile_id"
    private static let modeKey = "flclash_proxy_mode"
    private static let selectedNodesKey = "flclash_selected_nodes"

    private static var indexURL: URL {
        AppConstants.profilesDirectoryURL().appendingPathComponent(indexFileName)
    }

    static func loadProfiles() -> [YAMLProfile] {
        guard let data = try? Data(contentsOf: indexURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([YAMLProfile].self, from: data)) ?? []
    }

    static func saveProfiles(_ profiles: [YAMLProfile]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(profiles)
        try data.write(to: indexURL, options: .atomic)
    }

    static func activeProfileID() -> UUID? {
        guard let raw = AppConstants.sharedDefaults().string(forKey: activeProfileKey) else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    static func setActiveProfileID(_ id: UUID?) {
        let defaults = AppConstants.sharedDefaults()
        if let id {
            defaults.set(id.uuidString, forKey: activeProfileKey)
        } else {
            defaults.removeObject(forKey: activeProfileKey)
        }
        defaults.synchronize()
    }

    static func loadMode() -> ProxyMode {
        let raw = AppConstants.sharedDefaults().string(forKey: modeKey) ?? ProxyMode.rule.rawValue
        return ProxyMode(rawValue: raw) ?? .rule
    }

    static func saveMode(_ mode: ProxyMode) {
        let defaults = AppConstants.sharedDefaults()
        defaults.set(mode.rawValue, forKey: modeKey)
        defaults.synchronize()
    }

    static func loadSelectedNodes() -> [String: String] {
        (AppConstants.sharedDefaults().dictionary(forKey: selectedNodesKey) as? [String: String]) ?? [:]
    }

    static func saveSelectedNode(group: String, proxy: String) {
        let defaults = AppConstants.sharedDefaults()
        var current = loadSelectedNodes()
        current[group] = proxy
        defaults.set(current, forKey: selectedNodesKey)
        defaults.synchronize()
    }

    static func profileFileURL(for profile: YAMLProfile) -> URL {
        AppConstants.profilesDirectoryURL().appendingPathComponent(profile.fileName)
    }

    static func readContent(for profile: YAMLProfile) -> String? {
        try? String(contentsOf: profileFileURL(for: profile), encoding: .utf8)
    }

    static func activeYAMLContent() -> String? {
        let profiles = loadProfiles()
        guard !profiles.isEmpty else { return nil }
        if let activeID = activeProfileID(),
           let match = profiles.first(where: { $0.id == activeID }) {
            return readContent(for: match)
        }
        return readContent(for: profiles[0])
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [YAMLProfile] = []
    @Published private(set) var activeProfileID: UUID?

    init() {
        load()
    }

    var activeProfile: YAMLProfile? {
        if let activeProfileID,
           let match = profiles.first(where: { $0.id == activeProfileID }) {
            return match
        }
        return profiles.first
    }

    func load() {
        profiles = ProfileStorage.loadProfiles()
        let savedID = ProfileStorage.activeProfileID()
        if let savedID, profiles.contains(where: { $0.id == savedID }) {
            activeProfileID = savedID
        } else {
            activeProfileID = profiles.first?.id
            ProfileStorage.setActiveProfileID(activeProfileID)
        }
    }

    @discardableResult
    func importYAML(name: String, content: String, sourceURL: String? = nil) throws -> YAMLProfile {
        let summary = try YAMLQuickParser.validate(content)

        let id = UUID()
        let fileName = "\(id.uuidString).yaml"
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profileName = trimmedName.isEmpty ? "配置 \(profiles.count + 1)" : trimmedName

        let profile = YAMLProfile(
            id: id,
            name: profileName,
            sourceURL: sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines),
            updatedAt: Date(),
            fileName: fileName,
            nodeCount: summary.nodeCount,
            ruleCount: summary.ruleCount
        )

        let fileURL = ProfileStorage.profileFileURL(for: profile)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)

        profiles.insert(profile, at: 0)
        activeProfileID = profile.id
        ProfileStorage.setActiveProfileID(profile.id)
        try ProfileStorage.saveProfiles(profiles)
        return profile
    }

    @discardableResult
    func importFromURL(_ urlString: String, name: String?) async throws -> YAMLProfile {
        let cleaned = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw NSError(domain: "ProfileStore", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "请输入有效的 http:// 或 https:// 订阅链接"
            ])
        }

        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("FlClash-iOS/1.0 clash-verge", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "ProfileStore", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "下载订阅失败，HTTP 状态码: \(http.statusCode)"
            ])
        }

        guard let yamlText = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "ProfileStore", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "订阅内容不是有效的 UTF-8 文本"
            ])
        }

        let fallbackName = url.host ?? "订阅配置"
        let resolvedName = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!
            : fallbackName

        return try importYAML(name: resolvedName, content: yamlText, sourceURL: cleaned)
    }

    func updateProfileContent(id: UUID, name: String? = nil, content: String) throws {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        let summary = try YAMLQuickParser.validate(content)

        var updated = profiles[idx]
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        updated.updatedAt = Date()
        updated.nodeCount = summary.nodeCount
        updated.ruleCount = summary.ruleCount

        let fileURL = ProfileStorage.profileFileURL(for: updated)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)

        profiles[idx] = updated
        try ProfileStorage.saveProfiles(profiles)
    }

    func refreshProfileFromSource(id: UUID) async throws {
        guard let profile = profiles.first(where: { $0.id == id }),
              let sourceURL = profile.sourceURL,
              let url = URL(string: sourceURL) else {
            throw NSError(domain: "ProfileStore", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "该配置没有关联订阅链接"
            ])
        }

        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("FlClash-iOS/1.0 clash-verge", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "ProfileStore", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "更新订阅失败，HTTP 状态码: \(http.statusCode)"
            ])
        }
        guard let yamlText = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "ProfileStore", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "订阅响应解码失败"
            ])
        }

        try updateProfileContent(id: id, content: yamlText)
    }

    func deleteProfile(id: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        let removed = profiles.remove(at: idx)
        try? FileManager.default.removeItem(at: ProfileStorage.profileFileURL(for: removed))

        if activeProfileID == id {
            activeProfileID = profiles.first?.id
            ProfileStorage.setActiveProfileID(activeProfileID)
        }
        try? ProfileStorage.saveProfiles(profiles)
    }

    func selectProfile(id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeProfileID = id
        ProfileStorage.setActiveProfileID(id)
    }

    func readContent(id: UUID) -> String {
        guard let profile = profiles.first(where: { $0.id == id }) else { return "" }
        return ProfileStorage.readContent(for: profile) ?? ""
    }

    func activeYAMLContent() -> String? {
        guard let profile = activeProfile else { return nil }
        return ProfileStorage.readContent(for: profile)
    }

    func activeSummary() -> YAMLSummary? {
        guard let yaml = activeYAMLContent() else { return nil }
        return YAMLQuickParser.parseSummary(yaml)
    }
}
