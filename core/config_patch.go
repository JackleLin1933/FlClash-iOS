package mihomocore

import (
	"errors"
	"fmt"
	"strings"

	"gopkg.in/yaml.v3"
)

// NormalizeMode maps arbitrary mode strings to Clash/Mihomo's canonical modes.
func NormalizeMode(mode string) string {
	switch strings.ToLower(strings.TrimSpace(mode)) {
	case "global":
		return "global"
	case "direct":
		return "direct"
	default:
		return "rule"
	}
}

// ValidateYAMLString checks whether the provided YAML text is valid and contains Clash proxy definitions.
func ValidateYAMLString(rawYAML string) error {
	trimmed := strings.TrimSpace(rawYAML)
	if trimmed == "" {
		return errors.New("YAML 内容不能为空")
	}

	var root map[string]any
	if err := yaml.Unmarshal([]byte(trimmed), &root); err != nil {
		return fmt.Errorf("YAML 格式错误: %w", err)
	}
	if len(root) == 0 {
		return errors.New("YAML 内容无效或为空对象")
	}

	_, hasProxies := root["proxies"]
	_, hasProviders := root["proxy-providers"]
	if !hasProxies && !hasProviders {
		return errors.New("未在 YAML 中找到 proxies 或 proxy-providers 节点配置")
	}

	return nil
}

// PatchConfigForIOS adjusts a user-provided Clash/Mihomo YAML config for iOS NEPacketTunnelProvider.
// It injects the duplicated TUN file descriptor, disables desktop ports, and applies memory-saving options.
func PatchConfigForIOS(rawYAML []byte, tunFD int, mode string) ([]byte, error) {
	if err := ValidateYAMLString(string(rawYAML)); err != nil {
		return nil, err
	}

	var cfg map[string]any
	if err := yaml.Unmarshal(rawYAML, &cfg); err != nil {
		return nil, fmt.Errorf("解析 YAML 失败: %w", err)
	}

	normalizedMode := NormalizeMode(mode)
	cfg["mode"] = normalizedMode

	// Disable desktop/local listener ports inside PacketTunnel extension.
	cfg["port"] = 0
	cfg["socks-port"] = 0
	cfg["redir-port"] = 0
	cfg["tproxy-port"] = 0
	cfg["mixed-port"] = 0
	cfg["allow-lan"] = false
	cfg["external-controller"] = ""

	// iOS PacketTunnel memory and stability tuning (50 MB extension limit).
	cfg["ipv6"] = false
	cfg["log-level"] = "warning"
	cfg["unified-delay"] = true
	cfg["geodata-mode"] = false
	cfg["profile"] = map[string]any{
		"store-selected": true,
		"store-fake-ip":  false,
	}

	// Inject iOS NEPacketTunnelProvider file descriptor into gVisor TUN stack.
	cfg["tun"] = map[string]any{
		"enable":                true,
		"stack":                 "gvisor",
		"file-descriptor":       tunFD,
		"auto-route":            false,
		"auto-detect-interface": false,
		"strict-route":          false,
		"mtu":                   4096,
		"dns-hijack":            []string{"any:53"},
	}

	dnsMap, ok := cfg["dns"].(map[string]any)
	if !ok || dnsMap == nil {
		dnsMap = map[string]any{}
	}
	dnsMap["enable"] = true
	dnsMap["enhanced-mode"] = "fake-ip"
	dnsMap["fake-ip-range"] = "198.18.0.1/16"
	dnsMap["listen"] = "127.0.0.1:1053"
	if _, hasNameserver := dnsMap["nameserver"]; !hasNameserver {
		dnsMap["nameserver"] = []string{"223.5.5.5", "119.29.29.29"}
	}
	cfg["dns"] = dnsMap

	out, err := yaml.Marshal(cfg)
	if err != nil {
		return nil, fmt.Errorf("序列化 iOS 配置失败: %w", err)
	}
	return out, nil
}
