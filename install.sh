#!/usr/bin/env bash
# One-line public VPS bootstrapper for gpu4ai/proxy-ops (zero secrets in this script).
#
# Works on BOTH bare/fresh VPSes AND VPSes already running mack-a/v2ray-agent (sing-box):
#   # Default (Recommended — Interactive friendly wizard, zero secrets in shell history):
#   curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash
#
#   # Non-interactive automation options (for VPSes with sing-box + subscription ready):
#   curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY="<YOUR_ENROLL_SECRET>" bash
#   curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash
#
# Entire execution body is wrapped in main() and invoked at the very bottom so
# `curl ... | sudo bash` parses the complete script before executing any subprocess
# (prevents apt/ssh/git/curl from draining piped stdin).

set -euo pipefail

# Pinned public mirror release constants (matches gpu4ai/proxy-ops versions.lock)
ASSETS_REPO_DEFAULT="gpu4ai/proxy-assets"
VASMA_UPSTREAM_URL_DEFAULT="https://raw.githubusercontent.com/mack-a/v2ray-agent/master/install.sh"
VASMA_FALLBACK_TAG_DEFAULT="vasma-known-good-20261221"
VASMA_FALLBACK_BUNDLE_NAME="vasma-bundle.tar.gz"
VASMA_FALLBACK_BUNDLE_SHA256_DEFAULT="0f4f16a6e2ecbbd5ec8ed807fcd84b00919ce6672f0513262c2c3e664a0237b3"
STATIC_TOOLS_FALLBACK_TAG_DEFAULT="static-tools-v20261206"
DECOY_ZIP_NAME="decoy-site-html9.zip"
DECOY_FALLBACK_SHA256_DEFAULT="eb7eb42a7c07c3bfd71c97d6b309fadf22924195e2b84b2ce420766a5c7162ff"
BOOTSTRAP_SHIM_MARKER="# PROXY-OPS-BOOTSTRAP-MIRROR-SHIM-V1"

has_controlling_tty() {
    ( : <> /dev/tty ) 2>/dev/null
}

# TTY-aware color setup (clean plain text in non-TTY / NO_COLOR)
if [[ -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]] && { [[ -t 1 ]] || has_controlling_tty; }; then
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
Usage: install.sh [options]

Options:
  --node-id <id>                  Node ID override (default: auto-detected)
  --node-label <label>            Display label (e.g. "🇯🇵 东京")
  --ipv6-mode <mode>              auto | ipv4_only | dual_stack (default: auto)
  --upgrade-singbox               Upgrade sing-box to pinned version in versions.lock
  --skip-healthcheck              Skip final full healthcheck
  --no-show-subs                  Do not print subscription URLs at the end
  --non-interactive               Disable interactive prompts (for automation/CI)
  --enroll-url <url>              Auto-enroll Deploy Key API endpoint (default: https://sh.gpu4.ai/proxy-ops/enroll)
  --token-file <path>             Read-only PAT file for private proxy-ops repo
  --deploy-key <path>             Read-only SSH Deploy Key file for private proxy-ops repo
  --repo <owner/repo>             Control-plane repo (default: gpu4ai/proxy-ops)
  --vasma-source <mode>           auto | upstream | mirror (default: auto; upstream 6-gate fetch with verified mirror fallback)
  --skip-vasma                    Skip bare-VPS vasma interactive setup wizard
  --skip-harden                   Skip Step 5 VPS firewall & SSH hardening prompt
  --harden-firewall-only          Enable firewall-only hardening in non-interactive mode (SSH changes remain strictly interactive)
  --harden-ssh-port <port>        Additional SSH port for hardening (1024-65535, default: 2223; keeps port 22 by default)
  --http-proxy <url>              HTTP(S) proxy for Docker/Git (delegates to cnvps --proxy-only)
  --https-proxy <url>             HTTPS proxy URL (defaults to --http-proxy inside cnvps)
  --socks-proxy <url>             SOCKS proxy for GitHub SSH/HTTPS and Docker ALL_PROXY
  --proxy-only                    Apply proxy settings and exit (no sing-box, no route, no sshd changes)
  --with-docker                   Configure the Docker daemon proxy
  --no-docker                     Do not configure Docker
  --with-git                      Configure GitHub HTTPS proxy (default when a proxy URL is set)
  --no-git                        Do not configure Git
  --with-ssh                      Configure GitHub SSH ProxyCommand only (default when a SOCKS URL is set)
  --no-ssh                        Do not touch ~/.ssh/config
  --global-env                    Also export HTTP_PROXY from /etc/profile.d (off unless requested)
  --no-restart-docker             Write Docker proxy.conf without restarting docker.service
  -h, --help                      Show this help

Environment variables:
  ENROLL_KEY                      One-time enrollment secret for API Deploy Key auto-registration (never saved to disk)
  PROXY_OPS_TOKEN                 Read-only GitHub PAT (saved to /etc/proxy-ops/repo.token chmod 0600)
  VASMA_SOURCE                    Default for --vasma-source (auto | upstream | mirror)
USAGE
}

banner() {
    printf '\n%s╭──────────────────────────────────────────────────────────╮%s\n' "${C_CYAN}" "${C_RESET}"
    printf '%s│%s  %s⚡ gpu4ai / proxy-ops 一键节点安装与优化引导%s\n' "${C_CYAN}" "${C_RESET}" "${C_BOLD}${C_WHITE}" "${C_RESET}"
    printf '%s│%s  %s裸机自动引导 vasma · 只读密钥注册 · 订阅自托管 · 安全加固%s\n' "${C_CYAN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s╰──────────────────────────────────────────────────────────╯%s\n' "${C_CYAN}" "${C_RESET}"
}

