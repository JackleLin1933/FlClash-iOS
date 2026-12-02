import Foundation

enum YAMLQuickParseError: LocalizedError {
    case empty
    case missingProxies

    var errorDescription: String? {
        switch self {
        case .empty:
            return "YAML 内容为空"
        case .missingProxies:
            return "未在配置中找到 proxies 或 proxy-providers，请确认这是有效的 Clash/Mihomo YAML 配置"
        }
    }
}

struct YAMLSummary {
    let nodeCount: Int
    let ruleCount: Int
    let groups: [ProxyGroupInfo]
    let nodes: [ProxyNodeInfo]
}

/// Lightweight pure-Swift parser for validating Clash YAML files and previewing groups/nodes
/// when the PacketTunnel core is not yet running.
enum YAMLQuickParser {
    static func validate(_ content: String) throws -> YAMLSummary {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw YAMLQuickParseError.empty
        }

        let summary = parseSummary(trimmed)
        let hasProxiesKey = hasTopLevelKey(trimmed, key: "proxies") || hasTopLevelKey(trimmed, key: "proxy-providers")
        guard hasProxiesKey else {
            throw YAMLQuickParseError.missingProxies
        }
        return summary
    }

    static func parseSummary(_ content: String) -> YAMLSummary {
        let lines = content.components(separatedBy: .newlines)
        var section = ""
        var nodes: [ProxyNodeInfo] = []
        var groups: [ProxyGroupInfo] = []
        var ruleCount = 0

        var currentGroupName: String?
        var currentGroupType = "select"
        var currentGroupMembers: [String] = []
        var inGroupProxiesList = false

        var currentProxyName: String?
        var currentProxyType = "Proxy"

        func flushProxy() {
            if let name = currentProxyName, !name.isEmpty {
                nodes.append(ProxyNodeInfo(name: name, type: currentProxyType, delay: 0))
            }
            currentProxyName = nil
            currentProxyType = "Proxy"
        }

        func flushGroup() {
            if let gName = currentGroupName, !gName.isEmpty {
                let members = currentGroupMembers.map { memberName -> ProxyNodeInfo in
                    let matchedType = nodes.first(where: { $0.name == memberName })?.type ?? "Proxy"
                    return ProxyNodeInfo(name: memberName, type: matchedType, delay: 0)
                }
                let selectable = currentGroupType.lowercased() == "select"
                groups.append(
                    ProxyGroupInfo(
                        name: gName,
                        type: currentGroupType,
                        now: members.first?.name ?? "",
                        selectable: selectable,
                        all: members
                    )
                )
            }
            currentGroupName = nil
            currentGroupType = "select"
            currentGroupMembers = []
            inGroupProxiesList = false
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let indent = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if indent == 0 && trimmed.contains(":") && !trimmed.hasPrefix("-") {
                flushProxy()
                flushGroup()
                let key = trimmed.split(separator: ":", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                section = key
                continue
            }

            switch section {
            case "proxies":
                if trimmed.hasPrefix("- ") {
                    flushProxy()
                    let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if body.hasPrefix("{") {
                        currentProxyName = extractInlineField(from: body, key: "name")
                        currentProxyType = extractInlineField(from: body, key: "type") ?? "Proxy"
                    } else if let val = extractKeyValue(from: body, key: "name") {
                        currentProxyName = val
                    }
                } else if let val = extractKeyValue(from: trimmed, key: "name") {
                    currentProxyName = val
                } else if let val = extractKeyValue(from: trimmed, key: "type") {
                    currentProxyType = val
                }

            case "proxy-groups":
                if trimmed.hasPrefix("- ") && indent <= 2 {
                    flushGroup()
                    inGroupProxiesList = false
                    let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if let val = extractKeyValue(from: body, key: "name") {
                        currentGroupName = val
                    }
                } else if let val = extractKeyValue(from: trimmed, key: "name"), !inGroupProxiesList {
                    currentGroupName = val
                } else if let val = extractKeyValue(from: trimmed, key: "type") {
                    currentGroupType = val
                    inGroupProxiesList = false
                } else if trimmed == "proxies:" || trimmed.hasPrefix("proxies:") {
                    inGroupProxiesList = true
                    let rest = trimmed.dropFirst("proxies:".count).trimmingCharacters(in: .whitespaces)
                    if rest.hasPrefix("[") && rest.hasSuffix("]") {
                        let inner = rest.dropFirst().dropLast()
                        let items = inner.split(separator: ",").map { cleanYAMLValue(String($0)) }.filter { !$0.isEmpty }
                        currentGroupMembers.append(contentsOf: items)
                        inGroupProxiesList = false
                    }
                } else if inGroupProxiesList && trimmed.hasPrefix("- ") {
                    let item = cleanYAMLValue(String(trimmed.dropFirst(2)))
                    if !item.isEmpty {
                        currentGroupMembers.append(item)
                    }
                } else if trimmed.contains(":") && !trimmed.hasPrefix("-") {
                    inGroupProxiesList = false
                }

            case "rules":
                if trimmed.hasPrefix("- ") {
                    ruleCount += 1
                }

            default:
                break
            }
        }

        flushProxy()
        flushGroup()

        if !nodes.isEmpty {
            let globalMembers = nodes + [
                ProxyNodeInfo(name: "DIRECT", type: "Direct", delay: 0),
                ProxyNodeInfo(name: "REJECT", type: "Reject", delay: 0)
            ]
            if !groups.contains(where: { $0.name == "GLOBAL" }) {
                groups.append(
                    ProxyGroupInfo(
                        name: "GLOBAL",
                        type: "Selector",
                        now: nodes.first?.name ?? "DIRECT",
                        selectable: true,
                        all: globalMembers
                    )
                )
            }
        }

        return YAMLSummary(
            nodeCount: nodes.count,
            ruleCount: ruleCount,
            groups: groups,
            nodes: nodes
        )
    }

    private static func hasTopLevelKey(_ content: String, key: String) -> Bool {
        let prefix = "\(key):"
        for line in content.components(separatedBy: .newlines) {
            if line.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    private static func extractKeyValue(from line: String, key: String) -> String? {
        let prefix = "\(key):"
        guard line.hasPrefix(prefix) else { return nil }
        let raw = String(line.dropFirst(prefix.count))
        let cleaned = cleanYAMLValue(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func extractInlineField(from inlineMap: String, key: String) -> String? {
        let pattern = "(?:^|[,{\\s])\(NSRegularExpression.escapedPattern(for: key))\\s*:\\s*([^,}]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: inlineMap, range: NSRange(inlineMap.startIndex..., in: inlineMap)),
              let range = Range(match.range(at: 1), in: inlineMap) else {
            return nil
        }
        let cleaned = cleanYAMLValue(String(inlineMap[range]))
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func cleanYAMLValue(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if (result.hasPrefix("\"") && result.hasSuffix("\"")) ||
           (result.hasPrefix("'") && result.hasSuffix("'")) {
            if result.count >= 2 {
                result = String(result.dropFirst().dropLast())
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
