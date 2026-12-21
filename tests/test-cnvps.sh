#!/usr/bin/env bash
# Offline automated test suite for cnvps/install.sh (pure Bash + Python 3 stdlib, zero live VPS touches).

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${REPO_DIR}/cnvps/install.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1" >&2; }

assert_eq() {
    local got="$1" exp="$2" msg="$3"
    if [[ "${got}" == "${exp}" ]]; then
        pass "${msg}"
    else
        fail "${msg} (expected='${exp}', got='${got}')"
    fi
}

echo "=== 1. Syntax & static guards ==="
bash -n "${SCRIPT}" && pass "bash -n cnvps/install.sh" || fail "bash -n cnvps/install.sh"
bash -n "$0" && pass "bash -n tests/test-cnvps.sh" || fail "bash -n tests/test-cnvps.sh"

if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -S warning "${SCRIPT}" "$0" && pass "shellcheck -S warning" || fail "shellcheck -S warning"
fi

# Verify main() wrapper at bottom for curl | sudo bash safety
TAIL_OUT="$(tail -n 5 "${SCRIPT}")"
grep -q 'main "\$@"' <<< "${TAIL_OUT}" && pass "main() invoked at bottom" || fail "missing main() bottom invocation"

# Verify embedded Python heredocs parse cleanly without Python 3.10 f-string backslashes
python3 - "${SCRIPT}" << 'PY' && pass "all embedded Python heredocs AST-valid (no backslash-in-fstring)" || fail "embedded Python AST check"
import ast, re, sys
from pathlib import Path
src = Path(sys.argv[1]).read_text(encoding="utf-8")
blocks = re.findall(r"<< 'PY'\n(.*?)\nPY\b", src, re.S)
assert len(blocks) >= 4, f"expected >=4 PY heredocs, found {len(blocks)}"
for idx, blk in enumerate(blocks):
    ast.parse(blk)
# Also verify single-line python3 -c snippets
for idx, m in enumerate(re.finditer(r"python3 -c '([^']+)'", src)):
    ast.parse(m.group(1))
PY

echo "=== 2. CLI --help and argument validation ==="
HELP_OUT="$("${SCRIPT}" --help)"
grep -q -- '--sub-url' <<< "${HELP_OUT}" && pass "--help documents --sub-url" || fail "--help missing --sub-url"
grep -q -- '--uninstall' <<< "${HELP_OUT}" && pass "--help documents --uninstall" || fail "--help missing --uninstall"
if "${SCRIPT}" --unknown-flag >/dev/null 2>&1; then
    fail "unknown flag should exit non-zero"
else
    pass "unknown flag rejected cleanly"
fi

echo "=== 3. Source helper functions & unit test ==="
# shellcheck source=../cnvps/install.sh
CNVPS_INSTALL_SOURCE_ONLY=1 source "${SCRIPT}"

assert_eq "$(detect_arch x86_64)" "amd64" "detect_arch x86_64 -> amd64"
assert_eq "$(detect_arch aarch64)" "arm64" "detect_arch aarch64 -> arm64"
if detect_arch mips64 >/dev/null 2>&1; then
    fail "detect_arch should reject mips64"
else
    pass "detect_arch rejects unsupported arch"
fi

version_ge "1.14.4" "1.14.4" && pass "version_ge 1.14.4 >= 1.14.4" || fail "version_ge equal"
version_ge "1.15.0" "1.14.4" && pass "version_ge 1.15.0 >= 1.14.4" || fail "version_ge newer"
if version_ge "1.13.6" "1.14.4"; then
    fail "version_ge 1.13.6 should be < 1.14.4"
else
    pass "version_ge 1.13.6 < 1.14.4 triggers upgrade"
fi

is_valid_port 1080 && pass "is_valid_port 1080" || fail "is_valid_port 1080"
if is_valid_port 0 || is_valid_port 70000 || is_valid_port abc; then
    fail "is_valid_port accepted invalid port"
else
    pass "is_valid_port rejects 0 / 70000 / abc"
fi

validate_sub_url "https://node.example.com:32714/s/sing-box-desktop/abcdef0123456789" && pass "validate_sub_url valid https" || fail "validate_sub_url valid"
if validate_sub_url "ftp://bad.example.com/sub" || validate_sub_url "https://bad url/sub"; then
    fail "validate_sub_url accepted invalid url"
