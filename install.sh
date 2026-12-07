#!/usr/bin/env bash
# One-line public VPS bootstrapper for gpu4ai/proxy-ops (zero secrets in this script).
#
# Run directly on any VPS already running mack-a/v2ray-agent (sing-box):
#   # Zero-interaction (reusable read-only Fine-Grained PAT scoped to gpu4ai/proxy-ops):
#   curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh \
#     | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash
#
#   # Interactive guided mode (prompts once for PAT or auto-generates per-VPS Deploy Key):
#   curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh | sudo bash
#
#   # With optional flags:
#   curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh \
#     | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash -s -- --node-label "🇯🇵 东京" --ipv6-mode auto
#
# Entire body is wrapped in main() and invoked on the last line so `curl ... | sudo bash`
# parses the complete script before executing any subprocess (prevents ssh/apt from draining stdin).

set -euo pipefail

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
  --token-file <path>     Read-only PAT file for private proxy-ops repo
  --deploy-key <path>     Read-only SSH Deploy Key file for private proxy-ops repo
  --repo <owner/repo>     Control-plane repo (default: gpu4ai/proxy-ops)
  -h, --help              Show this help

Environment variables:
  PROXY_OPS_TOKEN         Read-only GitHub PAT (saved to /etc/proxy-ops/repo.token chmod 0600)
USAGE
}

log()  { printf '[proxy-ops-install] %s\n' "$*"; }
warn() { printf '[proxy-ops-install] WARN: %s\n' "$*" >&2; }
die()  { printf '[proxy-ops-install] ERROR: %s\n' "$*" >&2; exit 1; }

install_min_tools() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=(git)
    command -v curl >/dev/null 2>&1 || missing+=(curl)
    command -v ssh-keygen >/dev/null 2>&1 || {
        if command -v apt-get >/dev/null 2>&1; then
            missing+=(openssh-client)
        else
            missing+=(openssh-clients)
        fi
    }
    if [[ "${#missing[@]}" -eq 0 ]]; then
        return 0
    fi
    log "Installing prerequisite packages: ${missing[*]}"
    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get update -qq < /dev/null
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}" < /dev/null
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y -q "${missing[@]}" < /dev/null
    elif command -v yum >/dev/null 2>&1; then
        yum install -y -q "${missing[@]}" < /dev/null
    else
        die "No supported package manager found to install: ${missing[*]}"
    fi
}

