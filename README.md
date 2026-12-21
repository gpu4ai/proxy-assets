# gpu4ai/proxy-assets

Public, standalone mirror of **unmodified** upstream open-source proxy binaries, rule-sets, GeoIP/GeoSite databases, static tooling, and an anti-deletion mirror of `mack-a/v2ray-agent`.

This repository exists to eliminate fragile third-party runtime dependencies (`gh-proxy.com`, `fastly.jsdelivr.net`, unpinned GitHub API calls, and upstream takedown/DMCA single points of failure). It contains **100% public open-source assets and CI automation only** — zero secrets, zero user credentials, zero server IPs/domains, and zero modified `v2ray-agent` scripts.

Operator docs are in [`wiki/`](wiki/Home.md): home, mainland-China VPS, bare-metal onboarding, lockout-safe hardening, and troubleshooting. `scripts/publish-wiki.sh` is the only publisher, and it runs only after GitHub has created `gpu4ai/proxy-assets.wiki.git`. That remote is not initialized yet, so the pages stay in this directory.

## One-Line VPS Bootstrapper (`install.sh`)

Onboards **both clean bare VPSes and VPSes already running `mack-a/v2ray-agent` (`sing-box`)** with a single command:

```bash
# Default (Recommended — Interactive wizard for bare VPS or existing sing-box VPS, zero secrets in shell history):
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash

# Direct GitHub raw URL equivalent:
curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh | sudo bash

# Non-interactive automation (for VPSes with sing-box + local subscription already initialized):
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY="<YOUR_ENROLL_SECRET>" bash
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash

# Non-interactive with firewall-only hardening enabled:
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo ENROLL_KEY="<YOUR_ENROLL_SECRET>" bash -s -- --non-interactive --harden-firewall-only
```

### 6-Step Onboarding Flow (`[1/6]` .. `[6/6]`)

1. **System Detection & `v2ray-agent (sing-box)` Prep (`[1/6]`)**:
   - Installs minimal tooling (`git`, `curl`, `python3`, `ssh-keygen`, `unzip`, `tar`, `gzip`, `ca-certificates`) before any remote fetch.
   - Deterministically detects 6 VPS states: `ALREADY_ONBOARDED`, `SINGBOX_READY`, `SINGBOX_NO_SUB`, `SINGBOX_PARTIAL`, `XRAY_PRIMARY` (refuses automatic overwrite), and `BARE`.
   - On `SINGBOX_READY` / `ALREADY_ONBOARDED`: skips `vasma` immediately (zero regression for existing VPSes).
   - On `BARE` / `SINGBOX_PARTIAL` / `SINGBOX_NO_SUB`: enforces controlling-TTY and SELinux `Enforcing` pre-gates, backs up any stale `/root/install.sh`, fetches `mack-a/v2ray-agent` with **6 fail-closed gates** and automatic SHA256-verified fallback to this repository's pinned `vasma-known-good-*` + `static-tools-*` releases (`--vasma-source auto|upstream|mirror`), and runs a guided 2-pass interactive `vasma` handoff (`HOME=/root`, `< /dev/tty`: Pass 1 install -> Pass 2 `7 -> 6` subscription initialization).
2. **Read-Only Private Control-Plane Credentials (`[2/6]`)**: Reuses existing credentials or guides one-time read-only setup (API auto-enroll Deploy Key, read-only PAT, or manual Deploy Key).
3. **Sync Control Plane (`[3/6]`)**: Clones or fast-forward pulls `gpu4ai/proxy-ops` into `/opt/proxy-ops` without writing secrets into `.git/config`.
4. **Bootstrap & Full Healthcheck (`[4/6]`)**: Runs `bootstrap.sh` (self-hosted rule-sets/assets, rendered configs, systemd watchers/timers, and `healthcheck --full`).
5. **Optional VPS Firewall & SSH Hardening (`[5/6]`, strictly after Step 4 succeeds)**:
   - Interactive default is `[3]` skip (`sudo proxy-ops harden plan` anytime) to avoid accidental cloud-SG lockouts.
   - Option `[1]` applies default-deny inbound `nftables` (auto-allowing discovered proxy/decoy ports) + **retains SSH port `22` and adds `2223`** (`--harden-ssh-port`) with `10/min` per-IP rate limiting and a 180s dead-man auto-rollback timer.
   - Option `[2]` (or `--harden-firewall-only` in `--non-interactive` mode) enables firewall-only mode without modifying SSH configuration.
6. **Subscription Output & Summary (`[6/6]`)**: Prints local subscription URLs and operational entrypoints (`sudo proxy-ops`, `sudo proxy-ops vasma`, `sudo proxy-ops harden plan`).

### Selected CLI Flags

