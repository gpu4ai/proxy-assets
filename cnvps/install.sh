#!/usr/bin/env bash
# One-line proxy & GitHub/Docker connectivity bootstrapper for restricted-region (CN) Linux VPSes.
# Hosted publicly at: https://sh.gpu4.ai/cnvps/install (aliases: /cnvps, /cnvps/, /cnvps/install.sh)
# Zero secrets in this script — subscription URL is provided interactively or via SUB_URL env var.
#
# Quick start:
#   # Interactive friendly wizard (recommended — keeps subscription URL out of shell history):
#   curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo bash
#
#   # One-line unattended setup:
#   curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL="https://<your-singbox-sub-url>" bash
#
# Entire body is wrapped in main() and invoked on the last line so `curl ... | sudo bash`
# parses the complete script before executing any subprocess (prevents apt/ssh from draining stdin).

set -euo pipefail

# Pinned sing-box release (verified via SHA256; zero open-proxy binary downloads)
SINGBOX_PINNED_VERSION="1.14.4"
SINGBOX_SHA256_AMD64="699a1b510aa4396b2176d32d1181920399ebf1e267835da6f3b598d0f7c24968"
SINGBOX_SHA256_ARM64="436441f76ee2f7fe21b5b2d426d3cb261a480455a704865789ad533e4273ec26"
SH_BIN_BASE_URL="${CNVPS_BIN_BASE_URL:-https://sh.gpu4.ai/cnvps/bin}"
GH_BIN_BASE_URL="https://github.com/gpu4ai/proxy-assets/releases/download/sing-box-v${SINGBOX_PINNED_VERSION}"

SSH_BLOCK_BEGIN="# BEGIN CNVPS-PROXY-MANAGED"
SSH_BLOCK_END="# END CNVPS-PROXY-MANAGED"
# Direct stays on CN cloud, RFC1918, and link-local. Docker and shell helpers share this list.
CNVPS_NO_PROXY_VALUE="localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16,.tencentyun.com,.myqcloud.com,.aliyuncs.com,.myhuaweicloud.com,.volces.com,.internal,.local"