else
    pass "validate_sub_url rejects invalid schemes/spaces"
fi

assert_eq "$(redact_sub_url "https://node.example.com:32714/s/sing-box-desktop/secret123?token=abc")" \
          "https://node.example.com:32714/s/sing-box-desktop/<redacted>?<redacted>" \
          "redact_sub_url hides path hash and query"

cat > "${TMP_DIR}/sub.env" << 'EOF'
# comment
SUB_URL="https://node.example.com:32714/s/sing-box-desktop/hash999"
MIXED_PORT="1080"
EOF
assert_eq "$(read_env_value "${TMP_DIR}/sub.env" SUB_URL)" \
          "https://node.example.com:32714/s/sing-box-desktop/hash999" \
          "read_env_value parses quoted SUB_URL"

echo "=== 4. Subscription adapter unit tests (headless mixed-in, multi-cloud bypass, invalid rejection) ==="
cat > "${TMP_DIR}/desktop-sub.json" << 'EOF'
{
  "inbounds": [
    {"type": "tun", "tag": "tun-in", "interface_name": "tun0", "auto_route": true}
  ],
  "dns": {
    "servers": [
      {"tag": "dns_proxy", "type": "https", "server": "1.1.1.1", "detour": "⚡ 自动选择"},
      {"tag": "local", "type": "local"}
    ],
    "rules": [
      {"query_type": ["AAAA"], "action": "predefined", "rcode": "NOERROR"}
    ],
    "final": "dns_proxy"
  },
  "outbounds": [
    {"type": "urltest", "tag": "⚡ 自动选择", "outbounds": ["n1-vless", "n2-hy2"], "interval": "10m"},
    {"type": "selector", "tag": "🚀 手动切换", "outbounds": ["n1-vless", "⚡ 自动选择"]},
    {"type": "selector", "tag": "Apple", "default": "direct", "outbounds": ["direct", "⚡ 自动选择"]},
    {"type": "direct", "tag": "direct"},
    {"type": "vless", "tag": "n1-vless", "server": "node.example.com", "server_port": 443, "uuid": "fixture-placeholder-uuid"},
    {"type": "hysteria2", "tag": "n2-hy2", "server": "node.example.com", "server_port": 11825, "password": "test"}
  ],
  "route": {
    "rules": [
      {"inbound": "tun-in", "action": "sniff", "timeout": "1s"},
      {"ip_is_private": true, "outbound": "direct"}
    ],
    "final": "🚀 手动切换"
  },
  "experimental": {
    "clash_api": {"external_controller": "127.0.0.1:9090"}
  }
}
EOF