| Flag | Default | Purpose |
|---|---|---|
| `--vasma-source <auto\|upstream\|mirror>` | `auto` | Fetch upstream `v2ray-agent` with 6-gate validation and automatic verified mirror fallback |
| `--skip-vasma` | off | Skip interactive bare-VPS `vasma` setup wizard (fails closed if `sing-box` + subscriptions are missing) |
| `--skip-harden` | off | Skip Step `[5/6]` firewall & SSH hardening prompt |
| `--harden-firewall-only` | off | Enable firewall-only hardening (safe for `--non-interactive`; SSH changes remain strictly interactive) |
| `--harden-ssh-port <port>` | `2223` | Additional SSH port passed to `harden apply` (keeps port `22` by default) |
| `--non-interactive` | off | Disable interactive prompts (for automation/CI on `SINGBOX_READY` / `ALREADY_ONBOARDED` VPSes) |

`install.sh` contains zero secrets and delegates all private customization, hardening, and self-healing automation to `gpu4ai/proxy-ops`. Offline verification tests can be run locally via:

```bash
bash tests/test-install.sh
```

## Restricted-Region (CN) VPS One-Line Proxy & GitHub Setup (`cnvps/install.sh`)

For Linux VPSes in restricted network regions (Mainland China cloud VMs) that need reliable GitHub (SSH + HTTPS) and Docker Hub access via an existing `sing-box` subscription:

```bash
# Interactive wizard (recommended):
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo bash

# One-line unattended setup:
curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL="https://<your-singbox-sub-url>" bash
```

See [`cnvps/README.md`](cnvps/README.md) for full details and run `bash tests/test-cnvps.sh` to validate locally.

Bare-metal fallback, when the upstream `v2ray-agent` fetch fails the 6 gates, is the pinned release `vasma-known-good-20261221` (upstream `b66eb9b`, 2026-12-15). sing-box stays pinned at **1.14.4**.

To point Docker, GitHub HTTPS, and GitHub SSH at an HTTP or SOCKS proxy without installing sing-box, without changing the machine route, and without exporting a global `HTTP_PROXY` unless you pass `--global-env`:

```bash
curl -fsSL https://sh.gpu4.ai/proxy-ops/install | sudo bash -s -- --proxy-only \
  --http-proxy http://127.0.0.1:1080 --socks-proxy socks5h://127.0.0.1:1080
```

The same flags work on `https://sh.gpu4.ai/cnvps/install`. Both commands run `cnvps/install.sh --proxy-only`. SSH changes are limited to `Host github.com` / `ssh.github.com`.

## Repository Layout

| Branch / Tag / Release | Purpose | Update Cadence |
|---|---|---|
| `main` | Asset manifests (`manifests/`), build/validation scripts (`scripts/`), CI workflows (`.github/workflows/`), `THIRD_PARTY_LICENSES.md` | Manual |
| `mirror/v2ray-agent` *(orphan branch)* | Verbatim, unmodified anti-deletion Git mirror of `mack-a/v2ray-agent` (AGPL-3.0, zero shared history with `main`) + immutable snapshot tags `v2ray-agent-YYYYMMDD` | Automated daily via 6 fail-closed gates |
| Release `vasma-known-good-YYYYMMDD` | Pinned verbatim `vasma-bundle.tar.gz` (`install.sh`, `documents/sing-box.json`, `fodder/` excluding `html1..9.zip`, `LICENSE`, `UPSTREAM_COMMIT`) + `SHA256SUMS` | Manual / quarterly |
| Release `sing-box-v<ver>` | Pinned upstream `sing-box` Linux `amd64` + `arm64` tarballs + matching upstream source tarball (GPL-3.0 Sec. 6) + `SHA256SUMS` | Manual / quarterly |
| Release `static-tools-vYYYYMMDD` | Pinned `metacubexd-gh-pages.zip`, `acme.sh-master.tar.gz`, `decoy-site-html9.zip`, and `clash-blackmatrix7-frozen.tar.gz` (only the 13 frozen YAML files from archived `blackmatrix7/ios_rule_script`) + `SHA256SUMS` | Manual / quarterly (frozen for `blackmatrix7`) |
| Release `ruleset-YYYYMMDD` | Immutable CI-validated weekly rule-set & GeoIP/GeoSite bundles: `singbox-srs.tar.gz` (18 `.srs`), `clash-loyalsoldier.tar.gz` (9 `.txt`), `clash-geo.tar.gz` (3 geo files), `manifest.json`, `SHA256SUMS` (retains newest 10) | Automated weekly (Monday 04:23 UTC) |
| Release `ruleset-current` | Atomic rolling pointer containing `latest-ruleset.json` + `SHA256SUMS` referencing the newest validated `ruleset-YYYYMMDD` release | Updated atomically after `ruleset-YYYYMMDD` publishes |

## Manifests

All rule downloads fetch **only the exact required files directly from upstream GitHub** (never cloning multi-GB upstream repositories and never using `gh-proxy.com` or `fastly.jsdelivr.net`):

