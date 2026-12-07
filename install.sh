#!/usr/bin/env bash
# One-line public VPS bootstrapper for gpu4ai/proxy-ops (zero secrets in this script).
#
# Run directly on any VPS already running mack-a/v2ray-agent (sing-box):
#   # Default (Recommended — Interactive friendly wizard, zero secrets in shell history):
#   curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash
#
#   # Non-interactive automation options:
#   curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY="<YOUR_ENROLL_SECRET>" bash
#   curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash
#
# Entire body is wrapped in main() and invoked on the last line so `curl ... | sudo bash`
# parses the complete script before executing any subprocess (prevents ssh/apt from draining stdin).

set -euo pipefail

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
Usage: install.sh [options]

Options:
  --node-id <id>          Node ID override (default: auto-detected)
  --node-label <label>    Display label (e.g. "🇯🇵 东京")
  --ipv6-mode <mode>      auto | ipv4_only | dual_stack (default: auto)
  --upgrade-singbox       Upgrade sing-box to pinned version in versions.lock
  --skip-healthcheck      Skip final full healthcheck
  --no-show-subs          Do not print subscription URLs at the end
  --non-interactive       Disable interactive prompts (for automation/CI)
  --enroll-url <url>      Auto-enroll Deploy Key API endpoint (default: https://sh.gpu4.ai/proxy-ops/enroll)
  --token-file <path>     Read-only PAT file for private proxy-ops repo
  --deploy-key <path>     Read-only SSH Deploy Key file for private proxy-ops repo
  --repo <owner/repo>     Control-plane repo (default: gpu4ai/proxy-ops)
  -h, --help              Show this help

Environment variables:
  ENROLL_KEY              One-time enrollment secret for API Deploy Key auto-registration (never saved to disk)
  PROXY_OPS_TOKEN         Read-only GitHub PAT (saved to /etc/proxy-ops/repo.token chmod 0600)
USAGE
}

banner() {
    printf '\n%s╭──────────────────────────────────────────────────────────╮%s\n' "${C_CYAN}" "${C_RESET}"
    printf '%s│%s  %s⚡ gpu4ai / proxy-ops 一键节点安装与优化引导%s\n' "${C_CYAN}" "${C_RESET}" "${C_BOLD}${C_WHITE}" "${C_RESET}"
    printf '%s│%s  %s自动注册只读密钥 · Google Play / AI 修复 · ClashMeta 自托管%s\n' "${C_CYAN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s╰──────────────────────────────────────────────────────────╯%s\n' "${C_CYAN}" "${C_RESET}"
}