adapt_singbox_subscription "${TMP_DIR}/desktop-sub.json" "${TMP_DIR}/adapted.json" 127.0.0.1 1080 127.0.0.1:19091 /var/lib/sing-box/cache.db
python3 - "${TMP_DIR}/adapted.json" << 'PY' && pass "desktop subscription adapted cleanly for headless CN VPS" || fail "subscription adaptation assertion"
import json, sys
c = json.load(open(sys.argv[1]))
assert len(c["inbounds"]) == 1
assert c["inbounds"][0] == {"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 1080}
assert c["experimental"]["clash_api"]["external_controller"] == "127.0.0.1:19091"
assert c["experimental"]["cache_file"] == {"enabled": True, "path": "/var/lib/sing-box/cache.db"}
# tun-in rewritten to mixed-in
assert c["route"]["rules"][0]["inbound"] == "mixed-in"
# CN cloud bypass injected after ip_is_private
cloud_rules = [r for r in c["route"]["rules"] if "tencentyun.com" in r.get("domain_suffix", [])]
assert len(cloud_rules) == 1 and "aliyuncs.com" in cloud_rules[0]["domain_suffix"] and cloud_rules[0]["outbound"] == "direct"
# DNS CN cloud bypass injected
assert "tencentyun.com" in c["dns"]["rules"][0]["domain_suffix"] and c["dns"]["rules"][0]["server"] == "local"
# urltest interval tuned to 3m; unset proxy selector upgraded to urltest; Apple direct preserved
obs = {o["tag"]: o for o in c["outbounds"]}
assert obs["⚡ 自动选择"]["interval"] == "3m" and obs["⚡ 自动选择"]["tolerance"] == 50
assert obs["🚀 手动切换"]["default"] == "⚡ 自动选择"
assert obs["Apple"]["default"] == "direct"
PY

# Clash YAML must be cleanly rejected
printf 'mixed-port: 7890\nproxies:\n  - name: test\n' > "${TMP_DIR}/clash.yaml"
if adapt_singbox_subscription "${TMP_DIR}/clash.yaml" "${TMP_DIR}/bad.json" >/dev/null 2>&1; then
    fail "adapt_singbox_subscription should reject Clash YAML"
else
    pass "adapt_singbox_subscription rejects Clash YAML cleanly"
fi

echo "=== 5. SSH config managed-block idempotency & non-destructive preservation ==="
MOCK_SSH="${TMP_DIR}/ssh_config"
cat > "${MOCK_SSH}" << 'EOF'
Host github.com
  User git
  IdentityFile ~/.ssh/id_custom_github

Host prod-box
  HostName 192.0.2.50
EOF

update_ssh_config_file "${MOCK_SSH}" "nc -X 5 -x 127.0.0.1:1080 %h %p" "root"
update_ssh_config_file "${MOCK_SSH}" "nc -X 5 -x 127.0.0.1:1088 %h %p" "root"

python3 - "${MOCK_SSH}" << 'PY' && pass "SSH managed block prepended, idempotent, preserves existing Host entries" || fail "SSH config block check"
import sys
from pathlib import Path
t = Path(sys.argv[1]).read_text()
assert t.count("# BEGIN CNVPS-PROXY-MANAGED") == 1
assert t.count("# END CNVPS-PROXY-MANAGED") == 1
assert "nc -X 5 -x 127.0.0.1:1088 %h %p" in t
assert "1080" not in t
assert "IdentityFile ~/.ssh/id_custom_github" in t
assert "Host prod-box" in t
assert t.index("# BEGIN CNVPS-PROXY-MANAGED") < t.index("IdentityFile ~/.ssh/id_custom_github")
PY

remove_ssh_config_block "${MOCK_SSH}"
python3 - "${MOCK_SSH}" << 'PY' && pass "remove_ssh_config_block cleanly restores user SSH config" || fail "SSH config removal check"
import sys
from pathlib import Path
t = Path(sys.argv[1]).read_text()
assert "CNVPS-PROXY-MANAGED" not in t
assert "IdentityFile ~/.ssh/id_custom_github" in t
assert "Host prod-box" in t
PY

echo "=== 6b. Proxy-only apply (no TUN, no global HTTP_PROXY, GitHub-scoped SSH) ==="
grep -q -- '--proxy-only' <<< "${HELP_OUT}" && pass "--help documents --proxy-only" || fail "--help missing --proxy-only"
grep -q -- '--socks-proxy' <<< "${HELP_OUT}" && pass "--help documents --socks-proxy" || fail "--help missing --socks-proxy"
if "${SCRIPT}" --proxy-only >/dev/null 2>&1; then
    fail "--proxy-only without a URL should fail"
else
    pass "--proxy-only without a URL is rejected"
fi
if "${SCRIPT}" --http-proxy 'http://127.0.0.1:8888' >/dev/null 2>&1; then
    fail "external proxy flags without --proxy-only should fail"
else
    pass "external proxy flags require --proxy-only"
fi
if "${SCRIPT}" --proxy-only --socks-proxy 'http://127.0.0.1:1080' >/dev/null 2>&1; then
    fail "http URL was accepted as --socks-proxy"
else
    pass "--socks-proxy rejects an http URL"
fi

docker_only="$(render_docker_proxy_conf "http://127.0.0.1:8888" "http://127.0.0.1:8888" "")"
grep -q 'Environment="HTTP_PROXY=http://127.0.0.1:8888"' <<< "${docker_only}" && pass "docker conf sets HTTP_PROXY" || fail "docker HTTP_PROXY missing"
grep -q 'Environment="HTTPS_PROXY=http://127.0.0.1:8888"' <<< "${docker_only}" && pass "docker conf sets HTTPS_PROXY" || fail "docker HTTPS_PROXY missing"
grep -q '.tencentyun.com' <<< "${docker_only}" && pass "docker NO_PROXY keeps CN cloud direct" || fail "docker NO_PROXY dropped CN cloud domains"
if grep -q 'ALL_PROXY' <<< "${docker_only}"; then
    fail "HTTP-only docker conf must not set ALL_PROXY"
else
    pass "HTTP-only docker conf does not set ALL_PROXY"
fi
socks_only="$(render_docker_proxy_conf "" "" "socks5h://127.0.0.1:1080")"
grep -q 'ALL_PROXY=socks5h://127.0.0.1:1080' <<< "${socks_only}" && pass "socks-only docker conf sets ALL_PROXY" || fail "socks ALL_PROXY missing"
if grep -q 'HTTP_PROXY=' <<< "${socks_only}"; then
    fail "socks-only docker conf must not pretend SOCKS is dockerd HTTP_PROXY"
else
    pass "socks-only docker conf leaves dockerd HTTP_PROXY unset"
fi

APPLY_ROOT="${TMP_DIR}/apply-root"
mkdir -p "${TMP_DIR}/fakebin"
cat > "${TMP_DIR}/fakebin/nc" << 'EOF'
#!/bin/sh
if [ "$1" = "-h" ]; then
    printf '%s\n' "usage: nc -X proxy_protocol -x proxy_address[:port]"
    exit 0
fi
exit 0
EOF
chmod +x "${TMP_DIR}/fakebin/nc"
if ! PATH="${TMP_DIR}/fakebin:${PATH}" PROXY_APPLY_ROOT="${APPLY_ROOT}" "${SCRIPT}" --proxy-only \
    --http-proxy "http://127.0.0.1:8888" \
    --socks-proxy "socks5://10.0.0.8:1080" \
    --no-restart-docker >/dev/null; then
    fail "proxy-only apply exited non-zero"
fi
python3 - "${APPLY_ROOT}" << 'PY' && pass "proxy-only writes Docker, GitHub-only SSH, and a non-global profile" || fail "proxy-only apply layout"
import sys
from pathlib import Path
root = Path(sys.argv[1])
docker = (root / "etc/systemd/system/docker.service.d/proxy.conf").read_text()
assert 'HTTP_PROXY=http://127.0.0.1:8888' in docker
assert 'HTTPS_PROXY=http://127.0.0.1:8888' in docker
assert 'ALL_PROXY=socks5h://10.0.0.8:1080' in docker
assert '.aliyuncs.com' in docker
git = (root / "etc/gitconfig").read_text()
assert "https://github.com" in git
assert "socks5h://10.0.0.8:1080" in git
assert "gist.github.com" in git
ssh = (root / "root/.ssh/config").read_text()
assert "Host github.com ssh.github.com" in ssh
assert "Host *" not in ssh
assert "10.0.0.8:1080" in ssh
profile = (root / "etc/profile.d/cnvps-proxy.sh").read_text()
assert "proxy_on >/dev/null" not in profile
assert "CNVPS_PROXY_URL=\"http://127.0.0.1:8888\"" in profile
assert not (root / "etc/systemd/system/sing-box.service").exists()
PY

GLOBAL_ROOT="${TMP_DIR}/global-root"
if PROXY_APPLY_ROOT="${GLOBAL_ROOT}" "${SCRIPT}" --proxy-only --global-env \
    --http-proxy "http://127.0.0.1:8888" --no-ssh --no-git --no-docker >/dev/null \
    && grep -q 'proxy_on >/dev/null' "${GLOBAL_ROOT}/etc/profile.d/cnvps-proxy.sh"; then
    pass "--global-env is opt-in"
else
    fail "--global-env did not enable proxy_on"
fi

echo "=== 6. Public repo hygiene check ==="
if grep -rnE 'profit2\.me|v\.gpu4\.art|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|BEGIN OPENSSH PRIVATE KEY' "${REPO_DIR}/cnvps/"; then
    fail "private secret/domain leaked into public cnvps files!"
else
    pass "zero private secrets/domains in public cnvps files"
fi

echo "=== Summary: ${PASS} passed, ${FAIL} failed ==="
[[ "${FAIL}" -eq 0 ]]
