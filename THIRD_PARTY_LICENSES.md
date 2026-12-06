# Third-Party Licenses & Attribution

This repository (`gpu4ai/proxy-assets`) mirrors **unmodified** upstream open-source assets and publishes CI-validated binary/rule-set bundles for infrastructure resilience. All upstream copyrights, notices, and license terms remain in full force and are preserved verbatim in the corresponding branches and release archives.

## Upstream Component Inventory

| Component | Upstream Repository | License | Mirror Location in `gpu4ai/proxy-assets` | Compliance Notes |
|---|---|---|---|---|
| **v2ray-agent (`vasma`)** | <https://github.com/mack-a/v2ray-agent> | **AGPL-3.0** (`GNU Affero General Public License v3.0`) | Standalone orphan branch `mirror/v2ray-agent`, tags `v2ray-agent-YYYYMMDD`, Releases `vasma-known-good-YYYYMMDD` (`vasma-bundle.tar.gz`) | Verbatim unmodified mirror preserving upstream `LICENSE` and copyright notices (AGPL-3.0 Sec. 4). No modified scripts are committed to this repository. |
| **sing-box** | <https://github.com/SagerNet/sing-box> | **GPL-3.0-or-later** with Sec. 7 additional name-usage term | Releases `sing-box-v<version>` (`sing-box-<ver>-linux-{amd64,arm64}.tar.gz` + `sing-box-<ver>-source.tar.gz`) | Unmodified upstream binaries accompanied by the matching upstream source tarball in every release (GPL-3.0 Sec. 6). Upstream name/trademark notice preserved. |
| **MetaCubeX/meta-rules-dat** | <https://github.com/MetaCubeX/meta-rules-dat> | **GPL-3.0** (`GNU General Public License v3.0`) | Releases `ruleset-YYYYMMDD` (`singbox-srs.tar.gz` [18 `.srs`], `clash-geo.tar.gz` [`geoip.dat`, `geosite.dat`, `geoip.metadb`]) | Direct upstream rule-set / GeoIP / GeoSite data files packaged verbatim after integrity validation. Source repository URL linked above. |
| **MetaCubeX/metacubexd** | <https://github.com/MetaCubeX/metacubexd> | **MIT** (`MIT License`) | Releases `static-tools-vYYYYMMDD` (`metacubexd-gh-pages.zip`) | Verbatim `gh-pages` archive of the MIT-licensed WebUI. |
| **Loyalsoldier/clash-rules** | <https://github.com/Loyalsoldier/clash-rules> | **GPL-3.0** (`GNU General Public License v3.0`) | Releases `ruleset-YYYYMMDD` (`clash-loyalsoldier.tar.gz` [9 `.txt` files]) | Direct upstream rule files packaged verbatim after validation. Source repository URL linked above. |
| **blackmatrix7/ios_rule_script** | <https://github.com/blackmatrix7/ios_rule_script> *(archived 2026-10-27)* | **GPL-2.0** (`GNU General Public License v2.0`) | Releases `static-tools-vYYYYMMDD` (`clash-blackmatrix7-frozen.tar.gz` [13 frozen `.yaml` files]) | Direct frozen subset of 13 upstream Clash YAML rule files packaged verbatim. Source repository URL linked above. |
| **acme.sh** | <https://github.com/acmesh-official/acme.sh> | **GPL-3.0** (`GNU General Public License v3.0`) | Releases `static-tools-vYYYYMMDD` (`acme.sh-master.tar.gz`) | Verbatim upstream source archive including original `LICENSE.md`. |

## License Texts & Source Availability

- **AGPL-3.0**: Full license text is preserved verbatim in `LICENSE` on the `mirror/v2ray-agent` orphan branch and inside every `vasma-bundle.tar.gz` release archive, and at <https://www.gnu.org/licenses/agpl-3.0.txt>.
- **GPL-3.0**: Full license text is included inside every `sing-box-<ver>-source.tar.gz` and `acme.sh-master.tar.gz` release archive, and at <https://www.gnu.org/licenses/gpl-3.0.txt>.
- **GPL-2.0**: Full license text is available at <https://www.gnu.org/licenses/old-licenses/gpl-2.0.txt>.
- **MIT**: Full license text is available in the upstream `MetaCubeX/metacubexd` repository (<https://github.com/MetaCubeX/metacubexd/blob/main/LICENSE>).

## Repository Hygiene Policy

1. This repository is a **standalone** mirror (not a GitHub Fork) to maintain independent history and isolate `main` automation scripts from upstream copyleft history (`mirror/v2ray-agent` is an orphan branch with zero shared ancestry with `main`).
2. Only public open-source upstream assets, manifests, and CI workflows are stored here. No private keys, user credentials, server IPs/domains, or modified `v2ray-agent` scripts are ever committed to this repository.
