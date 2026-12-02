package mihomocore

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"runtime"
	"runtime/debug"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/common/utils"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

const (
	defaultTestURL     = "http://www.gstatic.com/generate_204"
	defaultTimeoutMs   = 5000
	maxDelayConcurrent = 6
	iosMemoryLimit     = 32 * 1024 * 1024
)

var (
	mu      sync.Mutex
	running bool
)

type groupAdapter interface {
	Now() string
	All() []string
}

type selectableGroup interface {
	Set(name string) error
}

type trafficPayload struct {
	Up          int64  `json:"up"`
	Down        int64  `json:"down"`
	UpTotal     int64  `json:"upTotal"`
	DownTotal   int64  `json:"downTotal"`
	Connections int    `json:"connections"`
	Memory      uint64 `json:"memory"`
	Mode        string `json:"mode"`
}

type proxyNodeDTO struct {
	Name  string `json:"name"`
	Type  string `json:"type"`
	Delay int    `json:"delay"`
}

type proxyGroupDTO struct {
	Name       string         `json:"name"`
	Type       string         `json:"type"`
	Now        string         `json:"now"`
	Selectable bool           `json:"selectable"`
	All        []proxyNodeDTO `json:"all"`
}

type proxiesPayload struct {
	Mode     string          `json:"mode"`
	Groups   []proxyGroupDTO `json:"groups"`
	AllNodes []proxyNodeDTO  `json:"allNodes"`
}

type delayResultDTO struct {
	Name  string `json:"name"`
	Delay int    `json:"delay"`
	Error string `json:"error,omitempty"`
}

type groupDelayResponseDTO struct {
	Results map[string]int `json:"results"`
}

// ApplyMemoryLimit configures Go GC aggressiveness for the 50 MB iOS NetworkExtension ceiling.
func ApplyMemoryLimit() {
	debug.SetMemoryLimit(iosMemoryLimit)
	debug.SetGCPercent(20)
}

// StartWithYAML patches the supplied Clash YAML for iOS TUN mode and starts Mihomo.
func StartWithYAML(homeDir string, yamlContent string, tunFD int, mode string) error {
	mu.Lock()
	defer mu.Unlock()

	if tunFD <= 0 {
		return fmt.Errorf("无效的 TUN 文件描述符: %d", tunFD)
	}

	ApplyMemoryLimit()

	if homeDir != "" {
		if err := os.MkdirAll(homeDir, 0o755); err != nil {
			return fmt.Errorf("创建工作目录失败: %w", err)
		}
		constant.SetHomeDir(homeDir)
		constant.SetConfig("")
	}

	if running {
		executor.Shutdown()
		running = false
	}

	patched, err := PatchConfigForIOS([]byte(yamlContent), tunFD, mode)
	if err != nil {
		return err
	}

	cfg, err := executor.ParseWithBytes(patched)
	if err != nil {
		return fmt.Errorf("解析 Mihomo 配置失败: %w", err)
	}

	executor.ApplyConfig(cfg, true)

	normalized := NormalizeMode(mode)
	if m, ok := tunnel.ModeMapping[normalized]; ok {
		tunnel.SetMode(m)
	}

	running = true
	return nil
}

// Stop shuts down the Mihomo core and frees memory back to iOS.
func Stop() {
	mu.Lock()
	defer mu.Unlock()

	if running {
		executor.Shutdown()
		running = false
	}
	runtime.GC()
	debug.FreeOSMemory()
}

// IsRunning reports whether the Mihomo core is currently active.
func IsRunning() bool {
	mu.Lock()
	defer mu.Unlock()
	return running
}

// SetMode switches Mihomo's routing mode dynamically ("rule", "global", "direct").
func SetMode(mode string) error {
	normalized := NormalizeMode(mode)
	m, ok := tunnel.ModeMapping[normalized]
	if !ok {
		return fmt.Errorf("不支持的代理模式: %s", mode)
	}
	tunnel.SetMode(m)
	return nil
}

// GetMode returns the current routing mode string ("rule", "global", "direct").
func GetMode() string {
	return tunnel.Mode().String()
}

// GetTrafficJSON returns current upload/download rates, cumulative totals, connections, and memory as JSON.
func GetTrafficJSON() string {
	up, down := statistic.DefaultManager.Now()
	snap := statistic.DefaultManager.Snapshot()

	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)

	payload := trafficPayload{
		Up:          up,
		Down:        down,
		UpTotal:     snap.UploadTotal,
		DownTotal:   snap.DownloadTotal,
		Connections: len(snap.Connections),
		Memory:      ms.Alloc,
		Mode:        tunnel.Mode().String(),
	}

	data, err := json.Marshal(payload)
	if err != nil {
		return "{}"
	}
	return string(data)
}

func unwrapAdapter(p constant.Proxy) constant.ProxyAdapter {
	if ap, ok := p.(*adapter.Proxy); ok && ap != nil {
		return ap.ProxyAdapter
	}
	return p
}

func proxyLastDelay(p constant.Proxy) int {
	if p == nil {
		return 0
	}
	if d := p.LastDelayForTestUrl(""); d > 0 {
		return int(d)
	}
	if d := p.LastDelayForTestUrl(defaultTestURL); d > 0 {
		return int(d)
	}
	return 0
}

