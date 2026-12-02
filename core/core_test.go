package mihomocore

import (
	"testing"

	"gopkg.in/yaml.v3"
)

const sampleYAML = `
port: 7890
socks-port: 7891
allow-lan: true
mode: rule
proxies:
  - name: "HK-01"
    type: ss
    server: 1.2.3.4
    port: 8388
    cipher: aes-128-gcm
    password: secret
proxy-groups:
  - name: "PROXY"
    type: select
    proxies:
      - HK-01
      - DIRECT
rules:
  - MATCH,PROXY
`

func TestValidateYAMLString(t *testing.T) {
	if err := ValidateYAMLString(sampleYAML); err != nil {
		t.Fatalf("expected valid YAML, got error: %v", err)
	}
	if err := ValidateYAMLString(""); err == nil {
		t.Fatal("expected error for empty YAML")
	}
	if err := ValidateYAMLString("mode: rule\nrules:\n  - MATCH,DIRECT\n"); err == nil {
		t.Fatal("expected error when proxies and proxy-providers are both missing")
	}
}

func TestPatchConfigForIOS(t *testing.T) {
	patched, err := PatchConfigForIOS([]byte(sampleYAML), 42, "global")
	if err != nil {
		t.Fatalf("PatchConfigForIOS failed: %v", err)
	}

	var out map[string]any
	if err := yaml.Unmarshal(patched, &out); err != nil {
		t.Fatalf("failed to unmarshal patched YAML: %v", err)
	}

	if out["mode"] != "global" {
		t.Fatalf("expected mode=global, got %v", out["mode"])
	}
	if out["geodata-mode"] != false {
		t.Fatalf("expected geodata-mode=false, got %v", out["geodata-mode"])
	}

	tun, ok := out["tun"].(map[string]any)
	if !ok {
		t.Fatal("expected tun map")
	}
	if tun["file-descriptor"] != 42 {
		t.Fatalf("expected tun.file-descriptor=42, got %v", tun["file-descriptor"])
	}
	if tun["stack"] != "gvisor" {
		t.Fatalf("expected tun.stack=gvisor, got %v", tun["stack"])
	}

	dns, ok := out["dns"].(map[string]any)
	if !ok {
		t.Fatal("expected dns map")
	}
	if dns["enhanced-mode"] != "fake-ip" {
		t.Fatalf("expected dns.enhanced-mode=fake-ip, got %v", dns["enhanced-mode"])
	}

	if _, ok := out["proxies"]; !ok {
		t.Fatal("expected proxies to be preserved")
	}
	if _, ok := out["rules"]; !ok {
		t.Fatal("expected rules to be preserved")
	}
}