step() { printf '\n%s[%s/%s]%s %s%s%s\n' "${C_CYAN}${C_BOLD}" "$1" "$2" "${C_RESET}" "${C_BOLD}" "$3" "${C_RESET}"; }
ok()   { printf '  %s✓%s %s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "$*"; }
info() { printf '  %s→%s %s\n' "${C_CYAN}" "${C_RESET}" "$*"; }
warn() { printf '  %s⚠%s %s%s%s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
die()  { printf '  %s✗%s %s%s%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "${C_RED}" "$*" "${C_RESET}" >&2; exit 1; }

install_min_tools() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=(git)
    command -v curl >/dev/null 2>&1 || missing+=(curl)
    command -v python3 >/dev/null 2>&1 || missing+=(python3)
    command -v ssh-keygen >/dev/null 2>&1 || {
        if command -v apt-get >/dev/null 2>&1; then
            missing+=(openssh-client)
        else
            missing+=(openssh-clients)
        fi
    }
    if [[ "${#missing[@]}" -eq 0 ]]; then
        ok "基础工具就绪 (git / curl / python3 / ssh-keygen)"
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

detect_enroll_node_id() {
    local arg_id="$1"
    if [[ -n "${arg_id}" ]]; then
        printf '%s' "${arg_id}"
        return 0
    fi
    local h
    h="$(hostname -s 2>/dev/null || echo "")"
    if [[ -n "${h}" && ! "${h}" =~ ^(localhost|ubuntu|debian|centos|rocky|alma|vps|server)$ ]]; then
        printf '%s' "${h}"
        return 0
    fi
    if [[ -f /etc/nginx/conf.d/subscribe.conf ]]; then
        local dom
        dom="$(awk '/server_name[[:space:]]+/ { sub(/;.*/, "", $2); print $2; exit }' /etc/nginx/conf.d/subscribe.conf 2>/dev/null || true)"
        if [[ -n "${dom}" ]]; then
            printf '%s' "${dom%%.*}"
            return 0
        fi
    fi
    printf '%s' "${h:-node}"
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
    payload="$(python3 -c 'import json,sys; print(json.dumps({"public_key": sys.argv[1], "node_id": sys.argv[2]}))' "${pub_key}" "${node_id}")"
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
        summary="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(f"status={d.get(\"status\")} id={d.get(\"id\")} title={d.get(\"title\")} read_only={d.get(\"read_only\")}")' "${body}" 2>/dev/null || echo "${body}")"
        ok "GitHub API 自动注册只读 Deploy Key 成功 (${summary})"
        return 0
    fi

    warn "API 自动注册返回 HTTP ${http_code}: ${body}"
    return 1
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
    local -a BOOTSTRAP_ARGS=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --node-id)
                NODE_ID_HINT="$2"; BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --node-label)
                NODE_LABEL_HINT="$2"; BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --ipv6-mode)
                BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --upgrade-singbox|--skip-healthcheck)
                BOOTSTRAP_ARGS+=("$1"); shift ;;
            --no-show-subs)
                SHOW_SUBS=false; shift ;;
            --non-interactive)
                NON_INTERACTIVE=true; shift ;;
            --enroll-url)
                ENROLL_URL="$2"; shift 2 ;;
            --token-file)
                TOKEN_FILE_ARG="$2"; shift 2 ;;
            --deploy-key)
                DEPLOY_KEY_ARG="$2"; shift 2 ;;
            --repo)
                GH_REPO="$2"; shift 2 ;;
            -h|--help)
                usage; exit 0 ;;
            *)
                die "Unknown argument: $1 (use --help)" ;;
        esac
    done

    banner

    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        die "请使用 root / sudo 运行，例如: curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash"
    fi

    step 1 5 "检查系统环境与 v2ray-agent (sing-box)"
    command -v systemctl >/dev/null 2>&1 || die "需要 systemd 环境。"
    [[ -x /etc/v2ray-agent/sing-box/sing-box ]] || die "未检测到 /etc/v2ray-agent/sing-box/sing-box，请先安装 v2ray-agent (sing-box)。"
    local sb_ver
    sb_ver="$(/etc/v2ray-agent/sing-box/sing-box version 2>/dev/null | awk '/sing-box version/ {print $3; exit}' || echo unknown)"
    ok "已检测到 v2ray-agent sing-box (v${sb_ver})"
    install_min_tools

    # 2. Prepare /etc/proxy-ops (strictly root-only)
    step 2 5 "配置私有仓库只读凭据 (${GH_REPO})"
    mkdir -p /etc/proxy-ops
    chmod 0700 /etc/proxy-ops

    local TOKEN_DEST="/etc/proxy-ops/repo.token"
    local KEY_DEST="/etc/proxy-ops/deploy_proxy_ops.ed25519"
    local TOKEN_PROVIDED=false
    local AUTH_MODE=""
    local NODE_ID_AUTO
    NODE_ID_AUTO="$(detect_enroll_node_id "${NODE_ID_HINT}")"

    # Interactive node naming on brand-new VPS (Enter immediately accepts defaults)
    if [[ "${NON_INTERACTIVE}" != true && ! -f /etc/proxy-ops/node.env && -z "${NODE_ID_HINT}" && -z "${NODE_LABEL_HINT}" && -z "${ENROLL_KEY:-}" && -z "${PROXY_OPS_TOKEN:-}" && -r /dev/tty && -w /dev/tty ]]; then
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
        if [[ "${NON_INTERACTIVE}" != true && -r /dev/tty && -w /dev/tty ]]; then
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
                        if printf '%s' "${ssh_test_out}" | grep -qi 'successfully authenticated'; then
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
    step 3 5 "同步私有控制面仓库 ${GH_REPO} -> /opt/proxy-ops"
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
    ok "控制面代码就绪 ($(git -C /opt/proxy-ops rev-parse --short HEAD 2>/dev/null || echo ok))"

    # 4. Run idempotent bootstrap.sh
    step 4 5 "执行自动配置、资产自托管、规则编译与自愈服务启用"
    /opt/proxy-ops/scripts/bootstrap.sh "${BOOTSTRAP_ARGS[@]+"${BOOTSTRAP_ARGS[@]}"}" < /dev/null

    # 5. Show subscription URLs
    if [[ "${SHOW_SUBS}" == true ]]; then
        step 5 5 "输出本地订阅地址"
        /usr/local/bin/proxy-ops show-subs < /dev/null
    fi

    printf '\n%s╭──────────────────────────────────────────────────────────╮%s\n' "${C_GREEN}" "${C_RESET}"
    printf '%s│%s  %s✓ 全部完成！原订阅链接不变，手机点一次「更新」即可生效%s\n' "${C_GREEN}" "${C_RESET}" "${C_BOLD}${C_GREEN}" "${C_RESET}"
    printf '%s│%s  %s日常管理：直接运行 sudo proxy-ops 打开交互式控制面板%s\n' "${C_GREEN}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '%s╰──────────────────────────────────────────────────────────╯%s\n\n' "${C_GREEN}" "${C_RESET}"
}

main "$@"
