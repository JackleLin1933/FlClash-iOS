import Foundation
import SwiftUI

enum SpeedFormatter {
    static func formatSpeed(_ bytesPerSec: Int64) -> String {
        let value = max(0, Double(bytesPerSec))
        if value < 1024 {
            return "\(Int(value)) B/s"
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB/s", value / 1024.0)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB/s", value / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB/s", value / (1024.0 * 1024.0 * 1024.0))
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let value = max(0, Double(bytes))
        if value < 1024 {
            return "\(Int(value)) B"
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB", value / 1024.0)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB", value / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB", value / (1024.0 * 1024.0 * 1024.0))
        }
    }

    static func formatMemoryMB(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }

    static func delayText(_ ms: Int?) -> String {
        guard let ms else { return "--" }
        if ms < 0 { return "超时" }
        if ms == 0 { return "--" }
        return "\(ms) ms"
    }

    static func delayColor(_ ms: Int?) -> Color {
        guard let ms, ms != 0 else { return .secondary }
        if ms < 0 { return .red }
        if ms < 150 { return .green }
        if ms < 350 { return .orange }
        return .red
    }
}
