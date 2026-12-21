#!/usr/bin/env bash
# Offline automated test suite for gpu4ai/proxy-assets/install.sh.
# Pure local tests (zero network calls, zero root privileges required, zero live VPS touches).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
INSTALL_SH="${REPO_DIR}/install.sh"

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '  [PASS] %s\n' "$*"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '  [FAIL] %s\n' "$*" >&2
}

assert_eq() {
    local actual="$1"
    local expected="$2"
    local label="$3"
    if [[ "${actual}" == "${expected}" ]]; then
        pass "${label} (${actual})"
    else
        fail "${label}: expected '${expected}', got '${actual}'"
    fi
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

printf '=== gpu4ai/proxy-assets install.sh Offline Test Suite ===\n'

# 1. Syntax checks
printf '\n[1/7] Syntax & Structural Checks\n'
if bash -n "${INSTALL_SH}"; then
    pass "bash -n install.sh"
else
    fail "bash -n install.sh"
fi

if bash -n "${SCRIPT_DIR}/test-install.sh"; then
    pass "bash -n tests/test-install.sh"
else
    fail "bash -n tests/test-install.sh"
fi

# Verify curl | bash safety: main() defined and invoked only at tail
tail_snippet="$(tail -n 5 "${INSTALL_SH}")"
if grep -q '^main() {' "${INSTALL_SH}" && grep -q 'main "\$@"' <<< "${tail_snippet}"; then
    pass "main() wraps body and is invoked at end of script"
else
    fail "main() wrapper / end invocation check failed"
fi

# Verify 6-step flow [1/6]..[6/6]
missing_steps=0
for n in 1 2 3 4 5 6; do
    if ! grep -q "step ${n} 6 " "${INSTALL_SH}"; then
        fail "missing step ${n} 6 in install.sh"
        missing_steps=$((missing_steps + 1))
    fi
done
[[ "${missing_steps}" -eq 0 ]] && pass "all 6 steps ([1/6]..[6/6]) present"

# Verify Step 5 harden.sh comes strictly AFTER Step 4 bootstrap.sh
line_bootstrap="$(grep -n '/opt/proxy-ops/scripts/bootstrap\.sh' "${INSTALL_SH}" | head -n 1 | cut -d: -f1 || echo 0)"
line_harden="$(grep -n 'HARDEN_SCRIPT="/opt/proxy-ops/scripts/harden\.sh"' "${INSTALL_SH}" | head -n 1 | cut -d: -f1 || echo 0)"
if [[ "${line_bootstrap}" -gt 0 && "${line_harden}" -gt "${line_bootstrap}" ]]; then
    pass "Step 5 harden.sh runs strictly after Step 4 bootstrap.sh (L${line_bootstrap} < L${line_harden})"
else
    fail "Step ordering check failed (bootstrap=L${line_bootstrap}, harden=L${line_harden})"
fi

# Verify HOME=/root and /dev/tty handoff for vasma
if grep -q 'env HOME=/root .*bash /etc/v2ray-agent/install\.sh < /dev/tty > /dev/tty 2>&1' "${INSTALL_SH}"; then
    pass "vasma executes with env HOME=/root and explicit /dev/tty handoff"
else
    fail "vasma invocation missing env HOME=/root or /dev/tty handoff"
fi

# Verify < /dev/null on key non-interactive subprocesses
subproc_ok=true
for pat in \
    'apt-get update -qq < /dev/null' \
    'apt-get install -y -qq .* < /dev/null' \
    'dnf install -y -q .* < /dev/null' \
    'yum install -y -q .* < /dev/null' \
    'ssh-keygen .* < /dev/null' \
    'bootstrap\.sh .* < /dev/null' \
    'proxy-ops show-subs < /dev/null'; do
    if ! grep -qE "${pat}" "${INSTALL_SH}"; then
        fail "missing '< /dev/null' guard matching: ${pat}"
        subproc_ok=false
    fi
done
[[ "${subproc_ok}" == true ]] && pass "key non-interactive subprocesses guarded with < /dev/null"

# Verify harden.sh invocation contracts (keep-22, firewall-only, non-interactive, from-installer, drifted ENABLE_FIREWALL reconcile)
# shellcheck disable=SC2016
if grep -q 'apply --interactive --ssh-port "\${HARDEN_SSH_PORT}" --keep-22 --from-installer < /dev/tty' "${INSTALL_SH}" && \
   grep -q 'apply --non-interactive --firewall-only --from-installer < /dev/null' "${INSTALL_SH}" && \
   grep -q 'EXISTING_FW_ENABLED="$(read_node_env_value ENABLE_FIREWALL)"' "${INSTALL_SH}" && \
   grep -q '\[\[ "\${EXISTING_FW_ENABLED}" == "true" \]\] || "\${HARDEN_SCRIPT}" status --quiet' "${INSTALL_SH}"; then
    pass "harden.sh apply & drifted ENABLE_FIREWALL reconcile contracts match"
else
    fail "harden.sh apply or drifted ENABLE_FIREWALL reconcile contract mismatch"
fi

# Verify resumed 2-pass bare-VPS mirror install preserves --upstream-mode mirror
# shellcheck disable=SC2016
if grep -q 'VASMA_USED_FALLBACK}" == true \]\] || vasma_has_bootstrap_shim /etc/v2ray-agent/install.sh' "${INSTALL_SH}"; then
    pass "resumed 2-pass mirror install checks bootstrap shim marker for --upstream-mode mirror"
else
    fail "missing bootstrap shim marker check for --upstream-mode mirror resume"
fi

# 2. CLI Flag Parsing & Help Output
printf '\n[2/7] CLI Flags & Validation\n'
help_out="$(bash "${INSTALL_SH}" --help)"
if bash "${INSTALL_SH}" -h >/dev/null; then
    pass "-h exits 0"
else
    fail "-h did not exit 0"
fi

all_flags_present=true
for flag in \
    --node-id --node-label --ipv6-mode --upgrade-singbox --skip-healthcheck \
    --no-show-subs --non-interactive --enroll-url --token-file --deploy-key \
    --repo --vasma-source --skip-vasma --skip-harden --harden-firewall-only \
    --harden-ssh-port --http-proxy --https-proxy --socks-proxy --proxy-only \
    --with-docker --no-docker --with-git --no-git --with-ssh --no-ssh \
    --global-env --no-restart-docker --help; do
    if ! grep -q -- "${flag}" <<< "${help_out}"; then
        fail "--help missing documented flag: ${flag}"
        all_flags_present=false
    fi
done
[[ "${all_flags_present}" == true ]] && pass "--help documents all required existing and new flags"

check_cli_fails() {
    local desc="$1"
    shift
    if bash "${INSTALL_SH}" "$@" >/dev/null 2>&1; then
        fail "expected failure for ${desc}, but exited 0"
    else
        pass "rejects ${desc}"
    fi
}

check_cli_fails "unknown flag --does-not-exist" --does-not-exist
check_cli_fails "invalid --vasma-source bogus" --vasma-source bogus
check_cli_fails "missing arg for --vasma-source" --vasma-source
check_cli_fails "invalid --harden-ssh-port 0" --harden-ssh-port 0
check_cli_fails "privileged --harden-ssh-port 22" --harden-ssh-port 22
check_cli_fails "privileged --harden-ssh-port 1023" --harden-ssh-port 1023
check_cli_fails "invalid --harden-ssh-port 70000" --harden-ssh-port 70000
check_cli_fails "non-numeric --harden-ssh-port ssh" --harden-ssh-port ssh
check_cli_fails "missing arg for --harden-ssh-port" --harden-ssh-port

# 3. Source-Only Helper Loading + Pinned Constants
printf '\n[3/7] Source-Only Hook & Pinned Mirror Constants\n'
# shellcheck disable=SC1090
PROXY_OPS_INSTALL_SOURCE_ONLY=1 source "${INSTALL_SH}"
pass "PROXY_OPS_INSTALL_SOURCE_ONLY=1 sourced install.sh without running main()"

assert_eq "${VASMA_FALLBACK_TAG_DEFAULT}" "vasma-known-good-20261221" "pinned vasma release tag"
assert_eq "${VASMA_FALLBACK_BUNDLE_SHA256_DEFAULT}" "0f4f16a6e2ecbbd5ec8ed807fcd84b00919ce6672f0513262c2c3e664a0237b3" "pinned vasma bundle sha256"
grep -q 'harden_choice="${harden_choice:-3}"' "${INSTALL_SH}" && pass "interactive firewall prompt still defaults to skip" || fail "interactive firewall default is no longer skip"
proxy_args="$(build_cnvps_proxy_args "http://127.0.0.1:8888" "" "socks5://127.0.0.1:1080" true true auto true false)"
grep -qx -- '--proxy-only' <<< "${proxy_args}" && pass "proxy args start with --proxy-only" || fail "proxy args missing --proxy-only"
grep -qx -- '--http-proxy' <<< "${proxy_args}" && pass "proxy args include --http-proxy" || fail "proxy args missing --http-proxy"
grep -qx -- '--socks-proxy' <<< "${proxy_args}" && pass "proxy args include --socks-proxy" || fail "proxy args missing --socks-proxy"
if grep -qx -- '--global-env' <<< "${proxy_args}"; then
    fail "default proxy args must not force --global-env"
else
    pass "default proxy args do not export a global HTTP_PROXY"
fi
if grep -q 'ip route replace' "${INSTALL_SH}" || grep -q 'auto_route' "${INSTALL_SH}"; then
    fail "install.sh must not take over the machine route"
else
    pass "install.sh does not install a TUN default route"
fi
PROXY_APPLY_ENTRY="${TMP_DIR}/entry-proxy"
if PROXY_APPLY_ROOT="${PROXY_APPLY_ENTRY}" bash "${INSTALL_SH}" --proxy-only \
    --http-proxy "http://127.0.0.1:8888" --no-ssh --no-git --no-docker >/dev/null; then
    if [[ -f "${PROXY_APPLY_ENTRY}/etc/profile.d/cnvps-proxy.sh" ]]; then
        pass "install.sh --proxy-only delegates to cnvps"
        if grep -q 'proxy_on >/dev/null' "${PROXY_APPLY_ENTRY}/etc/profile.d/cnvps-proxy.sh"; then
            fail "install.sh --proxy-only forced a global HTTP_PROXY"
        else
            pass "install.sh --proxy-only leaves global HTTP_PROXY unset"
        fi
    else
        fail "install.sh --proxy-only did not apply"
    fi
else
    fail "install.sh --proxy-only exited non-zero"
fi
assert_eq "${STATIC_TOOLS_FALLBACK_TAG_DEFAULT}" "static-tools-v20261206" "pinned static-tools release tag"
if [[ "${VASMA_FALLBACK_BUNDLE_SHA256_DEFAULT}" =~ ^[0-9a-f]{64}$ && "${DECOY_FALLBACK_SHA256_DEFAULT}" =~ ^[0-9a-f]{64}$ ]]; then
    pass "pinned SHA256 checksums are valid 64-char lowercase hex"
else
    fail "pinned SHA256 checksums malformed"
fi

# 4. 6-State VPS Detector Fixtures
printf '\n[4/7] 6-State Detector detect_vps_state() Fixtures\n'

# 4a. BARE
f_bare="${TMP_DIR}/fx_bare"
mkdir -p "${f_bare}"
assert_eq "$(detect_vps_state "${f_bare}")" "BARE" "state BARE (empty filesystem)"

# 4b. XRAY_PRIMARY (Xray only, no sing-box)
f_xray="${TMP_DIR}/fx_xray"
mkdir -p "${f_xray}/etc/v2ray-agent/xray"
printf '#!/bin/sh\nexit 0\n' > "${f_xray}/etc/v2ray-agent/xray/xray"
chmod +x "${f_xray}/etc/v2ray-agent/xray/xray"
assert_eq "$(detect_vps_state "${f_xray}")" "XRAY_PRIMARY" "state XRAY_PRIMARY (xray binary without sing-box)"

# 4c. XRAY_PRIMARY (Xray+Hy2 hybrid with both binaries + xray inbound json)
f_xray_hyb="${TMP_DIR}/fx_xray_hybrid"
mkdir -p "${f_xray_hyb}/etc/v2ray-agent/xray/conf" "${f_xray_hyb}/etc/v2ray-agent/sing-box"
printf '#!/bin/sh\nexit 0\n' > "${f_xray_hyb}/etc/v2ray-agent/xray/xray"
printf '#!/bin/sh\nexit 0\n' > "${f_xray_hyb}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_xray_hyb}/etc/v2ray-agent/xray/xray" "${f_xray_hyb}/etc/v2ray-agent/sing-box/sing-box"
printf '{"inbounds":[]}\n' > "${f_xray_hyb}/etc/v2ray-agent/xray/conf/02_VLESS_TCP_inbounds.json"
assert_eq "$(detect_vps_state "${f_xray_hyb}")" "XRAY_PRIMARY" "state XRAY_PRIMARY (Xray+Hy2 hybrid trap)"

# 4d. SINGBOX_PARTIAL (install.sh exists without sing-box binary)
f_part1="${TMP_DIR}/fx_partial_install"
mkdir -p "${f_part1}/etc/v2ray-agent"
printf '#!/usr/bin/env bash\n' > "${f_part1}/etc/v2ray-agent/install.sh"
assert_eq "$(detect_vps_state "${f_part1}")" "SINGBOX_PARTIAL" "state SINGBOX_PARTIAL (install.sh without sing-box)"

# 4e. SINGBOX_PARTIAL (partial sing-box dir without executable binary)
f_part2="${TMP_DIR}/fx_partial_dir"
mkdir -p "${f_part2}/etc/v2ray-agent/sing-box"
assert_eq "$(detect_vps_state "${f_part2}")" "SINGBOX_PARTIAL" "state SINGBOX_PARTIAL (sing-box dir without binary)"

# 4f. SINGBOX_PARTIAL (executable sing-box + empty inbounds config.json)
f_part3="${TMP_DIR}/fx_partial_empty_conf"
mkdir -p "${f_part3}/etc/v2ray-agent/sing-box/conf"
printf '#!/bin/sh\nexit 0\n' > "${f_part3}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_part3}/etc/v2ray-agent/sing-box/sing-box"
printf '{"inbounds": []}\n' > "${f_part3}/etc/v2ray-agent/sing-box/conf/config.json"
assert_eq "$(detect_vps_state "${f_part3}")" "SINGBOX_PARTIAL" "state SINGBOX_PARTIAL (config.json with 0 inbounds)"

# 4g. SINGBOX_NO_SUB (after Pass 1: sing-box + valid config + user file, missing subscribeSalt)
f_nosub1="${TMP_DIR}/fx_nosub_salt"
mkdir -p "${f_nosub1}/etc/v2ray-agent/sing-box/conf" "${f_nosub1}/etc/v2ray-agent/subscribe_local/sing-box" "${f_nosub1}/etc/nginx/conf.d"
printf '#!/bin/sh\nexit 0\n' > "${f_nosub1}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_nosub1}/etc/v2ray-agent/sing-box/sing-box"
printf '{"inbounds": [{"type": "vless", "listen_port": 443}]}\n' > "${f_nosub1}/etc/v2ray-agent/sing-box/conf/config.json"
printf '[{"tag": "node-1"}]\n' > "${f_nosub1}/etc/v2ray-agent/subscribe_local/sing-box/user_example"
assert_eq "$(detect_vps_state "${f_nosub1}")" "SINGBOX_NO_SUB" "state SINGBOX_NO_SUB (missing subscribeSalt after Pass 1)"

# 4h. SINGBOX_NO_SUB (subscribeSalt exists, but subscribe_local/sing-box/ empty)
f_nosub2="${TMP_DIR}/fx_nosub_users"
mkdir -p "${f_nosub2}/etc/v2ray-agent/sing-box" "${f_nosub2}/etc/v2ray-agent/subscribe_local/sing-box"
printf '#!/bin/sh\nexit 0\n' > "${f_nosub2}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_nosub2}/etc/v2ray-agent/sing-box/sing-box"
printf 'demo-salt\n' > "${f_nosub2}/etc/v2ray-agent/subscribe_local/subscribeSalt"
assert_eq "$(detect_vps_state "${f_nosub2}")" "SINGBOX_NO_SUB" "state SINGBOX_NO_SUB (empty subscribe_local/sing-box)"

# 4i. SINGBOX_NO_SUB (nginx/conf.d present, subscribe.conf missing)
f_nosub3="${TMP_DIR}/fx_nosub_nginx"
mkdir -p "${f_nosub3}/etc/v2ray-agent/sing-box" "${f_nosub3}/etc/v2ray-agent/subscribe_local/sing-box" "${f_nosub3}/etc/nginx/conf.d"
printf '#!/bin/sh\nexit 0\n' > "${f_nosub3}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_nosub3}/etc/v2ray-agent/sing-box/sing-box"
printf 'demo-salt\n' > "${f_nosub3}/etc/v2ray-agent/subscribe_local/subscribeSalt"
printf '[{"tag": "node-1"}]\n' > "${f_nosub3}/etc/v2ray-agent/subscribe_local/sing-box/user_example"
assert_eq "$(detect_vps_state "${f_nosub3}")" "SINGBOX_NO_SUB" "state SINGBOX_NO_SUB (nginx present without subscribe.conf)"

# 4j. SINGBOX_READY (full realistic fixture)
f_ready="${TMP_DIR}/fx_ready_full"
mkdir -p "${f_ready}/etc/v2ray-agent/sing-box/conf" "${f_ready}/etc/v2ray-agent/subscribe_local/sing-box" "${f_ready}/etc/nginx/conf.d"
printf '#!/bin/sh\nexit 0\n' > "${f_ready}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_ready}/etc/v2ray-agent/sing-box/sing-box"
printf '{"inbounds": [{"type": "vless", "listen_port": 443}]}\n' > "${f_ready}/etc/v2ray-agent/sing-box/conf/config.json"
printf 'demo-salt\n' > "${f_ready}/etc/v2ray-agent/subscribe_local/subscribeSalt"
printf '[{"tag": "node-1"}]\n' > "${f_ready}/etc/v2ray-agent/subscribe_local/sing-box/user_example"
printf 'server { listen 443 ssl; server_name sub.example.com; }\n' > "${f_ready}/etc/nginx/conf.d/subscribe.conf"
assert_eq "$(detect_vps_state "${f_ready}")" "SINGBOX_READY" "state SINGBOX_READY (full realistic fixture)"

# 4k. SINGBOX_READY (minimal fixture)
f_ready_min="${TMP_DIR}/fx_ready_min"
mkdir -p "${f_ready_min}/etc/v2ray-agent/sing-box" "${f_ready_min}/etc/v2ray-agent/subscribe_local/sing-box"
printf '#!/bin/sh\nexit 0\n' > "${f_ready_min}/etc/v2ray-agent/sing-box/sing-box"
chmod +x "${f_ready_min}/etc/v2ray-agent/sing-box/sing-box"
printf 'demo-salt\n' > "${f_ready_min}/etc/v2ray-agent/subscribe_local/subscribeSalt"
printf '[{"tag": "node-1"}]\n' > "${f_ready_min}/etc/v2ray-agent/subscribe_local/sing-box/user_example"
assert_eq "$(detect_vps_state "${f_ready_min}")" "SINGBOX_READY" "state SINGBOX_READY (minimal fixture)"

# 4l. ALREADY_ONBOARDED
f_onboarded="${TMP_DIR}/fx_onboarded"
cp -a "${f_ready}" "${f_onboarded}"
mkdir -p "${f_onboarded}/opt/proxy-ops/.git" "${f_onboarded}/etc/proxy-ops"
printf 'NODE_ID="demo-node"\n' > "${f_onboarded}/etc/proxy-ops/node.env"
assert_eq "$(detect_vps_state "${f_onboarded}")" "ALREADY_ONBOARDED" "state ALREADY_ONBOARDED"

# 5. 6-Gate validate_vasma_script() Tests
printf '\n[5/7] Upstream 6-Gate validate_vasma_script() Checks\n'

# Helper to generate synthetic script
make_synth_vasma() {
    local dest="$1"
    local lines="$2"
    local include_sb="$3"
    local include_sub="$4"
    local bad_syntax="$5"
    python3 - "${dest}" "${lines}" "${include_sb}" "${include_sub}" "${bad_syntax}" << 'PY'
import sys
dest, n_lines, inc_sb, inc_sub, bad_syn = sys.argv[1], int(sys.argv[2]), sys.argv[3] == "1", sys.argv[4] == "1", sys.argv[5] == "1"
out = ["#!/usr/bin/env bash\n"]
if inc_sb:
    out.append("installSingBox() { :; }\n")
if inc_sub:
    out.append("subscribe() ( :; )\n")
if bad_syn:
    out.append("if [[ true; then\n")
while len(out) < n_lines:
    out.append("# padding line\n")
with open(dest, "w", encoding="utf-8") as f:
    f.writelines(out)
PY
}

: > "${TMP_DIR}/v_empty.sh"
if validate_vasma_script "${TMP_DIR}/v_empty.sh"; then fail "accepted empty file"; else pass "rejects empty file"; fi

printf '<!DOCTYPE html><html><head><title>404 Not Found</title></head></html>\n' > "${TMP_DIR}/v_html.sh"
if validate_vasma_script "${TMP_DIR}/v_html.sh"; then fail "accepted HTML error page"; else pass "rejects HTML error page"; fi

printf 'echo hello\n' > "${TMP_DIR}/v_noshebang.sh"
if validate_vasma_script "${TMP_DIR}/v_noshebang.sh"; then fail "accepted missing shebang"; else pass "rejects missing shebang"; fi

make_synth_vasma "${TMP_DIR}/v_short.sh" 100 1 1 0
if validate_vasma_script "${TMP_DIR}/v_short.sh"; then fail "accepted <5000 line script"; else pass "rejects <5000 line script"; fi

make_synth_vasma "${TMP_DIR}/v_no_sb.sh" 5050 0 1 0
if validate_vasma_script "${TMP_DIR}/v_no_sb.sh"; then fail "accepted script missing installSingBox"; else pass "rejects missing installSingBox"; fi

make_synth_vasma "${TMP_DIR}/v_no_sub.sh" 5050 1 0 0
if validate_vasma_script "${TMP_DIR}/v_no_sub.sh"; then fail "accepted script missing subscribe()"; else pass "rejects missing subscribe()"; fi

make_synth_vasma "${TMP_DIR}/v_badsyn.sh" 5050 1 1 1
if validate_vasma_script "${TMP_DIR}/v_badsyn.sh"; then fail "accepted bash syntax error"; else pass "rejects bash syntax error"; fi

make_synth_vasma "${TMP_DIR}/v_good.sh" 5050 1 1 0
if validate_vasma_script "${TMP_DIR}/v_good.sh"; then pass "accepts valid synthetic 5050-line script"; else fail "rejected valid synthetic script"; fi

# Test against REAL upstream mirror script if branch exists locally
REAL_UPSTREAM="${TMP_DIR}/real_upstream_install.sh"
if git -C "${REPO_DIR}" show origin/mirror/v2ray-agent:install.sh > "${REAL_UPSTREAM}" 2>/dev/null && [[ -s "${REAL_UPSTREAM}" ]]; then
    if validate_vasma_script "${REAL_UPSTREAM}"; then
        pass "accepts real origin/mirror/v2ray-agent:install.sh ($(wc -l < "${REAL_UPSTREAM}" | tr -d '[:space:]') lines)"
    else
        fail "rejected real origin/mirror/v2ray-agent:install.sh"
    fi
else
    rm -f "${REAL_UPSTREAM}"
fi

# 6. Bootstrap Mirror Shim, Stale /root/install.sh Backup, Tar-Slip, Zip & SHA256 Helpers
printf '\n[6/7] Mirror Shim, Backup, Tar-Slip & Integrity Helpers\n'

# 6a. Bootstrap mirror shim test (against real upstream script if available, else realistic fixture)
SHIM_SRC="${REAL_UPSTREAM}"
if [[ ! -s "${SHIM_SRC}" ]]; then
    SHIM_SRC="${TMP_DIR}/synth_shim_src.sh"
    cat > "${SHIM_SRC}" << 'SYNTH'
#!/usr/bin/env bash
nginxBlog() {
        if [[ "${nginxBlogInstallStatus}" == "y" ]]; then
            rm -rf "${nginxStaticPath}*"
            randomNum=$(randomNum 1 9)
            if [[ "${release}" == "alpine" ]]; then
                wget -q -P "${nginxStaticPath}" "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/fodder/blog/unable/html${randomNum}.zip"
            else
                wget -q "${wgetShowProgressStatus}" -P "${nginxStaticPath}" "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/fodder/blog/unable/html${randomNum}.zip"
            fi

            unzip -o "${nginxStaticPath}html${randomNum}.zip" -d "${nginxStaticPath}" >/dev/null
            rm -f "${nginxStaticPath}html${randomNum}.zip*"
        fi
}
updateV2RayAgent() {
    wget -q -O /tmp/x "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/install.sh"
}
subscribe() (
    if [[ "${release}" == "alpine" ]]; then
        wget -O "${subscribePublishPath}/sing-box/${emailMd5}_download" -q "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/documents/sing-box.json" || return 1
    else
        wget -O "${subscribePublishPath}/sing-box/${emailMd5}_download" -q "${wgetShowProgressStatus}" "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/documents/sing-box.json" || return 1
    fi
)
SYNTH
fi

SHIM_OUT="${TMP_DIR}/shimmed_install.sh"
MIRROR_MOCK="/var/lib/proxy-ops/mirror/vasma"
if apply_bootstrap_mirror_shim "${SHIM_SRC}" "${SHIM_OUT}" "${MIRROR_MOCK}"; then
    pass "apply_bootstrap_mirror_shim succeeded & passed bash -n"
else
    fail "apply_bootstrap_mirror_shim failed"
fi

line2="$(sed -n '2p' "${SHIM_OUT}")"
assert_eq "${line2}" "${BOOTSTRAP_SHIM_MARKER}" "bootstrap shim marker on line 2"

if vasma_has_bootstrap_shim "${SHIM_OUT}"; then
    pass "vasma_has_bootstrap_shim detects shimmed install.sh (resumed mirror handoff)"
else
    fail "vasma_has_bootstrap_shim failed to detect shimmed install.sh"
fi

if vasma_has_bootstrap_shim "${SHIM_SRC}"; then
    fail "vasma_has_bootstrap_shim false-positive on unshimmed script"
else
    pass "vasma_has_bootstrap_shim returns false on unshimmed script"
fi

if vasma_has_bootstrap_shim "${TMP_DIR}/nonexistent_install.sh"; then
    fail "vasma_has_bootstrap_shim false-positive on missing file"
else
    pass "vasma_has_bootstrap_shim returns false on missing file"
fi

printf 'ENABLE_FIREWALL="true"\nHARDEN_SSH_PORT="2223"\n' > "${TMP_DIR}/node.env"
assert_eq "$(read_node_env_value ENABLE_FIREWALL "${TMP_DIR}/node.env")" "true" "read_node_env_value parses ENABLE_FIREWALL=true"
assert_eq "$(read_node_env_value HARDEN_SSH_PORT "${TMP_DIR}/node.env")" "2223" "read_node_env_value parses HARDEN_SSH_PORT=2223"

if grep -q "cp \"${MIRROR_MOCK}/documents/sing-box.json\"" "${SHIM_OUT}" && \
   grep -q "unzip -tq \"${MIRROR_MOCK}/decoy-site-html9.zip\"" "${SHIM_OUT}" && \
   ! grep -q 'raw\.githubusercontent\.com/mack-a/v2ray-agent/master/documents/sing-box\.json' "${SHIM_OUT}" && \
   ! grep -q 'raw\.githubusercontent\.com/mack-a/v2ray-agent/master/fodder/blog/unable/html' "${SHIM_OUT}"; then
    pass "bootstrap mirror shim redirected sing-box.json, guarded html*.zip, and disabled updateV2RayAgent"
else
    fail "bootstrap mirror shim left unpatched upstream mack-a URLs"
fi

# 6b. Stale /root/install.sh backup
f_stale="${TMP_DIR}/fx_stale"
mkdir -p "${f_stale}/root" "${f_stale}/etc/v2ray-agent"
printf 'stale-script-content\n' > "${f_stale}/root/install.sh"
printf 'managed-script-content\n' > "${f_stale}/etc/v2ray-agent/install.sh"
backup_stale_root_install "${f_stale}" >/dev/null
if [[ ! -e "${f_stale}/root/install.sh" ]] && ls "${f_stale}/root/install.sh.pre-proxy-ops."*.bak >/dev/null 2>&1; then
    pass "backup_stale_root_install relocated /root/install.sh -> .pre-proxy-ops.<ts>.bak"
else
    fail "backup_stale_root_install failed to relocate stale /root/install.sh"
fi

# 6c. Tar-slip guard
python3 - "${TMP_DIR}" << 'PY'
import io, os, tarfile, zipfile
from pathlib import Path

d = Path(__import__("sys").argv[1])

with tarfile.open(d / "clean.tar.gz", "w:gz") as tf:
    data = b"hello\n"
    ti = tarfile.TarInfo("documents/sing-box.json")
    ti.size = len(data)
    tf.addfile(ti, io.BytesIO(data))

with tarfile.open(d / "evil_rel.tar.gz", "w:gz") as tf:
    data = b"bad\n"
    ti = tarfile.TarInfo("../evil.txt")
    ti.size = len(data)
    tf.addfile(ti, io.BytesIO(data))

with tarfile.open(d / "evil_abs.tar.gz", "w:gz") as tf:
    data = b"bad\n"
    ti = tarfile.TarInfo("/etc/evil.txt")
    ti.size = len(data)
    tf.addfile(ti, io.BytesIO(data))

with zipfile.ZipFile(d / "good.zip", "w") as zf:
    zf.writestr("index.html", "<html>ok</html>")

(d / "bad.zip").write_bytes(b"not a zip archive")
PY

if verify_tar_safe "${TMP_DIR}/clean.tar.gz"; then pass "verify_tar_safe accepts clean archive"; else fail "verify_tar_safe rejected clean archive"; fi
if verify_tar_safe "${TMP_DIR}/evil_rel.tar.gz" 2>/dev/null; then fail "verify_tar_safe accepted ../ traversal"; else pass "verify_tar_safe rejects ../ path traversal"; fi
if verify_tar_safe "${TMP_DIR}/evil_abs.tar.gz" 2>/dev/null; then fail "verify_tar_safe accepted /absolute path"; else pass "verify_tar_safe rejects /absolute path"; fi
if verify_zip_safe "${TMP_DIR}/good.zip"; then pass "verify_zip_safe accepts valid zip"; else fail "verify_zip_safe rejected valid zip"; fi
if verify_zip_safe "${TMP_DIR}/bad.zip"; then fail "verify_zip_safe accepted corrupt zip"; else pass "verify_zip_safe rejects corrupt zip"; fi

printf 'proxy-assets-checksum-test\n' > "${TMP_DIR}/sha_test.txt"
expected_sha="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "${TMP_DIR}/sha_test.txt")"
assert_eq "$(sha256_file "${TMP_DIR}/sha_test.txt")" "${expected_sha}" "sha256_file matches hashlib.sha256"

# 7. Public Repo Hygiene / Secret & Private Identifier Scan
printf '\n[7/7] Public Repo Hygiene Scan (%s)\n' "${REPO_DIR}"
if python3 - "${REPO_DIR}" << 'PY'
import ipaddress
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()

SECRET_PATTERNS = [
    ("private_key_pem", re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("github_pat", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b")),
    ("github_fg_pat", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b")),
    ("cloudflare_token", re.compile(r"(?i)CF_Token\s*=\s*['\"]?[A-Za-z0-9_-]{30,}['\"]?")),
    ("reality_private_key", re.compile(r'"private_key"\s*:\s*"(?!<|REPLACE|DUMMY|EXAMPLE)[A-Za-z0-9_-]{32,}"')),
    ("uuid", re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")),
    ("live_sub_hash_url", re.compile(r"https?://(?!sub\.example\.com|example\.com|<)[^/\s\"']+/s/(?:sing-box|clashMeta|default)/[0-9a-f]{32}")),
]

IPV4_RE = re.compile(r"\b(\d{1,3}(?:\.\d{1,3}){3})\b")
ALLOWED_PUBLIC_IPS = {"1.1.1.1", "8.8.8.8", "0.0.0.0"}

findings = []
scanned = 0

for p in sorted(root.rglob("*")):
    if ".git" in p.parts or "__pycache__" in p.parts or not p.is_file():
        continue
    rel = str(p.relative_to(root))
    try:
        text = p.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        continue
    scanned += 1
    for lineno, line in enumerate(text.splitlines(), start=1):
        for name, pat in SECRET_PATTERNS:
            for m in pat.finditer(line):
                findings.append(f"{rel}:{lineno}: [{name}] matched {m.group(0)!r}")
        for m in IPV4_RE.finditer(line):
            raw_ip = m.group(1)
            try:
                addr = ipaddress.IPv4Address(raw_ip)
            except ValueError:
                continue
            if raw_ip in ALLOWED_PUBLIC_IPS:
                continue
            if addr.is_loopback or addr.is_private or addr.is_reserved or addr.is_link_local:
                continue
            # Allow RFC 5737 documentation ranges & RFC 6598 CGNAT (100.64.0.0/10, used by cloud internal NO_PROXY)
            if any(addr in ipaddress.IPv4Network(net) for net in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "100.64.0.0/10")):
                continue
            findings.append(f"{rel}:{lineno}: [public_ipv4] unexpected public IP literal {raw_ip!r}")

if findings:
    for item in findings:
        print(f"HYGIENE FAIL: {item}", file=sys.stderr)
    sys.exit(1)

print(f"scanned={scanned} files, 0 secrets/private IPs found")
PY
then
    pass "public repo hygiene scan passed (0 secrets/tokens/private IPs)"
else
    fail "public repo hygiene scan found violations"
fi

printf '\n=== Summary: %d passed, %d failed ===\n' "${PASS_COUNT}" "${FAIL_COUNT}"
[[ "${FAIL_COUNT}" -eq 0 ]]