// GetProxiesJSON returns current proxy groups, selected nodes, and all nodes as JSON.
func GetProxiesJSON() string {
	proxies := tunnel.Proxies()
	groups := make([]proxyGroupDTO, 0)
	allNodes := make([]proxyNodeDTO, 0)

	names := make([]string, 0, len(proxies))
	for name := range proxies {
		names = append(names, name)
	}
	sort.Strings(names)

	for _, name := range names {
		p := proxies[name]
		if p == nil {
			continue
		}
		pa := unwrapAdapter(p)

		if ga, ok := pa.(groupAdapter); ok {
			_, isSelectable := pa.(selectableGroup)
			memberNames := ga.All()
			members := make([]proxyNodeDTO, 0, len(memberNames))
			for _, memberName := range memberNames {
				mp := proxies[memberName]
				mType := "Unknown"
				if mp != nil {
					mType = mp.Type().String()
				}
				members = append(members, proxyNodeDTO{
					Name:  memberName,
					Type:  mType,
					Delay: proxyLastDelay(mp),
				})
			}

			groups = append(groups, proxyGroupDTO{
				Name:       name,
				Type:       p.Type().String(),
				Now:        ga.Now(),
				Selectable: isSelectable,
				All:        members,
			})
		} else {
			allNodes = append(allNodes, proxyNodeDTO{
				Name:  name,
				Type:  p.Type().String(),
				Delay: proxyLastDelay(p),
			})
		}
	}

	// Keep GLOBAL and selectable groups prioritized at the front.
	sort.SliceStable(groups, func(i, j int) bool {
		if groups[i].Name == "GLOBAL" {
			return true
		}
		if groups[j].Name == "GLOBAL" {
			return false
		}
		if groups[i].Selectable != groups[j].Selectable {
			return groups[i].Selectable
		}
		return groups[i].Name < groups[j].Name
	})

	payload := proxiesPayload{
		Mode:     tunnel.Mode().String(),
		Groups:   groups,
		AllNodes: allNodes,
	}

	data, err := json.Marshal(payload)
	if err != nil {
		return `{"mode":"rule","groups":[],"allNodes":[]}`
	}
	return string(data)
}

// SelectProxy changes the selected outbound node inside a Selector proxy group.
func SelectProxy(groupName string, proxyName string) error {
	proxies := tunnel.Proxies()
	p, ok := proxies[groupName]
	if !ok || p == nil {
		return fmt.Errorf("未找到策略组: %s", groupName)
	}

	pa := unwrapAdapter(p)
	sg, ok := pa.(selectableGroup)
	if !ok {
		return fmt.Errorf("策略组 %s 不支持手动切换", groupName)
	}

	if err := sg.Set(proxyName); err != nil {
		return fmt.Errorf("切换节点失败: %w", err)
	}
	return nil
}

func runSingleDelayTest(proxyName string, testURL string, timeoutMs int) delayResultDTO {
	if strings.TrimSpace(testURL) == "" {
		testURL = defaultTestURL
	}
	if timeoutMs <= 0 {
		timeoutMs = defaultTimeoutMs
	}

	proxies := tunnel.Proxies()
	p, ok := proxies[proxyName]
	if !ok || p == nil {
		return delayResultDTO{Name: proxyName, Delay: -1, Error: "节点不存在"}
	}

	expectedStatus, err := utils.NewIntRangesFromString[uint16]("204")
	if err != nil {
		expectedStatus = nil
	}

	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMs)*time.Millisecond)
	defer cancel()

	delay, err := p.URLTest(ctx, testURL, expectedStatus)
	if err != nil {
		return delayResultDTO{Name: proxyName, Delay: -1, Error: err.Error()}
	}
	return delayResultDTO{Name: proxyName, Delay: int(delay)}
}

// TestDelayJSON measures the URLTest latency for a single proxy node and returns JSON.
func TestDelayJSON(proxyName string, testURL string, timeoutMs int) (string, error) {
	res := runSingleDelayTest(proxyName, testURL, timeoutMs)
	data, err := json.Marshal(res)
	if err != nil {
		return "", err
	}
	return string(data), nil
}

// TestGroupDelayJSON measures URLTest latency for all members of a proxy group (concurrency capped at 6).
func TestGroupDelayJSON(groupName string, testURL string, timeoutMs int) (string, error) {
	proxies := tunnel.Proxies()
	p, ok := proxies[groupName]
	if !ok || p == nil {
		return "", fmt.Errorf("未找到策略组: %s", groupName)
	}

	pa := unwrapAdapter(p)
	ga, ok := pa.(groupAdapter)
	if !ok {
		return "", errors.New("目标不是策略组")
	}

	members := ga.All()
	results := make(map[string]int, len(members))
	var resMu sync.Mutex
	var wg sync.WaitGroup
	sem := make(chan struct{}, maxDelayConcurrent)

	for _, member := range members {
		name := member
		if name == "DIRECT" || name == "REJECT" {
			continue
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			r := runSingleDelayTest(name, testURL, timeoutMs)
			resMu.Lock()
			results[name] = r.Delay
			resMu.Unlock()
		}()
	}

	wg.Wait()

	data, err := json.Marshal(groupDelayResponseDTO{Results: results})
	if err != nil {
		return "", err
	}
	return string(data), nil
}

// ValidateYAML validates user-supplied Clash YAML text.
func ValidateYAML(yamlContent string) error {
	return ValidateYAMLString(yamlContent)
}
