# 日常运维、`vasma` 升级策略与常见故障排查

---

## 一、`v2ray-agent (vasma)` 选项 `17`（脚本更新）策略

### 1. 默认模式（Phase 1：`UPSTREAM_MODE="upstream"`）
- **不会静默升级 `vasma` 或 `sing-box` 二进制**：后台 `proxy-ops-sync.timer` 仅同步控制面规则与每周 `.srs`/ClashMeta/Geo 规则集。
- 当上游 `vasma` 发布脚本更新时，按需手工执行：
  ```bash
  sudo proxy-ops vasma    # 推荐入口：若开了防火墙会自动先暂停、退出后立即重算端口
  # 进入菜单后选择 17 更新脚本，或增删端口/协议
  ```
- 操作完成后，`proxy-ops-watch.path` 会自动监听 `/etc/v2ray-agent/install.sh`、`sing-box/conf/config` 与 `/etc/nginx/conf.d` 的变更，自动将 DNS、分流、多端订阅与防火墙规则重新叠加回去，定制优化不会丢失。

### 2. 抗删库模式（Phase 2：`UPSTREAM_MODE="mirror"`）
- 若上游仓库被删库或异常，切换为 `mirror` 模式后，`apply-mirror-shim.py` 会主动拦截 `vasma` 选项 `17` 的上游拉取，保护本机脚本与伪装站不被损坏。

---

## 二、受限区 CN VPS（`cnvps-proxy`）常见故障排查

### 1. GitHub SSH / HTTPS 超时或 `EOF` / `connection reset by peer`
排查顺序：
```bash
cnvps-proxy status   # 1. 确认 sing-box.service 是否 active，以及当前选中的节点组
cnvps-proxy nodes    # 2. 查看订阅内全部节点实测延迟（若全超时说明上游服务器不可达或端口失效）
cnvps-proxy test     # 3. 逐项检测 github.com / api.github.com / Docker Hub / git ls-remote / ssh:22
cnvps-proxy logs 40  # 4. 查看具体报错（如 dial tcp ... i/o timeout / connection refused）
```
- **常见原因**：上游老节点丢包严重或部分端口已停服 → 更换健康上游的 `sing-box` 订阅链接即可：
  ```bash
  curl -fsSL https://sh.gpu4.ai/cnvps/install | sudo SUB_URL="https://<new-node>:<port>/s/sing-box-desktop/<hash>" bash -s -- --non-interactive --no-restart-docker
  ```

### 2. `decode config: http_clients: json: unknown field "http_clients"`
- **原因**：本机旧版 `sing-box`（如 `1.13.x`）不支持 `1.14+` 新 schema。
- **解决**：重跑 `cnvps/install.sh`（带 `--force-upgrade-singbox`），自动经 `sh.gpu4.ai/cnvps/bin/` 升级至 SHA256 校验通过的 `sing-box v1.14.4`。

### 3. 提示“订阅返回的不是 sing-box JSON 配置”
- **原因**：粘贴了 Clash YAML、Base64 节点列表或返回 404/HTML 的链接。
- **解决**：在代理服务端运行 `sudo proxy-ops show-subs`，复制 **`sing-box (Desktop)`** 链接（路径形如 `/s/sing-box-desktop/<hash>`）。

### 4. GitHub SSH 报错 `nc: invalid option -- 'x'`
- **原因**：部分发行版预装了 GNU / traditional netcat 而非 OpenBSD `netcat-openbsd` 或 `nmap-ncat`。
- **解决**：`cnvps/install.sh` 会自动安装并匹配对应参数（Debian/Ubuntu 用 `nc -X 5 -x`，RHEL/CentOS 用 `ncat --proxy-type socks5 --proxy`），重新执行一次安装脚本即可自动修正 `~/.ssh/config` 托管块。

---

## 三、海外代理节点（`proxy-ops`）常见故障排查

### 1. 启用了防火墙后，`vasma` 新增/修改端口自检失败
- **原因**：云主机 1:1 NAT 下 `vasma` 的 `checkPortOpen()` 会经公网 IP 回环访问新端口，默认拒绝防火墙会拦截尚未登记的新端口。
- **解决**：始终使用 **`sudo proxy-ops vasma`** 进入 `vasma`（自动暂停防火墙并在退出后重新收口）；或手动 `sudo proxy-ops harden pause 600` 后再操作。

### 2. 云主机外层防火墙忘记开 `2223` 怎么办？
- 默认模式下 `22` 端口保持开放，随时可继续通过 `22` 登录；
- 若使用了 `--drop-22` 且未开云防火墙，只要在 180 秒内不执行 `confirm`，死手定时器会自动运行 `harden-rollback.sh` 恢复原有 `22` 端口与旧防火墙。

### 3. TLS 证书续签后 `sing-box` 未加载新证书
- `proxy-ops-watch.path` 已监听 `/etc/v2ray-agent/tls`，证书目录变更会自动触发 `apply-patch.sh` 重新 `sing-box merge` 并平滑重启；若需手动强制刷新与体检：
  ```bash
  sudo proxy-ops apply --force
  sudo proxy-ops check
  ```

### 4. 客户端规则异常或节点变更回滚
```bash
sudo proxy-ops rollback   # 交互选择历史原子备份快照一键回滚
```
