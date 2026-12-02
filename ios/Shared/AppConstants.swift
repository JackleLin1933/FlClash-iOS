import Foundation

enum AppConstants {
    static let appGroupID = "group.com.flclash.ios"
    static let tunnelBundleID = "com.flclash.ios.FlClashIOS.PacketTunnel"
    static let tunnelLocalizedDescription = "FlClash iOS"
    static let defaultTestURL = "http://www.gstatic.com/generate_204"
    static let defaultTestTimeoutMs = 5000
    static let packetTunnelMemoryLimitBytes: UInt64 = 50 * 1024 * 1024

    static func sharedDefaults() -> UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static func sharedContainerURL() -> URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return groupURL
        }
        // Fallback for SwiftUI previews or simulator environments without App Group provisioning.
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    static func profilesDirectoryURL() -> URL {
        let dir = sharedContainerURL().appendingPathComponent("profiles", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func coreHomeDirectoryURL() -> URL {
        let dir = sharedContainerURL().appendingPathComponent("mihomo-home", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
}