- [`manifests/singbox-srs.txt`](manifests/singbox-srs.txt): 18 `.srs` rule-sets from `MetaCubeX/meta-rules-dat@sing` (flattened as `<tag>.srs` inside `singbox-srs.tar.gz`).
- [`manifests/clash-loyalsoldier.txt`](manifests/clash-loyalsoldier.txt): 9 `.txt` rule files from `Loyalsoldier/clash-rules@release`.
- [`manifests/clash-blackmatrix7.txt`](manifests/clash-blackmatrix7.txt): 13 frozen `.yaml` rule files from archived `blackmatrix7/ios_rule_script@master`.
- [`manifests/clash-geo.txt`](manifests/clash-geo.txt): 3 geo databases (`geoip.dat`, `geosite.dat`, `geoip.metadb`) from `MetaCubeX/meta-rules-dat@release`.

## Fail-Closed Safety Gates

### 1. Daily `v2ray-agent` Mirror (`sync-v2ray-agent.yml`)
1. `git fetch` must succeed (blocks HTTP 404/451 DMCA takedowns).
2. `install.sh` must exist, pass `bash -n`, have `>= 5000` lines, and remain `>= 70%` of the previous line count.
3. Strict fast-forward ancestry (`git merge-base --is-ancestor`, blocking force-pushes/rewrites).
4. File deletion ratio `<= 30%` and required paths (`install.sh`, `documents/sing-box.json`, `LICENSE`, `fodder`) remain intact.
5. Fast-forward push to `mirror/v2ray-agent` + immutable snapshot tag `v2ray-agent-YYYYMMDD`.
6. Any gate failure freezes `mirror/v2ray-agent` untouched and opens/updates a `[ALERT] v2ray-agent mirror sync failed` GitHub Issue.

### 2. Weekly Ruleset Sync (`sync-rulesets.yml`)
1. Downloads pinned `sing-box` binary from this repository's `sing-box-v1.14.4` release and verifies its SHA256.
2. Validates all 18 `.srs` files via `sing-box rule-set decompile` AND `sing-box check` on a config referencing all 18 local rule-sets.
3. Validates all 9 Loyalsoldier `.txt` files (non-HTML, YAML `payload:` header, `>= 50%` entry-count floor vs previous manifest).
4. Validates all 3 Clash geo files (`geoip.dat`, `geosite.dat`, `geoip.metadb` — non-HTML, size floors, MaxMind DB metadata marker).
5. Publishes immutable `ruleset-YYYYMMDD` via draft -> verify -> publish, then atomically updates `ruleset-current` (`latest-ruleset.json` + `SHA256SUMS`), and prunes immutable `ruleset-*` releases beyond the newest 10.

## `latest-ruleset.json` Schema (`ruleset-current`)

```json
{
  "schema_version": 1,
  "tag": "ruleset-YYYYMMDD",
  "published_at": "2026-12-06T08:00:00Z",
  "repo": "gpu4ai/proxy-assets",
  "release_url": "https://github.com/gpu4ai/proxy-assets/releases/tag/ruleset-YYYYMMDD",
  "validated_with": {
    "sing_box_version": "1.14.4"
  },
  "artifacts": {
    "singbox_srs": {
      "filename": "singbox-srs.tar.gz",
      "url": "https://github.com/gpu4ai/proxy-assets/releases/download/ruleset-YYYYMMDD/singbox-srs.tar.gz",
      "sha256": "<sha256>",
      "size_bytes": 0,
      "file_count": 18
    },
    "clash_loyalsoldier": {
      "filename": "clash-loyalsoldier.tar.gz",
      "url": "https://github.com/gpu4ai/proxy-assets/releases/download/ruleset-YYYYMMDD/clash-loyalsoldier.tar.gz",
      "sha256": "<sha256>",
      "size_bytes": 0,
      "file_count": 9
    },
    "clash_geo": {
      "filename": "clash-geo.tar.gz",
      "url": "https://github.com/gpu4ai/proxy-assets/releases/download/ruleset-YYYYMMDD/clash-geo.tar.gz",
      "sha256": "<sha256>",
      "size_bytes": 0,
      "file_count": 3
    },
    "manifest": {
      "filename": "manifest.json",
      "url": "https://github.com/gpu4ai/proxy-assets/releases/download/ruleset-YYYYMMDD/manifest.json",
      "sha256": "<sha256>",
      "size_bytes": 0
    },
    "sha256sums": {
      "filename": "SHA256SUMS",
      "url": "https://github.com/gpu4ai/proxy-assets/releases/download/ruleset-YYYYMMDD/SHA256SUMS",
      "sha256": "<sha256>",
      "size_bytes": 0
    }
  }
}
```

## Licensing

See [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md) for complete attribution and AGPL-3.0 / GPL-3.0 / GPL-2.0 / MIT compliance details.