main() {
    local GH_REPO="${PROXY_OPS_GH_REPO:-gpu4ai/proxy-ops}"
    local TOKEN_FILE_ARG=""
    local DEPLOY_KEY_ARG=""
    local SHOW_SUBS=true
    local -a BOOTSTRAP_ARGS=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --node-id|--node-label|--ipv6-mode)
                BOOTSTRAP_ARGS+=("$1" "$2"); shift 2 ;;
            --upgrade-singbox|--skip-healthcheck)
                BOOTSTRAP_ARGS+=("$1"); shift ;;
            --no-show-subs)
                SHOW_SUBS=false; shift ;;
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

    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        die "Please run as root (e.g. curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh | sudo bash)."
    fi

    command -v systemctl >/dev/null 2>&1 || die "systemd is required."
    [[ -x /etc/v2ray-agent/sing-box/sing-box ]] || die "/etc/v2ray-agent/sing-box/sing-box not found. Install v2ray-agent (sing-box) first."

    # 1. Ensure minimal bootstrap tools exist
    install_min_tools

    # 2. Prepare /etc/proxy-ops (strictly root-only)
    mkdir -p /etc/proxy-ops
    chmod 0700 /etc/proxy-ops

    local TOKEN_DEST="/etc/proxy-ops/repo.token"
    local KEY_DEST="/etc/proxy-ops/deploy_proxy_ops.ed25519"
    local TOKEN_PROVIDED=false

    if [[ -n "${TOKEN_FILE_ARG}" ]]; then
        [[ -s "${TOKEN_FILE_ARG}" ]] || die "Token file not found or empty: ${TOKEN_FILE_ARG}"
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
        [[ -s "${DEPLOY_KEY_ARG}" ]] || die "Deploy key file not found or empty: ${DEPLOY_KEY_ARG}"
        if [[ "$(readlink -f "${DEPLOY_KEY_ARG}")" != "${KEY_DEST}" ]]; then
            cp "${DEPLOY_KEY_ARG}" "${KEY_DEST}.tmp"
            chmod 0600 "${KEY_DEST}.tmp"
            mv -f "${KEY_DEST}.tmp" "${KEY_DEST}"
        fi
        chmod 0600 "${KEY_DEST}"
    fi

    # 3. Determine auth mode (reuse existing creds, or guide interactively via /dev/tty)
    local AUTH_MODE=""
    if [[ -s "${TOKEN_DEST}" && ( "${TOKEN_PROVIDED}" == true || ! -f "${KEY_DEST}" ) ]]; then
        AUTH_MODE="https"
    elif [[ -f "${KEY_DEST}" ]]; then
        AUTH_MODE="ssh"
    elif [[ -s "${TOKEN_DEST}" ]]; then
        AUTH_MODE="https"
    fi

    if [[ -z "${AUTH_MODE}" ]]; then
        if [[ -r /dev/tty && -w /dev/tty ]]; then
            printf '\n[proxy-ops-install] %s is a private repository. Choose one-time read-only auth:\n' "${GH_REPO}" > /dev/tty
            printf '  - Paste a reusable read-only GitHub PAT (input hidden), OR\n' > /dev/tty
            printf '  - Press Enter to auto-generate a per-VPS SSH Deploy Key\n' > /dev/tty
            printf 'Read-only PAT (or Enter for SSH Deploy Key): ' > /dev/tty
            local INPUT_TOK=""
            IFS= read -rs INPUT_TOK < /dev/tty || true
            printf '\n' > /dev/tty
            INPUT_TOK="$(printf '%s' "${INPUT_TOK:-}" | tr -d '[:space:]')"
            if [[ -n "${INPUT_TOK}" ]]; then
                printf '%s\n' "${INPUT_TOK}" > "${TOKEN_DEST}.tmp"
                chmod 0600 "${TOKEN_DEST}.tmp"
                mv -f "${TOKEN_DEST}.tmp" "${TOKEN_DEST}"
                unset INPUT_TOK
                AUTH_MODE="https"
            else
                ssh-keygen -t ed25519 -N "" -C "proxy-ops-$(hostname -s 2>/dev/null || echo node)-readonly" -f "${KEY_DEST}" < /dev/null >/dev/null
                chmod 0600 "${KEY_DEST}"
                chmod 0644 "${KEY_DEST}.pub"
                printf '\n=== Add this READ-ONLY Deploy Key (do NOT check "Allow write access") ===\n' > /dev/tty
                printf 'URL: https://github.com/%s/settings/keys\n\n' "${GH_REPO}" > /dev/tty
                cat "${KEY_DEST}.pub" > /dev/tty
                printf '\n' > /dev/tty
                while true; do
                    printf 'Press Enter after adding the key on GitHub (Ctrl+C to abort)... ' > /dev/tty
                    IFS= read -r _ < /dev/tty || true
                    local SSH_TEST_OUT=""
                    SSH_TEST_OUT="$(ssh -n -i "${KEY_DEST}" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -T git@github.com < /dev/null 2>&1 || true)"
                    if printf '%s' "${SSH_TEST_OUT}" | grep -qi 'successfully authenticated'; then
                        log "GitHub SSH Deploy Key authentication verified."
                        break
                    fi
                    warn "GitHub SSH auth not ready yet (${SSH_TEST_OUT}). Double-check the key was added to https://github.com/${GH_REPO}/settings/keys."
                done
                AUTH_MODE="ssh"
            fi
        else
            die "No read-only credentials found in /etc/proxy-ops/ and no interactive TTY available.
Pass a reusable read-only PAT:
  curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh | sudo PROXY_OPS_TOKEN=\"<YOUR_READONLY_PAT>\" bash
Or run zero-touch onboarding from your workstation:
  ./scripts/onboard-vps.sh root@<VPS_IP>"
        fi
    fi

    # 4. Clone or fast-forward pull /opt/proxy-ops (credentials NEVER written into .git/config)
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
        log "Updating existing /opt/proxy-ops via ${AUTH_MODE}..."
        git -C /opt/proxy-ops remote set-url origin "${REPO_URL}" < /dev/null
        run_git -C /opt/proxy-ops pull --ff-only
    else
        log "Cloning ${GH_REPO} into /opt/proxy-ops via ${AUTH_MODE}..."
        rm -rf /opt/proxy-ops
        run_git clone "${REPO_URL}" /opt/proxy-ops
    fi

    chmod +x /opt/proxy-ops/scripts/*.sh /opt/proxy-ops/scripts/*.py

    # 5. Run idempotent bootstrap.sh (auto-detects domain/port/IPv6, installs assets, applies fixes, enables self-healing)
    log "Running /opt/proxy-ops/scripts/bootstrap.sh..."
    /opt/proxy-ops/scripts/bootstrap.sh "${BOOTSTRAP_ARGS[@]+"${BOOTSTRAP_ARGS[@]}"}" < /dev/null

    if [[ "${SHOW_SUBS}" == true ]]; then
        log "Local subscription URLs:"
        /usr/local/bin/proxy-ops show-subs < /dev/null
    fi

    log "All done! Refresh your client subscription URL (URL did not change)."
}

main "$@"