# TTY-aware color setup (clean plain text in non-TTY / NO_COLOR)
if [[ ( -t 1 || -w /dev/tty ) && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_CYAN=$'\033[38;5;45m'
    C_GREEN=$'\033[38;5;42m'
    C_YELLOW=$'\033[38;5;214m'
    C_RED=$'\033[38;5;203m'
    C_GRAY=$'\033[38;5;244m'
    C_WHITE=$'\033[97m'
else
    C_RESET=""; C_BOLD=""; C_CYAN=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_GRAY=""; C_WHITE=""
fi

usage() {
    cat << 'USAGE'
Usage: cnvps/install.sh [options]

One-line restricted-region (CN) Linux VPS proxy setup:
  - Installs/upgrades pinned sing-box (1.14.4) via sh.gpu4.ai edge mirror (SHA256 verified)
  - Syncs a sing-box JSON subscription into a headless-safe loopback mixed proxy (127.0.0.1:1080, NO TUN)
  - Enables permanent background sing-box.service + daily subscription auto-sync timer (reboot persistent)
  - Automatically unblocks GitHub SSH (git@github.com), GitHub HTTPS (git clone), and Docker Hub pulls
  - Preserves CN cloud internal/mirror domains direct (Tencent / Aliyun / Huawei / Volcano / TUNA / USTC)

Options:
  --sub-url <url>          sing-box JSON subscription URL (or pass via SUB_URL env var)
  --port <port>            Local loopback mixed HTTP/SOCKS5 proxy port (default: 1080)
  --api-port <port>        Local loopback Clash API port (default: 19091)
  --with-ssh               Configure GitHub SSH SOCKS5 ProxyCommand (default: enabled)
  --no-ssh                 Do not touch ~/.ssh/config
  --with-git               Configure Git HTTPS proxy for github.com & gist.github.com (default: enabled)
  --no-git                 Do not touch git proxy config
  --with-docker            Configure Docker daemon proxy (default: auto if docker installed)
  --no-docker              Do not touch Docker proxy config
  --no-restart-docker      Write Docker proxy.conf without restarting docker.service
  --http-proxy <url>       Apply an HTTP proxy (http:// or https://host:port) to Docker/Git
  --https-proxy <url>      HTTPS proxy URL (defaults to --http-proxy when omitted)
  --socks-proxy <url>      SOCKS proxy (socks://, socks5://, or socks5h://host:port)
  --proxy-only             Apply proxy settings only. Do not install sing-box or change routes
  --global-env             Also auto-export HTTP_PROXY/HTTPS_PROXY in /etc/profile.d/cnvps-proxy.sh
  --force-upgrade-singbox  Re-install pinned sing-box binary even if already >= 1.14.4
  --skip-test              Skip post-install GitHub / Docker / egress connectivity tests
  --non-interactive        Disable interactive prompts (for automation/CI)
  --uninstall              Remove cnvps-proxy managed services, scripts, and SSH/Git/Docker proxy hooks
  -h, --help               Show this help

Environment variables:
  SUB_URL                  sing-box JSON subscription URL (saved to /etc/sing-box/sub.env chmod 0600)
USAGE
}

banner() {
    printf '\n%s╭─────────────────────────────────────────────────────────────╮%s\n' "${C_CYAN}" "${C_RESET}"
    printf '%s│%s  %s⚡ sh.gpu4.ai / cnvps 受限区 VPS 网络与 GitHub 一键打通%s\n' "${C_CYAN}" "${C_RESET}" "${C_BOLD}${C_WHITE}" "${C_RESET}"
    printf '%s│%s  %ssing-box 后台常驻 · 重启自启 · GitHub SSH/HTTPS · Docker 代理%s\n' "${C_CYAN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s╰─────────────────────────────────────────────────────────────╯%s\n' "${C_CYAN}" "${C_RESET}"
}

step() { printf '\n%s[%s/%s]%s %s%s%s\n' "${C_CYAN}${C_BOLD}" "$1" "$2" "${C_RESET}" "${C_BOLD}" "$3" "${C_RESET}"; }
ok()   { printf '  %s✓%s %s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "$*"; }
info() { printf '  %s→%s %s\n' "${C_CYAN}" "${C_RESET}" "$*"; }
warn() { printf '  %s⚠%s %s%s%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
die()  { printf '  %s✗%s %s%s%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "${C_RED}" "$*" "${C_RESET}" >&2; exit 1; }

has_tty() {
    ( : <> /dev/tty ) 2>/dev/null
}

is_valid_port() {
    local p="${1:-}"
    [[ "${p}" =~ ^[0-9]+$ ]] && (( p >= 1 && p <= 65535 ))
}

validate_sub_url() {
    local u="${1:-}"
    [[ "${u}" =~ ^https?://[^[:space:]]+$ ]]
}

redact_sub_url() {
    local u="${1:-}"
    # Pure shell redaction (works before python3 is installed)
    local no_q="${u%%\?*}"
    local suffix=""
    [[ "${u}" == *"?"* ]] && suffix="?<redacted>"
    if [[ "${no_q}" =~ ^(https?://[^/]+)(/.*)$ ]]; then
        local origin="${BASH_REMATCH[1]}"
        local path="${BASH_REMATCH[2]}"
        local dir="${path%/*}"
        if [[ -n "${dir}" && "${dir}" != "${path}" ]]; then
            printf '%s%s/<redacted>%s' "${origin}" "${dir}" "${suffix}"
        else
            printf '%s/<redacted>%s' "${origin}" "${suffix}"
        fi
    else
        printf '%s' "<redacted-url>"
    fi
}

read_env_value() {
    local file="$1"
    local key="$2"
    [[ -r "${file}" ]] || return 0
    local line="" val=""
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -z "${line}" || "${line}" == \#* || "${line}" != *"="* ]] && continue
        local k="${line%%=*}"
        k="${k%"${k##*[![:space:]]}"}"
        [[ "${k}" == "${key}" ]] || continue
        val="${line#*=}"
        val="${val#"${val%%[![:space:]]*}"}"
        val="${val%"${val##*[![:space:]]}"}"
        if [[ "${val}" == \"*\" && "${#val}" -ge 2 ]]; then
            val="${val:1:${#val}-2}"
        elif [[ "${val}" == \'*\' && "${#val}" -ge 2 ]]; then
            val="${val:1:${#val}-2}"
        fi
        printf '%s' "${val}"
        return 0
    done < "${file}"
}

detect_arch() {
    local raw="${1:-$(uname -m)}"
    case "${raw}" in
        x86_64|amd64)   printf 'amd64' ;;
        aarch64|arm64)  printf 'arm64' ;;
        *)              return 1 ;;
    esac
}

version_ge() {
    local cur="$1"
    local req="$2"
    python3 -c '
import re, sys
def parse(v):
    m = re.match(r"v?(\d+)\.(\d+)\.(\d+)", v.strip())
    return tuple(int(x) for x in m.groups()) if m else (0, 0, 0)
sys.exit(0 if parse(sys.argv[1]) >= parse(sys.argv[2]) else 1)
' "${cur}" "${req}"
}

sha256_file() {
    local f="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "${f}" | awk '{print $1}'
    else
        shasum -a 256 "${f}" | awk '{print $1}'
    fi
}

detect_ssh_proxy_cmd() {
    local listen="${1:-127.0.0.1}"
    local port="${2:-1080}"
    if command -v nc >/dev/null 2>&1; then
        local help_txt=""
        help_txt="$(nc -h 2>&1 || true)"
        if grep -q -- '-x ' <<< "${help_txt}" && grep -q -- '-X ' <<< "${help_txt}"; then
            printf 'nc -X 5 -x %s:%s %%h %%p' "${listen}" "${port}"
            return 0
        fi
    fi
    if command -v ncat >/dev/null 2>&1; then
        printf 'ncat --proxy-type socks5 --proxy %s:%s %%h %%p' "${listen}" "${port}"
        return 0
    fi
    if command -v socat >/dev/null 2>&1; then
        printf 'socat - SOCKS5:%s:%%h:%%p,socksport=%s' "${listen}" "${port}"
        return 0
    fi
    return 1
}

install_min_tools() {
    local need_ssh_nc="$1"
    local missing=()
    command -v curl >/dev/null 2>&1 || missing+=(curl)
    command -v python3 >/dev/null 2>&1 || missing+=(python3)
    command -v tar >/dev/null 2>&1 || missing+=(tar)
    command -v gzip >/dev/null 2>&1 || missing+=(gzip)
    if [[ ! -d /etc/ssl/certs ]]; then
        missing+=(ca-certificates)
    fi

    if [[ "${need_ssh_nc}" == true ]] && ! detect_ssh_proxy_cmd 127.0.0.1 1080 >/dev/null 2>&1; then
        if command -v apt-get >/dev/null 2>&1; then
            missing+=(netcat-openbsd)
        elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
            missing+=(nmap-ncat)
        fi
    fi

    if [[ "${#missing[@]}" -eq 0 ]]; then
        ok "基础工具就绪 (curl / python3 / tar / SOCKS5 proxy client)"
        return 0
    fi

    info "安装缺少的基础工具: ${missing[*]}"
    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get update -qq < /dev/null
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}" < /dev/null
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y -q "${missing[@]}" < /dev/null
    elif command -v yum >/dev/null 2>&1; then
        yum install -y -q "${missing[@]}" < /dev/null
    else
        die "未找到受支持的包管理器 (apt/dnf/yum) 以安装: ${missing[*]}"
    fi
    ok "基础工具安装完成"
}

install_or_upgrade_singbox() {
    local force_upgrade="${1:-false}"
    local sb_bin="/usr/local/bin/sing-box"
    local cur_ver=""
    if [[ -x "${sb_bin}" ]]; then
        cur_ver="$("${sb_bin}" version 2>/dev/null | awk '/sing-box version/ {print $3; exit}' || true)"
    fi

    if [[ "${force_upgrade}" != true && -n "${cur_ver}" ]] && version_ge "${cur_ver}" "${SINGBOX_PINNED_VERSION}"; then
        ok "sing-box 已就绪 (v${cur_ver} >= v${SINGBOX_PINNED_VERSION})"
        return 0
    fi

    local arch expected_sha tarball
    arch="$(detect_arch)" || die "不支持的 CPU 架构: $(uname -m)（仅支持 x86_64/amd64 与 aarch64/arm64）"
    if [[ "${arch}" == "amd64" ]]; then
        expected_sha="${SINGBOX_SHA256_AMD64}"
    else
        expected_sha="${SINGBOX_SHA256_ARM64}"
    fi
    tarball="sing-box-${SINGBOX_PINNED_VERSION}-linux-${arch}.tar.gz"

    local tmp_dir
    tmp_dir="$(mktemp -d)"
    local tgz="${tmp_dir}/${tarball}"

    local primary_url="${SH_BIN_BASE_URL}/${tarball}"
    local fallback_url="${GH_BIN_BASE_URL}/${tarball}"
    local downloaded=false

    info "下载 sing-box v${SINGBOX_PINNED_VERSION} (${arch})（优先走 sh.gpu4.ai 边缘镜像，免直连 GitHub）..."
    if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 120 -o "${tgz}" "${primary_url}" < /dev/null 2>/dev/null; then
        downloaded=true
    else
        warn "sh.gpu4.ai 镜像下载失败，回退尝试 GitHub Releases..."
        if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 10 --max-time 120 -o "${tgz}" "${fallback_url}" < /dev/null 2>/dev/null; then
            downloaded=true
        fi
    fi

    if [[ "${downloaded}" != true || ! -s "${tgz}" ]]; then
        rm -rf "${tmp_dir}"
        die "无法下载 ${tarball}，请检查本机是否能访问 https://sh.gpu4.ai"
    fi

    local actual_sha
    actual_sha="$(sha256_file "${tgz}")"
    if [[ "${actual_sha}" != "${expected_sha}" ]]; then
        rm -rf "${tmp_dir}"
        die "sing-box SHA256 校验失败: expected=${expected_sha}, got=${actual_sha}"
    fi
    ok "sing-box SHA256 校验通过 (${actual_sha:0:16}...)"

    mkdir -p "${tmp_dir}/extract"
    tar -xzf "${tgz}" -C "${tmp_dir}/extract" < /dev/null
    local new_bin
    new_bin="$(find "${tmp_dir}/extract" -maxdepth 3 -type f -name sing-box | head -n 1)"
    if [[ -z "${new_bin}" || ! -f "${new_bin}" ]]; then
        rm -rf "${tmp_dir}"
        die "解压 ${tarball} 后未找到 sing-box 可执行文件"
    fi
    chmod 0755 "${new_bin}"

    if [[ -x "${sb_bin}" && -n "${cur_ver}" && ! -f "${sb_bin}.bak.${cur_ver}" ]]; then
        cp -a "${sb_bin}" "${sb_bin}.bak.${cur_ver}"
        info "已备份旧版 sing-box v${cur_ver} -> ${sb_bin}.bak.${cur_ver}"
    fi
    install -m 0755 "${new_bin}" "${sb_bin}.new"
    mv -f "${sb_bin}.new" "${sb_bin}"
    rm -rf "${tmp_dir}"

    local installed_ver
    installed_ver="$("${sb_bin}" version 2>/dev/null | awk '/sing-box version/ {print $3; exit}' || echo unknown)"
    ok "sing-box v${installed_ver} 安装完成 (${sb_bin})"
}

# Pure Python adapter function (also invoked by generated sing-box-sub-sync.sh & tested offline)
adapt_singbox_subscription() {
    local raw_json="$1"
    local out_json="$2"
    local listen="${3:-127.0.0.1}"
    local port="${4:-1080}"
    local api_listen="${5:-127.0.0.1:19091}"
    local cache_db="${6:-/var/lib/sing-box/cache.db}"

    python3 - "${raw_json}" "${out_json}" "${listen}" "${port}" "${api_listen}" "${cache_db}" << 'PY'
import json
import sys
from pathlib import Path

raw_path, out_path, listen, port_s, api_listen, cache_db = sys.argv[1:7]
raw_text = Path(raw_path).read_text(encoding="utf-8", errors="replace").strip()

if not raw_text.startswith("{"):
    first_line = raw_text.splitlines()[0][:80] if raw_text else "<empty>"
    sys.stderr.write(
        "ERROR: 订阅返回的不是 sing-box JSON 配置（可能误填了 Clash YAML / Base64 链接或返回了错误页）。\n"
        f"  首行内容: {first_line}\n"
        "  请使用 sing-box 订阅链接（例如 https://<node>:<port>/s/sing-box-desktop/<hash>）。\n"
    )
    sys.exit(2)

try:
    cfg = json.loads(raw_text)
except json.JSONDecodeError as exc:
    sys.stderr.write(f"ERROR: 订阅 JSON 解析失败: {exc}\n")
    sys.exit(2)

if not isinstance(cfg, dict) or not isinstance(cfg.get("outbounds"), list) or not cfg["outbounds"]:
    sys.stderr.write("ERROR: 订阅 JSON 缺少有效的 outbounds 字段。\n")
    sys.exit(2)

# Verify at least one real proxy outbound exists (not just direct/block/selector)
non_proxy_types = {"direct", "block", "dns", "selector", "urltest"}
proxy_outbounds = [
    ob for ob in cfg["outbounds"]
    if isinstance(ob, dict) and ob.get("type") not in non_proxy_types and ob.get("server")
]
if not proxy_outbounds:
    sys.stderr.write("ERROR: 订阅 JSON 中未检测到任何有效代理节点 (outbounds)。\n")
    sys.exit(2)

# 1. Headless cloud-VM-safe inbound: loopback mixed HTTP+SOCKS5 only (NEVER TUN hijack!)
cfg["inbounds"] = [
    {
        "type": "mixed",
        "tag": "mixed-in",
        "listen": listen,
        "listen_port": int(port_s),
    }
]

# 2. Clean structured journald logging
cfg["log"] = {
    "level": "info",
    "timestamp": True,
}

# 3. Clash API on dedicated loopback port + persistent cache_file
exp = cfg.get("experimental")
if not isinstance(exp, dict):
    exp = {}
clash_api = exp.get("clash_api")
if not isinstance(clash_api, dict):
    clash_api = {}
clash_api["external_controller"] = api_listen
clash_api.setdefault("default_mode", "rule")
exp["clash_api"] = clash_api
exp["cache_file"] = {
    "enabled": True,
    "path": cache_db,
}
cfg["experimental"] = exp

# 4. Multi-cloud CN internal & mirror direct bypass (never break cloud agents/metadata/mirrors)
cn_cloud_domains = [
    "tencentyun.com",
    "myqcloud.com",
    "mirrors.tencent.com",
    "mirrors.cloud.tencent.com",
    "aliyuncs.com",
    "mirrors.aliyun.com",
    "myhuaweicloud.com",
    "volces.com",
    "mirrors.tuna.tsinghua.edu.cn",
    "mirrors.ustc.edu.cn",
]

route = cfg.get("route")
if not isinstance(route, dict):
    route = {}
rules = route.get("rules")
if not isinstance(rules, list):
    rules = []

direct_tag = "direct"
for ob in cfg["outbounds"]:
    if isinstance(ob, dict) and ob.get("type") == "direct" and ob.get("tag"):
        direct_tag = ob["tag"]
        break

cloud_direct_rule = {
    "domain_suffix": cn_cloud_domains,
    "outbound": direct_tag,
}

new_rules = []
inserted = False
for r in rules:
    if isinstance(r, dict) and r.get("inbound") == "tun-in":
        r = dict(r)
        r["inbound"] = "mixed-in"
    new_rules.append(r)
    if not inserted and isinstance(r, dict) and r.get("ip_is_private") is True:
        new_rules.append(cloud_direct_rule)
        inserted = True
if not inserted:
    new_rules.insert(0, cloud_direct_rule)
route["rules"] = new_rules
cfg["route"] = route

# 5. Keep CN cloud internal domains resolved via local DNS if DNS section exists
dns = cfg.get("dns")
if isinstance(dns, dict):
    dns_servers = dns.get("servers") or []
    local_dns_tag = None
    for s in dns_servers:
        if isinstance(s, dict) and s.get("type") == "local" and s.get("tag"):
            local_dns_tag = s["tag"]
            break
    if not local_dns_tag:
        for s in dns_servers:
            if isinstance(s, dict) and s.get("tag") in ("dns_direct", "dns_resolver", "local"):
                local_dns_tag = s["tag"]
                break
    if local_dns_tag:
        dns_rules = dns.get("rules")
        if not isinstance(dns_rules, list):
            dns_rules = []
        cloud_dns_rule = {
            "action": "route",
            "domain_suffix": cn_cloud_domains,
            "server": local_dns_tag,
        }
        dns["rules"] = [cloud_dns_rule] + dns_rules
        cfg["dns"] = dns

# 6. Keep urltest fast & resilient for multi-protocol automatic failover
urltest_tags = []
for ob in cfg["outbounds"]:
    if isinstance(ob, dict) and ob.get("type") == "urltest":
        ob["interval"] = "3m"
        ob["tolerance"] = 50
        if ob.get("tag"):
            urltest_tags.append(ob["tag"])

if urltest_tags:
    primary_urltest = urltest_tags[0]
    for ob in cfg["outbounds"]:
        if isinstance(ob, dict) and ob.get("type") == "selector":
            members = ob.get("outbounds") or []
            cur_def = ob.get("default")
            # Keep explicit direct defaults (e.g. Apple / 本地直连), upgrade unset selectors to urltest
            if cur_def is None and primary_urltest in members:
                if members and members[0] != direct_tag:
                    ob["default"] = primary_urltest

Path(out_path).write_text(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY
}

write_sync_script() {
    cat > /usr/local/bin/sing-box-sub-sync.sh.tmp << 'SYNC_EOF'
#!/usr/bin/env bash
# Atomic, validated sing-box subscription sync for headless restricted-region (CN) Linux VPSes.
# Managed by https://sh.gpu4.ai/cnvps/install

set -euo pipefail

ENV_FILE="/etc/sing-box/sub.env"
CONFIG_FILE="/etc/sing-box/config.json"
SINGBOX_BIN="/usr/local/bin/sing-box"
CACHE_DB="/var/lib/sing-box/cache.db"
FORCE=false
[[ "${1:-}" == "--force" ]] && FORCE=true

[[ -r "${ENV_FILE}" ]] || { echo "ERROR: missing ${ENV_FILE}" >&2; exit 1; }
# shellcheck disable=SC1090
source "${ENV_FILE}"
[[ -n "${SUB_URL:-}" ]] || { echo "ERROR: SUB_URL is empty in ${ENV_FILE}" >&2; exit 1; }
[[ -x "${SINGBOX_BIN}" ]] || { echo "ERROR: missing executable ${SINGBOX_BIN}" >&2; exit 1; }

MIXED_LISTEN="${MIXED_LISTEN:-127.0.0.1}"
MIXED_PORT="${MIXED_PORT:-1080}"
CLASH_API_LISTEN="${CLASH_API_LISTEN:-127.0.0.1:19091}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

RAW_JSON="${TMP_DIR}/raw.json"
RENDERED_JSON="${TMP_DIR}/config.json"

# Fetch directly first (never deadlock if local proxy is currently down or switching upstreams)
if ! curl --noproxy '*' -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 30 -o "${RAW_JSON}" "${SUB_URL}"; then
    # Fallback: if direct fetch fails and local proxy is already up, try via local loopback proxy
    if curl --proxy "http://${MIXED_LISTEN}:${MIXED_PORT}" -fsSL --connect-timeout 8 --max-time 25 -o "${RAW_JSON}" "${SUB_URL}" 2>/dev/null; then
        echo "[sing-box-sub-sync] Direct fetch failed; fetched subscription via existing local proxy."
    else
        echo "ERROR: failed to download subscription from SUB_URL (direct & local-proxy attempts failed)." >&2
        exit 1
    fi
fi

python3 - "${RAW_JSON}" "${RENDERED_JSON}" "${MIXED_LISTEN}" "${MIXED_PORT}" "${CLASH_API_LISTEN}" "${CACHE_DB}" << 'PY'
import json
import sys
from pathlib import Path

raw_path, out_path, listen, port_s, api_listen, cache_db = sys.argv[1:7]
raw_text = Path(raw_path).read_text(encoding="utf-8", errors="replace").strip()

if not raw_text.startswith("{"):
    first_line = raw_text.splitlines()[0][:80] if raw_text else "<empty>"
    sys.stderr.write(
        "ERROR: 订阅返回的不是 sing-box JSON 配置（可能误填了 Clash YAML / Base64 链接或返回了错误页）。\n"
        f"  首行内容: {first_line}\n"
        "  请使用 sing-box 订阅链接（例如 https://<node>:<port>/s/sing-box-desktop/<hash>）。\n"
    )
    sys.exit(2)

cfg = json.loads(raw_text)
if not isinstance(cfg, dict) or not isinstance(cfg.get("outbounds"), list) or not cfg["outbounds"]:
    sys.stderr.write("ERROR: 订阅 JSON 缺少有效的 outbounds 字段。\n")
    sys.exit(2)

non_proxy_types = {"direct", "block", "dns", "selector", "urltest"}
proxy_outbounds = [
    ob for ob in cfg["outbounds"]
    if isinstance(ob, dict) and ob.get("type") not in non_proxy_types and ob.get("server")
]
if not proxy_outbounds:
    sys.stderr.write("ERROR: 订阅 JSON 中未检测到任何有效代理节点 (outbounds)。\n")
    sys.exit(2)

cfg["inbounds"] = [
    {
        "type": "mixed",
        "tag": "mixed-in",
        "listen": listen,
        "listen_port": int(port_s),
    }
]

cfg["log"] = {
    "level": "info",
    "timestamp": True,
}

exp = cfg.get("experimental")
if not isinstance(exp, dict):
    exp = {}
clash_api = exp.get("clash_api")
if not isinstance(clash_api, dict):
    clash_api = {}
clash_api["external_controller"] = api_listen
clash_api.setdefault("default_mode", "rule")
exp["clash_api"] = clash_api
exp["cache_file"] = {
    "enabled": True,
    "path": cache_db,
}
cfg["experimental"] = exp

cn_cloud_domains = [
    "tencentyun.com",
    "myqcloud.com",
    "mirrors.tencent.com",
    "mirrors.cloud.tencent.com",
    "aliyuncs.com",
    "mirrors.aliyun.com",
    "myhuaweicloud.com",
    "volces.com",
    "mirrors.tuna.tsinghua.edu.cn",
    "mirrors.ustc.edu.cn",
]

route = cfg.get("route")
if not isinstance(route, dict):
    route = {}
rules = route.get("rules")
if not isinstance(rules, list):
    rules = []

direct_tag = "direct"
for ob in cfg["outbounds"]:
    if isinstance(ob, dict) and ob.get("type") == "direct" and ob.get("tag"):
        direct_tag = ob["tag"]
        break

cloud_direct_rule = {
    "domain_suffix": cn_cloud_domains,
    "outbound": direct_tag,
}

new_rules = []
inserted = False
for r in rules:
    if isinstance(r, dict) and r.get("inbound") == "tun-in":
        r = dict(r)
        r["inbound"] = "mixed-in"
    new_rules.append(r)
    if not inserted and isinstance(r, dict) and r.get("ip_is_private") is True:
        new_rules.append(cloud_direct_rule)
        inserted = True
if not inserted:
    new_rules.insert(0, cloud_direct_rule)
route["rules"] = new_rules
cfg["route"] = route

dns = cfg.get("dns")
if isinstance(dns, dict):
    dns_servers = dns.get("servers") or []
    local_dns_tag = None
    for s in dns_servers:
        if isinstance(s, dict) and s.get("type") == "local" and s.get("tag"):
            local_dns_tag = s["tag"]
            break
    if not local_dns_tag:
        for s in dns_servers:
            if isinstance(s, dict) and s.get("tag") in ("dns_direct", "dns_resolver", "local"):
                local_dns_tag = s["tag"]
                break
    if local_dns_tag:
        dns_rules = dns.get("rules")
        if not isinstance(dns_rules, list):
            dns_rules = []
        cloud_dns_rule = {
            "action": "route",
            "domain_suffix": cn_cloud_domains,
            "server": local_dns_tag,
        }
        dns["rules"] = [cloud_dns_rule] + dns_rules
        cfg["dns"] = dns

urltest_tags = []
for ob in cfg["outbounds"]:
    if isinstance(ob, dict) and ob.get("type") == "urltest":
        ob["interval"] = "3m"
        ob["tolerance"] = 50
        if ob.get("tag"):
            urltest_tags.append(ob["tag"])

if urltest_tags:
    primary_urltest = urltest_tags[0]
    for ob in cfg["outbounds"]:
        if isinstance(ob, dict) and ob.get("type") == "selector":
            members = ob.get("outbounds") or []
            cur_def = ob.get("default")
            if cur_def is None and primary_urltest in members:
                if members and members[0] != direct_tag:
                    ob["default"] = primary_urltest

Path(out_path).write_text(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY

# Pre-swap validation gate
"${SINGBOX_BIN}" check -c "${RENDERED_JSON}"

if [[ "${FORCE}" != true && -f "${CONFIG_FILE}" ]]; then
    if cmp -s "${RENDERED_JSON}" "${CONFIG_FILE}"; then
        echo "[sing-box-sub-sync] Config unchanged; no restart needed."
        exit 0
    fi
fi

# Detect if upstream server set changed -> clear stale selector cache.db
CLEAR_CACHE=false
if [[ -f "${CONFIG_FILE}" ]]; then
    OLD_SERVERS="$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(",".join(sorted({str(o.get("server","")) for o in c.get("outbounds",[]) if isinstance(o,dict) and o.get("server")})))' "${CONFIG_FILE}" 2>/dev/null || true)"
    NEW_SERVERS="$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(",".join(sorted({str(o.get("server","")) for o in c.get("outbounds",[]) if isinstance(o,dict) and o.get("server")})))' "${RENDERED_JSON}" 2>/dev/null || true)"
    if [[ "${OLD_SERVERS}" != "${NEW_SERVERS}" ]]; then
        CLEAR_CACHE=true
    fi
else
    CLEAR_CACHE=true
fi

BAK_FILE="${TMP_DIR}/prev.json"
[[ -f "${CONFIG_FILE}" ]] && cp -a "${CONFIG_FILE}" "${BAK_FILE}"

install -m 0600 "${RENDERED_JSON}" "${CONFIG_FILE}.tmp"
mv -f "${CONFIG_FILE}.tmp" "${CONFIG_FILE}"

if [[ "${CLEAR_CACHE}" == true ]]; then
    rm -f "${CACHE_DB}" /etc/sing-box/cache.db /cache.db /root/cache.db
fi

if ! systemctl restart sing-box.service; then
    echo "[sing-box-sub-sync] ERROR: sing-box restart failed; restoring previous config." >&2
    if [[ -f "${BAK_FILE}" ]]; then
        install -m 0600 "${BAK_FILE}" "${CONFIG_FILE}"
        systemctl restart sing-box.service || true
    fi
    exit 1
fi

sleep 1
if ! systemctl is-active --quiet sing-box.service; then
    echo "[sing-box-sub-sync] ERROR: sing-box not active after restart; restoring previous config." >&2
    if [[ -f "${BAK_FILE}" ]]; then
        install -m 0600 "${BAK_FILE}" "${CONFIG_FILE}"
        systemctl restart sing-box.service || true
    fi
    exit 1
fi

echo "[sing-box-sub-sync] Updated ${CONFIG_FILE} and restarted sing-box.service successfully."
SYNC_EOF
    chmod 0755 /usr/local/bin/sing-box-sub-sync.sh.tmp
    mv -f /usr/local/bin/sing-box-sub-sync.sh.tmp /usr/local/bin/sing-box-sub-sync.sh
}

write_systemd_units() {
    cat > /etc/systemd/system/sing-box.service << 'UNIT'
[Unit]
Description=sing-box proxy service
Documentation=https://sing-box.sagernet.org
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
StateDirectory=sing-box
WorkingDirectory=/var/lib/sing-box
ExecStartPre=/usr/local/bin/sing-box check -c /etc/sing-box/config.json
ExecStart=/usr/local/bin/sing-box run -c /etc/sing-box/config.json
Restart=always
RestartSec=5
StartLimitIntervalSec=0
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
UNIT

    cat > /etc/systemd/system/sing-box-sub-sync.service << 'UNIT'
[Unit]
Description=Sync sing-box subscription to local loopback proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sing-box-sub-sync.sh
UNIT

    cat > /etc/systemd/system/sing-box-sub-sync.timer << 'UNIT'
[Unit]
Description=Daily sync of sing-box subscription

[Timer]
OnCalendar=*-*-* 04:30:00
RandomizedDelaySec=15m
Persistent=true

[Install]
WantedBy=timers.target
UNIT

    chmod 0644 /etc/systemd/system/sing-box.service \
        /etc/systemd/system/sing-box-sub-sync.service \
        /etc/systemd/system/sing-box-sub-sync.timer
    systemctl daemon-reload < /dev/null
    systemctl enable sing-box.service sing-box-sub-sync.timer < /dev/null >/dev/null 2>&1
}

update_ssh_config_file() {
    local ssh_cfg="$1"
    local proxy_cmd="$2"
    local owner="${3:-root}"
    local ssh_dir
    ssh_dir="$(dirname "${ssh_cfg}")"

    mkdir -p "${ssh_dir}"
    chmod 0700 "${ssh_dir}"
    if [[ "${owner}" != "root" ]]; then
        chown "${owner}:${owner}" "${ssh_dir}" 2>/dev/null || chown "${owner}" "${ssh_dir}" 2>/dev/null || true
    fi

    python3 - "${ssh_cfg}" "${proxy_cmd}" "${SSH_BLOCK_BEGIN}" "${SSH_BLOCK_END}" << 'PY'
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
proxy_cmd, begin_mark, end_mark = sys.argv[2], sys.argv[3], sys.argv[4]

managed_block = (
    f"{begin_mark}\n"
    "Host github.com ssh.github.com\n"
    f"  ProxyCommand {proxy_cmd}\n"
    "  ServerAliveInterval 30\n"
    "  ServerAliveCountMax 3\n"
    f"{end_mark}\n"
)

existing = cfg_path.read_text(encoding="utf-8", errors="replace") if cfg_path.is_file() else ""
lines = existing.splitlines(keepends=True)
cleaned = []
inside = False
for ln in lines:
    stripped = ln.strip()
    if stripped == begin_mark:
        inside = True
        continue
    if stripped == end_mark:
        inside = False
        continue
    if not inside:
        cleaned.append(ln)

rest = "".join(cleaned).lstrip("\n")
# Place managed block first so ProxyCommand takes precedence in OpenSSH first-match-wins,
# while still inheriting any existing IdentityFile/User directives defined below.
if rest:
    new_text = managed_block + "\n" + rest
    if not new_text.endswith("\n"):
        new_text += "\n"
else:
    new_text = managed_block

tmp = cfg_path.with_name(cfg_path.name + ".cnvps.tmp")
tmp.write_text(new_text, encoding="utf-8")
tmp.replace(cfg_path)
PY

    chmod 0600 "${ssh_cfg}"
    if [[ "${owner}" != "root" ]]; then
        chown "${owner}:${owner}" "${ssh_cfg}" 2>/dev/null || chown "${owner}" "${ssh_cfg}" 2>/dev/null || true
    fi
}

remove_ssh_config_block() {
    local ssh_cfg="$1"
    [[ -f "${ssh_cfg}" ]] || return 0
    python3 - "${ssh_cfg}" "${SSH_BLOCK_BEGIN}" "${SSH_BLOCK_END}" << 'PY'
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
begin_mark, end_mark = sys.argv[2], sys.argv[3]
lines = cfg_path.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)
cleaned = []
inside = False
found = False
for ln in lines:
    stripped = ln.strip()
    if stripped == begin_mark:
        inside = True
        found = True
        continue
    if stripped == end_mark:
        inside = False
        continue
    if not inside:
        cleaned.append(ln)
if found:
    rest = "".join(cleaned).lstrip("\n")
    tmp = cfg_path.with_name(cfg_path.name + ".cnvps.tmp")
    tmp.write_text(rest, encoding="utf-8")
    tmp.replace(cfg_path)
PY
    chmod 0600 "${ssh_cfg}"
}

validate_outbound_proxy_url() {
    local u="${1:-}"
    [[ "${u}" =~ ^(https?|socks5h?|socks)://([^[:space:]/?#]+@)?(\[[0-9A-Fa-f:.]+\]|[^[:space:]/?#@:]+):([0-9]{1,5})$ ]] || return 1
    is_valid_port "${BASH_REMATCH[4]}"
}

proxy_url_scheme() {
    local u="$1"
    printf '%s' "${u%%://*}"
}

proxy_url_host() {
    local rest="${1#*://}"
    rest="${rest#*@}"
    if [[ "${rest}" == \[*\]* ]]; then
        local host="${rest%%]*}"
        printf '%s' "${host#[}"
        return 0
    fi
    printf '%s' "${rest%%:*}"
}

proxy_url_port() {
    local rest="${1#*://}"
    printf '%s' "${rest##*:}"
}

normalize_socks_url() {
    # Remote DNS (socks5h) matches the existing GitHub HTTPS proxy. Do not rewrite http(s).
    local u="$1"
    local scheme rest
    scheme="$(proxy_url_scheme "${u}")"
    rest="${u#*://}"
    case "${scheme}" in
        socks|socks5|socks5h) printf 'socks5h://%s' "${rest}" ;;
        *) printf '%s' "${u}" ;;
    esac
}

redact_proxy_url() {
    local u="$1"
    if [[ "${u}" =~ ^([a-zA-Z0-9+]+)://[^@/]+@(.+)$ ]]; then
        printf '%s://<redacted>@%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    else
        printf '%s' "${u}"
    fi
}

# PROXY_APPLY_ROOT is a test prefix. Empty means the live root filesystem.
apply_root() {
    printf '%s' "${PROXY_APPLY_ROOT:-}"
}

apply_git_proxy_url() {
    local proxy_url="$1"
    if ! command -v git >/dev/null 2>&1; then
        info "未安装 git，跳过 Git HTTPS 代理配置"
        return 0
    fi
    local gitfile=""
    local root
    root="$(apply_root)"
    if [[ -n "${root}" ]]; then
        mkdir -p "${root}/etc"
        gitfile="${root}/etc/gitconfig"
        git config --file "${gitfile}" http.https://github.com.proxy "${proxy_url}" < /dev/null
        git config --file "${gitfile}" http.https://gist.github.com.proxy "${proxy_url}" < /dev/null
    else
        git config --system http.https://github.com.proxy "${proxy_url}" < /dev/null
        git config --system http.https://gist.github.com.proxy "${proxy_url}" < /dev/null
        if [[ -f /root/.gitconfig ]]; then
            local cur_root_proxy=""
            cur_root_proxy="$(git config --file /root/.gitconfig --get http.https://github.com.proxy 2>/dev/null || true)"
            if [[ -n "${cur_root_proxy}" && "${cur_root_proxy}" != "${proxy_url}" ]]; then
                git config --file /root/.gitconfig http.https://github.com.proxy "${proxy_url}" < /dev/null
            fi
        fi
    fi
    ok "已配置 Git 仅针对 github.com / gist.github.com 走 $(redact_proxy_url "${proxy_url}")（其他仓库不受影响）"
}

render_docker_proxy_conf() {
    local http_url="${1:-}"
    local https_url="${2:-}"
    local socks_url="${3:-}"
    printf '%s\n' "# Managed by https://sh.gpu4.ai/cnvps/install"
    printf '%s\n' "[Service]"
    if [[ -n "${http_url}" ]]; then
        printf 'Environment="HTTP_PROXY=%s"\n' "${http_url}"
    fi
    if [[ -n "${https_url}" ]]; then
        printf 'Environment="HTTPS_PROXY=%s"\n' "${https_url}"
    fi
    if [[ -n "${socks_url}" ]]; then
        printf 'Environment="ALL_PROXY=%s"\n' "${socks_url}"
    fi
    printf 'Environment="NO_PROXY=%s"\n' "${CNVPS_NO_PROXY_VALUE}"
}

configure_docker_proxy_urls() {
    local http_url="${1:-}"
    local https_url="${2:-}"
    local socks_url="${3:-}"
    local restart_docker="${4:-true}"
    if [[ -z "${http_url}" && -z "${https_url}" && -z "${socks_url}" ]]; then
        info "未提供 Docker 可用的代理 URL，跳过 Docker 代理配置"
        return 0
    fi
    if [[ -z "${http_url}" && -z "${https_url}" && -n "${socks_url}" ]]; then
        warn "仅有 SOCKS 代理时不写入 dockerd HTTP_PROXY（dockerd 拉取需要 HTTP 代理）；已写入 ALL_PROXY 供 BuildKit 使用"
    fi

    local root proxy_dir proxy_conf tmp_conf
    root="$(apply_root)"
    proxy_dir="${root}/etc/systemd/system/docker.service.d"
    proxy_conf="${proxy_dir}/proxy.conf"
    tmp_conf="$(mktemp)"
    render_docker_proxy_conf "${http_url}" "${https_url}" "${socks_url}" > "${tmp_conf}"

    mkdir -p "${proxy_dir}"
    local changed=false
    if [[ ! -f "${proxy_conf}" ]] || ! cmp -s "${tmp_conf}" "${proxy_conf}"; then
        install -m 0644 "${tmp_conf}" "${proxy_conf}"
        changed=true
    fi
    rm -f "${tmp_conf}"

    if [[ -n "${root}" ]]; then
        ok "已写入 Docker 代理配置 (${proxy_conf})"
        return 0
    fi
    if [[ "${changed}" == true ]]; then
        systemctl daemon-reload < /dev/null
        if [[ "${restart_docker}" == true ]] && systemctl is-active --quiet docker.service 2>/dev/null; then
            info "重启 docker.service 使代理配置生效..."
            systemctl restart docker.service < /dev/null
            ok "Docker 代理配置已生效 (${proxy_conf})"
        else
            ok "已写入 Docker 代理配置 (${proxy_conf}；请按需执行 systemctl restart docker)"
        fi
    else
        ok "Docker 代理配置已是最新 (${proxy_conf})"
    fi
}

configure_ssh_from_socks_url() {
    local socks_url="$1"
    local host port proxy_cmd root cfg
    host="$(proxy_url_host "${socks_url}")"
    port="$(proxy_url_port "${socks_url}")"
    if ! proxy_cmd="$(detect_ssh_proxy_cmd "${host}" "${port}")"; then
        warn "未检测到支持 SOCKS5 的 nc/ncat/socat，跳过 GitHub SSH 代理配置"
        return 0
    fi
    root="$(apply_root)"
    if [[ -n "${root}" ]]; then
        cfg="${root}/root/.ssh/config"
    else
        cfg="/root/.ssh/config"
    fi
    update_ssh_config_file "${cfg}" "${proxy_cmd}" "root"
    ok "已配置 GitHub SSH 代理，仅作用于 github.com / ssh.github.com (${proxy_cmd})"
    if [[ -z "${root}" && -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
        local sudo_home=""
        sudo_home="$(getent passwd "${SUDO_USER}" 2>/dev/null | cut -d: -f6 || true)"
        if [[ -n "${sudo_home}" && -d "${sudo_home}" ]]; then
            update_ssh_config_file "${sudo_home}/.ssh/config" "${proxy_cmd}" "${SUDO_USER}"
            ok "已同步配置 ${sudo_home}/.ssh/config (${SUDO_USER})"
        fi
    fi
}

write_shell_profile_for_urls() {
    local http_url="${1:-}"
    local socks_url="${2:-}"
    local global_env="${3:-false}"
    local root profile_file
    root="$(apply_root)"
    profile_file="${root}/etc/profile.d/cnvps-proxy.sh"
    mkdir -p "$(dirname "${profile_file}")"

    cat > "${profile_file}.tmp" << EOF
# Managed by https://sh.gpu4.ai/cnvps/install
# Convenience proxy toggle helpers (does NOT pollute default env unless --global-env was enabled).
CNVPS_PROXY_URL="${http_url}"
CNVPS_SOCKS_URL="${socks_url}"
CNVPS_NO_PROXY="${CNVPS_NO_PROXY_VALUE}"

proxy_on() {
    if [ -n "\${CNVPS_PROXY_URL}" ]; then
        export http_proxy="\${CNVPS_PROXY_URL}"
        export https_proxy="\${CNVPS_PROXY_URL}"
        export HTTP_PROXY="\${CNVPS_PROXY_URL}"
        export HTTPS_PROXY="\${CNVPS_PROXY_URL}"
    fi
    if [ -n "\${CNVPS_SOCKS_URL}" ]; then
        export all_proxy="\${CNVPS_SOCKS_URL}"
        export ALL_PROXY="\${CNVPS_SOCKS_URL}"
    fi
    export no_proxy="\${CNVPS_NO_PROXY}"
    export NO_PROXY="\${CNVPS_NO_PROXY}"
    echo "[cnvps-proxy] Shell proxy ON"
}

proxy_off() {
    unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY
    echo "[cnvps-proxy] Shell proxy OFF"
}

proxy_status() {
    if [ -n "\${HTTPS_PROXY:-}\${ALL_PROXY:-}" ]; then
        echo "[cnvps-proxy] Shell proxy ON (\${HTTPS_PROXY:-}\${ALL_PROXY:-})"
    else
        echo "[cnvps-proxy] Shell proxy OFF (GitHub / Docker use their own proxy files)"
    fi
}
EOF
    if [[ "${global_env}" == true ]]; then
        printf '\nproxy_on >/dev/null 2>&1\n' >> "${profile_file}.tmp"
    fi
    chmod 0644 "${profile_file}.tmp"
    mv -f "${profile_file}.tmp" "${profile_file}"
    if [[ "${global_env}" == true ]]; then
        ok "已安装 Shell 全局代理环境与切换命令 (${profile_file})"
    else
        ok "已安装 Shell 快捷代理命令 proxy_on / proxy_off / proxy_status (${profile_file}，默认不污染全局 env)"
    fi
}

apply_declared_proxies() {
    # http https socks with_ssh with_git with_docker restart_docker global_env
    local http_url="${1:-}"
    local https_url="${2:-}"
    local socks_url="${3:-}"
    local with_ssh="${4:-true}"
    local with_git="${5:-true}"
    local with_docker="${6:-auto}"
    local restart_docker="${7:-true}"
    local global_env="${8:-false}"

    if [[ -n "${socks_url}" ]]; then
        socks_url="$(normalize_socks_url "${socks_url}")"
    fi
    if [[ -z "${https_url}" && -n "${http_url}" ]]; then
        https_url="${http_url}"
    fi

    if [[ "${with_ssh}" == true ]]; then
        if [[ -n "${socks_url}" ]]; then
            configure_ssh_from_socks_url "${socks_url}"
        else
            info "未提供 SOCKS 代理，跳过 GitHub SSH ProxyCommand（不改 SSH 全局配置，避免打断现有会话）"
        fi
    else
        info "已跳过 GitHub SSH 配置 (--no-ssh)"
    fi

    if [[ "${with_git}" == true ]]; then
        local git_url=""
        if [[ -n "${socks_url}" ]]; then
            git_url="${socks_url}"
        elif [[ -n "${https_url}" ]]; then
            git_url="${https_url}"
        elif [[ -n "${http_url}" ]]; then
            git_url="${http_url}"
        fi
        if [[ -n "${git_url}" ]]; then
            apply_git_proxy_url "${git_url}"
        else
            info "未提供 Git 代理 URL，跳过 Git HTTPS 配置"
        fi
    else
        info "已跳过 Git HTTPS 配置 (--no-git)"
    fi

    if [[ "${with_docker}" == "auto" ]]; then
        if [[ -n "$(apply_root)" ]]; then
            with_docker="true"
        elif command -v docker >/dev/null 2>&1 || systemctl list-unit-files docker.service >/dev/null 2>&1; then
            with_docker="true"
        else
            with_docker="false"
        fi
    fi
    if [[ "${with_docker}" == true ]]; then
        local docker_http="${http_url}"
        local docker_https="${https_url}"
        # dockerd HTTP_PROXY must be an HTTP proxy. An https:// URL stays on HTTPS_PROXY.
        if [[ "${docker_http}" == https://* ]]; then
            if [[ -z "${docker_https}" ]]; then
                docker_https="${docker_http}"
            fi
            docker_http=""
        fi
        configure_docker_proxy_urls "${docker_http}" "${docker_https}" "${socks_url}" "${restart_docker}"
    else
        info "未检测到 Docker 或指定了 --no-docker，跳过 Docker 代理配置"
    fi

    write_shell_profile_for_urls "${http_url}" "${socks_url}" "${global_env}"
}

configure_ssh_github() {
    local listen="$1"
    local port="$2"
    local proxy_cmd=""
    if ! proxy_cmd="$(detect_ssh_proxy_cmd "${listen}" "${port}")"; then
        warn "未检测到支持 SOCKS5 的 nc/ncat/socat，跳过 GitHub SSH 代理配置"
        return 0
    fi

    update_ssh_config_file "/root/.ssh/config" "${proxy_cmd}" "root"
    ok "已配置 /root/.ssh/config GitHub SSH 代理 (${proxy_cmd})"

    if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
        local sudo_home=""
        sudo_home="$(getent passwd "${SUDO_USER}" 2>/dev/null | cut -d: -f6 || true)"
        if [[ -n "${sudo_home}" && -d "${sudo_home}" ]]; then
            update_ssh_config_file "${sudo_home}/.ssh/config" "${proxy_cmd}" "${SUDO_USER}"
            ok "已同步配置 ${sudo_home}/.ssh/config (${SUDO_USER})"
        fi
    fi
}

configure_git_github() {
    local listen="$1"
    local port="$2"
    if ! command -v git >/dev/null 2>&1; then
        info "未安装 git，跳过 Git HTTPS 代理配置"
        return 0
    fi
    local proxy_url="socks5h://${listen}:${port}"
    git config --system http.https://github.com.proxy "${proxy_url}" < /dev/null
    git config --system http.https://gist.github.com.proxy "${proxy_url}" < /dev/null

    # If /root/.gitconfig already defines a stale GitHub proxy URL, align it so it never shadows --system
    if [[ -f /root/.gitconfig ]]; then
        local cur_root_proxy=""
        cur_root_proxy="$(git config --file /root/.gitconfig --get http.https://github.com.proxy 2>/dev/null || true)"
        if [[ -n "${cur_root_proxy}" && "${cur_root_proxy}" != "${proxy_url}" ]]; then
            git config --file /root/.gitconfig http.https://github.com.proxy "${proxy_url}" < /dev/null
        fi
    fi
    ok "已配置 Git 仅针对 github.com / gist.github.com 走 ${proxy_url}（国内仓库不受影响）"
}

configure_docker_proxy() {
    local listen="$1"
    local port="$2"
    local restart_docker="${3:-true}"

    local proxy_dir="/etc/systemd/system/docker.service.d"
    local proxy_conf="${proxy_dir}/proxy.conf"
    local tmp_conf
    tmp_conf="$(mktemp)"

    cat > "${tmp_conf}" << EOF
# Managed by https://sh.gpu4.ai/cnvps/install
[Service]
Environment="HTTP_PROXY=http://${listen}:${port}"
Environment="HTTPS_PROXY=http://${listen}:${port}"
Environment="NO_PROXY=localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16,.tencentyun.com,.myqcloud.com,.aliyuncs.com,.myhuaweicloud.com,.volces.com,.internal,.local"
EOF

    mkdir -p "${proxy_dir}"
    local changed=false
    if [[ ! -f "${proxy_conf}" ]] || ! cmp -s "${tmp_conf}" "${proxy_conf}"; then
        install -m 0644 "${tmp_conf}" "${proxy_conf}"
        changed=true
    fi
    rm -f "${tmp_conf}"

    if [[ "${changed}" == true ]]; then
        systemctl daemon-reload < /dev/null
        if [[ "${restart_docker}" == true ]] && systemctl is-active --quiet docker.service 2>/dev/null; then
            info "重启 docker.service 使代理配置生效..."
            systemctl restart docker.service < /dev/null
            ok "Docker 代理配置已生效 (${proxy_conf})"
        else
            ok "已写入 Docker 代理配置 (${proxy_conf}；请按需执行 systemctl restart docker)"
        fi
    else
        ok "Docker 代理配置已是最新 (${proxy_conf})"
    fi
}

write_shell_profile_helper() {
    local listen="$1"
    local port="$2"
    local global_env="${3:-false}"
    local profile_file="/etc/profile.d/cnvps-proxy.sh"

    cat > "${profile_file}.tmp" << EOF
# Managed by https://sh.gpu4.ai/cnvps/install
# Convenience proxy toggle helpers (does NOT pollute default env unless --global-env was enabled).
CNVPS_PROXY_URL="http://${listen}:${port}"
CNVPS_NO_PROXY="localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16,.tencentyun.com,.myqcloud.com,.aliyuncs.com,.myhuaweicloud.com,.volces.com,.internal,.local"

proxy_on() {
    export http_proxy="\${CNVPS_PROXY_URL}"
    export https_proxy="\${CNVPS_PROXY_URL}"
    export all_proxy="socks5h://${listen}:${port}"
    export HTTP_PROXY="\${CNVPS_PROXY_URL}"
    export HTTPS_PROXY="\${CNVPS_PROXY_URL}"
    export ALL_PROXY="socks5h://${listen}:${port}"
    export no_proxy="\${CNVPS_NO_PROXY}"
    export NO_PROXY="\${CNVPS_NO_PROXY}"
    echo "[cnvps-proxy] Shell proxy ON -> \${CNVPS_PROXY_URL}"
}

proxy_off() {
    unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY
    echo "[cnvps-proxy] Shell proxy OFF"
}

proxy_status() {
    if [ -n "\${HTTPS_PROXY:-}" ]; then
        echo "[cnvps-proxy] Shell proxy ON (\${HTTPS_PROXY})"
    else
        echo "[cnvps-proxy] Shell proxy OFF (GitHub SSH/HTTPS & Docker still use \${CNVPS_PROXY_URL} automatically)"
    fi
}
EOF
    if [[ "${global_env}" == true ]]; then
        printf '\nproxy_on >/dev/null 2>&1\n' >> "${profile_file}.tmp"
    fi
    chmod 0644 "${profile_file}.tmp"
    mv -f "${profile_file}.tmp" "${profile_file}"
    if [[ "${global_env}" == true ]]; then
        ok "已安装 Shell 全局代理环境与切换命令 (${profile_file})"
    else
        ok "已安装 Shell 快捷代理命令 proxy_on / proxy_off / proxy_status (${profile_file}，默认不污染全局 env)"
    fi
}

write_management_cli() {
    cat > /usr/local/bin/cnvps-proxy.tmp << 'CLI_EOF'
#!/usr/bin/env bash
# Daily management & diagnostics CLI for https://sh.gpu4.ai/cnvps/install
set -euo pipefail

ENV_FILE="/etc/sing-box/sub.env"
MIXED_LISTEN="127.0.0.1"
MIXED_PORT="1080"
CLASH_API_LISTEN="127.0.0.1:19091"

if [[ -r "${ENV_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${ENV_FILE}"
fi

PROXY_URL="http://${MIXED_LISTEN}:${MIXED_PORT}"

cmd_status() {
    echo "=== cnvps-proxy 状态 ==="
    printf '  sing-box.service        : enabled=%s active=%s\n' \
        "$(systemctl is-enabled sing-box.service 2>/dev/null || echo unknown)" \
        "$(systemctl is-active sing-box.service 2>/dev/null || echo unknown)"
    printf '  sing-box-sub-sync.timer : enabled=%s active=%s\n' \
        "$(systemctl is-enabled sing-box-sub-sync.timer 2>/dev/null || echo unknown)" \
        "$(systemctl is-active sing-box-sub-sync.timer 2>/dev/null || echo unknown)"
    if [[ -x /usr/local/bin/sing-box ]]; then
        printf '  sing-box version        : %s\n' \
            "$(/usr/local/bin/sing-box version 2>/dev/null | awk '/sing-box version/ {print $3; exit}')"
    fi
    printf '  Local proxy             : %s (HTTP + SOCKS5)\n' "${PROXY_URL}"
    printf '  Clash API               : http://%s\n' "${CLASH_API_LISTEN}"

    if curl --noproxy '*' -fsS --max-time 3 "http://${CLASH_API_LISTEN}/proxies" >/dev/null 2>&1; then
        python3 - "${CLASH_API_LISTEN}" << 'PY'
import json, sys, urllib.request
api = sys.argv[1]
d = json.loads(urllib.request.urlopen(f"http://{api}/proxies", timeout=4).read())
proxies = d.get("proxies", {})
for name, v in proxies.items():
    if v.get("type") in ("URLTest", "Selector") and name in ("⚡ 自动选择", "自动选择", "🚀 手动切换", "手动切换", "GitHub", "Github", "漏网之鱼"):
        print(f"  Group {name} ({v.get('type')}): now={v.get('now')}")
PY
    else
        echo "  Clash API               : unreachable"
    fi
}

cmd_nodes() {
    python3 - "${CLASH_API_LISTEN}" << 'PY'
import json, sys, urllib.request
api = sys.argv[1]
d = json.loads(urllib.request.urlopen(f"http://{api}/proxies", timeout=5).read())
skip = {"Direct", "Reject", "Selector", "URLTest", "Fallback", "LoadBalance", "Compatible", "Pass", "DNS"}
for name, v in sorted(d.get("proxies", {}).items()):
    if v.get("type") in skip:
        continue
    hist = v.get("history") or []
    delay = hist[-1].get("delay", "-") if hist else "-"
    print(f"  {name:<36} ({v.get('type'):<10}) delay={delay}ms")
PY
}

cmd_test() {
    echo "=== cnvps-proxy 端到端连通性体检 ==="
    local fail=0
    for url in "https://github.com" "https://api.github.com/zen" "https://registry-1.docker.io/v2/" "https://www.google.com/generate_204"; do
        local out=""
        if out="$(curl -sS -o /dev/null --proxy "${PROXY_URL}" --connect-timeout 8 --max-time 15 -w 'HTTP %{http_code} (tls=%{time_appconnect}s total=%{time_total}s)' "${url}" 2>&1)"; then
            printf '  ✓ %-36s -> %s\n' "${url}" "${out}"
        else
            printf '  ✗ %-36s -> %s\n' "${url}" "${out}"
            fail=$((fail + 1))
        fi
    done

    local egress=""
    if egress="$(curl -fsS --proxy "${PROXY_URL}" --connect-timeout 8 --max-time 12 https://ipinfo.io/json 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print("{} ({}, {}, {})".format(d.get("ip"), d.get("city"), d.get("country"), d.get("org")))' 2>/dev/null)"; then
        printf '  ✓ %-36s -> %s\n' "Proxy Egress IP" "${egress}"
    else
        printf '  ⚠ %-36s -> unavailable\n' "Proxy Egress IP"
    fi

    if command -v git >/dev/null 2>&1; then
        local head_ref=""
        if head_ref="$(timeout 15 git ls-remote https://github.com/gpu4ai/proxy-assets.git HEAD 2>&1 | head -n 1)"; then
            if [[ -n "${head_ref}" ]]; then
                printf '  ✓ %-36s -> %s\n' "git ls-remote (HTTPS)" "${head_ref%%[[:space:]]*}"
            else
                printf '  ✗ %-36s -> empty response\n' "git ls-remote (HTTPS)"
                fail=$((fail + 1))
            fi
        else
            printf '  ✗ %-36s -> %s\n' "git ls-remote (HTTPS)" "${head_ref}"
            fail=$((fail + 1))
        fi
    fi

    if command -v ssh-keyscan >/dev/null 2>&1 || command -v ssh >/dev/null 2>&1; then
        local ssh_out=""
        ssh_out="$(timeout 15 ssh -T -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 git@github.com 2>&1 || true)"
        if grep -qiE 'successfully authenticated|Permission denied \(publickey\)' <<< "${ssh_out}"; then
            printf '  ✓ %-36s -> reachable (%s)\n' "ssh git@github.com:22" "$(printf '%s' "${ssh_out}" | head -n 1)"
        else
            printf '  ⚠ %-36s -> %s\n' "ssh git@github.com:22" "$(printf '%s' "${ssh_out}" | head -n 1)"
        fi
    fi

    return "${fail}"
}

case "${1:-status}" in
    status) cmd_status ;;
    nodes)  cmd_nodes ;;
    test)   cmd_test ;;
    sync)   shift; exec /usr/local/bin/sing-box-sub-sync.sh "$@" ;;
    logs)   journalctl -u sing-box.service -n "${2:-40}" --no-pager ;;
    restart) systemctl restart sing-box.service && cmd_status ;;
    help|-h|--help)
        cat << 'HELP'
Usage: cnvps-proxy <command>
  status          Show service, timer, local ports, and active proxy groups
  nodes           List all nodes and measured delays from Clash API
  test            Run live GitHub (HTTPS + SSH), Docker Hub, Google, and egress IP checks
  sync [--force]  Sync latest sing-box subscription immediately
  logs [N]        Show last N lines of sing-box journal logs (default: 40)
  restart         Restart sing-box.service
HELP
        ;;
    *)
        echo "Unknown command: $1 (use 'cnvps-proxy help')" >&2
        exit 1
        ;;
esac
CLI_EOF
    chmod 0755 /usr/local/bin/cnvps-proxy.tmp
    mv -f /usr/local/bin/cnvps-proxy.tmp /usr/local/bin/cnvps-proxy
}

run_uninstall() {
    banner
    step 1 3 "停止并移除 cnvps-proxy systemd 服务与定时器"
    systemctl disable --now sing-box-sub-sync.timer sing-box-sub-sync.service sing-box.service < /dev/null >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/sing-box-sub-sync.timer \
          /etc/systemd/system/sing-box-sub-sync.service \
          /etc/systemd/system/sing-box.service
    systemctl daemon-reload < /dev/null || true
    ok "已停止并移除 sing-box 与定时同步单元"

    step 2 3 "清理 SSH / Git / Docker / Shell 代理托管配置"
    remove_ssh_config_block "/root/.ssh/config"
    if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
        local sudo_home=""
        sudo_home="$(getent passwd "${SUDO_USER}" 2>/dev/null | cut -d: -f6 || true)"
        [[ -n "${sudo_home}" ]] && remove_ssh_config_block "${sudo_home}/.ssh/config"
    fi
    if command -v git >/dev/null 2>&1; then
        git config --system --unset-all http.https://github.com.proxy < /dev/null 2>/dev/null || true
        git config --system --unset-all http.https://gist.github.com.proxy < /dev/null 2>/dev/null || true
    fi
    if [[ -f /etc/systemd/system/docker.service.d/proxy.conf ]] && grep -q 'sh.gpu4.ai/cnvps' /etc/systemd/system/docker.service.d/proxy.conf 2>/dev/null; then
        rm -f /etc/systemd/system/docker.service.d/proxy.conf
        systemctl daemon-reload < /dev/null || true
        systemctl is-active --quiet docker.service 2>/dev/null && systemctl restart docker.service < /dev/null || true
    fi
    rm -f /etc/profile.d/cnvps-proxy.sh
    ok "已清理托管的 SSH / Git / Docker / Shell 代理配置"

    step 3 3 "清理管理脚本与订阅凭据"
    rm -f /usr/local/bin/sing-box-sub-sync.sh /usr/local/bin/cnvps-proxy /etc/sing-box/sub.env
    ok "卸载完成（保留 /usr/local/bin/sing-box 与 /etc/sing-box/config.json.bak.* 以便手工核对）"
}

main() {
    local SUB_URL_ARG=""
    local MIXED_PORT="1080"
    local CLASH_API_PORT="19091"
    local WITH_SSH="true"
    local WITH_GIT="true"
    local WITH_DOCKER="auto"
    local RESTART_DOCKER="true"
    local GLOBAL_ENV="false"
    local HTTP_PROXY_ARG=""
    local HTTPS_PROXY_ARG=""
    local SOCKS_PROXY_ARG=""
    local PROXY_ONLY="false"
    local FORCE_UPGRADE_SB="false"
    local SKIP_TEST="false"
    local NON_INTERACTIVE="false"
    local DO_UNINSTALL="false"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --sub-url)               [[ $# -ge 2 ]] || die "--sub-url 需要参数"; SUB_URL_ARG="$2"; shift 2 ;;
            --port)                  [[ $# -ge 2 ]] || die "--port 需要参数"; MIXED_PORT="$2"; shift 2 ;;
            --api-port)              [[ $# -ge 2 ]] || die "--api-port 需要参数"; CLASH_API_PORT="$2"; shift 2 ;;
            --with-ssh)              WITH_SSH="true"; shift ;;
            --no-ssh)                WITH_SSH="false"; shift ;;
            --with-git)              WITH_GIT="true"; shift ;;
            --no-git)                WITH_GIT="false"; shift ;;
            --with-docker)           WITH_DOCKER="true"; shift ;;
            --no-docker)             WITH_DOCKER="false"; shift ;;
            --no-restart-docker)     RESTART_DOCKER="false"; shift ;;
            --http-proxy)            [[ $# -ge 2 ]] || die "--http-proxy 需要参数"; HTTP_PROXY_ARG="$2"; shift 2 ;;
            --https-proxy)           [[ $# -ge 2 ]] || die "--https-proxy 需要参数"; HTTPS_PROXY_ARG="$2"; shift 2 ;;
            --socks-proxy)           [[ $# -ge 2 ]] || die "--socks-proxy 需要参数"; SOCKS_PROXY_ARG="$2"; shift 2 ;;
            --proxy-only)            PROXY_ONLY="true"; shift ;;
            --global-env)            GLOBAL_ENV="true"; shift ;;
            --force-upgrade-singbox) FORCE_UPGRADE_SB="true"; shift ;;
            --skip-test)             SKIP_TEST="true"; shift ;;
            --non-interactive)       NON_INTERACTIVE="true"; shift ;;
            --uninstall)             DO_UNINSTALL="true"; shift ;;
            -h|--help)               usage; exit 0 ;;
            *)                       die "未知参数: $1（运行 --help 查看帮助）" ;;
        esac
    done

    if [[ -n "${HTTP_PROXY_ARG}" ]] && ! validate_outbound_proxy_url "${HTTP_PROXY_ARG}"; then
        die "无效的 --http-proxy（需要 http:// 或 https://host:port）"
    fi
    if [[ -n "${HTTP_PROXY_ARG}" ]]; then
        case "$(proxy_url_scheme "${HTTP_PROXY_ARG}")" in
            http|https) ;;
            *) die "--http-proxy 只接受 http:// 或 https://" ;;
        esac
    fi
    if [[ -n "${HTTPS_PROXY_ARG}" ]] && ! validate_outbound_proxy_url "${HTTPS_PROXY_ARG}"; then
        die "无效的 --https-proxy（需要 http:// 或 https://host:port）"
    fi
    if [[ -n "${HTTPS_PROXY_ARG}" ]]; then
        case "$(proxy_url_scheme "${HTTPS_PROXY_ARG}")" in
            http|https) ;;
            *) die "--https-proxy 只接受 http:// 或 https://" ;;
        esac
    fi
    if [[ -n "${SOCKS_PROXY_ARG}" ]] && ! validate_outbound_proxy_url "${SOCKS_PROXY_ARG}"; then
        die "无效的 --socks-proxy（需要 socks://、socks5:// 或 socks5h://host:port）"
    fi
    if [[ -n "${SOCKS_PROXY_ARG}" ]]; then
        case "$(proxy_url_scheme "${SOCKS_PROXY_ARG}")" in
            socks|socks5|socks5h) ;;
            *) die "--socks-proxy 只接受 socks://、socks5:// 或 socks5h://" ;;
        esac
    fi
    if [[ "${PROXY_ONLY}" == true && -z "${HTTP_PROXY_ARG}" && -z "${HTTPS_PROXY_ARG}" && -z "${SOCKS_PROXY_ARG}" ]]; then
        die "--proxy-only 需要 --http-proxy、--https-proxy 或 --socks-proxy 之一"
    fi
    if [[ "${PROXY_ONLY}" != true && ( -n "${HTTP_PROXY_ARG}" || -n "${HTTPS_PROXY_ARG}" || -n "${SOCKS_PROXY_ARG}" ) ]]; then
        die "安装 sing-box 时不要混用外部代理参数。只配置 Docker/Git/SSH 代理请改用 --proxy-only"
    fi

    if [[ "${EUID:-$(id -u)}" -ne 0 && -z "${PROXY_APPLY_ROOT:-}" ]]; then
        die "请使用 root / sudo 运行，例如: curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo bash"
    fi

    if [[ "${DO_UNINSTALL}" == true ]]; then
        run_uninstall
        exit 0
    fi

    if [[ "${PROXY_ONLY}" == true ]]; then
        banner
        info "仅应用 HTTP/HTTPS/SOCKS 与 Docker/Git 代理，不安装 sing-box，不修改默认路由，不改 sshd"
        apply_declared_proxies \
            "${HTTP_PROXY_ARG}" "${HTTPS_PROXY_ARG}" "${SOCKS_PROXY_ARG}" \
            "${WITH_SSH}" "${WITH_GIT}" "${WITH_DOCKER}" "${RESTART_DOCKER}" "${GLOBAL_ENV}"
        if [[ "${GLOBAL_ENV}" != true ]]; then
            info "未设置全局 HTTP_PROXY。需要时再执行 source /etc/profile.d/cnvps-proxy.sh && proxy_on"
        fi
        exit 0
    fi

    is_valid_port "${MIXED_PORT}" || die "无效本地代理端口: ${MIXED_PORT} (需为 1..65535)"
    is_valid_port "${CLASH_API_PORT}" || die "无效 Clash API 端口: ${CLASH_API_PORT} (需为 1..65535)"
    [[ "${MIXED_PORT}" != "${CLASH_API_PORT}" ]] || die "--port 与 --api-port 不能相同 (${MIXED_PORT})"

    banner

    # Auto-detect Docker unless explicitly set
    if [[ "${WITH_DOCKER}" == "auto" ]]; then
        if command -v docker >/dev/null 2>&1 || systemctl list-unit-files docker.service >/dev/null 2>&1; then
            WITH_DOCKER="true"
        else
            WITH_DOCKER="false"
        fi
    fi

    # Resolve subscription URL
    local SUB_URL_RESOLVED=""
    local EXISTING_SUB_URL=""
    EXISTING_SUB_URL="$(read_env_value /etc/sing-box/sub.env SUB_URL)"

    if [[ -n "${SUB_URL_ARG}" ]]; then
        SUB_URL_RESOLVED="${SUB_URL_ARG}"
    elif [[ -n "${SUB_URL:-}" ]]; then
        SUB_URL_RESOLVED="${SUB_URL}"
        unset SUB_URL
    elif [[ "${NON_INTERACTIVE}" == true ]]; then
        if [[ -n "${EXISTING_SUB_URL}" ]]; then
            SUB_URL_RESOLVED="${EXISTING_SUB_URL}"
        else
            die "非交互模式缺少订阅地址，请通过 SUB_URL=\"https://...\" 或 --sub-url 传入。"
        fi
    elif has_tty; then
        printf '\n  %s请输入 sing-box JSON 订阅链接（例如 https://<节点>:<端口>/s/sing-box-desktop/<hash>）：%s\n' "${C_BOLD}" "${C_RESET}" > /dev/tty
        if [[ -n "${EXISTING_SUB_URL}" ]]; then
            local redacted_cur
            redacted_cur="$(redact_sub_url "${EXISTING_SUB_URL}")"
            printf '  %s已检测到本机订阅: %s（直接回车复用，或粘贴新链接覆盖）%s\n' "${C_GRAY}" "${redacted_cur}" "${C_RESET}" > /dev/tty
        fi
        local input_url=""
        printf '  订阅链接 SUB_URL (输入隐藏): ' > /dev/tty
        IFS= read -rs input_url < /dev/tty || true
        printf '\n' > /dev/tty
        input_url="$(printf '%s' "${input_url}" | tr -d '[:space:]')"
        if [[ -n "${input_url}" ]]; then
            SUB_URL_RESOLVED="${input_url}"
        elif [[ -n "${EXISTING_SUB_URL}" ]]; then
            SUB_URL_RESOLVED="${EXISTING_SUB_URL}"
        else
            die "订阅链接不能为空。"
        fi
        unset input_url

        local in_port=""
        printf '  本地代理端口 %s[回车默认: %s]%s: ' "${C_GRAY}" "${MIXED_PORT}" "${C_RESET}" > /dev/tty
        IFS= read -r in_port < /dev/tty || true
        in_port="$(printf '%s' "${in_port}" | tr -d '[:space:]')"
        if [[ -n "${in_port}" ]]; then
            is_valid_port "${in_port}" || die "无效端口: ${in_port}"
            [[ "${in_port}" != "${CLASH_API_PORT}" ]] || die "本地代理端口不能与 Clash API 端口 (${CLASH_API_PORT}) 相同"
            MIXED_PORT="${in_port}"
        fi
    else
        if [[ -n "${EXISTING_SUB_URL}" ]]; then
            SUB_URL_RESOLVED="${EXISTING_SUB_URL}"
        else
            die "当前无交互终端且未提供 SUB_URL。请运行：
  curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL=\"https://<你的sing-box订阅>\" bash"
        fi
    fi

    validate_sub_url "${SUB_URL_RESOLVED}" || die "订阅链接格式无效（必须以 http:// 或 https:// 开头）。"

    step 1 6 "检查系统环境并安装基础工具"
    command -v systemctl >/dev/null 2>&1 || die "需要 systemd 环境。"
    install_min_tools "${WITH_SSH}"

    step 2 6 "安装/升级 sing-box v${SINGBOX_PINNED_VERSION}（SHA256 校验）"
    install_or_upgrade_singbox "${FORCE_UPGRADE_SB}"

    step 3 6 "写入订阅源并部署后台常驻 + 每日自动同步服务"
    mkdir -p /etc/sing-box /var/lib/sing-box
    chmod 0755 /var/lib/sing-box
    if [[ -f /etc/sing-box/config.json && ! -f /etc/sing-box/config.json.bak.pre-cnvps ]]; then
        cp -a /etc/sing-box/config.json /etc/sing-box/config.json.bak.pre-cnvps
        chmod 0600 /etc/sing-box/config.json.bak.pre-cnvps
        info "已备份原有 /etc/sing-box/config.json -> config.json.bak.pre-cnvps"
    fi

    cat > /etc/sing-box/sub.env.tmp << EOF
# Managed by https://sh.gpu4.ai/cnvps/install (chmod 0600 root:root)
SUB_URL="${SUB_URL_RESOLVED}"
MIXED_LISTEN="127.0.0.1"
MIXED_PORT="${MIXED_PORT}"
CLASH_API_LISTEN="127.0.0.1:${CLASH_API_PORT}"
EOF
    chmod 0600 /etc/sing-box/sub.env.tmp
    mv -f /etc/sing-box/sub.env.tmp /etc/sing-box/sub.env
    ok "订阅凭据已安全保存至 /etc/sing-box/sub.env (0600, $(redact_sub_url "${SUB_URL_RESOLVED}"))"
    unset SUB_URL_RESOLVED

    write_sync_script
    write_systemd_units
    write_management_cli
    ok "systemd 服务已设为开机自启 (sing-box.service + sing-box-sub-sync.timer)"

    step 4 6 "拉取订阅、适配无头回环代理并启动 sing-box"
    /usr/local/bin/sing-box-sub-sync.sh --force < /dev/null
    systemctl start sing-box-sub-sync.timer < /dev/null
    ok "sing-box 已启动并监听 127.0.0.1:${MIXED_PORT}（无 TUN 路由劫持，重启自动拉起）"

    step 5 6 "配置 GitHub (SSH + HTTPS)、Docker 与 Shell 代理策略"
    if [[ "${WITH_SSH}" == true ]]; then
        configure_ssh_github "127.0.0.1" "${MIXED_PORT}"
    else
        info "已跳过 GitHub SSH 配置 (--no-ssh)"
    fi
    if [[ "${WITH_GIT}" == true ]]; then
        configure_git_github "127.0.0.1" "${MIXED_PORT}"
    else
        info "已跳过 Git HTTPS 配置 (--no-git)"
    fi
    if [[ "${WITH_DOCKER}" == true ]]; then
        configure_docker_proxy "127.0.0.1" "${MIXED_PORT}" "${RESTART_DOCKER}"
    else
        info "未检测到 Docker 或指定了 --no-docker，跳过 Docker 代理配置"
    fi
    write_shell_profile_helper "127.0.0.1" "${MIXED_PORT}" "${GLOBAL_ENV}"

    step 6 6 "端到端网络链路验收"
    if [[ "${SKIP_TEST}" == true ]]; then
        info "已跳过连通性验收 (--skip-test)"
    else
        sleep 2
        if /usr/local/bin/cnvps-proxy test < /dev/null; then
            ok "全部端到端代理与 GitHub 链路测试通过！"
        else
            warn "部分探测未通过，请运行 'cnvps-proxy status' / 'cnvps-proxy nodes' / 'cnvps-proxy logs' 排查。"
        fi
    fi

    printf '\n%s╭─────────────────────────────────────────────────────────────╮%s\n' "${C_GREEN}" "${C_RESET}"
    printf '%s│%s  %s✓ 配置完成！sing-box 已后台常驻且开机自启%s\n' "${C_GREEN}" "${C_RESET}" "${C_BOLD}${C_GREEN}" "${C_RESET}"
    printf '%s│%s  %s本地代理: http://127.0.0.1:%s (HTTP + SOCKS5)%s\n' "${C_GREEN}" "${C_RESET}" "${C_WHITE}" "${MIXED_PORT}" "${C_RESET}"
    printf '%s│%s  %s常用运维: cnvps-proxy status | test | nodes | sync | logs%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s│%s  %s临时终端代理: source /etc/profile.d/cnvps-proxy.sh && proxy_on%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s╰─────────────────────────────────────────────────────────────╯%s\n\n' "${C_GREEN}" "${C_RESET}"
}

if [[ "${CNVPS_INSTALL_SOURCE_ONLY:-0}" != "1" ]]; then
    main "$@"
fi
