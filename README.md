# gpu4ai/proxy-assets

Public, standalone mirror of **unmodified** upstream open-source proxy binaries, rule-sets, GeoIP/GeoSite databases, static tooling, and an anti-deletion mirror of `mack-a/v2ray-agent`.

This repository exists to eliminate fragile third-party runtime dependencies (`gh-proxy.com`, `fastly.jsdelivr.net`, unpinned GitHub API calls, and upstream takedown/DMCA single points of failure). It contains **100% public open-source assets and CI automation only** — zero secrets, zero user credentials, zero server IPs/domains, and zero modified `v2ray-agent` scripts.

## One-Line VPS Bootstrapper (`install.sh`)

To onboard any VPS already running `mack-a/v2ray-agent` (`sing-box`) directly from the VPS:

```bash
# Zero-interaction with a reusable read-only Fine-Grained PAT scoped to gpu4ai/proxy-ops:
curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh \
  | sudo PROXY_OPS_TOKEN="<YOUR_READONLY_PAT>" bash

# Or interactive guided mode (prompts once for PAT or auto-generates a per-VPS Deploy Key):
curl -fsSL https://raw.githubusercontent.com/gpu4ai/proxy-assets/main/install.sh | sudo bash
```

`install.sh` contains zero secrets and delegates all private customization and self-healing automation to `gpu4ai/proxy-ops`.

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