step() { printf '\n%s[%s/%s]%s %s%s%s\n' "${C_CYAN}${C_BOLD}" "$1" "$2" "${C_RESET}" "${C_BOLD}" "$3" "${C_RESET}"; }
ok()   { printf '  %s✓%s %s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "$*"; }
info() { printf '  %s→%s %s\n' "${C_CYAN}" "${C_RESET}" "$*"; }
warn() { printf '  %s⚠%s %s%s%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
die()  { printf '  %s✗%s %s%s%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "${C_RED}" "$*" "${C_RESET}" >&2; exit 1; }

sha256_file() {
    local file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "${file}" < /dev/null | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "${file}" < /dev/null | awk '{print $1}'
    else
        python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "${file}" < /dev/null
    fi
}

verify_zip_safe() {
    local zipfile="$1"
    [[ -s "${zipfile}" ]] || return 1
    python3 -m zipfile -t "${zipfile}" < /dev/null >/dev/null 2>&1 || return 1
    if command -v unzip >/dev/null 2>&1; then
        unzip -tq "${zipfile}" < /dev/null >/dev/null 2>&1 || return 1
    fi
    return 0
}

verify_tar_safe() {
    local tarball="$1"
    [[ -s "${tarball}" ]] || return 1
    local entry count=0
    while IFS= read -r entry; do
        count=$((count + 1))
        if [[ "${entry}" == /* || "${entry}" == ".." || "${entry}" == ../* || "${entry}" == */../* || "${entry}" == */.. ]]; then
            warn "检测到不安全的压缩包路径: ${entry}"
            return 1
        fi
    done < <(tar -tzf "${tarball}" < /dev/null)
    [[ "${count}" -gt 0 ]] || return 1
    return 0
}

has_nonempty_file_in_dir() {
    local dir="$1"
    [[ -d "${dir}" ]] || return 1
    local f
    for f in "${dir}"/*; do
        if [[ -f "${f}" && -s "${f}" ]]; then
            return 0
        fi
    done
    return 1
}

singbox_config_is_invalid() {
    local conf_file="$1"
    [[ -f "${conf_file}" ]] || return 1
    [[ -s "${conf_file}" ]] || return 0
    if python3 -c 'import json,sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
inbounds = data.get("inbounds")
sys.exit(0 if isinstance(inbounds, list) and len(inbounds) > 0 else 1)
' "${conf_file}" < /dev/null >/dev/null 2>&1; then
        return 1
    fi
    return 0
}

# 6-state deterministic VPS detector (optional root prefix for offline tests)
# Returns one of:
#   ALREADY_ONBOARDED | SINGBOX_READY | SINGBOX_NO_SUB | SINGBOX_PARTIAL | XRAY_PRIMARY | BARE
detect_vps_state() {
    local root="${1:-${PROXY_OPS_ROOT:-}}"
    local vasma_dir="${root}/etc/v2ray-agent"
    local sb_bin="${vasma_dir}/sing-box/sing-box"
    local sb_conf="${vasma_dir}/sing-box/conf/config.json"
    local sb_sub_dir="${vasma_dir}/subscribe_local/sing-box"
    local sub_salt="${vasma_dir}/subscribe_local/subscribeSalt"
    local nginx_conf_d="${root}/etc/nginx/conf.d"
    local sub_nginx="${nginx_conf_d}/subscribe.conf"
    local xray_bin="${vasma_dir}/xray/xray"
    local xray_conf_dir="${vasma_dir}/xray/conf"
    local ops_git="${root}/opt/proxy-ops/.git"
    local node_env="${root}/etc/proxy-ops/node.env"

    # 1. XRAY_PRIMARY: refuse to overwrite Xray-only or Xray+Hy2 hybrid VPS automatically
    if [[ -x "${xray_bin}" ]]; then
        if [[ ! -x "${sb_bin}" ]]; then
            printf 'XRAY_PRIMARY'
            return 0
        fi
        local xray_primary_hit=false
        if [[ -z "${root}" ]] && command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet xray < /dev/null 2>/dev/null; then
            xray_primary_hit=true
        else
            local xconf
            for xconf in \
                "${xray_conf_dir}/02_VLESS_TCP_inbounds.json" \
                "${xray_conf_dir}/02_trojan_TCP_inbounds.json" \
                "${xray_conf_dir}/06_hysteria2_inbounds.json" \
                "${xray_conf_dir}/07_VLESS_vision_reality_inbounds.json" \
                "${xray_conf_dir}/12_VLESS_XHTTP_inbounds.json" \
                "${xray_conf_dir}/14_VLESS_XHTTP_TLS_inbounds.json"; do
                if [[ -f "${xconf}" ]]; then
                    xray_primary_hit=true
                    break
                fi
            done
        fi
        if [[ "${xray_primary_hit}" == true ]]; then
            printf 'XRAY_PRIMARY'
            return 0
        fi
    fi

    # 2. Without executable sing-box binary -> SINGBOX_PARTIAL or BARE
    if [[ ! -x "${sb_bin}" ]]; then
        if [[ -e "${vasma_dir}/install.sh" || -d "${vasma_dir}/sing-box" ]]; then
            printf 'SINGBOX_PARTIAL'
            return 0
        fi
        printf 'BARE'
        return 0
    fi

    # 3. ALREADY_ONBOARDED: proxy-ops git repo + node.env + executable sing-box
    if [[ -d "${ops_git}" && -f "${node_env}" ]]; then
        printf 'ALREADY_ONBOARDED'
        return 0
    fi

    # 4. Executable sing-box exists, but config.json is explicitly present and empty/0-inbounds
    if singbox_config_is_invalid "${sb_conf}"; then
        printf 'SINGBOX_PARTIAL'
        return 0
    fi

    # 5. Subscription initialization check (subscribeSalt + non-empty subscribe_local/sing-box/ + subscribe.conf if nginx present)
    if [[ ! -s "${sub_salt}" ]] || ! has_nonempty_file_in_dir "${sb_sub_dir}"; then
        printf 'SINGBOX_NO_SUB'
        return 0
    fi
    if [[ -d "${nginx_conf_d}" && ! -s "${sub_nginx}" ]]; then
        printf 'SINGBOX_NO_SUB'
        return 0
    fi

    printf 'SINGBOX_READY'
    return 0
}

# 6-gate fail-closed validator for mack-a/v2ray-agent install.sh
validate_vasma_script() {
    local file="$1"

    # Gate 1: non-empty file
    [[ -f "${file}" && -s "${file}" ]] || return 1

    # Gate 2: starts with #!/ shebang
    local first_line=""
    IFS= read -r first_line < "${file}" || return 1
    first_line="${first_line%$'\r'}"
    [[ "${first_line}" == "#!/"* ]] || return 1

    # Gate 3: no HTML error page in head
    local head_sample=""
    head_sample="$(head -n 20 "${file}" < /dev/null)"
    if grep -qiE '<!doctype[[:space:]]+html|<html[[:space:]>]|<head[[:space:]>]|404:[[:space:]]*Not[[:space:]]*Found' <<< "${head_sample}"; then
        return 1
    fi

    # Gate 4: >= 5000 lines
    local line_count=0
    line_count="$(wc -l < "${file}" | tr -d '[:space:]')"
    [[ "${line_count}" =~ ^[0-9]+$ && "${line_count}" -ge 5000 ]] || return 1

    # Gate 5: contains installSingBox and subscribe()
    grep -q 'installSingBox' "${file}" < /dev/null || return 1
    grep -q 'subscribe()' "${file}" < /dev/null || return 1

    # Gate 6: passes bash -n syntax validation
    bash -n "${file}" < /dev/null >/dev/null 2>&1 || return 1

    return 0
}

# Relocate stale /root/install.sh so vasma's aliasInstall() cannot clobber /etc/v2ray-agent/install.sh
backup_stale_root_install() {
    local root="${1:-${PROXY_OPS_ROOT:-}}"
    local root_install="${root}/root/install.sh"
    local vasma_install="${root}/etc/v2ray-agent/install.sh"
    if [[ -e "${root_install}" || -L "${root_install}" ]]; then
        if [[ -e "${vasma_install}" && "${root_install}" -ef "${vasma_install}" && ! -L "${root_install}" ]]; then
            return 0
        fi
        local ts bak
        ts="$(date -u +%Y%m%dT%H%M%SZ)"
        bak="${root}/root/install.sh.pre-proxy-ops.${ts}.bak"
        mv -f "${root_install}" "${bak}"
        chmod 0600 "${bak}" 2>/dev/null || true
        info "已备份旧文件 ${root_install} -> ${bak}（避免 vasma 覆盖受管脚本）"
    fi
}

# Apply temporary # PROXY-OPS-BOOTSTRAP-MIRROR-SHIM-V1 to upstream install.sh during mirror fallback.
# Handed off cleanly to gpu4ai/proxy-ops apply-mirror-shim.py via install.sh.bootstrap-upstream.bak.
apply_bootstrap_mirror_shim() {
    local src_file="$1"
    local dst_file="$2"
    local mirror_dir="$3"

    [[ -s "${src_file}" ]] || return 1
    mkdir -p "$(dirname "${dst_file}")"

    local tmp_out
    tmp_out="$(mktemp "$(dirname "${dst_file}")/.install.bootstrap-shim.XXXXXX")"

    if ! python3 - "${src_file}" "${tmp_out}" "${mirror_dir}" "${BOOTSTRAP_SHIM_MARKER}" << 'PY'
import re
import sys
from pathlib import Path

src = Path(sys.argv[1])
dst = Path(sys.argv[2])
mirror_dir = sys.argv[3].rstrip("/")
marker = sys.argv[4]

text = src.read_text(encoding="utf-8")
if marker in text:
    dst.write_text(text, encoding="utf-8")
    sys.exit(0)

decoy_zip = f"{mirror_dir}/decoy-site-html9.zip"
sb_tmpl = f"{mirror_dir}/documents/sing-box.json"

out = text

# 1. Disable updateV2RayAgent() upstream fetch
upd_pat = re.compile(
    r"(updateV2RayAgent\(\)\s*\{\s*\n)"
    r"([\s\S]*?)"
    r"(\n\}\s*\n)",
    re.M,
)

def repl_upd(m):
    return (
        f"{m.group(1)}"
        f"    # {marker}: upstream fetch disabled in mirror fallback mode\n"
        f'    echoContent yellow " ---> [proxy-ops mirror] 已启用镜像回退模式，禁用上游脚本自更新；接入完成后请运行 proxy-ops sync"\n'
        f"    return 0\n"
        f"{m.group(3)}"
    )

out, upd_n = upd_pat.subn(repl_upd, out, count=1)

# 2. Redirect subscribe() documents/sing-box.json wget to local verified mirror file
sb_wget_pat = re.compile(
    r'wget\s+-O\s+"\$\{subscribePublishPath\}/sing-box/\$\{emailMd5\}_download"[^\n]*"https://raw\.githubusercontent\.com/mack-a/v2ray-agent/master/documents/sing-box\.json"',
    re.M,
)
out, sb_n = sb_wget_pat.subn(
    f'cp "{sb_tmpl}" "${{subscribePublishPath}}/sing-box/${{emailMd5}}_download"',
    out,
)

# 3. Guard nginxBlog() & updateNginxBlog() rm -rf + wget html{1..9}.zip with local decoy zip
blog_pat = re.compile(
    r'([ \t]*)rm -rf "\$\{nginxStaticPath\}\*"\s*\n'
    r'(?:[ \t]*#[^\n]*\n|[ \t]*randomNum=\$\(randomNum 1 9\)\s*\n|\s)*'
    r'[ \t]*if \[\[ "\$\{release\}" == "alpine" \]\]; then\s*\n'
    r'[ \t]*wget[^\n]*html\$\{[^\}]+\}\.zip"\s*\n'
    r'[ \t]*else\s*\n'
    r'[ \t]*wget[^\n]*html\$\{[^\}]+\}\.zip"\s*\n'
    r'[ \t]*fi\s*\n\s*'
    r'[ \t]*unzip -o "\$\{nginxStaticPath\}html\$\{[^\}]+\}\.zip" -d "\$\{nginxStaticPath\}" >/dev/null\s*\n'
    r'[ \t]*rm -f "\$\{nginxStaticPath\}html\$\{[^\}]+\}\.zip\*"',
    re.M,
)

def repl_blog(m):
    ind = m.group(1)
    return (
        f"{ind}# {marker}: guarded local decoy zip extraction\n"
        f'{ind}if [[ -s "{decoy_zip}" ]] && unzip -tq "{decoy_zip}" >/dev/null 2>&1; then\n'
        f'{ind}    rm -rf "${{nginxStaticPath}}*"\n'
        f'{ind}    unzip -o "{decoy_zip}" -d "${{nginxStaticPath}}" >/dev/null\n'
        f"{ind}else\n"
        f'{ind}    echoContent red " ---> [proxy-ops mirror guard] 缺失或损坏的本地伪装站压缩包 ({decoy_zip})，跳过 rm -rf 保护现有站点"\n'
        f"{ind}    return 1\n"
        f"{ind}fi"
    )

out, blog_n = blog_pat.subn(repl_blog, out)

if upd_n < 1 or sb_n < 1 or blog_n < 1:
    sys.stderr.write(
        f"bootstrap mirror shim match incomplete: updateV2RayAgent={upd_n}, singbox_json={sb_n}, nginx_blog={blog_n}\n"
    )
    sys.exit(2)

lines = out.splitlines(keepends=True)
if lines and lines[0].startswith("#!"):
    lines.insert(1, f"{marker}\n")
else:
    lines.insert(0, f"{marker}\n")

dst.write_text("".join(lines), encoding="utf-8")
PY
    then
        rm -f "${tmp_out}"
        return 1
    fi

    if ! bash -n "${tmp_out}" < /dev/null >/dev/null 2>&1; then
        rm -f "${tmp_out}"
        warn "临时镜像 shim 语法校验 (bash -n) 失败。"
        return 1
    fi

    chmod 0700 "${tmp_out}"
    mv -f "${tmp_out}" "${dst_file}"
    return 0
}

install_min_tools() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=(git)
    command -v curl >/dev/null 2>&1 || missing+=(curl)
    command -v python3 >/dev/null 2>&1 || missing+=(python3)
    command -v unzip >/dev/null 2>&1 || missing+=(unzip)
    command -v tar >/dev/null 2>&1 || missing+=(tar)
    command -v gzip >/dev/null 2>&1 || missing+=(gzip)
    command -v ssh-keygen >/dev/null 2>&1 || {
        if command -v apt-get >/dev/null 2>&1; then
            missing+=(openssh-client)
        else
            missing+=(openssh-clients)
        fi
    }
    if [[ ! -f /etc/ssl/certs/ca-certificates.crt && ! -f /etc/pki/tls/certs/ca-bundle.crt && ! -f /etc/ssl/cert.pem ]]; then
        missing+=(ca-certificates)
    fi

    if [[ "${#missing[@]}" -eq 0 ]]; then
        ok "基础工具就绪 (git / curl / python3 / ssh-keygen / unzip / tar / gzip / ca-certificates)"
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
        die "未找到受支持的包管理器以安装: ${missing[*]}"
    fi
    ok "基础工具安装完成"
}

detect_public_ipv4() {
    local ip=""
    ip="$(curl -4 -fsSL --connect-timeout 3 --max-time 5 https://api.ipify.org < /dev/null 2>/dev/null || true)"
    if [[ ! "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        ip="$(curl -4 -fsSL --connect-timeout 3 --max-time 5 https://1.1.1.1/cdn-cgi/trace < /dev/null 2>/dev/null | awk -F= '$1=="ip"{print $2; exit}' || true)"
    fi
    if [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        printf '%s' "${ip}"
    fi
}

curl_https_download() {
    local url="$1"
    local dest="$2"
    local token_file="/etc/proxy-ops/assets.token"
    if [[ -s "${token_file}" ]]; then
        local tok esc_tok
        tok="$(tr -d '[:space:]' < "${token_file}")"
        if [[ -n "${tok}" ]]; then
            esc_tok="$(printf '%s' "${tok}" | sed 's/\\/\\\\/g; s/"/\\"/g')"
            curl -fsSL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 10 --max-time 45 \
                -o "${dest}" --config - "${url}" << CURLCFG
header = "Authorization: Bearer ${esc_tok}"
CURLCFG
            return $?
        fi
    fi
    curl -fsSL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 10 --max-time 45 \
        -o "${dest}" "${url}" < /dev/null
}

fetch_vasma_from_upstream() {
    local upstream_url="${VASMA_UPSTREAM_URL:-${VASMA_UPSTREAM_URL_DEFAULT}}"
    local tmp_dir
    tmp_dir="$(mktemp -d)"
    chmod 0700 "${tmp_dir}"

    local rc=0
    info "正在从上游获取 v2ray-agent (6 重安全校验)..."
    if ! curl_https_download "${upstream_url}" "${tmp_dir}/install.sh"; then
        warn "上游 v2ray-agent 下载失败 (${upstream_url})"
        rm -rf "${tmp_dir}"
        return 1
    fi
    if ! validate_vasma_script "${tmp_dir}/install.sh"; then
        warn "上游 v2ray-agent 未通过 6 重安全校验（空文件/非脚本/HTML/行数不足/缺入口/bash -n 失败）"
        rm -rf "${tmp_dir}"
        return 1
    fi

    mkdir -p /etc/v2ray-agent
    chmod 0700 "${tmp_dir}/install.sh"
    mv -f "${tmp_dir}/install.sh" /etc/v2ray-agent/install.sh
    ln -sfn /etc/v2ray-agent/install.sh /usr/bin/vasma
    rm -rf "${tmp_dir}"
    ok "上游 v2ray-agent 校验通过并已就绪 (/etc/v2ray-agent/install.sh)"
    return "${rc}"
}

fetch_vasma_from_mirror() {
    local assets_repo="${PROXY_ASSETS_REPO:-${ASSETS_REPO_DEFAULT}}"
    local vasma_tag="${VASMA_FALLBACK_TAG:-${VASMA_FALLBACK_TAG_DEFAULT}}"
    local vasma_sha_expected="${VASMA_FALLBACK_BUNDLE_SHA256:-${VASMA_FALLBACK_BUNDLE_SHA256_DEFAULT}}"
    local static_tag="${STATIC_TOOLS_FALLBACK_TAG:-${STATIC_TOOLS_FALLBACK_TAG_DEFAULT}}"
    local decoy_sha_expected="${DECOY_FALLBACK_SHA256:-${DECOY_FALLBACK_SHA256_DEFAULT}}"
    local mirror_dir="/var/lib/proxy-ops/mirror/vasma"
    local base_url="https://github.com/${assets_repo}/releases/download"

    local tmp_dir
    tmp_dir="$(mktemp -d)"
    chmod 0700 "${tmp_dir}"

    info "正在从校验镜像 ${assets_repo} (${vasma_tag} + ${static_tag}) 获取 vasma 离线包..."

    local bundle_file="${tmp_dir}/${VASMA_FALLBACK_BUNDLE_NAME}"
    local sums_file="${tmp_dir}/SHA256SUMS"
    local decoy_file="${tmp_dir}/${DECOY_ZIP_NAME}"

    if ! curl_https_download "${base_url}/${vasma_tag}/${VASMA_FALLBACK_BUNDLE_NAME}" "${bundle_file}"; then
        rm -rf "${tmp_dir}"
        warn "下载镜像包失败: ${vasma_tag}/${VASMA_FALLBACK_BUNDLE_NAME}"
        return 1
    fi
    curl_https_download "${base_url}/${vasma_tag}/SHA256SUMS" "${sums_file}" || true

    local actual_bundle_sha
    actual_bundle_sha="$(sha256_file "${bundle_file}")"
    if [[ "${actual_bundle_sha}" != "${vasma_sha_expected}" ]]; then
        rm -rf "${tmp_dir}"
        warn "vasma-bundle.tar.gz SHA256 校验失败: expected=${vasma_sha_expected}, got=${actual_bundle_sha}"
        return 1
    fi
    if [[ -s "${sums_file}" ]]; then
        local sums_sha
        sums_sha="$(awk -v name="${VASMA_FALLBACK_BUNDLE_NAME}" '$2 == name || $2 ~ ("/" name "$") {print $1; exit}' "${sums_file}")"
        if [[ -n "${sums_sha}" && "${sums_sha}" != "${actual_bundle_sha}" ]]; then
            rm -rf "${tmp_dir}"
            warn "vasma-bundle.tar.gz 与 SHA256SUMS 清单不一致"
            return 1
        fi
    fi

    if ! verify_tar_safe "${bundle_file}"; then
        rm -rf "${tmp_dir}"
        warn "vasma-bundle.tar.gz 未通过归档路径安全检查"
        return 1
    fi

    mkdir -p "${tmp_dir}/extract"
    if ! tar --no-same-owner -xzf "${bundle_file}" -C "${tmp_dir}/extract" < /dev/null; then
        rm -rf "${tmp_dir}"
        warn "解压 vasma-bundle.tar.gz 失败"
        return 1
    fi

    if ! validate_vasma_script "${tmp_dir}/extract/install.sh"; then
        rm -rf "${tmp_dir}"
        warn "镜像包内的 install.sh 未通过 6 重安全校验"
        return 1
    fi
    if [[ ! -s "${tmp_dir}/extract/documents/sing-box.json" ]]; then
        rm -rf "${tmp_dir}"
        warn "镜像包缺少 documents/sing-box.json"
        return 1
    fi

    if ! curl_https_download "${base_url}/${static_tag}/${DECOY_ZIP_NAME}" "${decoy_file}"; then
        rm -rf "${tmp_dir}"
        warn "下载伪装站静态包失败: ${static_tag}/${DECOY_ZIP_NAME}"
        return 1
    fi
    local actual_decoy_sha
    actual_decoy_sha="$(sha256_file "${decoy_file}")"
    if [[ "${actual_decoy_sha}" != "${decoy_sha_expected}" ]]; then
        rm -rf "${tmp_dir}"
        warn "decoy-site-html9.zip SHA256 校验失败: expected=${decoy_sha_expected}, got=${actual_decoy_sha}"
        return 1
    fi
    if ! verify_zip_safe "${decoy_file}"; then
        rm -rf "${tmp_dir}"
        warn "decoy-site-html9.zip 压缩包完整性校验失败"
        return 1
    fi

    mkdir -p "${mirror_dir}" /etc/v2ray-agent
    chmod 0755 /var/lib/proxy-ops 2>/dev/null || true
    chmod 0700 /var/lib/proxy-ops/mirror "${mirror_dir}" 2>/dev/null || chmod 0700 "${mirror_dir}"
    cp -a "${tmp_dir}/extract/." "${mirror_dir}/"
    cp -f "${tmp_dir}/extract/install.sh" "${mirror_dir}/install.sh.bootstrap-upstream.bak"
    chmod 0700 "${mirror_dir}/install.sh.bootstrap-upstream.bak"
    mv -f "${decoy_file}" "${mirror_dir}/${DECOY_ZIP_NAME}"
    chmod 0600 "${mirror_dir}/${DECOY_ZIP_NAME}"

    if ! apply_bootstrap_mirror_shim "${mirror_dir}/install.sh.bootstrap-upstream.bak" "/etc/v2ray-agent/install.sh" "${mirror_dir}"; then
        rm -rf "${tmp_dir}"
        warn "应用临时镜像引导 shim (${BOOTSTRAP_SHIM_MARKER}) 失败"
        return 1
    fi

    ln -sfn /etc/v2ray-agent/install.sh /usr/bin/vasma
    rm -rf "${tmp_dir}"
    ok "校验镜像 vasma 已就绪（SHA256 通过 + 临时离线 shim 已启用，将自动切换为 mirror 模式）"
    return 0
}

prepare_vasma_script() {
    local source_mode="$1"
    VASMA_USED_FALLBACK=false

    case "${source_mode}" in
        upstream)
            fetch_vasma_from_upstream || die "上游 v2ray-agent 获取/校验失败（可改用 --vasma-source auto 或 --vasma-source mirror）。"
            ;;
        mirror)
            fetch_vasma_from_mirror || die "校验镜像 v2ray-agent 获取/校验失败。"
            VASMA_USED_FALLBACK=true
            ;;
        auto)
            if fetch_vasma_from_upstream; then
                VASMA_USED_FALLBACK=false
            else
                warn "上游获取或校验失败，自动回退至 gpu4ai/proxy-assets 校验镜像..."
                fetch_vasma_from_mirror || die "上游与校验镜像均不可用，无法准备 v2ray-agent。"
                VASMA_USED_FALLBACK=true
            fi
            ;;
        *)
            die "无效的 --vasma-source 值: ${source_mode}（允许: auto | upstream | mirror）"
            ;;
    esac
}

check_selinux_pregate() {
    local non_interactive="$1"
    if ! command -v getenforce >/dev/null 2>&1; then
        return 0
    fi
    local se_mode=""
    se_mode="$(getenforce < /dev/null 2>/dev/null || true)"
    if [[ "${se_mode}" != "Enforcing" ]]; then
        return 0
    fi

    warn "检测到 SELinux 处于 Enforcing 模式：v2ray-agent (vasma) 在 Enforcing 下会直接静默退出！"
    if [[ "${non_interactive}" == true ]] || ! has_controlling_tty; then
        printf '  请先手动将 SELinux 切换为 Permissive 后重试：\n' >&2
        printf '    sudo setenforce 0 && sudo sed -i '\''s/^SELINUX=enforcing/SELINUX=permissive/'\'' /etc/selinux/config\n' >&2
        exit 5
    fi

    printf '\n  %s是否现在将 SELinux 切换为 Permissive 模式以继续安装 vasma？%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" > /dev/tty
    printf '  （不切换则安全退出，您可以手动处理后再重新运行本脚本）\n' > /dev/tty
    local se_ans=""
    printf '  切换 SELinux 为 Permissive? [y/N]: ' > /dev/tty
    IFS= read -r se_ans < /dev/tty || true
    if [[ "${se_ans}" == "y" || "${se_ans}" == "Y" ]]; then
        setenforce 0 < /dev/null || die "执行 setenforce 0 失败，请手动处理 SELinux 后重试。"
        if [[ -f /etc/selinux/config ]]; then
            sed -i 's/^SELINUX=enforcing/SELINUX=permissive/' /etc/selinux/config
        fi
        ok "已将 SELinux 切换为 Permissive 模式"
        return 0
    fi

    info "已保留 SELinux Enforcing 并安全退出。手动切换命令："
    info "  sudo setenforce 0 && sudo sed -i 's/^SELINUX=enforcing/SELINUX=permissive/' /etc/selinux/config"
    exit 5
}

run_vasma_once() {
    local rc=0 interrupted=false
    backup_stale_root_install
    trap 'interrupted=true' INT
    env HOME=/root TERM="${TERM:-xterm-256color}" bash /etc/v2ray-agent/install.sh < /dev/tty > /dev/tty 2>&1 || rc=$?
    trap - INT
    stty sane < /dev/tty 2>/dev/null || true
    if [[ "${interrupted}" == true || "${rc}" -eq 130 ]]; then
        return 130
    fi
    return "${rc}"
}

print_vasma_pass1_guide() {
    local pub_ip="$1"
    printf '\n%s╭──────────────────────────────────────────────────────────╮%s\n' "${C_YELLOW}" "${C_RESET}" > /dev/tty
    printf '%s│%s  %s📦 即将进入 v2ray-agent (vasma) 交互安装向导 [阶段 1/2]%s\n' "${C_YELLOW}" "${C_RESET}" "${C_BOLD}${C_WHITE}" "${C_RESET}" > /dev/tty
    printf '%s╰──────────────────────────────────────────────────────────╯%s\n' "${C_YELLOW}" "${C_RESET}" > /dev/tty
    if [[ -n "${pub_ip}" ]]; then
        printf '  • 本机公网 IPv4: %s%s%s（请确认域名 A 记录已解析到此 IP）\n' "${C_CYAN}${C_BOLD}" "${pub_ip}" "${C_RESET}" > /dev/tty
    fi
    printf '  • 云厂商安全组请确保已放行 %sTCP 80%s（申请证书）与 %sTCP 443%s\n' "${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" > /dev/tty
    printf '  • 菜单建议操作：%s1. 安装%s（或 2. 任意组合安装）→ 选择 %ssing-box%s 核心 → 按提示配置域名/端口\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_GREEN}${C_BOLD}" "${C_RESET}" > /dev/tty
    printf '  • 安装完毕后退出 vasma 菜单，将自动回到本向导继续订阅初始化与 proxy-ops 接入。\n\n' > /dev/tty
}

print_vasma_pass2_guide() {
    printf '\n%s╭──────────────────────────────────────────────────────────╮%s\n' "${C_CYAN}" "${C_RESET}" > /dev/tty
    printf '%s│%s  %s🔗 订阅初始化引导 [阶段 2/2]：生成本地订阅与 subscribeSalt%s\n' "${C_CYAN}" "${C_RESET}" "${C_BOLD}${C_WHITE}" "${C_RESET}" > /dev/tty
    printf '%s╰──────────────────────────────────────────────────────────╯%s\n' "${C_CYAN}" "${C_RESET}" > /dev/tty
    printf '  • 已检测到 sing-box 核心就绪，但尚缺本地订阅文件 (subscribeSalt / subscribe_local)。\n' > /dev/tty
    printf '  • 请在 vasma 菜单中依次选择：%s7 (订阅管理/用户管理) → 6 (生成/更新订阅)%s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" > /dev/tty
    printf '  • 端口与 Salt 提示可直接回车使用默认；生成完成后退出菜单即自动继续！\n\n' > /dev/tty
}

run_vasma_interactive() {
    local state="$1"
    local vasma_source="$2"
    local non_interactive="$3"

    # Non-interactive or missing controlling TTY cannot run interactive vasma menu
    if [[ "${non_interactive}" == true ]] || ! has_controlling_tty; then
        case "${state}" in
            XRAY_PRIMARY)
                warn "检测到现有 Xray 核心 (/etc/v2ray-agent/xray/xray)，拒绝自动覆盖，避免删除现有 Xray 配置。"
                exit 3
                ;;
            SINGBOX_NO_SUB)
                warn "已检测到 sing-box，但尚未初始化本地订阅 (缺少 subscribeSalt 或非空 subscribe_local/sing-box/)。"
                warn "请交互运行 'sudo vasma' -> 选择 7 -> 6 生成订阅后，再重新执行本安装命令。"
                exit 4
                ;;
            *)
                warn "当前 VPS 状态为 ${state}，需要交互式终端 (/dev/tty) 运行 vasma 安装向导。"
                warn "请通过交互式 SSH 登录 VPS 后执行："
                warn "  curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash"
                exit 2
                ;;
        esac
    fi

    # XRAY_PRIMARY explicit opt-in guard
    if [[ "${state}" == "XRAY_PRIMARY" ]]; then
        warn "检测到本机正在使用 Xray 核心 (/etc/v2ray-agent/xray/xray)！"
        warn "proxy-ops 仅托管 sing-box 核心，拒绝自动覆盖 Xray（切换核心会清除原 Xray 节点与凭据）。"
        local xray_confirm=""
        printf '  如确认要手动进入 vasma 迁移为 sing-box，请输入 y 继续 [y/N]: ' > /dev/tty
        IFS= read -r xray_confirm < /dev/tty || true
        if [[ "${xray_confirm}" != "y" && "${xray_confirm}" != "Y" ]]; then
            info "已保护现有 Xray 配置，未做任何修改并安全退出。"
            exit 3
        fi
    fi

    # Pre-vasma SELinux Enforcing safety gate
    check_selinux_pregate "${non_interactive}"

    # Ensure /etc/v2ray-agent/install.sh exists & is verified before entering vasma
    if [[ "${state}" == "BARE" || "${state}" == "SINGBOX_PARTIAL" || ! -s /etc/v2ray-agent/install.sh || "${vasma_source}" == "mirror" ]]; then
        prepare_vasma_script "${vasma_source}"
    else
        chmod 0700 /etc/v2ray-agent/install.sh
        ln -sfn /etc/v2ray-agent/install.sh /usr/bin/vasma
        ok "复用本机已有 /etc/v2ray-agent/install.sh"
    fi

    local pub_ip=""
    if [[ "${state}" == "BARE" || "${state}" == "SINGBOX_PARTIAL" || "${state}" == "XRAY_PRIMARY" ]]; then
        pub_ip="$(detect_public_ipv4)"
    fi

    local attempt=0
    local max_attempts=5
    while [[ "${attempt}" -lt "${max_attempts}" ]]; do
        attempt=$((attempt + 1))

        if [[ "${state}" == "SINGBOX_NO_SUB" ]]; then
            print_vasma_pass2_guide
            local p2_ans=""
            printf '  按回车打开 vasma 执行 7 → 6 [回车继续 / q 稍后手动完成并退出]: ' > /dev/tty
            IFS= read -r p2_ans < /dev/tty || true
            if [[ "${p2_ans}" == "q" || "${p2_ans}" == "Q" ]]; then
                info "已暂停安装（未改动 /etc/proxy-ops）。稍后运行 'sudo vasma' 选 7 → 6，再重跑本安装命令即可。"
                exit 20
            fi
        else
            if [[ "${attempt}" -eq 1 ]]; then
                print_vasma_pass1_guide "${pub_ip}"
                local p1_ans=""
                printf '  按回车启动 vasma 安装向导 [回车继续 / q 退出]: ' > /dev/tty
                IFS= read -r p1_ans < /dev/tty || true
                if [[ "${p1_ans}" == "q" || "${p1_ans}" == "Q" ]]; then
                    info "已取消安装，系统未做变更。"
                    exit 20
                fi
            fi
        fi

        local vasma_rc=0
        run_vasma_once || vasma_rc=$?

        # NEVER trust exit code 0 alone — re-evaluate exact filesystem state
        state="$(detect_vps_state)"

        if [[ "${state}" == "SINGBOX_READY" || "${state}" == "ALREADY_ONBOARDED" ]]; then
            if command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files sing-box.service < /dev/null >/dev/null 2>&1; then
                systemctl is-active --quiet sing-box < /dev/null 2>/dev/null || systemctl start sing-box < /dev/null 2>/dev/null || true
            fi
            ok "v2ray-agent (sing-box) 与本地订阅校验通过！"
            return 0
        fi

        if [[ "${state}" == "SINGBOX_NO_SUB" ]]; then
            ok "阶段 1 完成：已检测到 sing-box 核心，还需生成本地订阅 (vasma: 7 → 6)。"
            continue
        fi

        if [[ "${vasma_rc}" -eq 130 ]]; then
            warn "vasma 已通过 Ctrl+C 中断（当前状态: ${state}）。"
        else
            warn "退出 vasma 后尚未检测到完整的 sing-box 安装（当前状态: ${state}）。"
        fi

        local retry_default="r"
        [[ "${vasma_rc}" -eq 130 ]] && retry_default="q"
        local retry_ans=""
        printf '  请选择 [r] 重新进入 vasma / [q] 安全退出 [默认 %s]: ' "${retry_default}" > /dev/tty
        IFS= read -r retry_ans < /dev/tty || true
        retry_ans="${retry_ans:-${retry_default}}"
        if [[ "${retry_ans}" == "q" || "${retry_ans}" == "Q" ]]; then
            info "已安全退出（未写入 /etc/proxy-ops 或 /opt/proxy-ops）。随时可重新运行本命令继续。"
            exit 20
        fi
    done

    die "超过最大重试次数 (${max_attempts})，仍未完成 sing-box 与订阅初始化（当前状态: ${state}）。"
}

detect_enroll_node_id() {
    local arg_id="$1"
    if [[ -n "${arg_id}" ]]; then
        printf '%s' "${arg_id}"
        return 0
    fi
    local h
    h="$(hostname -s < /dev/null 2>/dev/null || echo "")"
    if [[ -n "${h}" && ! "${h}" =~ ^(localhost|ubuntu|debian|centos|rocky|alma|vps|server)$ ]]; then
        printf '%s' "${h}"
        return 0
    fi
    if [[ -f /etc/nginx/conf.d/subscribe.conf ]]; then
        local dom
        dom="$(awk '/server_name[[:space:]]+/ { sub(/;.*/, "", $2); print $2; exit }' /etc/nginx/conf.d/subscribe.conf 2>/dev/null || true)"
        if [[ -n "${dom}" && "${dom}" != "_" ]]; then
            printf '%s' "${dom%%.*}"
            return 0
        fi
    fi
    printf '%s' "${h:-node}"
}

read_node_env_value() {
    local key="$1"
    local env_file="${2:-/etc/proxy-ops/node.env}"
    [[ -f "${env_file}" ]] || return 0
    awk -F= -v k="${key}" '$1 == k { sub(/^[^=]*=/, ""); gsub(/^["'\'']|["'\'']$/, ""); print; exit }' "${env_file}" 2>/dev/null || true
}

vasma_has_bootstrap_shim() {
    local target="${1:-/etc/v2ray-agent/install.sh}"
    [[ -f "${target}" ]] && grep -qF "${BOOTSTRAP_SHIM_MARKER}" "${target}" < /dev/null 2>/dev/null
}

enroll_deploy_key_via_api() {
    local key_dest="$1"
    local enroll_url="$2"
    local enroll_secret="$3"
    local node_id="$4"

    if [[ ! -f "${key_dest}" ]]; then
        ssh-keygen -t ed25519 -N "" -C "proxy-ops-${node_id}-readonly" -f "${key_dest}" < /dev/null >/dev/null
        chmod 0600 "${key_dest}"
        chmod 0644 "${key_dest}.pub"
    fi
    if [[ ! -s "${key_dest}.pub" ]]; then
        ssh-keygen -y -f "${key_dest}" < /dev/null > "${key_dest}.pub"
        chmod 0644 "${key_dest}.pub"
    fi

    local pub_key payload resp_file http_code
    pub_key="$(tr -d '\r\n' < "${key_dest}.pub")"
    payload="$(python3 -c 'import json,sys; print(json.dumps({"public_key": sys.argv[1], "node_id": sys.argv[2]}))' "${pub_key}" "${node_id}" < /dev/null)"
    resp_file="$(mktemp)"

    info "正在调用 API 自动注册本机专属只读 Deploy Key (${enroll_url})..."
    # Pass Bearer secret via stdin curl --config so ENROLL_KEY never appears in ps args
    local esc_secret
    esc_secret="$(printf '%s' "${enroll_secret}" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    http_code="$(curl -sS --connect-timeout 10 --max-time 20 \
        -X POST \
        -H "Content-Type: application/json" \
        --data-raw "${payload}" \
        -o "${resp_file}" \
        -w '%{http_code}' \
        --config - "${enroll_url}" << CURLCFG || echo "000"
header = "Authorization: Bearer ${esc_secret}"
CURLCFG
)"
    local body
    body="$(cat "${resp_file}" 2>/dev/null || true)"
    rm -f "${resp_file}"

    if [[ "${http_code}" == "200" || "${http_code}" == "201" ]]; then
        local summary
        summary="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print("status={} id={} title={} read_only={}".format(d.get("status"), d.get("id"), d.get("title"), d.get("read_only")))' "${body}" < /dev/null 2>/dev/null || echo "${body}")"
        ok "GitHub API 自动注册只读 Deploy Key 成功 (${summary})"
        return 0
    fi

    warn "API 自动注册返回 HTTP ${http_code}: ${body}"
    return 1
}

# Forward Docker/Git/GitHub-SSH proxy setup to cnvps/install.sh so there is one implementation.
# Does not export HTTP_PROXY into this process and does not change the default route or sshd.
build_cnvps_proxy_args() {
    local http_url="$1"
    local https_url="$2"
    local socks_url="$3"
    local with_ssh="$4"
    local with_git="$5"
    local with_docker="$6"
    local restart_docker="$7"
    local global_env="$8"
    local -a args=(--proxy-only)
    [[ -n "${http_url}" ]] && args+=(--http-proxy "${http_url}")
    [[ -n "${https_url}" ]] && args+=(--https-proxy "${https_url}")
    [[ -n "${socks_url}" ]] && args+=(--socks-proxy "${socks_url}")
    [[ "${with_ssh}" == false ]] && args+=(--no-ssh)
    [[ "${with_git}" == false ]] && args+=(--no-git)
    [[ "${with_docker}" == false ]] && args+=(--no-docker)
    [[ "${with_docker}" == true ]] && args+=(--with-docker)
    [[ "${restart_docker}" == false ]] && args+=(--no-restart-docker)
    [[ "${global_env}" == true ]] && args+=(--global-env)
    printf '%s\n' "${args[@]}"
}

run_cnvps_proxy_apply() {
    local http_url="$1"
    local https_url="$2"
    local socks_url="$3"
    local with_ssh="$4"
    local with_git="$5"
    local with_docker="$6"
    local restart_docker="$7"
    local global_env="$8"
    local -a args=()
    local line helper="" downloaded=""
    while IFS= read -r line; do
        args+=("${line}")
    done < <(build_cnvps_proxy_args "${http_url}" "${https_url}" "${socks_url}" "${with_ssh}" "${with_git}" "${with_docker}" "${restart_docker}" "${global_env}")

    local self_dir
    self_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [[ -f "${self_dir}/cnvps/install.sh" ]]; then
        helper="${self_dir}/cnvps/install.sh"
    else
        downloaded="$(mktemp)"
        if ! curl -fsSL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 10 --max-time 45 \
            -o "${downloaded}" "https://sh.gpu4.ai/cnvps/install" < /dev/null; then
            curl -fsSL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 10 --max-time 45 \
                -o "${downloaded}" "https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/cnvps/install.sh" < /dev/null \
                || { rm -f "${downloaded}"; die "无法获取 cnvps/install.sh 以应用代理配置"; }
        fi
        helper="${downloaded}"
    fi
    bash "${helper}" "${args[@]}"
    local rc=$?
    [[ -n "${downloaded}" ]] && rm -f "${downloaded}"
    return "${rc}"
}

main() {
    local GH_REPO="${PROXY_OPS_GH_REPO:-gpu4ai/proxy-ops}"
    local ENROLL_URL="${PROXY_OPS_ENROLL_URL:-https://sh.gpu4.ai/proxy-ops/enroll}"
    local TOKEN_FILE_ARG=""
    local DEPLOY_KEY_ARG=""
    local NODE_ID_HINT=""
    local NODE_LABEL_HINT=""
    local NON_INTERACTIVE=false
    local SHOW_SUBS=true
    local VASMA_SOURCE="${VASMA_SOURCE:-auto}"
    local SKIP_VASMA=false
    local SKIP_HARDEN=false
    local HARDEN_FIREWALL_ONLY=false
    local HARDEN_SSH_PORT="2223"
    local VASMA_USED_FALLBACK=false
    local HTTP_PROXY_ARG=""
    local HTTPS_PROXY_ARG=""
    local SOCKS_PROXY_ARG=""
    local PROXY_ONLY=false
    local WITH_SSH=true
    local WITH_GIT=true
    local WITH_DOCKER="auto"
    local RESTART_DOCKER=true
    local GLOBAL_ENV=false
    local -a BOOTSTRAP_ARGS=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --node-id)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                NODE_ID_HINT="$2"; BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --node-label)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                NODE_LABEL_HINT="$2"; BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --ipv6-mode)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --upgrade-singbox|--skip-healthcheck)
                BOOTSTRAP_ARGS+=("$1"); shift ;;
            --no-show-subs)
                SHOW_SUBS=false; shift ;;
            --non-interactive)
                NON_INTERACTIVE=true; shift ;;
            --enroll-url)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                ENROLL_URL="$2"; shift 2 ;;
            --token-file)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                TOKEN_FILE_ARG="$2"; shift 2 ;;
            --deploy-key)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                DEPLOY_KEY_ARG="$2"; shift 2 ;;
            --repo)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                GH_REPO="$2"; shift 2 ;;
            --vasma-source)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                VASMA_SOURCE="$2"; shift 2 ;;
            --skip-vasma)
                SKIP_VASMA=true; shift ;;
            --skip-harden|--no-harden)
                SKIP_HARDEN=true; shift ;;
            --harden-firewall-only)
                HARDEN_FIREWALL_ONLY=true; shift ;;
            --harden-ssh-port)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                HARDEN_SSH_PORT="$2"; shift 2 ;;
            --http-proxy)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                HTTP_PROXY_ARG="$2"; shift 2 ;;
            --https-proxy)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                HTTPS_PROXY_ARG="$2"; shift 2 ;;
            --socks-proxy)
                [[ $# -ge 2 ]] || die "选项 $1 缺少参数值"
                SOCKS_PROXY_ARG="$2"; shift 2 ;;
            --proxy-only)
                PROXY_ONLY=true; shift ;;
            --with-docker)
                WITH_DOCKER=true; shift ;;
            --no-docker)
                WITH_DOCKER=false; shift ;;
            --with-git)
                WITH_GIT=true; shift ;;
            --no-git)
                WITH_GIT=false; shift ;;
            --with-ssh)
                WITH_SSH=true; shift ;;
            --no-ssh)
                WITH_SSH=false; shift ;;
            --global-env)
                GLOBAL_ENV=true; shift ;;
            --no-restart-docker)
                RESTART_DOCKER=false; shift ;;
            -h|--help)
                usage; exit 0 ;;
            *)
                die "Unknown argument: $1 (use --help)" ;;
        esac
    done

    case "${VASMA_SOURCE}" in
        auto|upstream|mirror) ;;
        *) die "无效的 --vasma-source 值: ${VASMA_SOURCE}（允许: auto | upstream | mirror）" ;;
    esac

    if [[ ! "${HARDEN_SSH_PORT}" =~ ^[0-9]+$ ]] || [[ "${HARDEN_SSH_PORT}" -lt 1024 || "${HARDEN_SSH_PORT}" -gt 65535 ]]; then
        die "无效的 --harden-ssh-port 端口号: ${HARDEN_SSH_PORT}（需为 1024-65535 整数）"
    fi

    local want_proxy=false
    if [[ -n "${HTTP_PROXY_ARG}" || -n "${HTTPS_PROXY_ARG}" || -n "${SOCKS_PROXY_ARG}" ]]; then
        want_proxy=true
    fi
    if [[ "${PROXY_ONLY}" == true && "${want_proxy}" != true ]]; then
        die "--proxy-only 需要 --http-proxy、--https-proxy 或 --socks-proxy 之一"
    fi

    if [[ "${PROXY_ONLY}" == true ]]; then
        info "仅应用 Docker / Git / GitHub SSH 代理（cnvps --proxy-only；不接管路由，不改 sshd，默认不导出全局 HTTP_PROXY）"
        run_cnvps_proxy_apply \
            "${HTTP_PROXY_ARG}" "${HTTPS_PROXY_ARG}" "${SOCKS_PROXY_ARG}" \
            "${WITH_SSH}" "${WITH_GIT}" "${WITH_DOCKER}" "${RESTART_DOCKER}" "${GLOBAL_ENV}"
        exit 0
    fi

    banner

    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        die "请使用 root / sudo 运行，例如: curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash"
    fi

    if [[ "${want_proxy}" == true ]]; then
        info "在节点接入前应用 Docker / Git 代理（不接管整机路由，不改 sshd）"
        run_cnvps_proxy_apply \
            "${HTTP_PROXY_ARG}" "${HTTPS_PROXY_ARG}" "${SOCKS_PROXY_ARG}" \
            "${WITH_SSH}" "${WITH_GIT}" "${WITH_DOCKER}" "${RESTART_DOCKER}" "${GLOBAL_ENV}"
    fi

    # 1. Preflight + 6-state detector + optional bare-VPS vasma 2-pass onboarding
    step 1 6 "系统检测与 v2ray-agent (sing-box) 准备"
    command -v systemctl >/dev/null 2>&1 || die "需要 systemd 环境。"
    install_min_tools

    local vps_state
    vps_state="$(detect_vps_state)"
    info "检测到当前 VPS 状态: ${vps_state}"

    case "${vps_state}" in
        ALREADY_ONBOARDED)
            local existing_node_id existing_head
            existing_node_id="$(read_node_env_value NODE_ID)"
            existing_head="$(git -C /opt/proxy-ops rev-parse --short HEAD < /dev/null 2>/dev/null || echo unknown)"
            ok "已接入 proxy-ops (NODE_ID=${existing_node_id:-unknown}, HEAD=${existing_head})，跳过 vasma 安装"
            ;;
        SINGBOX_READY)
            ok "已检测到就绪的 v2ray-agent (sing-box) 与本地订阅，跳过 vasma 安装"
            ;;
        BARE|SINGBOX_PARTIAL|SINGBOX_NO_SUB|XRAY_PRIMARY)
            if [[ "${SKIP_VASMA}" == true ]]; then
                die "已指定 --skip-vasma，但当前状态为 ${vps_state}（需先完成 sing-box 核心与本地订阅初始化）。"
            fi
            run_vasma_interactive "${vps_state}" "${VASMA_SOURCE}" "${NON_INTERACTIVE}"
            ;;
        *)
            die "未知 VPS 状态: ${vps_state}"
            ;;
    esac

    [[ -x /etc/v2ray-agent/sing-box/sing-box ]] || die "未检测到 /etc/v2ray-agent/sing-box/sing-box，无法继续接入。"
    local sb_ver
    sb_ver="$(/etc/v2ray-agent/sing-box/sing-box version < /dev/null 2>/dev/null | awk '/sing-box version/ {print $3; exit}' || echo unknown)"
    ok "sing-box 核心就绪 (v${sb_ver})"

    if [[ "${VASMA_USED_FALLBACK}" == true ]] || vasma_has_bootstrap_shim /etc/v2ray-agent/install.sh; then
        BOOTSTRAP_ARGS+=(--upstream-mode mirror)
        info "已自动启用 --upstream-mode mirror（将由 proxy-ops 托管镜像 shim）"
    fi

    # 2. Prepare /etc/proxy-ops (strictly root-only)
    step 2 6 "配置私有仓库只读凭据 (${GH_REPO})"
    mkdir -p /etc/proxy-ops
    chmod 0700 /etc/proxy-ops

    local TOKEN_DEST="/etc/proxy-ops/repo.token"
    local KEY_DEST="/etc/proxy-ops/deploy_proxy_ops.ed25519"
    local TOKEN_PROVIDED=false
    local AUTH_MODE=""
    local NODE_ID_AUTO
    NODE_ID_AUTO="$(detect_enroll_node_id "${NODE_ID_HINT}")"

    # Interactive node naming on brand-new VPS (Enter immediately accepts defaults)
    if [[ "${NON_INTERACTIVE}" != true && ! -f /etc/proxy-ops/node.env && -z "${NODE_ID_HINT}" && -z "${NODE_LABEL_HINT}" && -z "${ENROLL_KEY:-}" && -z "${PROXY_OPS_TOKEN:-}" ]] && has_controlling_tty; then
        printf '\n  %s首次接入该节点，可自定义名称（直接回车使用默认值）：%s\n' "${C_BOLD}" "${C_RESET}" > /dev/tty
        local in_id="" in_label=""
        printf '  节点标识 ID %s[回车默认: %s]%s: ' "${C_GRAY}" "${NODE_ID_AUTO}" "${C_RESET}" > /dev/tty
        IFS= read -r in_id < /dev/tty || true
        in_id="$(printf '%s' "${in_id}" | tr -d '[:space:]')"
        if [[ -n "${in_id}" ]]; then
            NODE_ID_AUTO="${in_id}"
            BOOTSTRAP_ARGS+=(--node-id "${in_id}")
        fi
        printf '  节点显示名称 %s[如 🇯🇵 东京，回车默认: %s]%s: ' "${C_GRAY}" "${NODE_ID_AUTO}" "${C_RESET}" > /dev/tty
        IFS= read -r in_label < /dev/tty || true
        if [[ -n "${in_label}" ]]; then
            BOOTSTRAP_ARGS+=(--node-label "${in_label}")
        fi
    fi

    if [[ -n "${TOKEN_FILE_ARG}" ]]; then
        [[ -s "${TOKEN_FILE_ARG}" ]] || die "Token 文件不存在或为空: ${TOKEN_FILE_ARG}"
        if [[ "$(readlink -f "${TOKEN_FILE_ARG}")" != "${TOKEN_DEST}" ]]; then
            tr -d '[:space:]' < "${TOKEN_FILE_ARG}" > "${TOKEN_DEST}.tmp"
            printf '\n' >> "${TOKEN_DEST}.tmp"
            chmod 0600 "${TOKEN_DEST}.tmp"
            mv -f "${TOKEN_DEST}.tmp" "${TOKEN_DEST}"
        fi
        chmod 0600 "${TOKEN_DEST}"
        TOKEN_PROVIDED=true
    elif [[ -n "${PROXY_OPS_TOKEN:-}" ]]; then
        printf '%s\n' "$(printf '%s' "${PROXY_OPS_TOKEN}" | tr -d '[:space:]')" > "${TOKEN_DEST}.tmp"
        chmod 0600 "${TOKEN_DEST}.tmp"
        mv -f "${TOKEN_DEST}.tmp" "${TOKEN_DEST}"
        unset PROXY_OPS_TOKEN
        TOKEN_PROVIDED=true
    fi

    if [[ -n "${DEPLOY_KEY_ARG}" ]]; then
        [[ -s "${DEPLOY_KEY_ARG}" ]] || die "Deploy Key 文件不存在或为空: ${DEPLOY_KEY_ARG}"
        if [[ "$(readlink -f "${DEPLOY_KEY_ARG}")" != "${KEY_DEST}" ]]; then
            cp "${DEPLOY_KEY_ARG}" "${KEY_DEST}.tmp"
            chmod 0600 "${KEY_DEST}.tmp"
            mv -f "${KEY_DEST}.tmp" "${KEY_DEST}"
        fi
        chmod 0600 "${KEY_DEST}"
    fi

    # Non-interactive API Auto-Enroll via ENROLL_KEY env var (highest convenience, zero secrets saved on VPS!)
    if [[ -n "${ENROLL_KEY:-}" ]]; then
        local ek
        ek="$(printf '%s' "${ENROLL_KEY}" | tr -d '[:space:]')"
        unset ENROLL_KEY
        if ! enroll_deploy_key_via_api "${KEY_DEST}" "${ENROLL_URL}" "${ek}" "${NODE_ID_AUTO}"; then
            die "自动 API 注册 Deploy Key 失败，请检查 ENROLL_KEY 或 Worker Secrets 配置。"
        fi
        unset ek
        AUTH_MODE="ssh"
    fi

    # Reuse existing credentials if already present
    if [[ -z "${AUTH_MODE}" ]]; then
        if [[ -s "${TOKEN_DEST}" && ( "${TOKEN_PROVIDED}" == true || ! -f "${KEY_DEST}" ) ]]; then
            AUTH_MODE="https"
            ok "复用本机已有只读 PAT (${TOKEN_DEST})"
        elif [[ -f "${KEY_DEST}" ]]; then
            AUTH_MODE="ssh"
            ok "复用本机已有只读 SSH Deploy Key (${KEY_DEST})"
        elif [[ -s "${TOKEN_DEST}" ]]; then
            AUTH_MODE="https"
            ok "复用本机已有只读 PAT (${TOKEN_DEST})"
        fi
    fi

    # Friendly interactive 3-option wizard when no creds exist yet
    if [[ -z "${AUTH_MODE}" ]]; then
        if [[ "${NON_INTERACTIVE}" != true ]] && has_controlling_tty; then
            printf '\n  %s%s%s 是私有仓库，请选择一次性只读接入方式：\n\n' "${C_BOLD}" "${GH_REPO}" "${C_RESET}" > /dev/tty
            printf '    %s[1]%s ⚡ API 自动注册只读 Deploy Key %s(推荐 — 输入入网密钥即可，无需打开 GitHub 网页)%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_GRAY}" "${C_RESET}" > /dev/tty
            printf '    %s[2]%s 🔑 粘贴只读 GitHub PAT         %s(可多机复用，HTTPS 拉取)%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_GRAY}" "${C_RESET}" > /dev/tty
            printf '    %s[3]%s 📋 手动复制公钥到 GitHub       %s(未配置 API 入网密钥时备用)%s\n\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_GRAY}" "${C_RESET}" > /dev/tty
            local auth_choice=""
            printf '  请选择 [默认 1]: ' > /dev/tty
            IFS= read -r auth_choice < /dev/tty || true
            auth_choice="${auth_choice:-1}"

            case "${auth_choice}" in
                1)
                    while true; do
                        local input_ek=""
                        printf '  请输入入网密钥 ENROLL_SECRET (输入隐藏，Ctrl+C 取消): ' > /dev/tty
                        IFS= read -rs input_ek < /dev/tty || true
                        printf '\n' > /dev/tty
                        input_ek="$(printf '%s' "${input_ek}" | tr -d '[:space:]')"
                        if [[ -n "${input_ek}" ]] && enroll_deploy_key_via_api "${KEY_DEST}" "${ENROLL_URL}" "${input_ek}" "${NODE_ID_AUTO}"; then
                            unset input_ek
                            AUTH_MODE="ssh"
                            break
                        fi
                        unset input_ek
                        warn "自动注册未成功，请重试（或按 Ctrl+C 改用方式 2/3）。"
                    done
                    ;;
                2)
                    local input_tok=""
                    printf '  请粘贴只读 GitHub PAT (输入隐藏): ' > /dev/tty
                    IFS= read -rs input_tok < /dev/tty || true
                    printf '\n' > /dev/tty
                    input_tok="$(printf '%s' "${input_tok}" | tr -d '[:space:]')"
                    [[ -n "${input_tok}" ]] || die "PAT 不能为空。"
                    printf '%s\n' "${input_tok}" > "${TOKEN_DEST}.tmp"
                    chmod 0600 "${TOKEN_DEST}.tmp"
                    mv -f "${TOKEN_DEST}.tmp" "${TOKEN_DEST}"
                    unset input_tok
                    AUTH_MODE="https"
                    ok "只读 PAT 已保存至 ${TOKEN_DEST} (0600)"
                    ;;
                3)
                    ssh-keygen -t ed25519 -N "" -C "proxy-ops-${NODE_ID_AUTO}-readonly" -f "${KEY_DEST}" < /dev/null >/dev/null
                    chmod 0600 "${KEY_DEST}"
                    chmod 0644 "${KEY_DEST}.pub"
                    printf '\n  %s=== 请添加下方只读 Deploy Key（不要勾选 Allow write access） ===%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" > /dev/tty
                    printf '  GitHub 地址: %shttps://github.com/%s/settings/keys%s\n\n' "${C_CYAN}" "${GH_REPO}" "${C_RESET}" > /dev/tty
                    cat "${KEY_DEST}.pub" > /dev/tty
                    printf '\n' > /dev/tty
                    while true; do
                        printf '  添加完成后按回车继续 (Ctrl+C 取消)... ' > /dev/tty
                        IFS= read -r _ < /dev/tty || true
                        local ssh_test_out=""
                        ssh_test_out="$(ssh -n -i "${KEY_DEST}" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -T git@github.com < /dev/null 2>&1 || true)"
                        if grep -qi 'successfully authenticated' <<< "${ssh_test_out}"; then
                            ok "GitHub SSH Deploy Key 鉴权验证通过！"
                            break
                        fi
                        warn "GitHub SSH 鉴权尚未生效 (${ssh_test_out})，请确认已添加公钥。"
                    done
                    AUTH_MODE="ssh"
                    ;;
                *)
                    die "无效选项: ${auth_choice}"
                    ;;
            esac
        else
            die "未找到本机凭据且当前无交互终端。请任选以下方式之一：
  1) API 自动注册 Deploy Key:
     curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY=\"<你的入网密钥>\" bash
  2) 只读 PAT:
     curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo PROXY_OPS_TOKEN=\"<你的只读PAT>\" bash
  3) 从本机零接触推送:
     ./scripts/onboard-vps.sh root@<VPS_IP>"
        fi
    fi

    # 3. Clone or fast-forward pull /opt/proxy-ops (credentials NEVER written into .git/config)
    step 3 6 "同步私有控制面仓库 ${GH_REPO} -> /opt/proxy-ops"
    local REPO_URL=""
    if [[ "${AUTH_MODE}" == "https" ]]; then
        chmod 0600 "${TOKEN_DEST}"
        REPO_URL="https://github.com/${GH_REPO}.git"
        run_git() {
            GIT_TERMINAL_PROMPT=0 git \
                -c "credential.helper=!f() { printf 'username=x-access-token\npassword=%s\n' \"\$(tr -d '[:space:]' < '${TOKEN_DEST}')\"; }; f" \
                "$@" < /dev/null
        }
    else
        chmod 0600 "${KEY_DEST}"
        REPO_URL="git@github.com:${GH_REPO}.git"
        run_git() {
            GIT_SSH_COMMAND="ssh -i ${KEY_DEST} -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new" \
                git "$@" < /dev/null
        }
    fi

    if [[ -d /opt/proxy-ops/.git ]]; then
        info "更新已有 /opt/proxy-ops (${AUTH_MODE})..."
        git -C /opt/proxy-ops remote set-url origin "${REPO_URL}" < /dev/null
        run_git -C /opt/proxy-ops pull --ff-only
    else
        info "克隆 ${GH_REPO} 到 /opt/proxy-ops (${AUTH_MODE})..."
        rm -rf /opt/proxy-ops
        run_git clone "${REPO_URL}" /opt/proxy-ops
    fi

    chmod +x /opt/proxy-ops/scripts/*.sh /opt/proxy-ops/scripts/*.py
    ok "控制面代码就绪 ($(git -C /opt/proxy-ops rev-parse --short HEAD < /dev/null 2>/dev/null || echo ok))"

    # 4. Run idempotent bootstrap.sh (includes sync-repo + apply-patch + healthcheck --full)
    step 4 6 "执行自动配置、资产自托管、规则编译与健康验收"
    /opt/proxy-ops/scripts/bootstrap.sh "${BOOTSTRAP_ARGS[@]+"${BOOTSTRAP_ARGS[@]}"}" < /dev/null

    # 5. Optional VPS Network & SSH Security Hardening (STRICTLY after bootstrap.sh + healthcheck succeed!)
    step 5 6 "VPS 网络与 SSH 安全加固"
    local HARDEN_SCRIPT="/opt/proxy-ops/scripts/harden.sh"
    local HARDEN_SUMMARY="未启用"
    local HARDEN_ACTIVE=false
    local HARDEN_SSH_UPDATED=false
    local EXISTING_FW_ENABLED=""
    EXISTING_FW_ENABLED="$(read_node_env_value ENABLE_FIREWALL)"

    if [[ "${SKIP_HARDEN}" == true ]]; then
        info "已指定 --skip-harden，跳过安全加固（稍后可运行 sudo proxy-ops harden plan 预览）。"
        HARDEN_SUMMARY="已跳过 (--skip-harden)"
    elif [[ ! -x "${HARDEN_SCRIPT}" ]]; then
        info "当前控制面版本未包含 harden.sh，跳过安全加固。"
        HARDEN_SUMMARY="未包含"
    elif [[ "${EXISTING_FW_ENABLED}" == "true" ]] || "${HARDEN_SCRIPT}" status --quiet < /dev/null >/dev/null 2>&1; then
        if "${HARDEN_SCRIPT}" status --quiet < /dev/null >/dev/null 2>&1; then
            ok "安全加固已启用，执行静默端口对账..."
        else
            info "检测到 ENABLE_FIREWALL=true（规则待同步或存在漂移），执行静默端口对账..."
        fi
        if "${HARDEN_SCRIPT}" reconcile --from-apply < /dev/null; then
            ok "防火墙端口对账完成"
            HARDEN_ACTIVE=true
            HARDEN_SUMMARY="已启用 (已对账)"
        else
            warn "防火墙对账返回非零状态，请运行 sudo proxy-ops harden status 检查。"
            HARDEN_ACTIVE=true
            HARDEN_SUMMARY="已启用 (对账告警)"
        fi
    elif [[ "${NON_INTERACTIVE}" == true ]] || ! has_controlling_tty; then
        if [[ "${HARDEN_FIREWALL_ONLY}" == true ]]; then
            info "非交互模式：启用仅防火墙加固（保留现有 SSH 配置，默认拒绝无关端口）..."
            local h_rc=0
            "${HARDEN_SCRIPT}" apply --non-interactive --firewall-only --from-installer < /dev/null || h_rc=$?
            case "${h_rc}" in
                0)
                    ok "仅防火墙安全加固已生效（代理/伪装站/当前 SSH 端口已自动放行）"
                    HARDEN_ACTIVE=true
                    HARDEN_SUMMARY="已启用 (仅防火墙)"
                    ;;
                10)
                    info "防火墙配置无需变更。"
                    HARDEN_ACTIVE=true
                    HARDEN_SUMMARY="已启用 (无需变更)"
                    ;;
                20)
                    info "防火墙加固已跳过。"
                    HARDEN_SUMMARY="已跳过"
                    ;;
                21)
                    warn "安全加固触发失联自动回滚，网络配置已恢复原状（proxy-ops 代理服务不受影响）。"
                    HARDEN_SUMMARY="已自动回滚"
                    ;;
                *)
                    warn "防火墙加固未完成 (exit=${h_rc})，已跳过以保证 proxy-ops 正常交付；请运行 sudo proxy-ops harden plan 检查。"
                    HARDEN_SUMMARY="未完成 (exit=${h_rc})"
                    ;;
            esac
        else
            info "非交互模式默认跳过安全加固（可传 --harden-firewall-only 启用仅防火墙，或登录后运行 sudo proxy-ops harden plan）。"
            HARDEN_SUMMARY="未启用 (非交互跳过)"
        fi
    else
        # Interactive TTY prompt (default [3] skip to prevent unexpected SSH/cloud-SG lockouts)
        local harden_choice=""
        if [[ "${HARDEN_FIREWALL_ONLY}" == true ]]; then
            harden_choice="2"
        else
            printf '\n  %s请选择 VPS 网络与 SSH 安全加固方案：%s\n\n' "${C_BOLD}" "${C_RESET}" > /dev/tty
            printf '    %s[1]%s 🛡️  完整安全加固：默认拒绝无关端口 + 自动放行代理/伪装站端口 + %s保留 SSH 22 并新增 %s%s\n' \
                "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${HARDEN_SSH_PORT}" "${C_RESET}" > /dev/tty
            printf '        %s(每 IP 限速 10 次/分 + 180 秒失联自动回滚；云安全组请放行 TCP %s)%s\n' \
                "${C_GRAY}" "${HARDEN_SSH_PORT}" "${C_RESET}" > /dev/tty
            printf '    %s[2]%s 🔥 仅启用防火墙（不修改 SSH 配置，自动放行当前 SSH + 代理 + 伪装站端口）\n' \
                "${C_CYAN}${C_BOLD}" "${C_RESET}" > /dev/tty
            printf '    %s[3]%s ⏭️  暂跳过，稍后通过 sudo proxy-ops harden plan 预览再开启 %s(默认)%s\n\n' \
                "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_GREEN}${C_BOLD}" "${C_RESET}" > /dev/tty
            printf '  请选择 [默认 3]: ' > /dev/tty
            IFS= read -r harden_choice < /dev/tty || true
            harden_choice="${harden_choice:-3}"
        fi

        local h_rc=0
        case "${harden_choice}" in
            1)
                "${HARDEN_SCRIPT}" apply --interactive --ssh-port "${HARDEN_SSH_PORT}" --keep-22 --from-installer < /dev/tty || h_rc=$?
                case "${h_rc}" in
                    0)
                        ok "完整安全加固已生效（防火墙已启用；SSH 保留 22 并新增 ${HARDEN_SSH_PORT}，10 次/分限速）"
                        HARDEN_ACTIVE=true
                        HARDEN_SSH_UPDATED=true
                        HARDEN_SUMMARY="已启用 (防火墙 + SSH 22/${HARDEN_SSH_PORT})"
                        ;;
                    10)
                        info "安全加固已处于目标状态。"
                        HARDEN_ACTIVE=true
                        HARDEN_SUMMARY="已启用"
                        ;;
                    20)
                        info "已取消/跳过安全加固，稍后可随时运行 sudo proxy-ops harden plan 预览。"
                        HARDEN_SUMMARY="已跳过"
                        ;;
                    21)
                        warn "安全加固已触发 180 秒失联自动回滚，SSH 与防火墙已恢复至加固前状态（proxy-ops 代理服务不受影响）。"
                        HARDEN_SUMMARY="已自动回滚"
                        ;;
                    *)
                        warn "安全加固未完成 (exit=${h_rc})，已继续完成代理交付；请运行 sudo proxy-ops harden status 查看详情。"
                        HARDEN_SUMMARY="未完成 (exit=${h_rc})"
                        ;;
                esac
                ;;
            2)
                "${HARDEN_SCRIPT}" apply --interactive --firewall-only --from-installer < /dev/tty || h_rc=$?
                case "${h_rc}" in
                    0)
                        ok "仅防火墙安全加固已生效（默认拒绝无关端口，保留现有 SSH 配置）"
                        HARDEN_ACTIVE=true
                        HARDEN_SUMMARY="已启用 (仅防火墙)"
                        ;;
                    10)
                        info "防火墙配置无需变更。"
                        HARDEN_ACTIVE=true
                        HARDEN_SUMMARY="已启用 (仅防火墙)"
                        ;;
                    20)
                        info "已取消/跳过防火墙加固，稍后可随时运行 sudo proxy-ops harden plan 预览。"
                        HARDEN_SUMMARY="已跳过"
                        ;;
                    21)
                        warn "防火墙加固触发自动回滚，网络已恢复原状（proxy-ops 代理服务不受影响）。"
                        HARDEN_SUMMARY="已自动回滚"
                        ;;
                    *)
                        warn "防火墙加固未完成 (exit=${h_rc})，已继续完成代理交付；请运行 sudo proxy-ops harden status 查看详情。"
                        HARDEN_SUMMARY="未完成 (exit=${h_rc})"
                        ;;
                esac
                ;;
            3)
                info "已暂跳过安全加固。随时可运行 sudo proxy-ops harden plan 预览放行端口后再开启。"
                HARDEN_SUMMARY="暂跳过"
                ;;
            *)
                warn "无效选项 '${harden_choice}'，已按默认暂跳过安全加固（稍后可运行 sudo proxy-ops harden plan）。"
                HARDEN_SUMMARY="暂跳过"
                ;;
        esac
    fi

    # 6. Show subscription URLs + summary card
    step 6 6 "输出本地订阅地址与完成汇总"
    if [[ "${SHOW_SUBS}" == true ]]; then
        /usr/local/bin/proxy-ops show-subs < /dev/null
    else
        info "已指定 --no-show-subs，跳过打印订阅链接（可随时运行 sudo proxy-ops show-subs 查看）。"
    fi

    local cfg_fw cfg_ssh_port cfg_keep22
    cfg_fw="$(read_node_env_value ENABLE_FIREWALL)"
    cfg_ssh_port="$(read_node_env_value HARDEN_SSH_PORT)"
    cfg_keep22="$(read_node_env_value HARDEN_SSH_KEEP_22)"
    cfg_ssh_port="${cfg_ssh_port:-${HARDEN_SSH_PORT}}"
    [[ "${cfg_fw}" == "true" ]] && HARDEN_ACTIVE=true

    printf '\n%s╭──────────────────────────────────────────────────────────╮%s\n' "${C_GREEN}" "${C_RESET}"
    printf '%s│%s  %s✓ 全部完成！原订阅链接不变，手机点一次「更新」即可生效%s\n' "${C_GREEN}" "${C_RESET}" "${C_BOLD}${C_GREEN}" "${C_RESET}"
    printf '%s│%s  %s安全加固状态：%s%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${HARDEN_SUMMARY}" "${C_RESET}"
    if [[ "${HARDEN_ACTIVE}" == true ]]; then
        if [[ "${HARDEN_SSH_UPDATED}" == true ]]; then
            printf '%s│%s  %sSSH 端口提示：已保留 22 并新增 %s（建议测试 ssh -p %s <user>@<VPS_IP>）%s\n' \
                "${C_GREEN}" "${C_RESET}" "${C_YELLOW}" "${cfg_ssh_port}" "${cfg_ssh_port}" "${C_RESET}"
        elif [[ "${HARDEN_SUMMARY}" == *"仅防火墙"* ]]; then
            printf '%s│%s  %sSSH 端口提示：保持原 SSH 端口未改动（防火墙已自动放行）%s\n' \
                "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
        elif [[ -f /etc/ssh/sshd_config.d/05-proxy-ops-hardening.conf ]]; then
            if [[ "${cfg_keep22}" == "false" ]]; then
                printf '%s│%s  %sSSH 端口提示：仅开放端口 %s（请使用 ssh -p %s <user>@<VPS_IP>）%s\n' \
                    "${C_GREEN}" "${C_RESET}" "${C_YELLOW}" "${cfg_ssh_port}" "${cfg_ssh_port}" "${C_RESET}"
            else
                printf '%s│%s  %sSSH 端口提示：已保留 22 并新增 %s（建议测试 ssh -p %s <user>@<VPS_IP>）%s\n' \
                    "${C_GREEN}" "${C_RESET}" "${C_YELLOW}" "${cfg_ssh_port}" "${cfg_ssh_port}" "${C_RESET}"
            fi
        else
            printf '%s│%s  %sSSH 端口提示：运行 sudo proxy-ops harden status 查看当前放行端口%s\n' \
                "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
        fi
        printf '%s│%s  %s修改协议/端口：运行 sudo proxy-ops vasma（自动暂停并恢复防火墙）%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    else
        printf '%s│%s  %s安全加固入口：随时运行 sudo proxy-ops harden plan 预览并开启%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    fi
    printf '%s│%s  %s日常管理面板：直接运行 sudo proxy-ops%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s╰──────────────────────────────────────────────────────────╯%s\n\n' "${C_GREEN}" "${C_RESET}"
}

if [[ "${PROXY_OPS_INSTALL_SOURCE_ONLY:-0}" != "1" ]]; then
    main "$@"
fi
